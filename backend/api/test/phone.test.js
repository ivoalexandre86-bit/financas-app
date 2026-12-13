// Telefone de contato do usuário: obrigatório no cadastro novo, opcional
// para quem já existia, confirmado quando é o WhatsApp ligado ao bot.
// Exige PostgreSQL em TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const { parsePhone, phoneFromWaId, phoneStatus } = require('../phone');

test('parsePhone / phoneFromWaId / phoneStatus', () => {
  assert.equal(parsePhone('(47) 99999-1234'), '5547999991234');
  assert.equal(parsePhone('+55 47 99999-1234'), '5547999991234');
  assert.equal(parsePhone(undefined), undefined);
  assert.equal(parsePhone(''), '');
  assert.throws(() => parsePhone('', { required: true }), /Informe o telefone/);
  assert.throws(() => parsePhone(undefined, { required: true }), /Informe o telefone/);
  assert.throws(() => parsePhone('123'), /Telefone inválido/);
  assert.equal(phoneFromWaId('554791892931'), '5547991892931');
  assert.equal(phoneFromWaId('554732418582'), '554732418582'); // fixo
  assert.equal(phoneStatus({ phone: null }), 'none');
  assert.equal(phoneStatus({ phone: '5547991892931' }), 'pending');
  assert.equal(phoneStatus({ phone: '5547991892931', phone_verified: '554791892931' }), 'verified');
  assert.equal(phoneStatus({ phone: '5547991892931', phone_verified: '5547999990000' }), 'pending');
});

const url = process.env.TEST_DATABASE_URL;

test('telefone de contato', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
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

  let ivo, bia;
  await t.test('cadastro novo exige o telefone', async () => {
    const no = await call('POST', '/auth/register', {
      body: { name: 'Ivo', email: 'ivo@x.com', password: 'Senha1234' },
    });
    assert.equal(no.status, 400);
    assert.match(no.body.error, /telefone/);
    const bad = await call('POST', '/auth/register', {
      body: { name: 'Ivo', email: 'ivo@x.com', password: 'Senha1234', phone: '99' },
    });
    assert.equal(bad.status, 400);
    const r = await call('POST', '/auth/register', {
      body: { name: 'Ivo', email: 'ivo@x.com', password: 'Senha1234', phone: '(47) 99189-2931' },
    });
    assert.equal(r.status, 201);
    ivo = r.body;
    assert.equal(ivo.user.phone, '5547991892931');
    assert.equal(ivo.user.phoneLabel, '+55 (47) 99189-2931');
    assert.equal(ivo.user.phoneStatus, 'pending');
    assert.equal(ivo.user.phoneVerified, false);
    // Administrador criando usuário também informa.
    const noPhone = await call('POST', '/users', {
      token: ivo.token,
      body: { name: 'Bia', email: 'bia@x.com', password: 'Senha1234' },
    });
    assert.equal(noPhone.status, 400);
    const created = await call('POST', '/users', {
      token: ivo.token,
      body: { name: 'Bia', email: 'bia@x.com', password: 'Senha1234', phone: '47 98888-7777' },
    });
    assert.equal(created.status, 201);
    bia = created.body.user;
    assert.equal(bia.phone, '5547988887777');
  });

  await t.test('quem já existia fica sem telefone e pode continuar sem', async () => {
    const old = await pool.query(
      `insert into users (name, email, password_hash) values ('Antigo', 'antigo@x.com', 'x') returning id`,
    );
    const id = old.rows[0].id;
    const list = (await call('GET', '/users', { token: ivo.token })).body.users;
    const antigo = list.find((u) => u.id === id);
    assert.equal(antigo.phone, null);
    assert.equal(antigo.phoneStatus, 'none');
    // Editar sem mandar telefone (app antigo) não mexe; '' continua sem.
    const kept = await call('PATCH', `/users/${bia.id}`, {
      token: ivo.token,
      body: { name: 'Bia S', email: 'bia@x.com', isAdmin: false },
    });
    assert.equal(kept.body.user.phone, '5547988887777');
    const empty = await call('PATCH', `/users/${id}`, {
      token: ivo.token,
      body: { name: 'Antigo', email: 'antigo@x.com', isAdmin: false, phone: '' },
    });
    assert.equal(empty.status, 200);
    assert.equal(empty.body.user.phone, null);
    const set = await call('PATCH', `/users/${id}`, {
      token: ivo.token,
      body: { name: 'Antigo', email: 'antigo@x.com', isAdmin: false, phone: '(11) 91234-5678' },
    });
    assert.equal(set.body.user.phoneLabel, '+55 (11) 91234-5678');
    const invalid = await call('PATCH', `/users/${id}`, {
      token: ivo.token,
      body: { name: 'Antigo', email: 'antigo@x.com', isAdmin: false, phone: 'abc' },
    });
    assert.equal(invalid.status, 400);
  });

  await t.test('a própria pessoa troca o telefone em /me', async () => {
    const r = await call('PATCH', '/me', { token: ivo.token, body: { phone: '(47) 99999-0000' } });
    assert.equal(r.status, 200);
    assert.equal(r.body.user.phone, '5547999990000');
    assert.equal(r.body.user.name, 'Ivo');
    const me = await call('GET', '/me', { token: ivo.token });
    assert.equal(me.body.user.phoneStatus, 'pending');
    const c = await call('POST', '/me/phone/confirm', { token: ivo.token });
    assert.deepEqual(c.body, { available: false, status: 'pending' });
  });

  await t.test('WhatsApp ligado ao bot com o mesmo número confirma', async () => {
    // Meta manda o celular sem o 9.
    await pool.query(`insert into whatsapp_links (wa_id, user_id) values ('554799990000', $1)`, [ivo.user.id]);
    await call('PATCH', '/me', { token: ivo.token, body: { phone: '+55 47 99999-0000' } });
    const me = await call('GET', '/me', { token: ivo.token });
    assert.equal(me.body.user.phoneStatus, 'verified');
    // Trocou o número: deixa de estar confirmado.
    const changed = await call('PATCH', '/me', { token: ivo.token, body: { phone: '(47) 97777-1111' } });
    assert.equal(changed.body.user.phoneStatus, 'pending');
  });

  await t.test('contas antigas ligadas ao bot ganham o telefone ao iniciar', async () => {
    const old = await pool.query(
      `insert into users (name, email, password_hash) values ('Zé', 'ze@x.com', 'x') returning id`,
    );
    await pool.query(`insert into whatsapp_links (wa_id, user_id) values ('554791110000', $1)`, [old.rows[0].id]);
    await migrate(pool);
    const r = await pool.query('select phone, phone_verified from users where id = $1', [old.rows[0].id]);
    assert.equal(r.rows[0].phone, '5547991110000');
    assert.equal(phoneStatus(r.rows[0]), 'verified');
  });
});
