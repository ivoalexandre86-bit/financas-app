// Telas só do administrador. O fluxo com banco exige TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');

const url = process.env.TEST_DATABASE_URL;

test('o administrador escolhe as telas que só ele vê', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query('drop schema public cascade; create schema public');
  await migrate(pool);
  const server = createApp({ pool, jwtSecret: 'x'.repeat(40), openSignup: true }).listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  t.after(async () => {
    server.close();
    await pool.end();
  });
  async function call(method, path, token, body) {
    const res = await fetch(base + path, {
      method,
      headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json() };
  }
  const signup = async (name, email) => (await call('POST', '/auth/register', null, {
    name, email, password: 'Senha1234', phone: '(47) 99999-0000',
  })).body;
  const owner = await signup('Dono', 'dono@x.com');
  const ana = await signup('Ana', 'ana@x.com');
  assert.deepEqual(ana.user.adminScreens, []);

  const put = (u, screens) => call('PUT', '/admin/screens', u.token, { screens });
  assert.equal((await put(ana, ['goals'])).status, 403);
  assert.equal((await call('GET', '/admin/screens', ana.token)).status, 403);
  assert.equal((await put(owner, 'goals')).status, 400);
  assert.equal((await put(owner, ['<b>'])).status, 400);
  assert.equal((await put(owner, ['settings'])).status, 400);
  assert.equal((await put(owner, ['home'])).status, 400);

  assert.deepEqual((await put(owner, ['projects', 'goals', 'goals'])).body.screens, ['goals', 'projects']);
  // Chega a quem já está logado, a quem entra e a quem se cadastra.
  assert.deepEqual((await call('GET', '/me', ana.token)).body.user.adminScreens, ['goals', 'projects']);
  const login = await call('POST', '/auth/login', null, { email: 'ana@x.com', password: 'Senha1234' });
  assert.deepEqual(login.body.user.adminScreens, ['goals', 'projects']);
  assert.deepEqual((await signup('Bia', 'bia@x.com')).user.adminScreens, ['goals', 'projects']);

  assert.deepEqual((await put(owner, [])).body.screens, []);
  assert.deepEqual((await call('GET', '/me', ana.token)).body.user.adminScreens, []);
});
