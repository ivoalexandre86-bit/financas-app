// Lançamentos pelo WhatsApp: vínculo do número com a conta do app e o
// webhook que recebe as mensagens da Meta.
//
// Fluxo: mensagem (texto, foto, PDF ou áudio) → IA monta um rascunho →
// bot responde com o resumo e os botões Confirmar / Corrigir / Cancelar →
// "Confirmar" grava o lançamento em app_docs, como se fosse o app.

const crypto = require('crypto');
const { validSignature } = require('./meta');
const {
  buildContext,
  dependentContext,
  phoneKey,
  normalizeDrafts,
  buildDocs,
  formatSummary,
  formatBatch,
  todayIso,
  cardCategoriesOf,
  categoryLabel,
} = require('./ledger');
const {
  computeSummary,
  formatMonthSummary,
  parseSummaryRequest,
  invoiceDue,
  invoiceForTx,
} = require('./summary');
const { brl } = require('./ledger');
const {
  parsePurchaseQuestion,
  analyzePurchase,
  formatAnalysis,
} = require('./affordability');
const {
  participants, formatSplit, splitHint, parseSplit, splitMenu, percentMenu, setPerson, equalSplit, pct,
} = require('./split');
const { accessOf } = require('../billing');
const { attachAccount } = require('../account');
const { createReminderJob } = require('./reminders');
const { learnedEstablishment, establishmentsOf } = require('./establishments');
const { mountBoletoPayments } = require('./payments');
const { isPayable } = require('./ledger');
const { mountInvites } = require('./invites');
const { syncFromWhatsApp } = require('../phone');

const CODE_MINUTES = 10;
/** Leituras da IA por mês por usuário (administradores não têm limite). */
const MONTHLY_LIMIT = 300;
/** No plano Grátis: poucas leituras e só por texto. */
const FREE_MONTHLY_LIMIT = 5;
const EDIT_WINDOW = "interval '1 hour'";

const HELP =
  'Mande um gasto ou recebimento e eu lanço no app. Pode ser texto, foto do cupom/comprovante ou áudio.\n\n' +
  'Exemplos:\n• gastei 45,90 no mercado\n• uber 23 ontem no cartão Nubank\n• tênis 600 em 3x no cartão\n• recebi 3500 de salário\n\n' +
  'Se você participa de despesas compartilhadas, eu pergunto se o gasto é só seu ou dividido no grupo e mostro o rateio (percentual e valor de cada um). Para mudar, é só responder, ex.: *70 30*, *Ana 30* ou *igual*.\n\n' +
  'Para ver como está o mês, peça do seu jeito: *resumo*, "mande um resumo do mês atual", "como está meu mês?", "resumo de outubro". Os números são os mesmos da Projeção do app.\n\n' +
  'Pensando numa compra? Pergunte: *cabe uma TV de 3.000 em 12x?* ou ' +
  '"posso comprar um celular de 2 mil em 10x no Nubank a partir de janeiro?"\n\n' +
  'Boletos: mande a foto, o PDF ou a linha digitável. Eu lanço, te lembro na véspera e no vencimento e ajudo a pagar. Mande *boletos* para ver os que estão em aberto.';

/**
 * @param {import('express').Express} app
 * @param {object} deps
 */
function mountWhatsApp(app, { pool, authed, wrap, HttpError, whatsapp, shared, jwtSecret, pluggy }) {
  const cfg = whatsapp?.config ?? {};
  const { extract, transcribe } = whatsapp ?? {};
  const digits = (n) => String(n ?? '').replace(/\D/g, '') || null;

  // Número do bot: o conectado pelo Cadastro incorporado (gravado no banco)
  // vale mais que o das variáveis de ambiente.
  let meta = whatsapp?.meta;
  let botNumber = digits(cfg.botNumber);
  const isEnabled = () => !!meta && !!extract;

  function useStored(row) {
    if (!row?.access_token || !row?.phone_number_id || !whatsapp?.createMeta) return;
    meta = whatsapp.createMeta({ token: row.access_token, phoneNumberId: row.phone_number_id });
    botNumber = digits(row.bot_number) ?? botNumber;
  }
  const loaded = pool
    .query('select * from whatsapp_config where id = 1')
    .then(({ rows }) => {
      useStored(rows[0]);
      if (rows[0] && isEnabled()) console.log(`WhatsApp ativo no número ${botNumber}`);
    })
    .catch((e) => console.error('WhatsApp: falha ao ler a configuração salva', e));

  // Pagamento de boletos (código para copiar ou Open Finance).
  const boletos = mountBoletoPayments(app, {
    pool,
    wrap,
    jwtSecret,
    pluggy,
    payments: whatsapp?.payments,
    publicUrl: whatsapp?.publicUrl,
    getMeta: () => (isEnabled() ? meta : null),
  });
  app.locals.boletos = boletos;

  // Lembretes diários (só no servidor; os testes chamam runOnce direto).
  const reminders = createReminderJob({
    pool,
    getMeta: () => (isEnabled() ? meta : null),
    template: whatsapp?.reminderTemplate,
    boletoTemplate: whatsapp?.boletoTemplate,
    payments: boletos,
  });
  app.locals.reminders = reminders;

  // Convites pelo WhatsApp (cadastro de pessoas novas).
  const invites = mountInvites(app, {
    pool,
    authed,
    wrap,
    HttpError,
    getMeta: () => (isEnabled() ? meta : null),
    template: whatsapp?.inviteTemplate,
    appUrl: whatsapp?.appUrl,
  });
  app.locals.invites = invites;
  if (whatsapp?.startReminders) loaded.then(() => reminders.start());

  // App ----------------------------------------------------------------------

  app.get('/whatsapp/status', authed, wrap(async (req, res) => {
    await loaded;
    const { rows } = await pool.query(
      'select wa_id from whatsapp_links where user_id = $1',
      [req.user.id],
    );
    res.json({
      enabled: isEnabled(),
      botNumber,
      audio: !!whatsapp?.transcribe,
      linkedNumber: rows[0]?.wa_id ?? null,
    });
  }));

  app.post('/whatsapp/link-code', authed, wrap(async (req, res) => {
    await loaded;
    if (!isEnabled()) throw new HttpError(409, 'WhatsApp ainda não está configurado no servidor');
    const code = String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
    const { rows } = await pool.query(
      `insert into whatsapp_link_codes (user_id, code, expires_at)
       values ($1, $2, now() + interval '${CODE_MINUTES} minutes')
       on conflict (user_id) do update
         set code = excluded.code, expires_at = excluded.expires_at
       returning expires_at`,
      [req.user.id, code],
    );
    const text = `VINCULAR ${code}`;
    res.json({
      code,
      text,
      expiresAt: rows[0].expires_at,
      botNumber,
      url: botNumber
        ? `https://wa.me/${botNumber}?text=${encodeURIComponent(text)}`
        : null,
    });
  }));

  app.delete('/whatsapp/link', authed, wrap(async (req, res) => {
    await pool.query('delete from whatsapp_links where user_id = $1', [req.user.id]);
    res.status(204).end();
  }));

  // Cadastro incorporado (Embedded Signup) da Meta: conecta um número que já
  // usa o app WhatsApp Business (coexistência). A página de cadastro manda o
  // código do login da Meta e os ids do número; o servidor troca o código por
  // um token comercial que não expira e passa a usar esse número.
  app.post('/whatsapp/embedded-signup', authed, wrap(async (req, res) => {
    if (!req.user.is_admin) throw new HttpError(403, 'Somente administradores conectam o número do bot');
    if (!whatsapp?.signup) throw new HttpError(409, 'Cadastro pela Meta não está configurado no servidor');
    const code = String(req.body?.code ?? '');
    const phoneNumberId = digits(req.body?.phoneNumberId);
    const wabaId = digits(req.body?.wabaId);
    if (!code || !wabaId) {
      throw new HttpError(400, 'Faltam o código da Meta ou a conta do WhatsApp Business');
    }
    let out;
    try {
      out = await whatsapp.signup({ code, phoneNumberId, wabaId });
    } catch (e) {
      console.error('WhatsApp: cadastro incorporado falhou', e);
      throw new HttpError(502, 'A Meta recusou o cadastro. Tente de novo.');
    }
    const row = {
      access_token: out.token,
      phone_number_id: digits(out.phoneNumberId) ?? phoneNumberId,
      waba_id: wabaId,
      bot_number: digits(out.botNumber),
    };
    await pool.query(
      `insert into whatsapp_config (id, access_token, phone_number_id, waba_id, bot_number)
       values (1, $1, $2, $3, $4)
       on conflict (id) do update set access_token = excluded.access_token,
         phone_number_id = excluded.phone_number_id, waba_id = excluded.waba_id,
         bot_number = excluded.bot_number, updated_at = now()`,
      [row.access_token, row.phone_number_id, row.waba_id, row.bot_number],
    );
    await loaded;
    useStored(row);
    console.log(`WhatsApp: número ${botNumber} conectado pelo cadastro incorporado`);
    res.json({ botNumber, phoneNumberId: row.phone_number_id, wabaId, enabled: isEnabled() });
  }));

  // Webhook da Meta ------------------------------------------------------------

  app.get('/whatsapp/webhook', (req, res) => {
    if (
      cfg.verifyToken &&
      req.query['hub.mode'] === 'subscribe' &&
      req.query['hub.verify_token'] === cfg.verifyToken
    ) {
      return res.type('text/plain').send(String(req.query['hub.challenge'] ?? ''));
    }
    res.sendStatus(403);
  });

  app.post('/whatsapp/webhook', wrap(async (req, res) => {
    await loaded;
    if (!isEnabled()) {
      console.warn('WhatsApp: webhook recebido, mas o bot está desligado');
      return res.sendStatus(401);
    }
    if (!validSignature(req.rawBody, req.get('x-hub-signature-256'), cfg.appSecret)) {
      console.warn('WhatsApp: assinatura inválida no webhook (confira WHATSAPP_APP_SECRET)');
      return res.sendStatus(401);
    }
    // A Meta reenvia se não receber 200 rápido: responde já e processa depois.
    res.sendStatus(200);
    const messages = [];
    for (const entry of req.body?.entry ?? []) {
      for (const change of entry.changes ?? []) {
        for (const m of change.value?.messages ?? []) messages.push(m);
        // Entregas que a Meta não conseguiu fazer (ex.: número fora da lista
        // de teste, janela de 24 h): só aparecem aqui, não na hora do envio.
        for (const st of change.value?.statuses ?? []) {
          invites.onStatus(st).catch((e) => console.error('WhatsApp: status do convite', e));
          if (st.status === 'failed') {
            console.warn(
              `WhatsApp: entrega falhou para ${st.recipient_id}: ${JSON.stringify(st.errors ?? [])}`,
            );
          }
        }
      }
    }
    if (messages.length) console.log(`WhatsApp: ${messages.length} mensagem(ns) recebida(s)`);
    const done = Promise.all(messages.map((m) => handle(m).catch((e) => fail(m, e))));
    whatsapp.onProcessed?.(done);
  }));

  // Processamento ----------------------------------------------------------------

  async function fail(m, err) {
    console.error('WhatsApp: erro ao processar mensagem', err);
    await meta
      .sendText(m.from, 'Não consegui processar essa mensagem agora. Tente de novo em instantes.')
      .catch(() => {});
  }

  async function handle(m) {
    const fresh = await pool.query(
      `insert into whatsapp_seen (message_id) values ($1)
       on conflict do nothing returning message_id`,
      [m.id],
    );
    if (!fresh.rowCount) return; // reentrega da Meta
    const from = String(m.from);

    const text = m.type === 'text' ? String(m.text?.body ?? '').trim() : '';
    const link = /^vincular\s+(\d{6})$/i.exec(text);
    if (link) {
      meta.markRead(m.id);
      return linkNumber(from, link[1]);
    }

    const { rows } = await pool.query(
      `select u.* from whatsapp_links l join users u on u.id = l.user_id
       where l.wa_id = $1`,
      [from],
    );
    const user = rows[0] && (await attachAccount(pool, rows[0]));
    // Número cadastrado como contato de um dependente: lança no cartão ou
    // conta dele, no orçamento do titular.
    if (!user) {
      const dep = await findDependent(from);
      if (dep) return handleDependent(m, from, dep, text);
    }
    // Convidado que ainda não se cadastrou: responde com o link do convite.
    if (!user) {
      const inv = await invites.pendingFor(from);
      if (inv) {
        meta.markRead(m.id);
        const text =
          `Olá, ${firstName(inv.name)}! ${firstName(inv.inviter_name)} convidou você para o Finanças. ` +
          'Toque no botão para criar a sua conta; depois disso eu já lanço os gastos que você me mandar por aqui.';
        if (meta.sendCta) return meta.sendCta(from, text, 'Fazer cadastro', inv.link);
        return meta.sendText(from, `${text}\n\n${inv.link}`);
      }
    }
    // Número não vinculado: em vez de ignorar, orienta como vincular — no
    // máximo uma vez a cada 24h por número, para não virar spam (o número do
    // bot pode coexistir com o WhatsApp Business do dono; mandar uma vez por
    // dia a quem caiu aqui por engano é aceitável, repetir não).
    if (!user) {
      const notify = await pool.query(
        `insert into whatsapp_onboarding (wa_id, last_at) values ($1, now())
         on conflict (wa_id) do update set last_at = now()
           where whatsapp_onboarding.last_at < now() - interval '24 hours'
         returning wa_id`,
        [from],
      );
      if (!notify.rowCount) return; // orientado há pouco: fica quieto
      meta.markRead(m.id);
      return meta.sendText(
        from,
        'Olá! Eu sou o assistente do Finanças 💰\n\n' +
          'Para eu lançar seus gastos por aqui, primeiro vincule o seu número no app:\n' +
          '1. Abra o app do Finanças\n' +
          '2. Vá em Configurações › WhatsApp\n' +
          '3. Toque em gerar código e me mande: vincular NNNNNN (os 6 dígitos)\n\n' +
          'Se você ainda não tem conta, peça o convite a quem indicou o app para você.',
      );
    }
    meta.markRead(m.id);
    await pool.query('update whatsapp_links set last_inbound_at = now() where wa_id = $1', [from]);

    // Botão de resposta rápida de um modelo (lembrete de boleto).
    if (m.type === 'button') {
      return onButton(from, user, String(m.button?.payload ?? ''));
    }
    if (m.type === 'interactive' && m.interactive?.type === 'button_reply') {
      return onButton(from, user, String(m.interactive.button_reply?.id ?? ''));
    }
    if (m.type === 'interactive' && m.interactive?.type === 'list_reply') {
      return onButton(from, user, String(m.interactive.list_reply?.id ?? ''));
    }
    if (/^cancelar$/i.test(text)) return cancelLatest(from, user);
    if (text) {
      const handled = await splitReply(from, user, text);
      if (handled) return;
    }
    if (/^(meus\s+)?boletos?$/i.test(text)) return boletos.list(from, user, todayIso());
    if (/^(pagar|quero pagar|pagar agora)$/i.test(text) || /^(paguei|já paguei|ja paguei)$/i.test(text)) {
      const txId = await lastRemindedBoleto(user.id);
      if (!txId) return boletos.list(from, user, todayIso());
      return /pague/i.test(text) ? boletos.paid(from, user, txId) : boletos.pay(from, user, txId);
    }
    if (/^(ajuda|menu|help|oi|olá|ola)$/i.test(text)) {
      return meta.sendText(from, `Olá, ${firstName(user.name)}! ${HELP}`);
    }
    if (text && parseSummaryRequest(text, todayIso())) {
      return sendSummary(from, user, text);
    }
    if (text && parsePurchaseQuestion(text, todayIso())) {
      return sendPurchaseAnalysis(from, user, text);
    }

    // Grátis: só texto. Recusa antes de baixar ou transcrever (sem custo) e
    // sem contar no limite do mês.
    if (['image', 'document', 'audio'].includes(m.type) && accessOf(user).plan === 'gratis') {
      return meta.sendText(
        from,
        'No plano Grátis eu leio só mensagens de texto. Fotos, PDFs e áudios fazem parte do ' +
          'plano Básico; assine pelo app. Por enquanto, me mande o gasto por escrito.',
      );
    }

    const input = await readInput(from, m, text, {
      onSaid: async (said) => {
        if (parseSummaryRequest(said, todayIso())) await sendSummary(from, user, said);
        else if (parsePurchaseQuestion(said, todayIso())) await sendPurchaseAnalysis(from, user, said);
        else return false;
        return true;
      },
    });
    if (!input) return;
    return newOrCorrection(from, user, input);
  }

  // Dependentes ----------------------------------------------------------------

  /// Titular e dependente cujo contato é este número (cartões e contas
  /// ativos). Se mais de um orçamento tiver o número, vale o mais recente.
  async function findDependent(from) {
    const key = phoneKey(from);
    if (!key) return null;
    const { rows } = await pool.query(
      `select user_id, coll, data from app_docs
        where coll in ('cards', 'accounts') and not deleted
          and jsonb_typeof(data->'dependents') = 'array'
          and (data->'dependents')::text like $1
        order by updated_at desc`,
      [`%${key.slice(-8)}%`],
    );
    for (const r of rows) {
      const ctx = dependentContext(buildContext([r]), from);
      if (!ctx) continue;
      const u = await pool.query('select * from users where id = $1', [r.user_id]);
      if (!u.rows[0]) continue;
      return { owner: await attachAccount(pool, u.rows[0]), name: ctx.holder.name };
    }
    return null;
  }

  /// Mensagem de um dependente: só lança despesas (no cartão ou conta em
  /// que ele aparece); resumo, boletos e grupos ficam com o titular.
  async function handleDependent(m, from, dep, text) {
    const { owner, name } = dep;
    meta.markRead(m.id);
    const reply = (t) => meta.sendText(from, t);
    const ctx = await loadContext(owner.id, from);
    if (!ctx) return; // dependente removido entre a busca e agora
    const places = [
      ...ctx.cards.map((c) => `cartão ${c.name}`),
      ...ctx.accounts.map((a) => `conta ${a.name}`),
    ];
    const help =
      `Olá, ${firstName(name)}! Você é dependente no orçamento de ${firstName(owner.name)}. ` +
      `Mande seus gastos (texto, foto do cupom ou áudio) e eu lanço no ${places.join(' ou ')} ` +
      `com o seu nome em "Quem usou".\n\nExemplos:\n• mercado 45,90\n• tênis 300 em 3x` +
      (places.length > 1 ? `\n• uber 23 no ${places[1]}` : '');

    if (m.type === 'interactive' && m.interactive?.type === 'button_reply') {
      return onButton(from, owner, String(m.interactive.button_reply?.id ?? ''), ctx);
    }
    if (m.type === 'interactive' && m.interactive?.type === 'list_reply') {
      return onButton(from, owner, String(m.interactive.list_reply?.id ?? ''), ctx);
    }
    if (m.type === 'button' || m.type === 'interactive') return reply(help);
    if (/^cancelar$/i.test(text)) return cancelLatest(from, owner);
    if (/^(ajuda|menu|help|oi|olá|ola)$/i.test(text)) return reply(help);
    const ownerOnly =
      'Isso fica com o titular. Pelo seu número eu só lanço os seus gastos. ' +
      'Ex.: "mercado 45,90".';
    if (
      text &&
      (/^(meus\s+)?boletos?$/i.test(text) ||
        parseSummaryRequest(text, todayIso()) ||
        parsePurchaseQuestion(text, todayIso()))
    ) {
      return reply(ownerOnly);
    }
    if (['image', 'document', 'audio'].includes(m.type) && accessOf(owner).plan === 'gratis') {
      return reply('Por enquanto eu leio só mensagens de texto. Me mande o gasto por escrito.');
    }
    const input = await readInput(from, m, text);
    if (!input) return;
    return newOrCorrection(from, owner, input, ctx);
  }

  /// Texto, foto, PDF ou áudio da mensagem como entrada da IA; null quando
  /// já respondeu (tipo não suportado, áudio ilegível...).
  async function readInput(from, m, text, { onSaid } = {}) {
    let input;
    switch (m.type) {
      case 'text':
        input = { text };
        break;
      case 'image':
        input = { text: m.image?.caption, media: await meta.downloadMedia(m.image.id) };
        break;
      case 'document': {
        const media = await meta.downloadMedia(m.document.id);
        if (media.mimeType !== 'application/pdf' && !media.mimeType.startsWith('image/')) {
          return void (await meta.sendText(from, 'Consigo ler fotos e PDFs. Esse tipo de arquivo eu não leio.'));
        }
        input = { text: m.document?.caption, media };
        break;
      }
      case 'audio': {
        if (!transcribe) {
          return void (await meta.sendText(from, 'Áudio ainda não está ativado. Mande por texto ou foto, por favor.'));
        }
        const said = await transcribe(await meta.downloadMedia(m.audio.id));
        if (!said) return void (await meta.sendText(from, 'Não entendi o áudio. Pode repetir ou escrever?'));
        if (onSaid && (await onSaid(said))) return null;
        input = { text: `(áudio transcrito) ${said}` };
        break;
      }
      default:
        return void (await meta.sendText(from, `Ainda não leio esse tipo de mensagem.\n\n${HELP}`));
    }
    return input;
  }

  /// Último boleto lembrado (para as respostas "pagar" e "paguei").
  async function lastRemindedBoleto(userId) {
    const { rows } = await pool.query(
      `select key from whatsapp_reminders_sent
        where user_id = $1 and key like 'boleto:%' and sent_at > now() - interval '7 days'
        order by sent_at desc limit 1`,
      [userId],
    );
    return rows[0]?.key.split(':')[1] ?? null;
  }

  async function linkNumber(from, code) {
    const { rows } = await pool.query(
      `delete from whatsapp_link_codes
       where code = $1 and expires_at > now()
       returning user_id`,
      [code],
    );
    if (!rows.length) {
      return meta.sendText(from, 'Código inválido ou vencido. Gere um novo no app em Configurações › WhatsApp.');
    }
    const userId = rows[0].user_id;
    // Um número por conta e uma conta por número: o vínculo novo substitui.
    await pool.query(
      'delete from whatsapp_links where wa_id = $1 or user_id = $2',
      [from, userId],
    );
    await pool.query(
      `insert into whatsapp_links (wa_id, user_id) values ($1, $2)
       on conflict (wa_id) do update set user_id = excluded.user_id`,
      [from, userId],
    );
    // Mesmo número do telefone de contato = confirmado (ou preenche).
    await syncFromWhatsApp(pool, userId).catch(() => {});
    const u = await pool.query('select name from users where id = $1', [userId]);
    return meta.sendText(
      from,
      `Pronto, ${firstName(u.rows[0]?.name)}! Este WhatsApp está ligado à sua conta.\n\n${HELP}`,
    );
  }

  async function budgetDocs(userId) {
    const { rows } = await pool.query(
      `select coll, data from app_docs
       where user_id = data_owner($1) and not deleted and doc_visible($1, coll, id, data)
         and coll in ('transactions', 'recurringTransactions', 'cards',
                      'categories', 'invoicePayments', 'budgets', 'accounts',
                      'monthClosings')`,
      [userId],
    );
    const docs = {};
    for (const r of rows) (docs[r.coll] ??= []).push(r.data);
    return docs;
  }

  async function sendSummary(from, user, text) {
    const today = todayIso();
    const month = parseSummaryRequest(text, today);
    const docs = await budgetDocs(user.id);
    return meta.sendText(from, formatMonthSummary(computeSummary(docs, month, today), today));
  }

  /// "Cabe uma compra de X em N parcelas?": responde com a análise do orçamento.
  async function sendPurchaseAnalysis(from, user, text) {
    const today = todayIso();
    const q = parsePurchaseQuestion(text, today);
    if (q.missing) {
      return meta.sendText(
        from,
        'Qual o valor da compra? Me pergunte assim: *cabe 2.400 em 12x?* ' +
          '(pode dizer o cartão e o mês da 1ª parcela).',
      );
    }
    const docs = await budgetDocs(user.id);
    return meta.sendText(from, formatAnalysis(analyzePurchase(docs, q, today)));
  }

  /// Contas, cartões e categorias do orçamento. Com `dependentPhone`, só
  /// os cartões e contas daquele dependente (null se ele não está em nenhum).
  async function loadContext(userId, dependentPhone) {
    const { rows } = await pool.query(
      `select coll, data from app_docs
       where user_id = data_owner($1) and not deleted and doc_visible($1, coll, id, data)
         and coll in ('accounts', 'cards', 'categories', 'establishments')`,
      [userId],
    );
    const ctx = buildContext(rows);
    return dependentPhone ? dependentContext(ctx, dependentPhone) : ctx;
  }

  const limitOf = (user) =>
    accessOf(user).plan === 'gratis'
      ? whatsapp?.freeMonthlyLimit ?? FREE_MONTHLY_LIMIT
      : whatsapp?.monthlyLimit ?? MONTHLY_LIMIT;

  /// Conta a leitura do mês; false quando o usuário passou do limite.
  async function withinLimit(user) {
    if (user.is_admin) return true;
    const limit = limitOf(user);
    const { rows } = await pool.query(
      `insert into whatsapp_usage (user_id, month, reads) values ($1, $2, 1)
       on conflict (user_id, month) do update set reads = whatsapp_usage.reads + 1
       returning reads`,
      [user.id, todayIso().slice(0, 7)],
    );
    return rows[0].reads <= limit;
  }

  /// `depCtx`: contexto do dependente que mandou a mensagem (ver handleDependent).
  async function newOrCorrection(from, user, input, depCtx = null) {
    if (!(await withinLimit(user))) {
      const limit = limitOf(user);
      if (accessOf(user).plan === 'gratis') {
        return meta.sendText(
          from,
          `Você usou seus ${limit} lançamentos do mês pelo WhatsApp. ` +
            'Assine o Básico pelo app para lançar à vontade; o limite volta no dia 1º.',
        );
      }
      return meta.sendText(
        from,
        `Você chegou ao limite de ${limit} lançamentos pelo WhatsApp neste mês. ` +
          'Pelo app você continua lançando normalmente, e o limite volta no dia 1º.',
      );
    }
    const ctx = depCtx ?? (await loadContext(user.id));
    // O rascunho em edição é o deste número (titular e dependentes
    // compartilham o orçamento, mas cada um corrige o seu).
    const { rows } = await pool.query(
      `select id, draft from whatsapp_drafts
       where user_id = $1 and wa_id = $2 and state = 'editing'
         and updated_at > now() - ${EDIT_WINDOW}
       order by updated_at desc limit 1`,
      [user.id, from],
    );
    const editing = rows[0];
    const raw = await extract({
      ...input,
      previous: editing ? toPrompt(editing.draft) : undefined,
      ctx,
    });
    const read = normalizeDrafts(raw, ctx);
    if (!read.drafts) return meta.sendText(from, read.error || HELP);

    // Print com várias compras: as que já estão no app ficam de fora.
    let drafts = read.drafts;
    let duplicates = 0;
    if (drafts.length > 1) {
      const known = await existing(user.id, drafts);
      const fresh = drafts.filter((d) => !known.has(`${d.date}|${d.amount}`));
      duplicates = drafts.length - fresh.length;
      if (!fresh.length) {
        return meta.sendText(
          from,
          'Todos os lançamentos desse print já estão no app. Nada novo para lançar.',
        );
      }
      drafts = fresh;
    }
    const draft = drafts.length === 1 ? drafts[0] : { items: drafts };

    let id;
    if (editing) {
      id = editing.id;
      await pool.query(
        `update whatsapp_drafts set draft = $2, state = 'pending', updated_at = now()
         where id = $1`,
        [id, draft],
      );
    } else {
      id = crypto.randomUUID();
      await pool.query(
        `insert into whatsapp_drafts (id, user_id, wa_id, draft) values ($1, $2, $3, $4)`,
        [id, user.id, from, draft],
      );
    }
    if (draft.items) {
      // O corpo da mensagem com botões tem limite de 1.024 caracteres:
      // a lista vai num texto e os botões numa mensagem curta.
      await meta.sendText(from, formatBatch(draft.items, ctx, duplicates));
      return meta.sendButtons(
        from,
        `Lançar os ${draft.items.length}? Para mudar algum, toque em Corrigir ` +
          '(ex.: "tira o 3", "o 2 é Lazer").',
        [
          { id: `ok:${id}`, title: 'Lançar todos' },
          { id: `edit:${id}`, title: 'Corrigir' },
          { id: `no:${id}`, title: 'Cancelar' },
        ],
      );
    }
    // Cartão com categorias escolhidas no app: só elas, já com a divisão.
    if (cardCategoriesOf(ctx, draft).length) {
      return cardFlow(from, user, id, draft, ctx, !!depCtx);
    }
    // Despesa à vista de quem administra um grupo: pode ir só para o
    // orçamento dele ou ser dividida no grupo.
    if (!depCtx && (await shareChoices(user.id, draft)).length) {
      return meta.sendButtons(
        from,
        `${formatSummary(draft, ctx)}\n\nLançar como despesa sua ou compartilhada? ` +
          'Para desistir, responda *cancelar*.',
        [
          { id: `ok:${id}`, title: 'Despesa' },
          { id: `sh:${id}`, title: 'Compartilhada' },
          { id: `edit:${id}`, title: 'Corrigir' },
        ],
      );
    }
    return meta.sendButtons(from, formatSummary(draft, ctx), [
      { id: `ok:${id}`, title: 'Confirmar' },
      { id: `edit:${id}`, title: 'Corrigir' },
      { id: `no:${id}`, title: 'Cancelar' },
    ]);
  }

  /// "data|valor" dos lançamentos que já existem no app nas datas do print
  /// (compras parceladas contam pelo total e pela data da compra).
  async function existing(userId, drafts) {
    const dates = [...new Set(drafts.map((d) => d.date))];
    const { rows } = await pool.query(
      `select coll, data from app_docs
       where user_id = data_owner($1) and not deleted and doc_visible($1, coll, id, data)
         and ((coll = 'transactions' and data->>'installmentGroupId' is null
               and data->>'date' = any($2))
           or (coll = 'installmentGroups' and data->>'purchaseDate' = any($2)))`,
      [userId, dates],
    );
    return new Set(
      rows.map(({ coll, data }) =>
        coll === 'transactions'
          ? `${data.date}|${data.amount}`
          : `${data.purchaseDate}|${data.totalAmount}`,
      ),
    );
  }

  /// Lançamento num cartão com categorias configuradas no app (Cartões ›
  /// cartão › Categorias no WhatsApp): sem categoria válida, mostra a lista
  /// para tocar; com ela, já aplica a divisão escolhida para o cartão e só
  /// pede para confirmar. `dep`: quem manda é dependente (não muda a divisão).
  async function cardFlow(from, user, id, draft, ctx, dep) {
    const allowed = cardCategoriesOf(ctx, draft);
    const card = ctx.cards.find((c) => c.id === draft.cardId);
    const options = await shareChoices(user.id, draft);
    const optionOf = (a) => a.share && options.find((o) => o.categoryId === a.share.categoryId);
    const entry = allowed.find((a) => a.categoryId === draft.categoryId);
    if (!entry) {
      return meta.sendList(
        from,
        `${formatSummary(draft, ctx)}\n\nQual a categoria no ${card?.name ?? 'cartão'}? ` +
          'Toque em *Escolher* e depois na categoria. Para desistir, responda *cancelar*.',
        'Escolher',
        allowed.map((a, i) => {
          const o = optionOf(a);
          const label = categoryLabel(ctx, a.categoryId) ?? '';
          const leaf = ctx.categories.find((c) => c.id === a.categoryId)?.name ?? label;
          return {
            id: `wc:${id}:${i}`,
            title: label.length > 24 ? leaf : label,
            description: o ? `Dividida: ${o.groupName} › ${o.categoryName}` : 'Só sua',
          };
        }),
      );
    }
    const option = optionOf(entry);
    if (!option) {
      const why = !entry.share
        ? ''
        : draft.installments > 1
          ? '\n\nCompra parcelada fica só no seu orçamento; para dividir, use o app.'
          : '\n\nA divisão configurada no cartão não existe mais: vai só para o seu orçamento. Ajuste no app.';
      return meta.sendButtons(from, `${formatSummary(draft, ctx)}${why}`, [
        { id: `ok:${id}`, title: 'Confirmar' },
        { id: `edit:${id}`, title: 'Corrigir' },
        { id: `no:${id}`, title: 'Cancelar' },
      ]);
    }
    const names = await shared.memberNames(option.groupId);
    const preset = presetShares(entry.share.percentages, option, names);
    const share = { groupId: option.groupId, categoryId: option.categoryId, shares: preset, preset };
    await pool.query(
      `update whatsapp_drafts set draft = $2, state = 'pending', updated_at = now() where id = $1`,
      [id, { ...draft, share }],
    );
    return sendSplit(from, user, id, draft, option, share, `${formatSummary(draft, ctx)}\n\n`, {
      canChange: !dep,
    });
  }

  /// Percentuais do cartão para a categoria, se ainda fecham 100% com quem
  /// está no grupo; senão, os da categoria do grupo.
  function presetShares(percentages, option, names) {
    if (!percentages) return option.shares;
    const list = Object.entries(percentages)
      .map(([userId, bp]) => ({ userId, bp: Number(bp) }))
      .filter((s) => Number.isInteger(s.bp) && s.bp > 0 && s.userId in names);
    return list.reduce((a, s) => a + s.bp, 0) === 10000 ? list : option.shares;
  }

  /// Grupos/categorias onde o rascunho pode ser compartilhado.
  async function shareChoices(userId, draft) {
    if (!shared || draft.items || draft.type !== 'expense' || draft.installments > 1) return [];
    return shared.shareOptions(userId, draft.categoryId);
  }

  async function cancelLatest(from, user) {
    const { rows } = await pool.query(
      `update whatsapp_drafts set state = 'cancelled', updated_at = now()
       where id = (select id from whatsapp_drafts
                   where user_id = $1 and wa_id = $2 and state in ('pending', 'editing')
                     and updated_at > now() - ${EDIT_WINDOW}
                   order by updated_at desc limit 1)
       returning id`,
      [user.id, from],
    );
    return meta.sendText(
      from,
      rows.length ? 'Cancelado. Nada foi lançado.' : 'Não há lançamento esperando confirmação.',
    );
  }

  /// Despesa já gravada no orçamento: divide no grupo escolhido.
  async function shareSaved(from, user, tx, option) {
    try {
      await shared.upsertExpense(user.id, {
        groupId: option.groupId,
        categoryId: option.categoryId,
        sourceKey: tx.id,
        source: tx.cardId ? 'card' : 'account',
        description: tx.description,
        total: tx.amount,
        date: tx.date,
        dueDate: await dueDateOf(user.id, tx),
        budgetCategoryId: tx.categoryId ?? undefined,
        notes: 'Lançado pelo WhatsApp',
        ...(custom(option) ? { override: toPercentages(option.override) } : {}),
      });
    } catch (e) {
      console.error('WhatsApp: falha ao compartilhar despesa', e);
      return meta.sendText(
        from,
        'Lancei a despesa só para você, mas não consegui dividir no grupo' +
          `${e?.message ? ` (${e.message})` : ''}. Você pode compartilhar pelo app em Despesas compartilhadas.`,
      );
    }
    const names = await shared.memberNames(option.groupId);
    const people = participants(user.id, option.override ?? option.shares, names)
      .filter((p) => p.bp > 0);
    return meta.sendText(
      from,
      `Lançado e compartilhado ✅ em ${option.groupName} › ${option.categoryName}\n` +
        `${formatSplit(tx.amount, people)}\n\n` +
        (!custom(option)
          ? ''
          : sameShares(option.override, option.preset)
            ? 'Usei a divisão configurada no cartão; o padrão da categoria continua o mesmo. '
            : 'Esse rateio vale só para esta despesa; o padrão da categoria continua o mesmo. ') +
        'Cada um já vê a sua parte no app.',
    );
  }

  /// O rateio escolhido difere do padrão da categoria?
  function custom(option) {
    if (!option.override) return false;
    const def = Object.fromEntries(option.shares.map((s) => [s.userId, s.bp]));
    return option.override.some((s) => (def[s.userId] ?? 0) !== s.bp);
  }

  /// Mesmos percentuais (ignorando quem tem 0%)?
  function sameShares(a, b) {
    if (!a || !b) return false;
    const x = toPercentages(a);
    const y = toPercentages(b);
    const keys = new Set([...Object.keys(x), ...Object.keys(y)]);
    return [...keys].every((k) => x[k] === y[k]);
  }

  const toPercentages = (shares) =>
    Object.fromEntries(shares.filter((s) => s.bp > 0).map((s) => [s.userId, s.bp]));

  /// Quem pode entrar no rateio (membros ativos e convidados), com os
  /// percentuais atuais do rascunho.
  async function sharePeople(userId, share) {
    const names = await shared.memberNames(share.groupId);
    return participants(userId, share.shares, names);
  }

  /// Mostra o rateio (percentual e valor de cada um) antes de gravar. Para
  /// mudar, basta tocar: "Mudar divisão" abre uma lista de opções prontas.
  async function sendSplit(from, user, id, draft, option, share, note = '', { canChange = true } = {}) {
    const people = await sharePeople(user.id, share);
    const alone = people.length < 2 || !canChange;
    return meta.sendButtons(
      from,
      `${note}Rateio em ${option.groupName} › ${option.categoryName} ` +
        `(${brl(draft.amount)}):\n${formatSplit(draft.amount, people)}\n\n` +
        (!canChange
          ? 'Está certo? Toque em *Confirmar*.'
          : alone
          ? splitHint(people)
          : 'Está certo? Toque em *Confirmar*. Para mudar, toque em *Mudar divisão* e escolha uma opção.'),
      [
        { id: `sok:${id}`, title: 'Confirmar' },
        ...(alone ? [] : [{ id: `spct:${id}`, title: 'Mudar divisão' }]),
        { id: `no:${id}`, title: 'Cancelar' },
      ],
    );
  }

  /// Toques da lista "Mudar divisão": `spct` abre a lista, `sp` abre os
  /// percentuais de uma pessoa, `seq`/`sdef`/`sv` aplicam e mostram de novo.
  async function onSplitTap(from, user, action, payload, id, draft) {
    if (!draft.share) return meta.sendText(from, 'Escolha primeiro o grupo da divisão.');
    const share = draft.share;
    const people = await sharePeople(user.id, share);
    if (people.length < 2) return meta.sendText(from, splitHint(people));
    const total = draft.amount;
    const parts = payload.split(':');
    if (action === 'spct') {
      return meta.sendList(
        from,
        `Como dividir ${brl(total)}? Toque em *Escolher* e depois na opção.\n\n` +
          `Hoje: ${people.map((p) => `${p.name} ${pct(p.bp)}`).join(' · ')}`,
        'Escolher',
        splitMenu(id, total, people, { preset: !!share.preset }),
      );
    }
    if (action === 'sp') {
      const i = Number(parts[2]);
      const who = people[i];
      if (!who) return meta.sendText(from, 'Não achei essa pessoa no grupo. Toque em Mudar divisão de novo.');
      return meta.sendList(
        from,
        `Quanto ${who.me ? 'você paga' : `${who.name} paga`} de ${brl(total)}? ` +
          'Os outros dividem o resto.',
        'Escolher',
        percentMenu(id, total, people, i),
      );
    }
    const option = (await shareChoices(user.id, draft)).find((o) => o.categoryId === share.categoryId);
    if (!option) {
      return meta.sendText(from, 'Essa categoria não está mais disponível para dividir. Mande a despesa de novo.');
    }
    let r;
    if (action === 'seq') {
      const eq = equalSplit(people.length);
      r = { shares: people.map((p, i) => ({ userId: p.userId, bp: eq[i] })) };
    } else if (action === 'sdef' && share.preset) {
      r = { shares: share.preset };
    } else if (action === 'sdef') {
      r = { shares: participants(user.id, option.shares, await shared.memberNames(share.groupId))
        .map((p) => ({ userId: p.userId, bp: p.bp })) };
    } else {
      r = setPerson(people, Number(parts[2]), Number(parts[3]));
    }
    if (r.error) return meta.sendText(from, r.error);
    const next = { ...share, shares: r.shares };
    await pool.query(
      `update whatsapp_drafts set draft = $2, state = 'pending', updated_at = now() where id = $1`,
      [id, { ...draft, share: next }],
    );
    return sendSplit(from, user, id, draft, option, next, 'Atualizei ✅\n');
  }

  /// Resposta em texto com novos percentuais para o rateio em espera.
  /// Devolve true quando tratou a mensagem.
  async function splitReply(from, user, text) {
    if (!shared) return false;
    const { rows } = await pool.query(
      `select id, draft, state from whatsapp_drafts
       where user_id = $1 and wa_id = $2 and state in ('pending', 'editing')
         and updated_at > now() - ${EDIT_WINDOW}
       order by updated_at desc limit 1`,
      [user.id, from],
    );
    // Só o rascunho mais recente, e só enquanto espera confirmação (em
    // "Corrigir", um número é correção do lançamento, não do rateio).
    const row = rows[0]?.draft?.share && rows[0].state !== 'editing' ? rows[0] : null;
    if (!row) return false;
    const share = row.draft.share;
    const people = await sharePeople(user.id, share);
    const r = parseSplit(text, people);
    if (!r) return false;
    if (r.error) {
      await meta.sendText(from, `${r.error}\n\n${splitHint(people)}`);
      return true;
    }
    const option = (await shareChoices(user.id, row.draft)).find((o) => o.categoryId === share.categoryId);
    if (!option) {
      await meta.sendText(from, 'Essa categoria não está mais disponível para dividir. Mande a despesa de novo.');
      return true;
    }
    const next = { ...share, shares: r.shares };
    await pool.query(
      `update whatsapp_drafts set draft = $2, state = 'pending', updated_at = now() where id = $1`,
      [row.id, { ...row.draft, share: next }],
    );
    await sendSplit(from, user, row.id, row.draft, option, next, 'Atualizei ✅\n');
    return true;
  }

  /// Vencimento usado na despesa compartilhada: no cartão, o da fatura.
  async function dueDateOf(userId, tx) {
    if (!tx.cardId) return tx.date;
    const { rows } = await pool.query(
      `select data from app_docs where user_id = data_owner($1) and coll = 'cards' and id = $2 and doc_visible($1, coll, id, data)`,
      [userId, tx.cardId],
    );
    const card = rows[0]?.data;
    if (!card?.closingDay || !card?.dueDay) return tx.date;
    return invoiceDue(card, invoiceForTx(card, tx));
  }

  /// `depCtx`: botão tocado por um dependente (só os do rascunho dele).
  async function onButton(from, user, payload, depCtx = null) {
    const [action, id] = payload.split(':');
    if (depCtx && !['ok', 'edit', 'no', 'wc', 'sok'].includes(action)) {
      return meta.sendText(from, 'Essa opção fica com o titular.');
    }
    if (action === 'bpay') return boletos.pay(from, user, id);
    if (action === 'bpaid') return boletos.paid(from, user, id);
    const client = await pool.connect();
    try {
      await client.query('begin');
      const { rows } = await client.query(
        `select draft, state, wa_id from whatsapp_drafts
         where id = $1 and user_id = $2 for update`,
        [id, user.id],
      );
      const d = depCtx && rows[0]?.wa_id !== from ? undefined : rows[0];
      if (!d || d.state === 'saved' || d.state === 'cancelled') {
        await client.query('rollback');
        const msg = d?.state === 'saved' ? 'Esse lançamento já foi gravado ✅'
          : d?.state === 'cancelled' ? 'Esse lançamento foi cancelado.'
          : 'Não encontrei esse lançamento. Mande de novo, por favor.';
        return meta.sendText(from, msg);
      }
      if (action === 'sh') {
        await client.query('rollback');
        const opts = await shareChoices(user.id, d.draft);
        if (!opts.length) {
          return meta.sendText(from, 'Você não administra nenhum grupo com categorias prontas para dividir.');
        }
        if (opts.length === 1) return onButton(from, user, `sc:${id}:${opts[0].categoryId}`);
        return meta.sendList(
          from,
          'Em qual grupo e categoria devo dividir esta despesa?',
          'Escolher',
          opts.map((o) => ({
            id: `sc:${id}:${o.categoryId}`,
            title: o.categoryName,
            description: `${o.groupName}${o.suggested ? ' · sugerida' : ''}`,
          })),
        );
      }
      if (action === 'wc') {
        // Categoria tocada na lista do cartão.
        await client.query('rollback');
        const ctx = depCtx ?? (await loadContext(user.id));
        const entry = cardCategoriesOf(ctx, d.draft)[Number(payload.split(':')[2])];
        if (!entry) return meta.sendText(from, 'Essa categoria não está mais no cartão. Mande o gasto de novo.');
        const draft = { ...d.draft, categoryId: entry.categoryId };
        delete draft.share;
        await pool.query(
          `update whatsapp_drafts set draft = $2, state = 'pending', updated_at = now() where id = $1`,
          [id, draft],
        );
        return cardFlow(from, user, id, draft, ctx, !!depCtx);
      }
      if (['spct', 'sp', 'seq', 'sdef', 'sv'].includes(action)) {
        await client.query('rollback');
        return onSplitTap(from, user, action, payload, id, d.draft);
      }
      let option = null;
      if (action === 'sc' || action === 'sok') {
        const catId = action === 'sc' ? payload.split(':')[2] : d.draft.share?.categoryId;
        option = (await shareChoices(user.id, d.draft)).find((o) => o.categoryId === catId);
        if (!option) {
          await client.query('rollback');
          return meta.sendText(from, 'Essa categoria não está mais disponível para dividir. Escolha de novo.');
        }
      }
      if (action === 'sc') {
        // Antes de gravar, mostra o rateio e deixa mudar os percentuais.
        const share = { groupId: option.groupId, categoryId: option.categoryId, shares: option.shares };
        await client.query(
          `update whatsapp_drafts set draft = $2, state = 'pending', updated_at = now() where id = $1`,
          [id, { ...d.draft, share }],
        );
        await client.query('commit');
        return sendSplit(from, user, id, d.draft, option, share);
      }
      if (option && d.draft.share?.shares) {
        option = { ...option, override: d.draft.share.shares, preset: d.draft.share.preset };
      }
      if (action === 'ok' || option) {
        const ctx = await loadContext(user.id);
        const items = d.draft.items ?? [d.draft];
        // Lojas novas (nota/cupom com CNPJ ou nome) entram no cadastro de
        // estabelecimentos com a categoria escolhida.
        const learned = [];
        for (const item of items) {
          const doc = learnedEstablishment(
            [...ctx.establishments, ...learned.map((l) => establishmentsOf([l])[0])],
            item.merchant,
            item.categoryId,
          );
          if (doc) {
            learned.push(doc);
            item.merchant = { ...item.merchant, establishmentId: doc.id };
          }
        }
        const docs = items.flatMap((item) => buildDocs(item, ctx.today));
        for (const doc of docs) {
          // Acesso limitado: só grava nos cartões e contas liberados.
          const ins = await client.query(
            `insert into app_docs (user_id, coll, id, data)
             select data_owner($1), $2, $3, $4::jsonb
              where doc_writable($1, $2, $3, $4::jsonb)`,
            [user.id, doc.coll, doc.id, JSON.stringify(doc.data)],
          );
          if (!ins.rowCount) {
            await client.query('rollback');
            const places = [
              ...ctx.cards.map((c) => `cartão ${c.name}`),
              ...ctx.accounts.map((a) => `conta ${a.name}`),
            ];
            return meta.sendText(
              from,
              places.length
                ? `Você só pode lançar em: ${places.join(', ')}. Mande de novo dizendo onde, ex.: "mercado 45 no ${places[0]}".`
                : 'Você ainda não tem cartão ou conta liberado para lançar. Peça a quem convidou você.',
            );
          }
        }
        for (const doc of learned) {
          // Sem permissão para o cadastro (acesso limitado): só não aprende.
          await client.query(
            `insert into app_docs (user_id, coll, id, data)
             select data_owner($1), $2, $3, $4::jsonb
              where doc_writable($1, $2, $3, $4::jsonb)
             on conflict do nothing`,
            [user.id, doc.coll, doc.id, JSON.stringify(doc.data)],
          );
        }
        await client.query(
          `update whatsapp_drafts set state = 'saved', updated_at = now() where id = $1`,
          [id],
        );
        await client.query('commit');
        if (option) return shareSaved(from, user, docs[0].data, option);
        if (depCtx) {
          const it = items[0];
          const where = it.cardId
            ? `no cartão ${depCtx.cards.find((c) => c.id === it.cardId)?.name ?? ''}`
            : `na conta ${depCtx.accounts.find((a) => a.id === it.accountId)?.name ?? ''}`;
          return meta.sendText(
            from,
            `${items.length > 1 ? `${items.length} lançamentos gravados` : 'Lançado'} ✅ ` +
              `${where.trim()} de ${firstName(user.name)}, em seu nome.`,
          );
        }
        const bill = items.length === 1 && isPayable(items[0]) ? docs[0].data : null;
        if (bill) {
          return meta.sendButtons(
            from,
            'Lançado ✅ Vou te lembrar na véspera e no dia do vencimento. ' +
              'Se quiser, já dá para pagar agora.',
            [{ id: `bpay:${bill.id}`, title: 'Pagar agora' }],
          );
        }
        return meta.sendText(
          from,
          `${items.length > 1 ? `${items.length} lançamentos gravados` : 'Lançado'} ✅ ` +
            'Já aparece no app (atualize a tela se ele estiver aberto).',
        );
      }
      const state = action === 'edit' ? 'editing' : 'cancelled';
      if (state === 'editing') {
        // Só um rascunho em edição por vez.
        await client.query(
          `update whatsapp_drafts set state = 'pending'
           where user_id = $1 and wa_id = $3 and state = 'editing' and id <> $2`,
          [user.id, id, from],
        );
      }
      await client.query(
        `update whatsapp_drafts set state = $2, updated_at = now() where id = $1`,
        [id, state],
      );
      await client.query('commit');
      return meta.sendText(
        from,
        state === 'editing'
          ? d.draft.items
            ? 'O que devo corrigir? Ex.: "tira o 3", "o 2 é Lazer", "todos no cartão Nubank", "o 5 é em 3x".'
            : 'O que devo corrigir? Ex.: "valor 50", "categoria Transporte", "no cartão Nubank", "data 03/10", "em 2x".'
          : 'Cancelado. Nada foi lançado.',
      );
    } catch (e) {
      await client.query('rollback').catch(() => {});
      throw e;
    } finally {
      client.release();
    }
  }
}

/// Rascunho no vocabulário do esquema da IA (valor em reais).
const toPrompt = (d) => (d.items ? { items: d.items.map(itemPrompt) } : itemPrompt(d));

const itemPrompt = (d) => ({
  type: d.type,
  amount: d.amount / 100,
  description: d.description,
  date: d.date,
  category_id: d.categoryId,
  account_id: d.accountId,
  card_id: d.cardId,
  installments: d.installments,
  notes: d.notes,
  boleto_code: d.boletoCode ?? null,
  pix_code: d.pixCode ?? null,
});

const firstName = (name) => String(name ?? '').trim().split(/\s+/)[0] || '';

module.exports = { mountWhatsApp };
