// Cadastro de estabelecimentos e leitura de nota fiscal (foto/áudio/link).
// As regras puras rodam sempre; as rotas /ai/receipt e /receipt-files
// exigem TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const {
  validCnpj,
  formatCnpj,
  parseAccessKey,
  findAccessKey,
  matchEstablishment,
  learnedEstablishment,
  establishmentsOf,
} = require('../whatsapp/establishments');
const { normalizeDraft, buildDocs, formatSummary, buildContext } = require('../whatsapp/ledger');

const CNPJ = '11222333000181';
const KEY = '42261111222333000181650010000123451123456785';

const ctx = {
  today: '2026-11-20',
  accounts: [{ id: 'acc_1', name: 'Itaú', institution: '' }],
  cards: [{ id: 'card_1', name: 'Nubank', bank: '', waCategories: [] }],
  categories: [
    { id: 'cat_food', name: 'Alimentação', kind: 'expense' },
    { id: 'cat_market', name: 'Mercado', kind: 'expense', parentId: 'cat_food' },
    { id: 'cat_sal', name: 'Salário', kind: 'income' },
  ],
  establishments: [
    { id: 'est_1', name: 'Mercado Boa Vista', cnpj: CNPJ, aliases: ['BOA VISTA SUPERMERCADOS'], categoryId: 'cat_market', useCnpjRoot: true },
  ],
};

const raw = (over = {}) => ({
  is_transaction: true,
  reply: '',
  items: [
    {
      type: 'expense',
      amount: 87.4,
      description: 'SUPERMERCADO BOA VISTA LTDA',
      date: '2026-11-19',
      category_id: 'cat_food',
      account_id: null,
      card_id: 'card_1',
      installments: 1,
      notes: '',
      boleto_code: null,
      pix_code: null,
      merchant_name: 'SUPERMERCADO BOA VISTA LTDA',
      merchant_cnpj: null,
      access_key: null,
      line_items: [],
      ...over,
    },
  ],
});

test('CNPJ e chave de acesso da NFC-e', () => {
  assert.equal(validCnpj('11.222.333/0001-81'), CNPJ);
  assert.equal(validCnpj('11.222.333/0001-82'), null);
  assert.equal(validCnpj('00000000000000'), null);
  assert.equal(formatCnpj(CNPJ), '11.222.333/0001-81');
  const k = parseAccessKey(KEY);
  assert.equal(k.cnpj, CNPJ);
  assert.equal(k.model, '65');
  assert.equal(k.month, '2026-11');
  assert.equal(parseAccessKey(KEY.slice(0, 43) + '0'), null, 'dígito verificador errado');
  assert.equal(findAccessKey(`https://sat.sef.sc.gov.br/nfce/consulta?p=${KEY}|2|1|1|abc`).key, KEY);
  assert.equal(findAccessKey(`Chave de acesso ${KEY.replace(/(\d{4})/g, '$1 ')}`).key, KEY);
  assert.equal(findAccessKey('mercado 45,90'), null);
});

test('acha o estabelecimento por CNPJ, filial, nome ou apelido', () => {
  const list = ctx.establishments;
  assert.equal(matchEstablishment(list, { cnpj: CNPJ }).by, 'cnpj');
  // Outra filial (mesma raiz de 8 dígitos): 11.222.333/0002-62.
  assert.equal(validCnpj('11222333000262'), '11222333000262');
  assert.equal(matchEstablishment(list, { cnpj: '11222333000262' }).by, 'root');
  assert.equal(matchEstablishment([{ ...list[0], useCnpjRoot: false }], { cnpj: '11222333000262' }), null);
  assert.equal(matchEstablishment(list, { name: 'mercado boa vista' }).by, 'name');
  assert.equal(matchEstablishment(list, { name: 'Boa Vista Supermercados Ltda.' }).by, 'name');
  assert.equal(matchEstablishment(list, { name: 'Padaria' }), null);
});

test('nota de loja cadastrada já vem com a categoria e o nome do cadastro', () => {
  const { draft } = normalizeDraft(raw({ access_key: KEY }), ctx);
  assert.equal(draft.categoryId, 'cat_market');
  assert.equal(draft.description, 'Mercado Boa Vista');
  assert.deepEqual(draft.merchant, {
    name: 'Mercado Boa Vista',
    cnpj: CNPJ,
    establishmentId: 'est_1',
    matchedBy: 'cnpj',
  });
  assert.equal(draft.receiptKey, KEY);
  const [doc] = buildDocs(draft, ctx.today);
  assert.equal(doc.data.establishmentId, 'est_1');
  assert.equal(doc.data.receiptKey, KEY);
  assert.match(formatSummary(draft, ctx), /cadastro de estabelecimentos/);
  assert.match(formatSummary(draft, ctx), /11\.222\.333\/0001-81/);
});

test('loja nova: guarda nome, CNPJ e itens; aprende com a categoria', () => {
  const { draft } = normalizeDraft(
    raw({
      merchant_name: 'PADARIA PÃO QUENTE',
      description: 'Padaria Pão Quente',
      merchant_cnpj: '11.444.777/0001-61',
      line_items: [
        { description: 'Pão francês', quantity: 0.5, total: 6.5 },
        { description: 'Café', quantity: 2, total: 9 },
        { description: '', quantity: 1, total: 3 },
      ],
    }),
    ctx,
  );
  assert.equal(draft.categoryId, 'cat_food');
  assert.equal(draft.merchant.establishmentId, null);
  assert.equal(draft.merchant.name, 'Padaria Pão Quente');
  assert.deepEqual(draft.lineItems, [
    { description: 'Pão francês', quantity: 0.5, total: 650 },
    { description: 'Café', quantity: 2, total: 900 },
  ]);
  const doc = learnedEstablishment(ctx.establishments, draft.merchant, draft.categoryId);
  assert.equal(doc.coll, 'establishments');
  assert.equal(doc.data.cnpj, '11444777000161');
  assert.equal(doc.data.categoryId, 'cat_food');
  // Já cadastrado ou sem categoria: não aprende.
  assert.equal(learnedEstablishment(ctx.establishments, { name: 'Mercado Boa Vista' }, 'cat_food'), null);
  assert.equal(learnedEstablishment(ctx.establishments, draft.merchant, null), null);
  // Sem nada da loja, o rascunho fica como antes.
  const plain = normalizeDraft(raw({ merchant_name: null }), ctx).draft;
  assert.equal(plain.merchant, undefined);
  assert.equal(plain.lineItems, undefined);
});

test('buildContext lê o cadastro de estabelecimentos', () => {
  const c = buildContext([
    { coll: 'categories', data: { id: 'cat_food', name: 'Alimentação', kind: 'expense' } },
    { coll: 'establishments', data: { id: 'est_9', name: 'Posto', cnpj: '11.222.333/0001-81', categoryId: 'cat_food' } },
  ]);
  assert.deepEqual(c.establishments, establishmentsOf([
    { coll: 'establishments', data: { id: 'est_9', name: 'Posto', cnpj: CNPJ, categoryId: 'cat_food' } },
  ]));
  assert.equal(c.establishments[0].cnpj, CNPJ);
});

const url = process.env.TEST_DATABASE_URL;

test('rotas da nota fiscal', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query('drop table if exists receipt_files, ai_usage, app_docs, users cascade');
  await migrate(pool);
  let lastInput = null;
  const ai = {
    extract: async (input) => {
      lastInput = input;
      return raw({ merchant_name: 'BOA VISTA', card_id: null, account_id: null });
    },
    transcribe: async ({ mimeType }) => (mimeType === 'audio/webm' ? 'gastei 87,40 no boa vista' : ''),
    ask: async () => '',
    readContract: async () => null,
  };
  const app = createApp({ pool, jwtSecret: 'x'.repeat(40), allowedOrigins: [], ai });
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  t.after(async () => {
    server.close();
    await pool.end();
  });
  const call = async (method, path, { token, body } = {}) => {
    const res = await fetch(base + path, {
      method,
      headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    const text = await res.text();
    return { status: res.status, body: text ? JSON.parse(text) : null };
  };
  const reg = await call('POST', '/auth/register', {
    body: { name: 'Ivo', email: 'ivo@x.com', password: 'Senha1234', phone: '(47) 99999-0000' },
  });
  const token = reg.body.token;
  const sync = await call('POST', '/docs/batch', {
    token,
    body: {
      docs: [
        { coll: 'accounts', id: 'acc_1', data: { id: 'acc_1', name: 'Itaú' } },
        { coll: 'categories', id: 'cat_market', data: { id: 'cat_market', name: 'Mercado', kind: 'expense' } },
        {
          coll: 'establishments',
          id: 'est_1',
          data: { id: 'est_1', name: 'Mercado Boa Vista', cnpj: CNPJ, aliases: ['Boa Vista'], categoryId: 'cat_market' },
        },
        {
          coll: 'transactions',
          id: 'tx_old',
          data: { id: 'tx_old', description: 'Mercado Boa Vista', date: '2026-11-19', amount: 8740, receiptKey: KEY },
        },
      ],
    },
  });
  assert.equal(sync.status, 200, JSON.stringify(sync.body));

  await t.test('status diz se o áudio está ativo', async () => {
    const r = await call('GET', '/ai/status', { token });
    assert.deepEqual(r.body, { enabled: true, audio: true });
  });

  await t.test('áudio: transcreve, lê e acha a loja pelo nome', async () => {
    const r = await call('POST', '/ai/receipt', {
      token,
      body: { audio: Buffer.from('som').toString('base64'), audioType: 'audio/webm;codecs=opus' },
    });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.transcript, 'gastei 87,40 no boa vista');
    assert.match(lastInput.text, /áudio transcrito/);
    assert.equal(r.body.draft.categoryId, 'cat_market');
    assert.equal(r.body.draft.merchant.establishmentId, 'est_1');
    assert.equal(r.body.duplicate, null);
  });

  await t.test('link da NFC-e: chave lida sem IA e nota repetida avisada', async () => {
    const r = await call('POST', '/ai/receipt', {
      token,
      body: { text: `https://sat.sef.sc.gov.br/nfce/consulta?p=${KEY}|2|1|1|abc` },
    });
    assert.equal(r.status, 200, JSON.stringify(r.body));
    assert.equal(r.body.draft.receiptKey, KEY);
    assert.equal(r.body.draft.merchant.cnpj, CNPJ);
    assert.equal(r.body.duplicate.id, 'tx_old');
  });

  await t.test('áudio sem fala e formato inválido', async () => {
    const empty = await call('POST', '/ai/receipt', {
      token,
      body: { audio: 'AAAA', audioType: 'audio/ogg' },
    });
    assert.equal(empty.status, 422);
    const bad = await call('POST', '/ai/receipt', {
      token,
      body: { audio: 'AAAA', audioType: 'video/mp4' },
    });
    assert.equal(bad.status, 400);
  });

  await t.test('comprovante: grava, abre e apaga', async () => {
    const media = Buffer.from('jpeg-bytes').toString('base64');
    const put = await call('PUT', '/receipt-files/rcp_1', {
      token,
      body: { media, mimeType: 'image/jpeg' },
    });
    assert.equal(put.status, 200);
    const got = await call('GET', '/receipt-files/rcp_1', { token });
    assert.deepEqual(got.body, { mimeType: 'image/jpeg', media });
    const other = await call('POST', '/auth/register', {
      body: { name: 'Bia', email: 'bia@x.com', password: 'Senha1234', phone: '(47) 99999-0000' },
    });
    if (other.body?.token) {
      const denied = await call('GET', '/receipt-files/rcp_1', { token: other.body.token });
      assert.equal(denied.status, 404);
    }
    assert.equal((await call('DELETE', '/receipt-files/rcp_1', { token })).status, 200);
    assert.equal((await call('GET', '/receipt-files/rcp_1', { token })).status, 404);
    const bad = await call('PUT', '/receipt-files/rcp_2', { token, body: { media, mimeType: 'text/html' } });
    assert.equal(bad.status, 400);
  });
});
