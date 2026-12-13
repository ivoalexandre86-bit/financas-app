// Participante sem login (só nome e percentual) e vínculo posterior a um
// usuário do app. Integração exige PostgreSQL em TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const { withShare } = require('../shared/routes');

test('withShare: os demais encolhem na mesma proporção', () => {
  assert.deepEqual(withShare({ a: 10000 }, 'a', 'g', 3000), { a: 7000, g: 3000 });
  assert.deepEqual(withShare({ a: 6000, b: 4000 }, 'a', 'g', 2500), { a: 4500, b: 3000, g: 2500 });
  const r = withShare({ a: 5000, b: 5000 }, 'a', 'g', 3333);
  assert.equal(Object.values(r).reduce((s, v) => s + v, 0), 10000);
  assert.deepEqual(withShare({ a: 10000 }, 'a', 'g', 10000), { g: 10000 });
});

const url = process.env.TEST_DATABASE_URL;

test('participante sem login', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query(
    'drop table if exists account_members, funnel_events, referrals, marketing_spend, openfinance_interest, admin_access_log, share_cards, share_audit, share_payments, share_settlements, share_allocations, share_expenses, share_recurrences, share_categories, share_members, share_groups, of_items, whatsapp_config, whatsapp_links, whatsapp_link_codes, whatsapp_drafts, whatsapp_seen, app_docs, users cascade',
  );
  await migrate(pool);
  // Migração de novo (como num reinício do servidor) não quebra.
  await migrate(pool);
  const app = createApp({ pool, jwtSecret: 'x'.repeat(40) });
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  t.after(async () => {
    server.close();
    await pool.end();
  });

  async function call(method, path, token, body) {
    const res = await fetch(base + path, {
      method,
      headers: {
        'content-type': 'application/json',
        ...(token ? { authorization: `Bearer ${token}` } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const txt = await res.text();
    return { status: res.status, body: txt ? JSON.parse(txt) : null };
  }

  const reg = await call('POST', '/auth/register', null, {
    name: 'Ana', email: 'ana@x.com', password: 'Senha1234', phone: '(47) 99999-0000',
  });
  const ana = { token: reg.body.token, id: reg.body.user.id };
  async function newUser(name) {
    const email = `${name.toLowerCase()}@x.com`;
    const r = await call('POST', '/users', ana.token, { name, email, password: 'Senha1234', phone: '(47) 99999-0000' });
    const l = await call('POST', '/auth/login', null, { email, password: 'Senha1234' });
    return { token: l.body.token, id: r.body.user.id };
  }
  const bia = await newUser('Bia');
  const state = async (u) => (await call('GET', '/shared/state', u.token)).body;

  const gid = (await call('POST', '/shared/groups', ana.token, { name: 'Casa', kind: 'household' })).body.id;
  let luz = (await state(ana)).groups[0].categories.find((c) => c.name === 'Luz e água');

  let guest;
  await t.test('cria participante só com nome e percentual', async () => {
    assert.equal(
      (await call('POST', `/shared/groups/${gid}/guests`, ana.token, { name: '', bp: 4000 })).status,
      400,
    );
    const r = await call('POST', `/shared/groups/${gid}/guests`, ana.token, { name: 'Elis', bp: 4000 });
    assert.equal(r.status, 201);
    guest = r.body.userId;
    assert.equal(
      (await call('POST', `/shared/groups/${gid}/guests`, ana.token, { name: 'elis', bp: 0 })).status,
      409,
    );
    const g = (await state(ana)).groups[0];
    const m = g.members.find((x) => x.userId === guest);
    assert.equal(m.name, 'Elis');
    assert.equal(m.guest, true);
    assert.equal(m.status, 'active');
    luz = g.categories.find((c) => c.id === luz.id);
    assert.deepEqual(luz.percentages, { [ana.id]: 6000, [guest]: 4000 });
    // Papel não se aplica a quem não tem login.
    assert.equal(
      (await call('PATCH', `/shared/groups/${gid}/members/${guest}`, ana.token, { role: 'manager' })).status,
      404,
    );
  });

  let exp;
  await t.test('entra na divisão e o dono registra o pagamento dela', async () => {
    const r = await call('POST', '/shared/expenses', ana.token, {
      groupId: gid, categoryId: luz.id, description: 'Conta de luz', total: 30000,
      date: '2026-10-10', dueDate: '2026-10-15', source: 'account', sourceKey: 'tx1',
    });
    assert.equal(r.status, 201);
    exp = r.body.id;
    const e = (await state(ana)).groups[0].expenses[0];
    assert.equal(e.allocations.find((a) => a.userId === guest).amount, 12000);
    const p = await call('POST', `/shared/expenses/${exp}/payments`, ana.token, {
      userId: guest, amount: 5000, date: '2026-10-20',
    });
    assert.equal(p.status, 201);
  });

  await t.test('vincula a um usuário: tudo passa para ele, que aceita o convite', async () => {
    assert.equal(
      (await call('POST', `/shared/groups/${gid}/guests/${guest}/link`, ana.token, { email: 'nao@x.com' })).status,
      404,
    );
    assert.equal(
      (await call('POST', `/shared/groups/${gid}/guests/${guest}/link`, bia.token, { email: 'bia@x.com' })).status,
      404,
    );
    const r = await call('POST', `/shared/groups/${gid}/guests/${guest}/link`, ana.token, {
      email: 'bia@x.com', role: 'manager',
    });
    assert.equal(r.status, 201);
    let s = await state(bia);
    assert.equal(s.invites[0].groupName, 'Casa');
    assert.equal((await call('POST', `/shared/groups/${gid}/accept`, bia.token)).status, 204);
    s = await state(bia);
    const g = s.groups[0];
    assert.equal(g.myRole, 'manager');
    assert.equal(g.members.some((m) => m.userId === guest), false);
    assert.deepEqual(
      g.categories.find((c) => c.id === luz.id).percentages,
      { [ana.id]: 6000, [bia.id]: 4000 },
    );
    const e = g.expenses.find((x) => x.id === exp);
    assert.equal(e.allocations.find((a) => a.userId === bia.id).amount, 12000);
    assert.equal(e.payments[0].userId, bia.id);
    assert.equal(e.payments[0].amount, 5000);
    // O participante sem login não existe mais.
    assert.equal(
      (await call('POST', `/shared/groups/${gid}/guests/${guest}/link`, ana.token, { email: 'bia@x.com' })).status,
      404,
    );
  });

  await t.test('remover participante sem login devolve a parte ao dono', async () => {
    const r = await call('POST', `/shared/groups/${gid}/guests`, ana.token, { name: 'Caio', bp: 1000 });
    const id = r.body.userId;
    assert.equal((await call('DELETE', `/shared/groups/${gid}/members/${id}`, ana.token)).status, 204);
    const g = (await state(ana)).groups[0];
    const p = g.categories.find((c) => c.id === luz.id).percentages;
    assert.equal(p[id], undefined);
    assert.equal(Object.values(p).reduce((a, b) => a + b, 0), 10000);
  });

  await t.test('excluir um usuário limpa a participação dele', async () => {
    assert.equal((await call('DELETE', `/users/${bia.id}`, ana.token)).status, 204);
    const { rows } = await pool.query('select count(*)::int as n from share_members where user_id = $1', [bia.id]);
    assert.equal(rows[0].n, 0);
  });
});
