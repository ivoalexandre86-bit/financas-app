// Uso das telas e facilidade por usuário no painel do negócio. O fluxo com
// banco exige TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const { easeOf } = require('../usage');

test('facilidade: frequência, lançamentos e dúvidas', () => {
  const base = { days: 28, accountDays: 400 };
  assert.deepEqual(
    easeOf({ ...base, activeDays: 12, entryDays: 8, doubts: 0 }),
    { score: 100, level: 'facilidade', frequency: 40, tasks: 40, help: 20 },
  );
  // Mais uso que o necessário não passa de 100; dúvidas tiram pontos.
  assert.equal(easeOf({ ...base, activeDays: 28, entryDays: 28, doubts: 1 }).score, 90);
  assert.equal(easeOf({ ...base, activeDays: 28, entryDays: 28, doubts: 9 }).score, 80);
  assert.equal(easeOf({ ...base, activeDays: 6, entryDays: 2, doubts: 0 }).level, 'adaptacao');
  assert.equal(easeOf({ ...base, activeDays: 1, entryDays: 0, doubts: 2 }).level, 'ajuda');
  assert.equal(easeOf({ ...base, activeDays: 0, entryDays: 0, doubts: 0 }).level, 'sem_uso');
  // Conta nova: medida por uma semana, não pelo período todo.
  assert.equal(easeOf({ days: 90, accountDays: 2, activeDays: 3, entryDays: 2, doubts: 0 }).score, 100);
});

const url = process.env.TEST_DATABASE_URL;

test('acessos às telas pela API', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query('drop schema public cascade; create schema public');
  await migrate(pool);
  const app = createApp({ pool, jwtSecret: 'x'.repeat(40), openSignup: true });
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
    const text = await res.text();
    return { status: res.status, body: text ? JSON.parse(text) : null };
  }
  const signup = async (name, email) => (await call('POST', '/auth/register', null, {
    name, email, password: 'Senha1234', phone: '(47) 99999-0000',
  })).body;
  const open = (u, screen) => call('POST', '/usage/screen', u?.token, { screen });
  const usage = async (u, q = 'days=30') => (await call('GET', `/admin/usage?${q}`, u.token)).body;

  const owner = await signup('Dono', 'dono@x.com');
  const ana = await signup('Ana', 'ana@x.com');
  const bia = await signup('Bia', 'bia@x.com');

  // Antes do 1º registro o painel sabe que ainda não há medição.
  const empty = await usage(owner);
  assert.equal(empty.measuredSince, null);
  assert.deepEqual(empty.screens, []);
  assert.equal(empty.daily.length, 30);
  assert.equal(empty.previous.opens, null);

  assert.equal((await open(null, 'home')).status, 401);
  assert.equal((await open(ana, 'R$ 100,00')).status, 400);
  assert.equal((await open(ana, '')).status, 400);
  for (const s of ['home', 'invoices', 'invoices']) assert.equal((await open(ana, s)).status, 204);
  await open(bia, 'invoices');
  await open(owner, 'business');

  assert.equal((await call('GET', '/admin/usage', ana.token)).status, 403);

  // Lançamento próprio conta como tarefa; o que o Open Finance criou, não.
  await pool.query(
    `insert into app_docs (user_id, coll, id, data) values
       ($1, 'transactions', 'a', '{}'), ($1, 'transactions', 'tx_of_1', '{}'),
       ($1, 'cards', 'c', '{}')`,
    [ana.user.id],
  );
  await pool.query(
    `insert into suggestions (user_id, kind, message) values
       ($1, 'duvida', 'x'), ($1, 'problema', 'y'), ($1, 'melhoria', 'z')`,
    [bia.user.id],
  );

  const u = await usage(owner);
  assert.deepEqual(u.screens.map((s) => [s.screen, s.opens, s.users]), [['invoices', 3, 2], ['home', 1, 1]]);
  assert.equal(u.totals.opens, 4);
  assert.equal(u.totals.users, 2);
  assert.equal(u.totals.activeUsers, 2);
  assert.deepEqual([u.daily.at(-1).users, u.daily.at(-1).opens], [2, 4]);
  const by = Object.fromEntries(u.users.map((x) => [x.name, x]));
  assert.equal(by.Dono, undefined);
  assert.equal(by.Ana.entries, 1);
  assert.equal(by.Ana.activeDays, 1);
  assert.equal(by.Ana.topScreens[0].screen, 'invoices');
  assert.equal(by.Bia.doubts, 2);
  assert.ok(by.Ana.ease.score > by.Bia.ease.score);

  // Com administradores.
  const all = await usage(owner, 'days=7&admins=1');
  assert.equal(all.totals.users, 3);
  assert.equal(all.totals.opens, 5);
  assert.equal(all.daily.length, 7);

  // Fora do período não entra; o anterior só compara se medido por inteiro.
  await pool.query(`insert into screen_usage values ($1, current_date - 13, 'home', 9)`, [ana.user.id]);
  const week = await usage(owner, 'days=7');
  assert.equal(week.totals.opens, 4);
  assert.equal(week.previous.activeUsers, 1);
  await pool.query(`insert into screen_usage values ($1, current_date - 20, 'home', 1)`, [ana.user.id]);
  assert.equal((await usage(owner, 'days=7')).previous.opens, 9);

  // Excluir a conta apaga o histórico de telas; e o antigo vence sozinho.
  assert.equal((await call('DELETE', '/me', bia.token)).status, 204);
  assert.equal((await pool.query('select count(*)::int n from screen_usage where user_id = $1', [bia.user.id])).rows[0].n, 0);
  await pool.query(`insert into screen_usage values ($1, current_date - 500, 'home', 1)`, [ana.user.id]);
  await migrate(pool);
  assert.equal((await pool.query('select count(*)::int n from screen_usage where day < current_date - 400')).rows[0].n, 0);
});
