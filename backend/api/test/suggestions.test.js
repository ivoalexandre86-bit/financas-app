// Sugestões de melhoria: o usuário envia e vê as próprias; o administrador
// vê todas, muda a situação e responde. Exige PostgreSQL em TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const { MAX_MESSAGE, MAX_PER_DAY } = require('../suggestions');

const url = process.env.TEST_DATABASE_URL;

test('sugestões de melhoria', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query(
    'drop table if exists suggestions, user_invites, account_members, funnel_events, referrals, marketing_spend, openfinance_interest, admin_access_log, share_cards, share_audit, share_payments, share_settlements, share_allocations, share_expenses, share_recurrences, share_categories, share_members, share_groups, of_items, whatsapp_config, whatsapp_links, whatsapp_link_codes, whatsapp_drafts, whatsapp_seen, whatsapp_usage, app_docs, users cascade',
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
    (await call('POST', '/auth/register', {
      body: { name, email, password: 'Senha1234', phone: '(47) 99999-0000' },
    })).body;

  // A 1ª conta é administradora.
  const adm = await signup('Admin', 'admin@ex.com');
  const ana = await signup('Ana', 'ana@ex.com');
  const bia = await signup('Bia', 'bia@ex.com');
  assert.equal(adm.user.isAdmin, true);
  assert.equal(ana.user.isAdmin, false);

  // Sem login: 401.
  assert.equal((await call('GET', '/suggestions')).status, 401);
  assert.equal((await call('POST', '/suggestions', { body: { message: 'x' } })).status, 401);

  // Validação.
  let r = await call('POST', '/suggestions', { token: ana.token, body: { message: '   ' } });
  assert.equal(r.status, 400);
  r = await call('POST', '/suggestions', { token: ana.token, body: { message: 'Oi', kind: 'elogio' } });
  assert.equal(r.status, 400);
  assert.equal(r.body.error, 'Tipo inválido');
  r = await call('POST', '/suggestions', {
    token: ana.token,
    body: { message: 'a'.repeat(MAX_MESSAGE + 1) },
  });
  assert.equal(r.status, 400);

  // Envio com e sem tipo.
  r = await call('POST', '/suggestions', {
    token: ana.token,
    body: { message: '  Exportar para PDF  ', kind: 'melhoria' },
  });
  assert.equal(r.status, 201);
  const s1 = r.body.suggestion;
  assert.equal(s1.message, 'Exportar para PDF');
  assert.equal(s1.kind, 'melhoria');
  assert.equal(s1.status, 'nova');
  assert.equal(s1.reply, null);
  assert.equal(s1.user, undefined);
  r = await call('POST', '/suggestions', { token: ana.token, body: { message: 'Tela trava' } });
  assert.equal(r.status, 201);
  assert.equal(r.body.suggestion.kind, null);
  r = await call('POST', '/suggestions', {
    token: bia.token,
    body: { message: 'Como importo extrato?', kind: 'duvida' },
  });
  const s3 = r.body.suggestion;

  // Cada um vê só as próprias, mais recentes primeiro.
  r = await call('GET', '/suggestions', { token: ana.token });
  assert.equal(r.status, 200);
  assert.deepEqual(r.body.suggestions.map((s) => s.message), ['Tela trava', 'Exportar para PDF']);
  r = await call('GET', '/suggestions', { token: bia.token });
  assert.deepEqual(r.body.suggestions.map((s) => s.id), [s3.id]);

  // Rotas de admin: 403 para quem não é.
  assert.equal((await call('GET', '/admin/suggestions', { token: ana.token })).status, 403);
  r = await call('PATCH', `/admin/suggestions/${s1.id}`, { token: ana.token, body: { status: 'feita' } });
  assert.equal(r.status, 403);

  // Admin vê todas, com quem enviou, e filtra por situação.
  r = await call('GET', '/admin/suggestions', { token: adm.token });
  assert.equal(r.status, 200);
  assert.equal(r.body.suggestions.length, 3);
  assert.deepEqual(r.body.suggestions[0].user, { id: bia.user.id, name: 'Bia', email: 'bia@ex.com' });
  assert.equal((await call('GET', '/admin/suggestions?status=xx', { token: adm.token })).status, 400);

  // Muda a situação e responde.
  r = await call('PATCH', `/admin/suggestions/${s1.id}`, {
    token: adm.token,
    body: { status: 'em_analise' },
  });
  assert.equal(r.status, 200);
  assert.equal(r.body.suggestion.status, 'em_analise');
  assert.equal(r.body.suggestion.reply, null);
  assert.equal(r.body.suggestion.user.name, 'Ana');
  r = await call('PATCH', `/admin/suggestions/${s1.id}`, {
    token: adm.token,
    body: { status: 'feita', reply: ' Pronto na versão nova! ' },
  });
  assert.equal(r.body.suggestion.status, 'feita');
  assert.equal(r.body.suggestion.reply, 'Pronto na versão nova!');
  assert.ok(r.body.suggestion.repliedAt);

  // Só a resposta muda: a situação fica.
  r = await call('PATCH', `/admin/suggestions/${s3.id}`, {
    token: adm.token,
    body: { reply: 'Em Configurações › Importar.' },
  });
  assert.equal(r.body.suggestion.status, 'nova');
  assert.equal(r.body.suggestion.reply, 'Em Configurações › Importar.');

  // Inválidos.
  r = await call('PATCH', `/admin/suggestions/${s1.id}`, { token: adm.token, body: { status: 'x' } });
  assert.equal(r.status, 400);
  r = await call('PATCH', `/admin/suggestions/${s1.id}`, { token: adm.token, body: {} });
  assert.equal(r.status, 400);
  r = await call('PATCH', '/admin/suggestions/nao-existe', { token: adm.token, body: { status: 'feita' } });
  assert.equal(r.status, 404);
  r = await call('PATCH', '/admin/suggestions/00000000-0000-4000-8000-000000000000', {
    token: adm.token,
    body: { status: 'feita' },
  });
  assert.equal(r.status, 404);

  r = await call('GET', '/admin/suggestions?status=feita', { token: adm.token });
  assert.deepEqual(r.body.suggestions.map((s) => s.id), [s1.id]);

  // O usuário vê a situação e a resposta.
  r = await call('GET', '/suggestions', { token: ana.token });
  const mine = r.body.suggestions.find((s) => s.id === s1.id);
  assert.equal(mine.status, 'feita');
  assert.equal(mine.reply, 'Pronto na versão nova!');

  // Resposta vazia apaga a resposta.
  r = await call('PATCH', `/admin/suggestions/${s3.id}`, { token: adm.token, body: { reply: '' } });
  assert.equal(r.body.suggestion.reply, null);
  assert.equal(r.body.suggestion.repliedAt, null);

  // Limite por dia.
  for (let i = 0; i < MAX_PER_DAY - 1; i++) {
    await call('POST', '/suggestions', { token: bia.token, body: { message: `n${i}` } });
  }
  r = await call('POST', '/suggestions', { token: bia.token, body: { message: 'mais uma' } });
  assert.equal(r.status, 429);

  // Conta excluída leva as sugestões junto.
  await call('DELETE', '/me', { token: bia.token });
  r = await call('GET', '/admin/suggestions', { token: adm.token });
  assert.equal(r.body.suggestions.length, 2);
});
