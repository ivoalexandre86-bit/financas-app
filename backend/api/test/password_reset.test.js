// Recuperação de senha por código no e-mail. Exige PostgreSQL em
// TEST_DATABASE_URL; o envio usa o transporte de teste (memória).

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createMemoryTransport, createLogTransport } = require('../email/transport');
const { renderCodeEmail } = require('../password_reset');

const url = process.env.TEST_DATABASE_URL;

test('e-mail do código: nome escapado e validade', () => {
  const m = renderCodeEmail('<b>Ivo</b> Teste', '012345');
  assert.match(m.text, /012345/);
  assert.match(m.text, /30 minutos/);
  assert.match(m.html, /012345/);
  assert.doesNotMatch(m.html, /<b>/);
  assert.doesNotMatch(m.subject, /012345/);
});

test('recuperação de senha', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const { createApp, migrate } = require('../app');
  const pool = new Pool({ connectionString: url });
  await pool.query('drop table if exists password_resets, app_docs, users cascade');
  await migrate(pool);
  const transport = createMemoryTransport();
  const servers = [];
  // Um servidor por etapa: o limite por IP fica na memória de cada um.
  function start(emailTransport = transport) {
    const app = createApp({ pool, jwtSecret: 'x'.repeat(40), openSignup: true, email: { transport: emailTransport } });
    const server = app.listen(0);
    servers.push(server);
    return async (method, path, body, token) => {
      const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
        method,
        headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
        body: body ? JSON.stringify(body) : undefined,
      });
      return { status: res.status, body: await res.json().catch(() => null) };
    };
  }
  t.after(async () => {
    for (const s of servers) s.close();
    await pool.end();
  });
  const email = 'bia@exemplo.test';
  let call = start();
  const signup = (e) => call('POST', '/auth/register', { name: 'Bia Teste', email: e, password: 'Senha1234', phone: '(47) 99999-0000' });
  const old = (await signup(email)).body;
  const other = (await signup('outro@exemplo.test')).body;
  const forgot = (e = email) => call('POST', '/auth/password/forgot', { email: e });
  const reset = (code, password = 'Nova12345', e = email) =>
    call('POST', '/auth/password/reset', { email: e, code, password });
  const lastCode = () => /^\d{6}$/m.exec(transport.sent.at(-1).text)[0];
  const wrong = (code) => (code === '000000' ? '111111' : '000000');
  const minutePassed = () => pool.query(`update password_resets set sent_at = now() - interval '2 minutes'`);

  await t.test('resposta igual com e sem conta; só a conta recebe', async () => {
    const no = await forgot('ninguem@exemplo.test');
    assert.equal(transport.sent.length, 0);
    const yes = await forgot(' BIA@exemplo.test ');
    assert.deepEqual(yes, no);
    assert.equal(yes.status, 200);
    assert.equal(transport.sent.length, 1);
    assert.equal(transport.sent[0].to, email);
    const { rows } = await pool.query('select * from password_resets');
    assert.equal(rows.length, 1);
    assert.doesNotMatch(JSON.stringify(rows), new RegExp(`"${lastCode()}"`));
  });

  await t.test('outro pedido em menos de 1 minuto não envia de novo', async () => {
    assert.equal((await forgot()).status, 200);
    assert.equal(transport.sent.length, 1);
  });

  await t.test('código errado, de outra conta ou senha fraca não trocam a senha', async () => {
    const code = lastCode();
    assert.equal((await reset(wrong(code))).status, 400);
    assert.equal((await reset(code, 'Nova12345', 'outro@exemplo.test')).status, 400);
    const weak = await reset(code, 'curta');
    assert.equal(weak.status, 400);
    assert.match(weak.body.error, /8 caracteres/);
    assert.equal((await call('POST', '/auth/login', { email, password: 'Senha1234' })).status, 200);
  });

  await t.test('código certo troca a senha, entra e encerra as sessões antigas', async () => {
    const code = lastCode();
    const r = await reset(code);
    assert.equal(r.status, 200);
    assert.equal(r.body.user.email, email);
    assert.equal((await call('GET', '/me', null, r.body.token)).status, 200);
    assert.equal((await call('GET', '/me', null, old.token)).status, 401);
    assert.equal((await call('GET', '/me', null, other.token)).status, 200);
    assert.equal((await call('POST', '/auth/login', { email, password: 'Senha1234' })).status, 401);
    const again = await call('POST', '/auth/login', { email, password: 'Nova12345' });
    assert.equal(again.status, 200);
    assert.equal((await call('GET', '/me', null, again.body.token)).status, 200);
    // Uso único.
    assert.equal((await reset(code, 'Outra12345')).status, 400);
  });

  await t.test('sessão antiga, sem versão no token, continua valendo', async () => {
    const jwt = require('jsonwebtoken');
    const legacy = jwt.sign({ sub: other.user.id }, 'x'.repeat(40));
    assert.equal((await call('GET', '/me', null, legacy)).status, 200);
  });

  await t.test('5 tentativas por código, mesmo ao mesmo tempo', async () => {
    call = start();
    await minutePassed();
    await forgot();
    assert.equal(transport.sent.length, 2);
    const code = lastCode();
    const all = await Promise.all(Array.from({ length: 5 }, () => reset(wrong(code))));
    assert.ok(all.every((r) => r.status === 400));
    assert.equal((await reset(code)).status, 400);
  });

  await t.test('código vencido não vale', async () => {
    call = start();
    await minutePassed();
    await forgot();
    await pool.query(`update password_resets set expires_at = now() - interval '1 second'`);
    assert.equal((await reset(lastCode())).status, 400);
  });

  await t.test('até 5 códigos por dia', async () => {
    call = start();
    for (let i = 0; i < 4; i++) {
      await minutePassed();
      assert.equal((await forgot()).status, 200);
    }
    assert.equal(transport.sent.length, 5);
    await pool.query(`update password_resets set day_start = now() - interval '25 hours'`);
    await minutePassed();
    await forgot();
    assert.equal(transport.sent.length, 6);
    assert.equal((await reset(lastCode(), 'Final12345')).status, 200);
  });

  await t.test('falha do provedor não derruba o servidor', async () => {
    call = start(createMemoryTransport({ fail: () => true }));
    await minutePassed();
    assert.equal((await forgot()).status, 200);
    assert.equal((await call('GET', '/health')).status, 200);
  });

  await t.test('sem e-mail configurado, avisa', async () => {
    for (const tr of [null, createLogTransport({ log: () => {} })]) {
      call = start(tr);
      const r = await forgot();
      assert.equal(r.status, 409);
      assert.match(r.body.error, /administrador/);
    }
  });
});
