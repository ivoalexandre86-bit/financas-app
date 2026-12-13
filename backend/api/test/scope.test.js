// Acesso limitado na conta compartilhada: quem entrou só enxerga e grava
// nos cartões e contas liberados. Exige PostgreSQL em TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const { normScope } = require('../account');

test('normScope', () => {
  assert.equal(normScope(null), null);
  assert.equal(normScope('all'), null);
  assert.deepEqual(normScope({ cards: ['c1', 'c1'], accounts: [] }), { cards: ['c1'], accounts: [] });
  assert.throws(() => normScope({ cards: [], accounts: [] }), /ao menos um/);
  assert.throws(() => normScope({ cards: 'c1' }), /inválido/);
  assert.deepEqual(normScope({ categories: ['food'] }), { cards: [], accounts: [], categories: ['food'] });
  assert.deepEqual(normScope({ shared: { all: true, groups: ['g'] } }), { cards: [], accounts: [], shared: { all: true } });
  assert.deepEqual(normScope({ holders: ['dep'], shared: { expenses: ['e1'] } }), {
    cards: [], accounts: [], holders: ['dep'], shared: { groups: [], expenses: ['e1'] },
  });
  assert.throws(() => normScope({ shared: { groups: [] } }), /ao menos uma/);
});

const url = process.env.TEST_DATABASE_URL;

test('acesso limitado a cartões e contas', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query(
    'drop table if exists user_invites, account_members, funnel_events, referrals, marketing_spend, openfinance_interest, admin_access_log, share_cards, share_audit, share_payments, share_settlements, share_allocations, share_expenses, share_recurrences, share_categories, share_members, share_groups, of_items, whatsapp_config, whatsapp_links, whatsapp_link_codes, whatsapp_drafts, whatsapp_seen, whatsapp_usage, whatsapp_reminders_sent, app_docs, users cascade',
  );
  await migrate(pool);
  const app = createApp({ pool, jwtSecret: 'x'.repeat(40), openSignup: true });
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
    return { status: res.status, body: text ? JSON.parse(text) : null };
  }
  const signup = async (name, email) =>
    (await call('POST', '/auth/register', { body: { name, email, password: 'Senha1234', phone: '(47) 99999-0000' } })).body;
  const push = (token, docs) => call('POST', '/docs/batch', { token, body: { docs } });
  const ids = async (token) =>
    (await call('GET', '/docs', { token })).body.docs.map((d) => `${d.coll}/${d.id}`).sort();

  const ivo = await signup('Ivo', 'ivo@x.com');
  const ana = await signup('Ana', 'ana@x.com');
  await push(ivo.token, [
    { coll: 'accounts', id: 'itau', data: { id: 'itau', name: 'Itaú' } },
    { coll: 'accounts', id: 'caixa', data: { id: 'caixa', name: 'Caixa' } },
    { coll: 'cards', id: 'nubank', data: { id: 'nubank', name: 'Nubank' } },
    { coll: 'cards', id: 'xp', data: { id: 'xp', name: 'XP' } },
    { coll: 'categories', id: 'food', data: { id: 'food', name: 'Mercado' } },
    { coll: 'transactions', id: 't1', data: { id: 't1', cardId: 'nubank', amount: 10 } },
    { coll: 'transactions', id: 't2', data: { id: 't2', cardId: 'xp', amount: 20 } },
    { coll: 'transactions', id: 't3', data: { id: 't3', accountId: 'itau', amount: 30 } },
    { coll: 'transactions', id: 't4', data: { id: 't4', accountId: 'caixa', destinationAccountId: 'itau' } },
    { coll: 'invoicePayments', id: 'p1', data: { id: 'p1', cardId: 'xp', accountId: 'itau' } },
    { coll: 'budgets', id: 'b1', data: { id: 'b1' } },
    { coll: 'settings', id: 'app', data: { whatsappReminders: true } },
  ]);

  let memberId;
  await t.test('convite com acesso só ao Nubank e ao Itaú', async () => {
    assert.equal(
      (await call('POST', '/account/members', {
        token: ivo.token,
        body: { email: 'ana@x.com', scope: { cards: [], accounts: [] } },
      })).status,
      400,
    );
    const r = await call('POST', '/account/members', {
      token: ivo.token,
      body: { email: 'ana@x.com', scope: { cards: ['nubank'], accounts: ['itau'] } },
    });
    assert.equal(r.status, 201);
    const inv = (await call('GET', '/account', { token: ana.token })).body.invites[0];
    await call('POST', `/account/invites/${inv.id}/accept`, { token: ana.token });
    const me = (await call('GET', '/me', { token: ana.token })).body.user;
    assert.deepEqual(me.account.scope, { cards: ['nubank'], accounts: ['itau'] });
    memberId = (await call('GET', '/account', { token: ivo.token })).body.members.find((m) => m.name === 'Ana').id;
  });

  await t.test('só enxerga os cartões/contas liberados e seus lançamentos', async () => {
    assert.deepEqual(await ids(ana.token), [
      'accounts/itau',
      'cards/nubank',
      'categories/food',
      'transactions/t1',
      'transactions/t3',
      'transactions/t4',
    ]);
  });

  await t.test('grava só lançamentos dentro do acesso', async () => {
    const r = await push(ana.token, [
      { coll: 'transactions', id: 't5', data: { id: 't5', cardId: 'nubank', amount: 5 } },
      { coll: 'transactions', id: 't6', data: { id: 't6', cardId: 'xp', amount: 6 } }, // fora
      { coll: 'transactions', id: 't2', data: { id: 't2', cardId: 'nubank', amount: 0 } }, // roubar t2
      { coll: 'transactions', id: 't1', data: { id: 't1', cardId: 'xp', amount: 10 } }, // mover p/ fora
      { coll: 'transactions', id: 't3', deleted: true },
      { coll: 'budgets', id: 'b1', deleted: true },
      { coll: 'settings', id: 'app', data: {} },
      { coll: 'cards', id: 'nubank', data: { id: 'nubank', name: 'Meu' } },
    ]);
    assert.equal(r.status, 200);
    assert.equal(r.body.saved, 2);
    assert.equal(r.body.skipped, 6);
    const own = (await call('GET', '/docs', { token: ivo.token })).body.docs;
    const get = (c, i) => own.find((d) => d.coll === c && d.id === i)?.data;
    assert.equal(get('transactions', 't5').amount, 5);
    assert.equal(get('transactions', 't6'), undefined);
    assert.equal(get('transactions', 't2').cardId, 'xp');
    assert.equal(get('transactions', 't1').cardId, 'nubank');
    assert.equal(get('transactions', 't3'), undefined); // excluída pela Ana
    assert.ok(get('budgets', 'b1'));
    assert.deepEqual(get('settings', 'app'), { whatsappReminders: true });
    assert.equal(get('cards', 'nubank').name, 'Nubank');
  });

  await t.test('dono muda para acesso total e depois limita de novo', async () => {
    assert.equal(
      (await call('PATCH', `/account/members/${memberId}`, { token: ana.token, body: { scope: null } })).status,
      404,
    );
    const r = await call('PATCH', `/account/members/${memberId}`, { token: ivo.token, body: { scope: null } });
    assert.equal(r.status, 200);
    assert.equal(r.body.members.find((m) => m.id === memberId).scope, null);
    assert.ok((await ids(ana.token)).includes('budgets/b1'));
    await call('PATCH', `/account/members/${memberId}`, {
      token: ivo.token,
      body: { scope: { cards: ['xp'] } },
    });
    assert.deepEqual(await ids(ana.token), ['cards/xp', 'categories/food', 'invoicePayments/p1', 'transactions/t2']);
  });

  await t.test('categorias, dependentes e despesas compartilhadas', async () => {
    const ivoId = (await call('GET', '/me', { token: ivo.token })).body.user.id;
    await push(ivo.token, [
      { coll: 'transactions', id: 'c1', data: { id: 'c1', cardId: 'nubank', categoryId: 'pet' } },
      { coll: 'transactions', id: 'h1', data: { id: 'h1', cardId: 'nubank', holderId: 'dep_tiago' } },
      { coll: 'transactions', id: 's1', data: { id: 's1', accountId: 'caixa' } },
      { coll: 'transactions', id: 's2', data: { id: 's2', accountId: 'caixa' } },
      { coll: 'recurringTransactions', id: 'r1', data: { id: 'r1', accountId: 'caixa' } },
    ]);
    const g = (await pool.query(
      `insert into share_groups (owner_id, name) values ($1, 'Casa'), ($1, 'Viagem') returning id`,
      [ivoId],
    )).rows.map((r) => r.id);
    const e = (await pool.query(
      `insert into share_expenses (group_id, owner_id, category_name, description, total, date, source_key)
       values ($1, $3, 'Luz', 'Luz', 100, '2026-11-01', 's1'),
              ($2, $3, 'Hotel', 'Hotel', 500, '2026-11-02', 's2'),
              ($1, $3, 'Mercado', 'Mercado', 80, '2026-11-03', null)
       returning id`,
      [g[0], g[1], ivoId],
    )).rows.map((r) => r.id);
    await pool.query(
      `insert into share_recurrences (group_id, owner_id, source_rule_id, description) values ($1, $2, 'r1', 'Aluguel')`,
      [g[0], ivoId],
    );
    await push(ivo.token, [
      { coll: 'transactions', id: `sh_rr_${e[2]}_ana`, data: { id: `sh_rr_${e[2]}_ana` } },
    ]);
    const scope = async (sc) => {
      const r = await call('PATCH', `/account/members/${memberId}`, { token: ivo.token, body: { scope: sc } });
      assert.equal(r.status, 200);
      return ids(ana.token);
    };
    // Categoria: o lançamento e o cartão dele (sem os outros do cartão).
    assert.deepEqual(await scope({ categories: ['pet'] }), ['cards/nubank', 'categories/food', 'transactions/c1']);
    // Dependente ("Quem usou").
    assert.deepEqual(await scope({ holders: ['dep_tiago'] }), ['cards/nubank', 'categories/food', 'transactions/h1']);
    // Só um grupo: compra de origem, recorrência e lançamento derivado.
    assert.deepEqual(await scope({ shared: { groups: [g[0]] } }), [
      'accounts/caixa', 'categories/food', 'recurringTransactions/r1', 'transactions/s1', `transactions/sh_rr_${e[2]}_ana`,
    ]);
    // Uma compra específica.
    assert.deepEqual(await scope({ shared: { expenses: [e[1]] } }), ['accounts/caixa', 'categories/food', 'transactions/s2']);
    // Todas as compartilhadas.
    const all = await scope({ shared: { all: true } });
    for (const x of ['transactions/s1', 'transactions/s2', 'recurringTransactions/r1']) assert.ok(all.includes(x), x);
    assert.ok(!all.includes('transactions/c1'));
    // Grava só o que continua visível.
    const r = await push(ana.token, [
      { coll: 'transactions', id: 's1', data: { id: 's1', accountId: 'caixa', paid: true } },
      { coll: 'transactions', id: 'c1', data: { id: 'c1', cardId: 'nubank', categoryId: 'food' } },
      { coll: 'accounts', id: 'caixa', data: { id: 'caixa', name: 'X' } },
    ]);
    assert.equal(r.body.saved, 1);
  });

  await t.test('remover mantém o cadastro e a pessoa aparece para reconvidar', async () => {
    assert.deepEqual((await call('GET', '/account/people', { token: ivo.token })).body.people, []);
    const del = await call('DELETE', `/account/members/${memberId}`, { token: ivo.token });
    assert.equal(del.status, 200);
    assert.equal((await call('GET', '/me', { token: ana.token })).status, 200);
    const people = (await call('GET', '/account/people', { token: ivo.token })).body.people;
    assert.deepEqual(people.map((p) => p.email), ['ana@x.com']);
    // Quem não tem relação não aparece; o administrador (Ivo) vê todos.
    await signup('Zé', 'ze@x.com');
    assert.deepEqual((await call('GET', '/account/people', { token: ana.token })).body.people, []);
    assert.equal((await call('GET', '/account/people', { token: ivo.token })).body.people.length, 2);
  });
});
