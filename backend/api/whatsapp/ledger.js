// Lançamentos vindos do WhatsApp: valida o rascunho lido pela IA contra as
// contas, cartões e categorias do usuário e gera os documentos no mesmo
// formato que o app grava (ver lib/domain/models/entities.dart).

const crypto = require('crypto');
const { parseBoleto, parsePix, formatBoleto } = require('./boleto');
const {
  establishmentsOf,
  matchEstablishment,
  parseAccessKey,
  validCnpj,
  titleCase,
  formatCnpj,
} = require('./establishments');

const TIME_ZONE = 'America/Sao_Paulo';
const MAX_INSTALLMENTS = 48;
const NOTE = 'Lançado pelo WhatsApp';

/// Mesmo formato de `newId` do app: timestamp em base 36 + 8 aleatórios.
function newId(prefix) {
  const ts = (BigInt(Date.now()) * 1000n).toString(36);
  let rnd = '';
  for (const b of crypto.randomBytes(8)) rnd += (b % 36).toString(36);
  return `${prefix}${ts}${rnd}`;
}

/// Data de hoje (AAAA-MM-DD) no fuso de Brasília.
function todayIso(now = new Date()) {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: TIME_ZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(now);
}

const ISO_RE = /^(\d{4})-(\d{2})-(\d{2})$/;

function validIso(s) {
  const m = ISO_RE.exec(String(s ?? ''));
  if (!m) return false;
  const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  return d.getUTCMonth() === +m[2] - 1 && d.getUTCDate() === +m[3];
}

/// Soma meses mantendo o dia (limitado ao fim do mês), como Dates.addMonths.
function addMonths(iso, months) {
  const [y, m, d] = iso.split('-').map(Number);
  const first = new Date(Date.UTC(y, m - 1 + months, 1));
  const last = new Date(
    Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + 1, 0),
  ).getUTCDate();
  const day = Math.min(d, last);
  return `${first.getUTCFullYear()}-${String(first.getUTCMonth() + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

/// Divide em centavos exatos; as sobras vão para as primeiras parcelas.
function splitCents(cents, parts) {
  const base = Math.floor(cents / parts);
  const rest = cents - base * parts;
  return Array.from({ length: parts }, (_, i) => base + (i < rest ? 1 : 0));
}

/**
 * Dados do usuário usados para ler e validar lançamentos.
 * @param {Array<{coll: string, data: any}>} docs
 */
function buildContext(docs, now = new Date()) {
  const of = (coll) => docs.filter((d) => d.coll === coll).map((d) => d.data);
  const deps = (x) =>
    (Array.isArray(x.dependents) ? x.dependents : [])
      .filter((d) => d && d.id)
      .map((d) => ({ id: d.id, name: String(d.name ?? ''), phone: String(d.phone ?? '') }));
  const categories = of('categories').map((c) => ({
    id: c.id,
    name: c.name,
    kind: c.kind === 'income' ? 'income' : 'expense',
    parentId: c.parentId ?? null,
  }));
  return {
    today: todayIso(now),
    accounts: of('accounts')
      .filter((a) => a.active !== false)
      .map((a) => ({ id: a.id, name: a.name, institution: a.institution ?? '', dependents: deps(a) })),
    cards: of('cards')
      .filter((c) => c.active !== false)
      .map((c) => ({
        id: c.id,
        name: c.name,
        bank: c.bank ?? '',
        dependents: deps(c),
        waCategories: cardCategories(c.whatsappCategories, categories),
      })),
    categories,
    establishments: establishmentsOf(docs),
  };
}

/**
 * Categorias que o cartão oferece no WhatsApp (configuradas no app, em
 * Cartões › cartão › Categorias no WhatsApp), na ordem escolhida. Só as que
 * ainda existem como categoria de despesa. Cada uma pode trazer a divisão:
 * `share = {groupId, categoryId, percentages|null}`.
 */
function cardCategories(raw, categories) {
  if (!Array.isArray(raw)) return [];
  const out = [];
  for (const x of raw) {
    if (!x || typeof x.categoryId !== 'string') continue;
    if (!categories.some((c) => c.id === x.categoryId && c.kind === 'expense')) continue;
    if (out.some((o) => o.categoryId === x.categoryId)) continue;
    const shared = typeof x.groupId === 'string' && typeof x.shareCategoryId === 'string';
    const pct =
      shared && x.percentages && typeof x.percentages === 'object' && !Array.isArray(x.percentages)
        ? x.percentages
        : null;
    out.push({
      categoryId: x.categoryId,
      share: shared ? { groupId: x.groupId, categoryId: x.shareCategoryId, percentages: pct } : null,
    });
    if (out.length >= 10) break;
  }
  return out;
}

/// "Casa › Mercado" para subcategorias; o nome nas demais.
function categoryLabel(ctx, id) {
  const c = ctx.categories.find((x) => x.id === id);
  if (!c) return null;
  const parent = c.parentId ? ctx.categories.find((x) => x.id === c.parentId) : null;
  return parent ? `${parent.name} › ${c.name}` : c.name;
}

/// Categorias do WhatsApp do cartão do rascunho (vazio = todas valem).
function cardCategoriesOf(ctx, draft) {
  if (!draft?.cardId || draft.type !== 'expense') return [];
  return ctx.cards.find((c) => c.id === draft.cardId)?.waCategories ?? [];
}

/**
 * Chave para comparar telefones: só dígitos, com DDI 55 nos números
 * brasileiros e sem o 9º dígito do celular (o WhatsApp às vezes manda o
 * número sem ele).
 */
function phoneKey(phone) {
  let d = String(phone ?? '').replace(/\D/g, '');
  if (d.length === 10 || d.length === 11) d = `55${d}`;
  if (d.length === 13 && d.startsWith('55') && d[4] === '9') d = d.slice(0, 4) + d.slice(5);
  return d.length >= 8 ? d : '';
}

const samePhone = (a, b) => {
  const k = phoneKey(a);
  return !!k && k === phoneKey(b);
};

/**
 * Contexto de quem manda do número de um dependente: só os cartões e contas
 * em que ele aparece, e o id dele em cada um (o "Quem usou" do app).
 * Retorna null se o número não é de nenhum dependente.
 */
function dependentContext(ctx, phone) {
  const mine = (x) => x.dependents?.find((d) => samePhone(d.phone, phone));
  const cards = ctx.cards.filter(mine);
  const accounts = ctx.accounts.filter(mine);
  if (!cards.length && !accounts.length) return null;
  const byPlace = {};
  for (const x of [...cards, ...accounts]) byPlace[x.id] = mine(x).id;
  const name = mine(cards[0] ?? accounts[0]).name.trim() || 'Dependente';
  return { ...ctx, cards, accounts, holder: { name, byPlace } };
}

/** Máximo de lançamentos lidos de uma mensagem (print de extrato). */
const MAX_ITEMS = 40;

/// Itens devolvidos pela IA; aceita também o formato antigo, de um só.
const itemsOf = (raw) => (Array.isArray(raw?.items) ? raw.items : [raw]);

/**
 * Confere e completa o primeiro lançamento que a IA devolveu. Retorna
 * `{draft}` pronto para confirmar ou `{error}` com uma mensagem para o usuário.
 */
function normalizeDraft(raw, ctx) {
  if (!raw || raw.is_transaction !== true) {
    return { error: String(raw?.reply ?? '').trim() || null };
  }
  const [first] = itemsOf(raw);
  if (!first) return { error: String(raw.reply ?? '').trim() || null };
  return normalizeItem(first, ctx);
}

/**
 * Todos os lançamentos da mensagem. Retorna `{drafts, skipped}` (itens sem
 * valor ficam de fora) ou `{error}`.
 */
function normalizeDrafts(raw, ctx) {
  if (!raw || raw.is_transaction !== true) {
    return { error: String(raw?.reply ?? '').trim() || null };
  }
  const drafts = [];
  let error = null;
  let skipped = 0;
  for (const item of itemsOf(raw).slice(0, MAX_ITEMS)) {
    const r = normalizeItem(item, ctx);
    if (r.draft) drafts.push(r.draft);
    else {
      skipped++;
      error ??= r.error;
    }
  }
  if (!drafts.length) return { error: error || String(raw.reply ?? '').trim() || null };
  return { drafts, skipped };
}

function normalizeItem(raw, ctx) {
  if (!raw) return { error: null };
  const type = raw.type === 'income' ? 'income' : 'expense';
  const amount = Math.round(Number(raw.amount) * 100);
  if (!Number.isFinite(amount) || amount <= 0) {
    return { error: 'Não encontrei o valor. Pode mandar de novo com o valor? Ex.: "mercado 45,90".' };
  }
  const description =
    String(raw.description ?? '').trim().slice(0, 120) ||
    (type === 'income' ? 'Receita' : 'Despesa');
  const date = validIso(raw.date) ? raw.date : ctx.today;

  const category = ctx.categories.find(
    (c) => c.id === raw.category_id && c.kind === type,
  );
  if (ctx.holder && type !== 'expense') {
    return { error: 'Pelo seu número eu lanço só despesas. Ex.: "mercado 45,90".' };
  }
  let card = type === 'expense' ? ctx.cards.find((c) => c.id === raw.card_id) : null;
  let account = card ? null : ctx.accounts.find((a) => a.id === raw.account_id);
  if (!card && !account) {
    // Dependente: o padrão é o cartão dele (adicional); titular: a 1ª conta.
    if (ctx.holder) card = ctx.cards[0];
    if (!card) account = ctx.accounts[0];
    if (!card && !account && type === 'expense') card = ctx.cards[0];
  }
  if (!card && !account) {
    return { error: 'Cadastre uma conta no app antes de lançar pelo WhatsApp.' };
  }
  // Estabelecimento: CNPJ lido (ou tirado da chave de acesso da NFC-e) e
  // nome. Se está no cadastro, a categoria e o nome de lá valem mais que o
  // palpite da IA.
  const key = type === 'expense' ? parseAccessKey(raw.access_key) : null;
  const cnpj = validCnpj(raw.merchant_cnpj) ?? key?.cnpj ?? null;
  const merchantName = String(raw.merchant_name ?? '').trim().slice(0, 80);
  const found =
    type === 'expense' ? matchEstablishment(ctx.establishments ?? [], { cnpj, name: merchantName }) : null;
  const estCategory = found?.est.categoryId
    ? ctx.categories.find((c) => c.id === found.est.categoryId && c.kind === 'expense')
    : null;
  let categoryId = estCategory?.id ?? category?.id ?? null;
  const finalDescription = found?.est.name || description;
  // Cartão com categorias escolhidas no app: só elas valem (com uma só, já
  // vai nela; senão a pessoa escolhe numa lista).
  const allowed = card?.waCategories ?? [];
  if (allowed.length && !allowed.some((a) => a.categoryId === categoryId)) {
    categoryId = allowed.length === 1 ? allowed[0].categoryId : null;
  }

  let installments = Math.trunc(Number(raw.installments) || 1);
  if (type !== 'expense') installments = 1;
  installments = Math.max(1, Math.min(MAX_INSTALLMENTS, installments));
  if (installments > amount) installments = 1;

  // Boleto ou Pix a pagar (não comprovante): o código vale mais que a
  // leitura da IA para valor e vencimento. Código com dígito errado é
  // descartado (não dá para pagar com ele).
  let boletoCode = null;
  let pixCode = null;
  let codeAmount = null;
  let codeDue = null;
  let badCode = false;
  if (type === 'expense' && !card) {
    if (raw.boleto_code) {
      const b = parseBoleto(raw.boleto_code, ctx.today);
      if (b) {
        boletoCode = b.code;
        codeAmount = b.amount;
        codeDue = b.dueDate;
      } else badCode = true;
    }
    if (raw.pix_code) {
      const p = parsePix(raw.pix_code);
      if (p) {
        pixCode = p.code;
        codeAmount ??= p.amount;
      } else badCode = true;
    }
  }
  const finalAmount = codeAmount ?? amount;
  const finalDate = codeDue ?? date;
  if (installments > finalAmount) installments = 1;
  if (boletoCode || pixCode) installments = 1;

  return {
    draft: {
      type,
      amount: finalAmount,
      description: finalDescription,
      date: finalDate,
      categoryId,
      accountId: account?.id ?? null,
      cardId: card?.id ?? null,
      installments,
      notes: String(raw.notes ?? '').trim().slice(0, 500),
      ...(ctx.holder ? { holderId: ctx.holder.byPlace[(card ?? account).id] ?? null } : {}),
      ...(boletoCode ? { boletoCode } : {}),
      ...(pixCode ? { pixCode } : {}),
      ...(badCode ? { badCode: true } : {}),
      ...(cnpj || merchantName || found
        ? {
            merchant: {
              name: found?.est.name || titleCase(merchantName) || null,
              cnpj: cnpj ?? found?.est.cnpj ?? null,
              establishmentId: found?.est.id ?? null,
              matchedBy: found?.by ?? null,
            },
          }
        : {}),
      ...(key ? { receiptKey: key.key } : {}),
      ...(lineItems(raw.line_items).length ? { lineItems: lineItems(raw.line_items) } : {}),
    },
  };
}

/// Itens do cupom (valores em centavos), no máximo 60.
function lineItems(raw) {
  if (!Array.isArray(raw)) return [];
  const out = [];
  for (const it of raw.slice(0, 60)) {
    const total = Math.round(Number(it?.total) * 100);
    const description = String(it?.description ?? '').trim().slice(0, 80);
    if (!description || !Number.isFinite(total) || total <= 0) continue;
    const q = Number(it?.quantity);
    out.push({ description, quantity: Number.isFinite(q) && q > 0 ? Math.round(q * 1000) / 1000 : 1, total });
  }
  return out;
}

/// Lançamento com código para pagar (boleto ou Pix copia e cola).
const isPayable = (d) => !!(d.boletoCode || d.pixCode);

function baseTx(draft, now) {
  const ts = now.toISOString();
  return {
    type: draft.type,
    description: draft.description,
    categoryId: draft.categoryId,
    date: draft.date,
    accountId: draft.accountId,
    cardId: draft.cardId,
    destinationAccountId: null,
    projectId: null,
    notes: draft.notes ? `${draft.notes}\n${NOTE}` : NOTE,
    recurringId: null,
    occurrenceDate: null,
    installmentGroupId: null,
    installmentNumber: null,
    installmentCount: null,
    externalId: null,
    ...(draft.holderId ? { holderId: draft.holderId } : {}),
    ...(draft.merchant?.establishmentId ? { establishmentId: draft.merchant.establishmentId } : {}),
    ...(draft.receiptKey ? { receiptKey: draft.receiptKey } : {}),
    ...(isPayable(draft)
      ? { dueDate: draft.date, boletoCode: draft.boletoCode ?? null, pixCode: draft.pixCode ?? null }
      : {}),
    createdAt: ts,
    updatedAt: ts,
  };
}

/**
 * Documentos a gravar em app_docs para um rascunho confirmado. Segue as
 * regras do formulário do app: no cartão a compra fica pendente (acompanha a
 * fatura); na conta, data futura = planejada, senão concluída.
 */
function buildDocs(draft, today, now = new Date()) {
  const isCard = draft.cardId != null;
  // Boleto a pagar nunca nasce pago: vencido ou do dia fica pendente.
  const statusFor = (date) =>
    isCard ? 'pending' : date > today ? 'planned' : isPayable(draft) ? 'pending' : 'completed';

  if (draft.installments < 2) {
    const id = newId('tx_');
    return [
      {
        coll: 'transactions',
        id,
        data: { id, ...baseTx(draft, now), amount: draft.amount, status: statusFor(draft.date) },
      },
    ];
  }

  const groupId = newId('ig_');
  const ts = now.toISOString();
  const base = baseTx(draft, now);
  const firstStatus = statusFor(draft.date);
  const docs = [
    {
      coll: 'installmentGroups',
      id: groupId,
      data: {
        id: groupId,
        description: draft.description,
        totalAmount: draft.amount,
        count: draft.installments,
        purchaseDate: draft.date,
        accountId: draft.accountId,
        cardId: draft.cardId,
        categoryId: draft.categoryId,
        projectId: null,
        notes: base.notes,
        ...(draft.holderId ? { holderId: draft.holderId } : {}),
        createdAt: ts,
        updatedAt: ts,
      },
    },
  ];
  splitCents(draft.amount, draft.installments).forEach((cents, i) => {
    const number = i + 1;
    const date = isCard ? draft.date : addMonths(draft.date, i);
    let status;
    if (number === 1) status = firstStatus;
    else if (!isCard && date <= today) status = firstStatus;
    else status = 'planned';
    const id = newId('tx_');
    docs.push({
      coll: 'transactions',
      id,
      data: {
        id,
        ...base,
        amount: cents,
        date,
        status,
        installmentGroupId: groupId,
        installmentNumber: number,
        installmentCount: draft.installments,
      },
    });
  });
  return docs;
}

const brl = (cents) =>
  (cents / 100).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

const brDate = (iso) => iso.split('-').reverse().join('/');

/// Lista de vários lançamentos (print de extrato) para conferir.
/// `duplicates`: quantos já existiam no app e ficaram de fora.
function formatBatch(drafts, ctx, duplicates = 0) {
  const total = drafts.reduce((s, d) => s + (d.type === 'income' ? -d.amount : d.amount), 0);
  const where = (d) =>
    d.cardId
      ? `💳 ${ctx.cards.find((x) => x.id === d.cardId)?.name ?? 'Cartão'}`
      : `🏦 ${ctx.accounts.find((x) => x.id === d.accountId)?.name ?? 'Conta'}`;
  const places = new Set(drafts.map(where));
  const same = places.size === 1 ? [...places][0] : null;
  const lines = [`📋 *${drafts.length} lançamentos* · total ${brl(Math.abs(total))}${same ? ` · ${same}` : ''}`];
  if (ctx.holder) lines.push(`👤 Quem usou: ${ctx.holder.name}`);
  lines.push('');
  drafts.forEach((d, i) => {
    const cat = ctx.categories.find((c) => c.id === d.categoryId);
    const parts = [
      `${i + 1}. ${brDate(d.date).slice(0, 5)} ${d.description}`,
      `*${d.type === 'income' ? '+' : ''}${brl(d.amount)}*${d.installments > 1 ? ` em ${d.installments}x` : ''}`,
      cat ? cat.name : 'Sem categoria',
    ];
    if (!same) parts.push(where(d));
    lines.push(parts.join(' · '));
  });
  if (duplicates) {
    lines.push(
      '',
      duplicates === 1
        ? '1 lançamento já estava no app e ficou de fora.'
        : `${duplicates} lançamentos já estavam no app e ficaram de fora.`,
    );
  }
  return lines.join('\n');
}

/// Resumo mostrado no WhatsApp antes de confirmar.
function formatSummary(draft, ctx) {
  const lines = [
    `${draft.type === 'income' ? '💰 Receita' : '💸 Despesa'}: *${brl(draft.amount)}*`,
    `📝 ${draft.description}`,
  ];
  lines.push(
    `🏷️ ${categoryLabel(ctx, draft.categoryId) ?? 'Sem categoria'}` +
      (draft.merchant?.establishmentId && draft.categoryId ? ' (do cadastro de estabelecimentos)' : ''),
  );
  if (draft.merchant?.cnpj) lines.push(`🏪 CNPJ ${formatCnpj(draft.merchant.cnpj)}`);
  if (draft.cardId) {
    const c = ctx.cards.find((x) => x.id === draft.cardId);
    lines.push(`💳 Cartão ${c?.name ?? ''}`.trim());
  } else {
    const a = ctx.accounts.find((x) => x.id === draft.accountId);
    lines.push(`🏦 Conta ${a?.name ?? ''}`.trim());
  }
  if (ctx.holder) lines.push(`👤 Quem usou: ${ctx.holder.name}`);
  lines.push(`📅 ${brDate(draft.date)}`);
  if (draft.installments > 1) {
    const first = splitCents(draft.amount, draft.installments)[0];
    lines.push(`🔢 ${draft.installments}x de ${brl(first)}`);
  }
  if (draft.boletoCode) lines.push(`🧾 Boleto ${formatBoleto(draft.boletoCode)}`);
  if (draft.pixCode) lines.push('🔑 Pix copia e cola lido');
  if (isPayable(draft)) {
    lines.push(`⏰ Vence ${brDate(draft.date)}: aviso no dia anterior e no vencimento, com opção de pagar por aqui.`);
  }
  if (draft.badCode) {
    lines.push('⚠️ Não consegui ler o código de pagamento com segurança. Se quiser o lembrete com o código, mande a linha digitável por texto.');
  }
  if (draft.notes) lines.push(`🗒️ ${draft.notes}`);
  return lines.join('\n');
}

module.exports = {
  newId,
  todayIso,
  addMonths,
  splitCents,
  buildContext,
  phoneKey,
  samePhone,
  dependentContext,
  normalizeDraft,
  normalizeDrafts,
  buildDocs,
  formatSummary,
  formatBatch,
  cardCategories,
  cardCategoriesOf,
  categoryLabel,
  brl,
  brDate,
  isPayable,
};
