// Lançamentos pelo WhatsApp. As regras puras rodam sempre; o fluxo completo
// (webhook → rascunho → Confirmar → app_docs) exige TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('crypto');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const { validSignature } = require('../whatsapp/meta');
const { contextText } = require('../whatsapp/extract');
const {
  addMonths,
  splitCents,
  buildContext,
  phoneKey,
  dependentContext,
  normalizeDraft,
  normalizeDrafts,
  buildDocs,
  formatSummary,
  formatBatch,
  todayIso,
} = require('../whatsapp/ledger');

const ctx = {
  today: '2026-10-05',
  accounts: [{ id: 'acc_1', name: 'Itaú', institution: '' }],
  cards: [{ id: 'card_1', name: 'Nubank', bank: '' }],
  categories: [
    { id: 'cat_food', name: 'Alimentação', kind: 'expense' },
    { id: 'cat_sal', name: 'Salário', kind: 'income' },
  ],
};

const raw = (over = {}) => ({
  is_transaction: true,
  reply: '',
  type: 'expense',
  amount: 45.9,
  description: 'Mercado',
  date: '2026-10-05',
  category_id: 'cat_food',
  account_id: null,
  card_id: null,
  installments: 1,
  notes: '',
  ...over,
});

const batch = (...items) => ({ is_transaction: true, reply: '', items: items.map((i) => {
  const { is_transaction: _t, reply: _r, ...item } = raw(i);
  return item;
}) });

test('print com várias compras vira vários rascunhos', () => {
  const { drafts, skipped } = normalizeDrafts(
    batch(
      { description: 'Posto', amount: 131.98, card_id: 'card_1', date: '2026-10-04' },
      { description: 'Farmácia', amount: 121.14, card_id: 'card_1', installments: 2 },
      { description: 'Sem valor', amount: 0 },
    ),
    ctx,
  );
  assert.equal(skipped, 1);
  assert.deepEqual(drafts.map((d) => [d.description, d.amount, d.installments]), [
    ['Posto', 13198, 1],
    ['Farmácia', 12114, 2],
  ]);
  const text = formatBatch(drafts, ctx, 2);
  assert.match(text, /2 lançamentos\* · total R\$\s?253,12 · 💳 Nubank/);
  assert.match(text, /1\. 04\/10 Posto · \*R\$\s?131,98\* · Alimentação/);
  assert.match(text, /2\. 05\/10 Farmácia · \*R\$\s?121,14\* em 2x/);
  assert.match(text, /2 lançamentos já estavam no app e ficaram de fora/);
  // normalizeDraft (leitura no app) fica com o primeiro item.
  assert.equal(normalizeDraft(batch({ amount: 10 }, { amount: 20 }), ctx).draft.amount, 1000);
  assert.ok(normalizeDrafts({ is_transaction: true, reply: 'Nada', items: [] }, ctx).error);
});

test('datas e divisão em parcelas seguem o app', () => {
  assert.equal(addMonths('2026-01-31', 1), '2026-02-28');
  assert.equal(addMonths('2026-11-15', 2), '2027-01-15');
  assert.deepEqual(splitCents(1000, 3), [334, 333, 333]);
  assert.match(todayIso(new Date('2026-10-06T02:00:00Z')), /^2026-10-05$/);
});

test('normalizeDraft valida ids, valor e conta padrão', () => {
  const { draft } = normalizeDraft(raw(), ctx);
  assert.equal(draft.amount, 4590);
  assert.equal(draft.accountId, 'acc_1'); // sem conta citada: 1ª conta
  assert.equal(draft.cardId, null);

  const card = normalizeDraft(raw({ card_id: 'card_1', account_id: 'acc_1' }), ctx).draft;
  assert.equal(card.cardId, 'card_1');
  assert.equal(card.accountId, null);

  const bad = normalizeDraft(raw({ category_id: 'inventada', date: '2026-02-30' }), ctx).draft;
  assert.equal(bad.categoryId, null);
  assert.equal(bad.date, ctx.today);

  // Receita não usa cartão nem categoria de despesa nem parcelas.
  const inc = normalizeDraft(
    raw({ type: 'income', card_id: 'card_1', category_id: 'cat_food', installments: 3 }),
    ctx,
  ).draft;
  assert.equal(inc.cardId, null);
  assert.equal(inc.accountId, 'acc_1');
  assert.equal(inc.categoryId, null);
  assert.equal(inc.installments, 1);

  assert.ok(normalizeDraft(raw({ amount: 0 }), ctx).error);
  assert.equal(
    normalizeDraft({ is_transaction: false, reply: 'Só registro gastos.' }, ctx).error,
    'Só registro gastos.',
  );
  assert.ok(normalizeDraft(raw(), { ...ctx, accounts: [], cards: [] }).error);
});

test('buildDocs gera lançamento e parcelas como o app', () => {
  const [one] = buildDocs(normalizeDraft(raw(), ctx).draft, ctx.today);
  assert.equal(one.coll, 'transactions');
  assert.equal(one.data.status, 'completed');
  assert.equal(one.data.amount, 4590);
  assert.match(one.id, /^tx_/);
  assert.equal(one.data.id, one.id);

  const future = buildDocs(normalizeDraft(raw({ date: '2026-10-20' }), ctx).draft, ctx.today);
  assert.equal(future[0].data.status, 'planned');

  const cardDocs = buildDocs(
    normalizeDraft(raw({ card_id: 'card_1', amount: 100, installments: 3 }), ctx).draft,
    ctx.today,
  );
  assert.equal(cardDocs.length, 4);
  const [group, ...parts] = cardDocs;
  assert.equal(group.coll, 'installmentGroups');
  assert.equal(group.data.totalAmount, 10000);
  assert.deepEqual(parts.map((p) => p.data.amount), [3334, 3333, 3333]);
  assert.deepEqual(parts.map((p) => p.data.date), ['2026-10-05', '2026-10-05', '2026-10-05']);
  assert.deepEqual(parts.map((p) => p.data.status), ['pending', 'planned', 'planned']);
  assert.ok(parts.every((p) => p.data.installmentGroupId === group.id));

  const accParts = buildDocs(
    normalizeDraft(raw({ amount: 30, installments: 2, date: '2026-09-30' }), ctx).draft,
    ctx.today,
  ).slice(1);
  assert.deepEqual(accParts.map((p) => p.data.date), ['2026-09-30', '2026-10-30']);
  assert.deepEqual(accParts.map((p) => p.data.status), ['completed', 'planned']);
});

test('resumo mostra valor, conta e parcelas', () => {
  const d = normalizeDraft(raw({ card_id: 'card_1', amount: 600, installments: 3 }), ctx).draft;
  const s = formatSummary(d, ctx);
  assert.match(s, /R\$\s?600,00/);
  assert.match(s, /Cartão Nubank/);
  assert.match(s, /3x de R\$\s?200,00/);
  assert.match(s, /Alimentação/);
});

test('buildContext ignora contas e cartões inativos', () => {
  const c = buildContext([
    { coll: 'accounts', data: { id: 'a1', name: 'A' } },
    { coll: 'accounts', data: { id: 'a2', name: 'B', active: false } },
    { coll: 'cards', data: { id: 'c1', name: 'C', active: false } },
    { coll: 'categories', data: { id: 'k', name: 'K', kind: 'income' } },
  ]);
  assert.deepEqual(c.accounts.map((a) => a.id), ['a1']);
  assert.equal(c.cards.length, 0);
  assert.equal(c.categories[0].kind, 'income');
});

test('cartão com categorias do WhatsApp: só elas valem', () => {
  const ctx = buildContext([
    { coll: 'categories', data: { id: 'c_a', name: 'Mercado', kind: 'expense' } },
    { coll: 'categories', data: { id: 'c_b', name: 'Lazer', kind: 'expense' } },
    { coll: 'categories', data: { id: 'c_in', name: 'Salário', kind: 'income' } },
    {
      coll: 'cards',
      data: {
        id: 'k1', name: 'Casa',
        whatsappCategories: [
          { categoryId: 'c_a', groupId: 'g', shareCategoryId: 's', percentages: { u: 10000 } },
          { categoryId: 'c_a' }, // repetida
          { categoryId: 'c_in' }, // receita não vale
          { categoryId: 'nao_existe' },
          { categoryId: 'c_b', groupId: 'g' }, // sem categoria do grupo: só minha
        ],
      },
    },
    { coll: 'cards', data: { id: 'k2', name: 'Uma', whatsappCategories: [{ categoryId: 'c_b' }] } },
  ]);
  assert.deepEqual(ctx.cards[0].waCategories, [
    { categoryId: 'c_a', share: { groupId: 'g', categoryId: 's', percentages: { u: 10000 } } },
    { categoryId: 'c_b', share: null },
  ]);
  // Fora da lista: fica sem categoria (o bot pergunta).
  assert.equal(normalizeDraft(raw({ card_id: 'k1', category_id: 'c_x' }), ctx).draft.categoryId, null);
  assert.equal(normalizeDraft(raw({ card_id: 'k1', category_id: 'c_b' }), ctx).draft.categoryId, 'c_b');
  // Uma só categoria: já vai nela.
  assert.equal(normalizeDraft(raw({ card_id: 'k2', category_id: 'c_a' }), ctx).draft.categoryId, 'c_b');
  // Sem cartão: qualquer categoria.
  assert.equal(
    normalizeDraft(raw({ category_id: 'c_a' }), { ...ctx, accounts: [{ id: 'a', name: 'A' }] }).draft.categoryId,
    'c_a',
  );
});

test('telefone do dependente: com/sem DDI e 9º dígito', () => {
  assert.equal(phoneKey('(47) 98888-1234'), '554788881234');
  assert.equal(phoneKey('+55 47 8888-1234'), '554788881234');
  assert.equal(phoneKey('554788881234'), '554788881234');
  assert.equal(phoneKey('123'), '');
});

test('dependente lança no cartão dele, com Quem usou', () => {
  const full = buildContext([
    { coll: 'accounts', data: { id: 'acc_1', name: 'Itaú' } },
    {
      coll: 'cards',
      data: { id: 'card_1', name: 'Nubank', dependents: [{ id: 'dep_a', name: 'Ana', phone: '47988881234' }] },
    },
    { coll: 'cards', data: { id: 'card_2', name: 'Inter', dependents: [{ id: 'dep_b', name: 'Bia', phone: '11988887777' }] } },
    { coll: 'categories', data: { id: 'cat_food', name: 'Alimentação', kind: 'expense' } },
  ]);
  assert.equal(dependentContext(full, '5511900000000'), null);
  const dep = dependentContext(full, '554788881234'); // sem o 9º dígito
  assert.deepEqual(dep.cards.map((c) => c.id), ['card_1']);
  assert.deepEqual(dep.accounts, []);
  assert.equal(dep.holder.name, 'Ana');

  const { draft } = normalizeDraft(raw(), dep);
  assert.equal(draft.cardId, 'card_1');
  assert.equal(draft.holderId, 'dep_a');
  // Cartão de outra pessoa citado pela IA é ignorado.
  assert.equal(normalizeDraft(raw({ card_id: 'card_2' }), dep).draft.cardId, 'card_1');
  assert.match(normalizeDraft(raw({ type: 'income' }), dep).error, /só despesas/);
  assert.match(formatSummary(draft, dep), /👤 Quem usou: Ana/);

  const docs = buildDocs({ ...draft, installments: 2 }, dep.today);
  assert.ok(docs.every((d) => d.data.holderId === 'dep_a'));
  // Titular: sem holderId.
  const own = buildDocs(normalizeDraft(raw(), full).draft, full.today);
  assert.equal(own[0].data.holderId, undefined);
});

test('assinatura do webhook', () => {
  const body = Buffer.from('{"a":1}');
  const sig = 'sha256=' + crypto.createHmac('sha256', 's3cr3t').update(body).digest('hex');
  assert.ok(validSignature(body, sig, 's3cr3t'));
  assert.ok(!validSignature(body, sig, 'outro'));
  assert.ok(!validSignature(body, undefined, 's3cr3t'));
});

const url = process.env.TEST_DATABASE_URL;

test('fluxo pelo webhook', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query(
    'drop table if exists account_members, funnel_events, referrals, marketing_spend, openfinance_interest, admin_access_log, share_cards, share_audit, share_payments, share_settlements, share_allocations, share_expenses, share_recurrences, share_categories, share_members, share_groups, whatsapp_config, whatsapp_links, whatsapp_link_codes, whatsapp_drafts, whatsapp_seen, whatsapp_onboarding, whatsapp_usage, app_docs, users cascade',
  );
  await migrate(pool);

  const sent = [];
  const extracted = [];
  const downloads = [];
  let nextRaw = raw();
  let processed = Promise.resolve();
  const fakeMeta = (via) => ({
    sendText: async (to, text) => sent.push({ to, text, via }),
    sendButtons: async (to, text, buttons) => sent.push({ to, text, buttons, via }),
    sendList: async (to, text, button, rows) => sent.push({ to, text, rows, via }),
    markRead: () => {},
    downloadMedia: async (id) => {
      downloads.push(id);
      return { data: Buffer.from('img'), mimeType: 'image/jpeg' };
    },
  });
  const signups = [];
  const whatsapp = {
    config: { verifyToken: 'vt', appSecret: 'app-secret', botNumber: '+1 555 000 1234' },
    meta: fakeMeta('env'),
    createMeta: ({ token, phoneNumberId }) => fakeMeta(`${token}@${phoneNumberId}`),
    signup: async (input) => {
      signups.push(input);
      if (input.code === 'ruim') throw new Error('Graph 400');
      return { token: 'tok-business', phoneNumberId: input.phoneNumberId ?? '777', botNumber: '+55 47 3241-8582' };
    },
    extract: async (input) => {
      extracted.push(input);
      return nextRaw;
    },
    onProcessed: (p) => (processed = p),
  };
  const app = createApp({ pool, jwtSecret: 'x'.repeat(40), whatsapp });
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  t.after(async () => {
    server.close();
    await pool.end();
  });

  async function call(method, path, { token, body } = {}) {
    const res = await fetch(base + path, {
      method,
      headers: {
        'content-type': 'application/json',
        ...(token ? { authorization: `Bearer ${token}` } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const text = await res.text();
    const json = (res.headers.get('content-type') ?? '').includes('json');
    return { status: res.status, body: json ? JSON.parse(text) : null, text };
  }

  let seq = 0;
  async function deliver(from, message, { secret = 'app-secret' } = {}) {
    const body = JSON.stringify({
      object: 'whatsapp_business_account',
      entry: [{ changes: [{ value: { messages: [{ id: `wamid.${++seq}`, from, ...message }] } }] }],
    });
    const sig = 'sha256=' + crypto.createHmac('sha256', secret).update(body).digest('hex');
    sent.length = 0;
    const res = await fetch(`${base}/whatsapp/webhook`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-hub-signature-256': sig },
      body,
    });
    await processed;
    return res.status;
  }
  const text = (body) => ({ type: 'text', text: { body } });
  const button = (id) => ({ type: 'interactive', interactive: { type: 'button_reply', button_reply: { id } } });
  const list = (id) => ({ type: 'interactive', interactive: { type: 'list_reply', list_reply: { id } } });
  const listPick = (id) => ({ type: 'interactive', interactive: { type: 'list_reply', list_reply: { id } } });

  const reg = await call('POST', '/auth/register', {
    body: { name: 'Ivo Alexandre', email: 'ivo@x.com', password: 'Senha1234', phone: '(47) 99999-0000' },
  });
  const token = reg.body.token;
  await call('POST', '/docs/batch', {
    token,
    body: {
      docs: [
        { coll: 'accounts', id: 'acc_1', data: { id: 'acc_1', name: 'Itaú' } },
        { coll: 'cards', id: 'card_1', data: { id: 'card_1', name: 'Nubank', closingDay: 1, dueDay: 8 } },
        { coll: 'categories', id: 'cat_food', data: { id: 'cat_food', name: 'Alimentação', kind: 'expense' } },
      ],
    },
  });

  await t.test('verificação do webhook pela Meta', async () => {
    const ok = await call('GET', '/whatsapp/webhook?hub.mode=subscribe&hub.verify_token=vt&hub.challenge=42');
    assert.equal(ok.text, '42');
    const bad = await call('GET', '/whatsapp/webhook?hub.mode=subscribe&hub.verify_token=no&hub.challenge=42');
    assert.equal(bad.status, 403);
  });

  await t.test('assinatura inválida é recusada', async () => {
    assert.equal(await deliver('5511999990000', text('oi'), { secret: 'errado' }), 401);
    assert.equal(sent.length, 0);
  });

  await t.test('número sem vínculo recebe orientação de como vincular', async () => {
    assert.equal(await deliver('5511999990000', text('mercado 10')), 200);
    assert.equal(sent.length, 1);
    assert.match(sent[0].text, /vincular/i);
    assert.equal(extracted.length, 0);
    // Segunda mensagem seguida não repete a orientação (silêncio no cooldown).
    assert.equal(await deliver('5511999990000', text('mercado 20')), 200);
    assert.equal(sent.length, 0);
    assert.equal(extracted.length, 0);
  });

  await t.test('vínculo pelo código do app', async () => {
    const st = await call('GET', '/whatsapp/status', { token });
    assert.deepEqual(st.body, { enabled: true, botNumber: '15550001234', audio: false, linkedNumber: null });
    const code = await call('POST', '/whatsapp/link-code', { token });
    assert.match(code.body.code, /^\d{6}$/);
    assert.equal(code.body.url, `https://wa.me/15550001234?text=VINCULAR%20${code.body.code}`);

    await deliver('5511999990000', text('vincular 000000'));
    assert.match(sent[0].text, /inválido/);
    await deliver('5511999990000', text(`VINCULAR ${code.body.code}`));
    assert.match(sent[0].text, /Pronto, Ivo!/);
    const after = await call('GET', '/whatsapp/status', { token });
    assert.equal(after.body.linkedNumber, '5511999990000');
    // Código é de uso único.
    await deliver('5511888880000', text(`VINCULAR ${code.body.code}`));
    assert.match(sent[0].text, /inválido/);
  });

  let draftId;
  await t.test('mensagem vira rascunho com botões', async () => {
    nextRaw = raw({ card_id: 'card_1', amount: 90, installments: 3 });
    await deliver('5511999990000', text('tênis 90 em 3x no nubank'));
    assert.equal(extracted.at(-1).text, 'tênis 90 em 3x no nubank');
    assert.deepEqual(extracted.at(-1).ctx.cards.map((c) => c.id), ['card_1']);
    const msg = sent[0];
    assert.match(msg.text, /3x de R\$\s?30,00/);
    assert.deepEqual(msg.buttons.map((b) => b.title), ['Confirmar', 'Corrigir', 'Cancelar']);
    draftId = msg.buttons[0].id.split(':')[1];
  });

  await t.test('Corrigir aplica a próxima mensagem ao rascunho', async () => {
    await deliver('5511999990000', button(`edit:${draftId}`));
    assert.match(sent[0].text, /O que devo corrigir/);
    nextRaw = raw({ card_id: 'card_1', amount: 120, installments: 3 });
    await deliver('5511999990000', text('valor 120'));
    assert.equal(extracted.at(-1).previous.amount, 90);
    assert.equal(sent[0].buttons[0].id, `ok:${draftId}`);
    assert.match(sent[0].text, /R\$\s?120,00/);
  });

  await t.test('Confirmar grava no app e não duplica', async () => {
    await deliver('5511999990000', button(`ok:${draftId}`));
    assert.match(sent[0].text, /Lançado/);
    const docs = (await call('GET', '/docs', { token })).body.docs;
    const txs = docs.filter((d) => d.coll === 'transactions');
    assert.equal(txs.length, 3);
    assert.deepEqual(txs.map((d) => d.data.amount).sort(), [4000, 4000, 4000]);
    assert.equal(docs.filter((d) => d.coll === 'installmentGroups').length, 1);
    await deliver('5511999990000', button(`ok:${draftId}`));
    assert.match(sent[0].text, /já foi gravado/);
    const again = (await call('GET', '/docs', { token })).body.docs;
    assert.equal(again.filter((d) => d.coll === 'transactions').length, 3);
  });

  await t.test('resumo responde sem passar pela IA', async () => {
    const before = extracted.length;
    await deliver('5511999990000', text('Resumo'));
    assert.equal(extracted.length, before);
    assert.match(sent[0].text, /^📊 \*Resumo de /);
    await deliver('5511999990000', text('resumo março 2030'));
    assert.match(sent[0].text, /Resumo de março\/2030/);
    await deliver('5511999990000', text('Mande um resumo do mês atual'));
    assert.equal(extracted.length, before);
    assert.match(sent[0].text, /^📊 \*Resumo de /);
    assert.match(sent[0].text, /Saldo acumulado/);
  });

  await t.test('pergunta de compra parcelada responde sem passar pela IA', async () => {
    const before = extracted.length;
    await deliver('5511999990000', text('Cabe uma TV de 2.400 em 12x?'));
    assert.equal(extracted.length, before);
    assert.match(sent[0].text, /Compra de R\$\s?2\.400,00 em 12x de R\$\s?200,00/);
    await deliver('5511999990000', text('posso comprar um sofá em 10x?'));
    assert.match(sent[0].text, /Qual o valor da compra/);
  });

  await t.test('Cancelar e mensagens que não são lançamento', async () => {
    nextRaw = raw();
    await deliver('5511999990000', text('mercado 45,90'));
    const id = sent[0].buttons[2].id;
    await deliver('5511999990000', button(id));
    assert.match(sent[0].text, /Cancelado/);

    nextRaw = { ...raw(), is_transaction: false, reply: 'Só registro despesas e receitas.' };
    await deliver('5511999990000', text('qual a capital da França?'));
    assert.equal(sent[0].text, 'Só registro despesas e receitas.');
  });

  await t.test('foto vai para a IA; áudio sem transcrição avisa', async () => {
    nextRaw = raw();
    await deliver('5511999990000', { type: 'image', image: { id: 'm1', caption: 'almoço' } });
    assert.equal(extracted.at(-1).media.mimeType, 'image/jpeg');
    assert.equal(extracted.at(-1).text, 'almoço');
    await deliver('5511999990000', { type: 'audio', audio: { id: 'm2' } });
    assert.match(sent[0].text, /Áudio ainda não está ativado/);
  });

  await t.test('print com várias compras: lista, pula as já lançadas e grava todas', async () => {
    const before = await pool.query(`select count(*)::int as n from app_docs where coll = 'transactions'`);
    nextRaw = batch(
      { description: 'Tênis', amount: 120, card_id: 'card_1', installments: 3 },
      { description: 'Posto', amount: 131.98, card_id: 'card_1', date: '2026-10-04' },
      { description: 'Farmácia', amount: 121.14, card_id: 'card_1', installments: 2 },
      { description: 'Padaria', amount: 37.66, card_id: 'card_1' },
    );
    await deliver('5511999990000', { type: 'image', image: { id: 'm9' } });
    assert.match(sent[0].text, /3 lançamentos\* · total R\$\s?290,78 · 💳 Nubank/);
    assert.match(sent[0].text, /1 lançamento já estava no app/);
    assert.doesNotMatch(sent[0].text, /Tênis/);
    assert.deepEqual(sent[1].buttons.map((b) => b.title), ['Lançar todos', 'Corrigir', 'Cancelar']);
    const id = sent[1].buttons[1].id.split(':')[1];

    await deliver('5511999990000', button(`edit:${id}`));
    assert.match(sent[0].text, /tira o 3/);
    nextRaw = batch(
      { description: 'Posto', amount: 131.98, card_id: 'card_1', date: '2026-10-04' },
      { description: 'Farmácia', amount: 121.14, card_id: 'card_1', installments: 2 },
    );
    await deliver('5511999990000', text('tira o 3'));
    assert.deepEqual(extracted.at(-1).previous.items.map((i) => i.description), ['Posto', 'Farmácia', 'Padaria']);
    assert.match(sent[0].text, /2 lançamentos\*/);

    await deliver('5511999990000', button(`ok:${id}`));
    assert.match(sent[0].text, /2 lançamentos gravados ✅/);
    const after = await pool.query(`select count(*)::int as n from app_docs where coll = 'transactions'`);
    assert.equal(after.rows[0].n - before.rows[0].n, 3); // 1 à vista + 2 parcelas

    // O mesmo print de novo: nada novo.
    nextRaw = batch(
      { description: 'Posto', amount: 131.98, card_id: 'card_1', date: '2026-10-04' },
      { description: 'Farmácia', amount: 121.14, card_id: 'card_1', installments: 2 },
    );
    await deliver('5511999990000', { type: 'image', image: { id: 'm10' } });
    assert.match(sent[0].text, /já estão no app/);
  });

  await t.test('reentrega da mesma mensagem é ignorada', async () => {
    const body = JSON.stringify({
      entry: [{ changes: [{ value: { messages: [{ id: 'wamid.dup', from: '5511999990000', ...text('oi') }] } }] }],
    });
    const sig = 'sha256=' + crypto.createHmac('sha256', 'app-secret').update(body).digest('hex');
    const post = async () => {
      sent.length = 0;
      await fetch(`${base}/whatsapp/webhook`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-hub-signature-256': sig },
        body,
      });
      await processed;
      return sent.length;
    };
    assert.equal(await post(), 1);
    assert.equal(await post(), 0);
  });

  await t.test('despesa compartilhada: escolha entre despesa e compartilhada', async () => {
    const created = await call('POST', '/users', {
      token,
      body: { name: 'Bia Souza', email: 'bia@x.com', password: 'Senha1234', phone: '(47) 99999-0000' },
    });
    assert.equal(created.status, 201);
    const bia = (await call('POST', '/auth/login', { body: { email: 'bia@x.com', password: 'Senha1234' } })).body;
    const g = await call('POST', '/shared/groups', { token, body: { name: 'Casa', categories: ['Mercado'] } });
    await call('POST', `/shared/groups/${g.body.id}/members`, { token, body: { email: 'bia@x.com' } });
    await call('POST', `/shared/groups/${g.body.id}/accept`, { token: bia.token });
    const st = (await call('GET', '/shared/state', { token })).body;
    const me = reg.body.user.id;
    const cat = st.groups[0].categories[0];
    assert.equal(
      (await call('PATCH', `/shared/categories/${cat.id}`, {
        token,
        body: { percentages: { [me]: 6000, [bia.user.id]: 4000 } },
      })).status,
      204,
    );

    // Receita e parcelado continuam com Confirmar / Corrigir / Cancelar.
    nextRaw = raw({ amount: 90, installments: 3 });
    await deliver('5511999990000', text('tênis 90 em 3x'));
    assert.deepEqual(sent[0].buttons.map((b) => b.title), ['Confirmar', 'Corrigir', 'Cancelar']);
    await deliver('5511999990000', text('cancelar'));
    assert.match(sent[0].text, /Cancelado/);

    // Despesa à vista: Despesa / Compartilhada / Corrigir.
    nextRaw = raw({ amount: 100, card_id: 'card_1', date: '2026-10-05' });
    await deliver('5511999990000', text('mercado 100 no nubank'));
    assert.deepEqual(sent[0].buttons.map((b) => b.title), ['Despesa', 'Compartilhada', 'Corrigir']);
    assert.match(sent[0].text, /despesa sua ou compartilhada/);
    const id = sent[0].buttons[1].id.split(':')[1];
    // Um só grupo/categoria: mostra o rateio antes de gravar.
    await deliver('5511999990000', button(`sh:${id}`));
    assert.match(sent[0].text, /Rateio em Casa › Mercado/);
    assert.match(sent[0].text, /1\. Você · 60% · R\$\s?60,00/);
    assert.match(sent[0].text, /2\. Bia · 40% · R\$\s?40,00/);
    assert.deepEqual(sent[0].buttons.map((b) => b.title), ['Confirmar', 'Mudar divisão', 'Cancelar']);
    // Nada gravado ainda.
    assert.ok(!(await call('GET', '/docs', { token })).body.docs.some((d) => d.data.amount === 10000));
    // Mudar divisão: lista de opções para tocar, sem digitar.
    await deliver('5511999990000', button(`spct:${id}`));
    const menu = sent[0].rows;
    assert.equal(menu[0].title, 'Meio a meio');
    assert.ok(menu.some((r) => r.title === 'Você 70% · Bia 30%'));
    await deliver('5511999990000', list(menu[0].id));
    assert.match(sent[0].text, /^Atualizei ✅/);
    assert.match(sent[0].text, /Você · 50% · R\$\s?50,00/);
    await deliver('5511999990000', list(menu.find((r) => r.title === 'Só eu pago').id));
    assert.match(sent[0].text, /Você · 100% · R\$\s?100,00/);
    assert.match(sent[0].text, /Bia · 0%/);
    await deliver('5511999990000', list(`sdef:${id}`));
    assert.match(sent[0].text, /Você · 60%/);
    // Escrever continua funcionando.
    // Resposta que não fecha 100%.
    await deliver('5511999990000', text('70 40'));
    assert.match(sent[0].text, /100%/);
    // Novo rateio por resposta simples.
    await deliver('5511999990000', text('Bia 25'));
    assert.match(sent[0].text, /^Atualizei ✅/);
    assert.match(sent[0].text, /1\. Você · 75% · R\$\s?75,00/);
    assert.match(sent[0].text, /2\. Bia · 25% · R\$\s?25,00/);
    await deliver('5511999990000', text('70 30'));
    assert.match(sent[0].text, /Bia · 30% · R\$\s?30,00/);
    await deliver('5511999990000', button(`sok:${id}`));
    assert.match(sent[0].text, /compartilhado ✅ em Casa › Mercado/);
    assert.match(sent[0].text, /Você · 70% · R\$\s?70,00/);
    assert.match(sent[0].text, /Bia · 30% · R\$\s?30,00/);
    assert.match(sent[0].text, /só para esta despesa/);

    const docs = (await call('GET', '/docs', { token })).body.docs;
    const tx = docs.find((d) => d.coll === 'transactions' && d.data.amount === 10000);
    const after = (await call('GET', '/shared/state', { token })).body;
    const e = after.groups[0].expenses.find((x) => x.sourceKey === tx.id);
    assert.equal(e.total, 10000);
    assert.equal(e.source, 'card');
    assert.equal(e.dueDate, '2026-11-08'); // fatura de novembro, vence dia 8
    assert.deepEqual(
      e.allocations.map((a) => a.amount).sort((a, b) => a - b),
      [3000, 7000],
    );
    // O padrão da categoria continua 60/40.
    assert.equal(after.groups[0].categories[0].percentages[me], 6000);
    // Bia vê a despesa no estado dela.
    const biaState = (await call('GET', '/shared/state', { token: bia.token })).body;
    assert.equal(biaState.groups[0].expenses.length, 1);
    await deliver('5511999990000', button(`sh:${id}`));
    assert.match(sent[0].text, /já foi gravado/);

    // Com mais de uma opção, o bot pergunta em lista.
    await call('POST', '/shared/groups', { token, body: { name: 'Viagem', categories: ['Hotel'] } });
    nextRaw = raw({ amount: 50 });
    await deliver('5511999990000', text('mercado 50'));
    const id2 = sent[0].buttons[1].id.split(':')[1];
    await deliver('5511999990000', button(`sh:${id2}`));
    assert.deepEqual(sent[0].rows.map((r) => r.title), ['Mercado', 'Hotel']);
    assert.match(sent[0].rows[0].description, /sugerida/);
    await deliver('5511999990000', listPick(sent[0].rows[1].id));
    assert.match(sent[0].text, /Rateio em Viagem › Hotel/);
    await deliver('5511999990000', button(sent[0].buttons[0].id));
    assert.match(sent[0].text, /compartilhado ✅ em Viagem › Hotel/);
    assert.doesNotMatch(sent[0].text, /só para esta despesa/);

    // "Despesa" lança só no orçamento.
    nextRaw = raw({ amount: 12 });
    await deliver('5511999990000', text('café 12'));
    await deliver('5511999990000', button(sent[0].buttons[0].id));
    assert.match(sent[0].text, /^Lançado ✅/);
  });

  await t.test('limite mensal de leituras para quem não é administrador', async () => {
    const bia = (await call('POST', '/auth/login', { body: { email: 'bia@x.com', password: 'Senha1234' } })).body;
    const code = await call('POST', '/whatsapp/link-code', { token: bia.token });
    await deliver('5511777770000', text(`VINCULAR ${code.body.code}`));
    whatsapp.monthlyLimit = 2;
    try {
      nextRaw = raw({ amount: 10 });
      await deliver('5511777770000', text('pão 10'));
      await deliver('5511777770000', text('pão 10'));
      const before = extracted.length;
      await deliver('5511777770000', text('pão 10'));
      assert.equal(extracted.length, before);
      assert.match(sent[0].text, /limite de 2 lançamentos/);
      // O administrador segue sem limite.
      await deliver('5511999990000', text('café 12'));
      assert.equal(extracted.length, before + 1);
      await deliver('5511999990000', text('cancelar'));
    } finally {
      delete whatsapp.monthlyLimit;
    }
  });

  await t.test('plano Grátis: 5 leituras por mês, só texto', async () => {
    const bia = (await call('POST', '/auth/login', { body: { email: 'bia@x.com', password: 'Senha1234' } })).body;
    await pool.query(
      "update users set free_access = false, trial_ends_at = now() - interval '1 day' where id = $1",
      [bia.user.id],
    );
    await pool.query('delete from whatsapp_usage where user_id = $1', [bia.user.id]);
    // No Grátis o app continua sincronizando.
    const acc = { docs: [{ coll: 'accounts', id: 'acc_b', data: { id: 'acc_b', name: 'Inter' } }] };
    assert.equal((await call('POST', '/docs/batch', { token: bia.token, body: acc })).status, 200);
    {
      // Foto, PDF e áudio: recusa sem baixar, transcrever nem contar.
      const before = { extracted: extracted.length, downloads: downloads.length };
      await deliver('5511777770000', { type: 'image', image: { id: 'f1' } });
      assert.match(sent[0].text, /plano Básico/);
      await deliver('5511777770000', { type: 'document', document: { id: 'f2' } });
      assert.match(sent[0].text, /Fotos, PDFs e áudios/);
      await deliver('5511777770000', { type: 'audio', audio: { id: 'f3' } });
      assert.match(sent[0].text, /só mensagens de texto/);
      assert.equal(downloads.length, before.downloads);
      assert.equal(extracted.length, before.extracted);
      const used = await pool.query('select reads from whatsapp_usage where user_id = $1', [bia.user.id]);
      assert.equal(used.rows.length, 0);

      nextRaw = raw({ amount: 10 });
      for (let i = 0; i < 5; i++) {
        await deliver('5511777770000', text('pão 10'));
        assert.ok(sent[0].buttons, `leitura ${i + 1} deveria passar`);
      }
      await deliver('5511777770000', text('pão 10'));
      assert.equal(extracted.length, before.extracted + 5);
      assert.equal(
        sent[0].text,
        'Você usou seus 5 lançamentos do mês pelo WhatsApp. Assine o Básico pelo app para lançar à vontade; o limite volta no dia 1º.',
      );
      // O resumo continua de graça.
      await deliver('5511777770000', text('resumo'));
      assert.match(sent[0].text, /Resumo de /);
    }
  });

  await t.test('número de dependente lança no cartão dele, no orçamento do titular', async () => {
    await call('POST', '/docs/batch', {
      token,
      body: {
        docs: [
          {
            coll: 'cards',
            id: 'card_dep',
            data: {
              id: 'card_dep', name: 'Adicional', closingDay: 1, dueDay: 8,
              dependents: [{ id: 'dep_ana', name: 'Ana Souza', phone: '47988881234' }],
            },
          },
        ],
      },
    });
    // Sem o 9º dígito, como o WhatsApp às vezes manda.
    await deliver('554788881234', text('oi'));
    assert.match(sent[0].text, /Olá, Ana! Você é dependente no orçamento de Ivo/);
    assert.match(sent[0].text, /cartão Adicional/);
    await deliver('554788881234', text('resumo'));
    assert.match(sent[0].text, /fica com o titular/);

    nextRaw = raw({ description: 'Farmácia', amount: 80 });
    await deliver('554788881234', text('farmácia 80'));
    assert.deepEqual(extracted.at(-1).ctx.cards.map((c) => c.id), ['card_dep']);
    assert.equal(extracted.at(-1).ctx.accounts.length, 0);
    assert.match(sent[0].text, /💳 Cartão Adicional/);
    assert.match(sent[0].text, /👤 Quem usou: Ana Souza/);
    assert.deepEqual(sent[0].buttons.map((b) => b.title), ['Confirmar', 'Corrigir', 'Cancelar']);
    const id = sent[0].buttons[0].id.split(':')[1];

    // O titular não confirma nem corrige o rascunho do dependente por engano.
    nextRaw = raw({ amount: 5 });
    await deliver('5511999990000', text('cancelar'));
    const st = await pool.query('select state from whatsapp_drafts where id = $1', [id]);
    assert.equal(st.rows[0].state, 'pending');

    await deliver('554788881234', button(`ok:${id}`));
    assert.match(sent[0].text, /Lançado ✅ no cartão Adicional de Ivo, em seu nome/);
    const docs = (await call('GET', '/docs', { token })).body.docs;
    const tx = docs.find((d) => d.coll === 'transactions' && d.data.holderId === 'dep_ana');
    assert.equal(tx.data.cardId, 'card_dep');
    assert.equal(tx.data.holderId, 'dep_ana');
    assert.equal(tx.data.amount, 8000);

    // Botões de outras ações não valem para o dependente.
    await deliver('554788881234', button(`bpay:${tx.id}`));
    assert.match(sent[0].text, /fica com o titular/);
  });

  await t.test('cartão com categorias escolhidas no app e a divisão de cada uma', async () => {
    const st = (await call('GET', '/shared/state', { token })).body;
    const casa = st.groups.find((g) => g.name === 'Casa');
    const mercado = casa.categories[0];
    const me = reg.body.user.id;
    const biaId = casa.members.find((m) => m.userId !== me).userId;
    await call('POST', '/docs/batch', {
      token,
      body: {
        docs: [
          { coll: 'categories', id: 'cat_lazer', data: { id: 'cat_lazer', name: 'Lazer', kind: 'expense' } },
          { coll: 'categories', id: 'cat_farm', data: { id: 'cat_farm', name: 'Farmácia', kind: 'expense', parentId: 'cat_food' } },
          {
            coll: 'cards',
            id: 'card_casa',
            data: {
              id: 'card_casa', name: 'Cartão casa', closingDay: 1, dueDay: 8,
              dependents: [{ id: 'dep_vo', name: 'Maria Vó', phone: '47977776666' }],
              whatsappCategories: [
                { categoryId: 'cat_food', groupId: casa.id, shareCategoryId: mercado.id, percentages: { [me]: 5000, [biaId]: 5000 } },
                { categoryId: 'cat_farm', groupId: casa.id, shareCategoryId: mercado.id },
                { categoryId: 'cat_lazer' },
                { categoryId: 'cat_sumiu' },
              ],
            },
          },
        ],
      },
    });
    // A IA recebe as categorias do cartão.
    nextRaw = raw({ description: 'Padaria', amount: 80, card_id: 'card_casa', category_id: null });
    await deliver('5511999990000', text('padaria 80 no cartão casa'));
    const card = extracted.at(-1).ctx.cards.find((c) => c.id === 'card_casa');
    assert.deepEqual(card.waCategories.map((c) => c.categoryId), ['cat_food', 'cat_farm', 'cat_lazer']);
    assert.match(contextText(extracted.at(-1).ctx), /neste cartão use só estas categorias: cat_food, cat_farm, cat_lazer/);
    // Categoria fora da lista: escolhe tocando.
    assert.match(sent[0].text, /Qual a categoria no Cartão casa\?/);
    assert.deepEqual(sent[0].rows.map((r) => r.title), ['Alimentação', 'Alimentação › Farmácia', 'Lazer']);
    assert.equal(sent[0].rows[0].description, 'Dividida: Casa › Mercado');
    assert.equal(sent[0].rows[2].description, 'Só sua');
    const id = sent[0].rows[0].id.split(':')[1];

    // Toca em Alimentação: já vem com a divisão do cartão (50/50, não 60/40).
    await deliver('5511999990000', list(sent[0].rows[0].id));
    assert.match(sent[0].text, /🏷️ Alimentação/);
    assert.match(sent[0].text, /Rateio em Casa › Mercado/);
    assert.match(sent[0].text, /Você · 50% · R\$\s?40,00/);
    assert.deepEqual(sent[0].buttons.map((b) => b.title), ['Confirmar', 'Mudar divisão', 'Cancelar']);
    await deliver('5511999990000', button(`spct:${id}`));
    assert.ok(sent[0].rows.some((r) => r.title === 'Padrão do cartão'));
    await deliver('5511999990000', list(sent[0].rows.find((r) => r.title === 'Só eu pago').id));
    assert.match(sent[0].text, /Você · 100%/);
    await deliver('5511999990000', list(`sdef:${id}`));
    assert.match(sent[0].text, /Você · 50%/);
    await deliver('5511999990000', button(`sok:${id}`));
    assert.match(sent[0].text, /compartilhado ✅ em Casa › Mercado/);
    assert.match(sent[0].text, /divisão configurada no cartão/);
    const docs = (await call('GET', '/docs', { token })).body.docs;
    const tx = docs.find((d) => d.coll === 'transactions' && d.data.cardId === 'card_casa');
    assert.equal(tx.data.categoryId, 'cat_food');
    const after = (await call('GET', '/shared/state', { token })).body;
    const e = after.groups.find((g) => g.id === casa.id).expenses.find((x) => x.sourceKey === tx.id);
    assert.deepEqual(e.allocations.map((a) => a.amount), [4000, 4000]);

    // Subcategoria sem percentuais próprios: os da categoria do grupo.
    nextRaw = raw({ description: 'Remédio', amount: 10, card_id: 'card_casa', category_id: 'cat_farm' });
    await deliver('5511999990000', text('remédio 10 no cartão casa'));
    assert.match(sent[0].text, /🏷️ Alimentação › Farmácia/);
    assert.match(sent[0].text, /Você · 60%/);
    await deliver('5511999990000', text('cancelar'));

    // Categoria "só minha": confirma direto, sem perguntar se é compartilhada.
    nextRaw = raw({ description: 'Cinema', amount: 30, card_id: 'card_casa', category_id: 'cat_lazer' });
    await deliver('5511999990000', text('cinema 30 no cartão casa'));
    assert.deepEqual(sent[0].buttons.map((b) => b.title), ['Confirmar', 'Corrigir', 'Cancelar']);
    await deliver('5511999990000', text('cancelar'));

    // Parcelado: fica só no orçamento, com aviso.
    nextRaw = raw({ description: 'Sofá', amount: 900, card_id: 'card_casa', category_id: 'cat_food', installments: 3 });
    await deliver('5511999990000', text('sofá 900 em 3x no cartão casa'));
    assert.match(sent[0].text, /parcelada fica só no seu orçamento/);
    await deliver('5511999990000', text('cancelar'));

    // Dependente do cartão: escolhe a categoria e confirma, sem mudar a divisão.
    nextRaw = raw({ description: 'Feira', amount: 20, category_id: null });
    await deliver('5547977776666', text('feira 20'));
    assert.deepEqual(sent[0].rows.map((r) => r.title), ['Alimentação', 'Alimentação › Farmácia', 'Lazer']);
    const dep = sent[0].rows[0].id;
    await deliver('5547977776666', list(dep));
    assert.match(sent[0].text, /👤 Quem usou: Maria Vó/);
    assert.deepEqual(sent[0].buttons.map((b) => b.title), ['Confirmar', 'Cancelar']);
    await deliver('5547977776666', button(sent[0].buttons[0].id));
    assert.match(sent[0].text, /compartilhado ✅ em Casa › Mercado/);
    const vo = (await call('GET', '/docs', { token })).body.docs.find(
      (d) => d.coll === 'transactions' && d.data.holderId === 'dep_vo',
    );
    assert.equal(vo.data.categoryId, 'cat_food');
  });

  await t.test('loja nova entra no cadastro ao confirmar; na próxima a categoria vem dele', async () => {
    nextRaw = raw({
      amount: 52.3,
      description: 'Padaria Pão Quente',
      category_id: 'cat_food',
      merchant_name: 'PADARIA PÃO QUENTE',
      merchant_cnpj: '11444777000161',
    });
    await deliver('5511999990000', text('padaria 52,30'));
    assert.match(sent[0].text, /CNPJ 11\.444\.777\/0001-61/);
    const id = sent[0].buttons[0].id.split(':')[1];
    await deliver('5511999990000', button(`ok:${id}`));
    assert.match(sent[0].text, /Lançado/);
    const docs = (await call('GET', '/docs', { token })).body.docs;
    const est = docs.filter((d) => d.coll === 'establishments');
    assert.equal(est.length, 1);
    assert.equal(est[0].data.name, 'Padaria Pão Quente');
    assert.equal(est[0].data.cnpj, '11444777000161');
    assert.equal(est[0].data.categoryId, 'cat_food');
    const tx = docs.find((d) => d.coll === 'transactions' && d.data.amount === 5230);
    assert.equal(tx.data.establishmentId, est[0].id);

    nextRaw = raw({ amount: 10, description: 'Padaria', category_id: null, merchant_name: 'Outro nome', merchant_cnpj: '11444777000161' });
    await deliver('5511999990000', text('padaria 10'));
    assert.match(sent[0].text, /Alimentação \(do cadastro de estabelecimentos\)/);
    assert.match(sent[0].text, /Padaria Pão Quente/);
    await deliver('5511999990000', text('cancelar'));
  });

  await t.test('desvincular', async () => {
    assert.equal((await call('DELETE', '/whatsapp/link', { token })).status, 204);
    const before = extracted.length;
    await deliver('5511999990000', text('mercado 10'));
    assert.equal(sent.length, 0);
    assert.equal(extracted.length, before);
  });

  await t.test('cadastro incorporado troca o número do bot', async () => {
    const other = await call('POST', '/users', {
      token,
      body: { name: 'Ana', email: 'ana@x.com', password: 'Senha1234', phone: '(47) 99999-0000' },
    });
    assert.equal(other.status, 201);
    const login = await call('POST', '/auth/login', { body: { email: 'ana@x.com', password: 'Senha1234' } });
    const body = { code: 'abc', phoneNumberId: '777', wabaId: '888' };
    assert.equal((await call('POST', '/whatsapp/embedded-signup', { token: login.body.token, body })).status, 403);
    assert.equal((await call('POST', '/whatsapp/embedded-signup', { token, body: { phoneNumberId: '777', wabaId: '888' } })).status, 400);
    assert.equal(
      (await call('POST', '/whatsapp/embedded-signup', { token, body: { ...body, code: 'ruim' } })).status,
      502,
    );

    const ok = await call('POST', '/whatsapp/embedded-signup', { token, body });
    assert.equal(ok.status, 200);
    assert.deepEqual(ok.body, { botNumber: '554732418582', phoneNumberId: '777', wabaId: '888', enabled: true });
    assert.deepEqual(signups.at(-1), body);
    const st = await call('GET', '/whatsapp/status', { token });
    assert.equal(st.body.botNumber, '554732418582');

    // Respostas saem pelo número novo, com o token comercial.
    const code = await call('POST', '/whatsapp/link-code', { token });
    assert.equal(code.body.url, `https://wa.me/554732418582?text=VINCULAR%20${code.body.code}`);
    await deliver('5511999990000', text(`VINCULAR ${code.body.code}`));
    assert.equal(sent[0].via, 'tok-business@777');

    // Ao reiniciar, o servidor usa o número salvo mesmo sem as variáveis.
    const fresh = createApp({ pool, jwtSecret: 'x'.repeat(40), whatsapp: { ...whatsapp, meta: undefined } });
    const s2 = fresh.listen(0);
    try {
      const r = await fetch(`http://127.0.0.1:${s2.address().port}/whatsapp/status`, {
        headers: { authorization: `Bearer ${token}` },
      });
      const j = await r.json();
      assert.equal(j.enabled, true);
      assert.equal(j.botNumber, '554732418582');
    } finally {
      s2.close();
    }
  });
});
