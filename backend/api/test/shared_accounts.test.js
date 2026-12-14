// Conta do casal. Integração exige PostgreSQL em TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');

const url = process.env.TEST_DATABASE_URL;

test('API da conta do casal', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query(
    'drop table if exists share_account_entries, share_account_members, share_accounts, account_members, funnel_events, referrals, marketing_spend, openfinance_interest, share_cards, share_audit, share_payments, share_settlements, share_allocations, share_expenses, share_recurrences, share_categories, share_members, share_groups, of_items, whatsapp_config, whatsapp_links, whatsapp_link_codes, whatsapp_drafts, whatsapp_seen, app_docs, users cascade',
  );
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
  const caio = await newUser('Caio');
  const dani = await newUser('Dani');
  const state = async (u) => (await call('GET', '/shared/state', u.token)).body;
  const count = async (table) => Number((await pool.query(`select count(*) from ${table}`)).rows[0].count);

  let acc;
  let entryId;

  await t.test('state sem grupos já traz os campos novos (vazios)', async () => {
    const s = await state(caio);
    assert.deepEqual(s, { userId: caio.id, invites: [], groups: [], accounts: [], accountInvites: [] });
  });

  await t.test('e-mail desconhecido não cria nada; e-mail próprio é 400', async () => {
    const r = await call('POST', '/shared/accounts', ana.token, {
      name: 'Conta casal', initialBalance: 1000, partnerEmail: 'ninguem@x.com',
    });
    assert.equal(r.status, 404);
    assert.match(r.body.error, /Peça para a pessoa criar a conta/);
    assert.equal(await count('share_accounts'), 0);
    assert.equal(await count('share_account_members'), 0);
    const self = await call('POST', '/shared/accounts', ana.token, { name: 'X', partnerEmail: 'ANA@x.com' });
    assert.equal(self.status, 400);
    assert.equal(await count('share_accounts'), 0);
    assert.equal((await call('POST', '/shared/accounts', ana.token, { name: ' ' })).status, 400);
  });

  await t.test('cria conta com parceira (convite pendente)', async () => {
    const r = await call('POST', '/shared/accounts', ana.token, {
      name: 'Conta casal', initialBalance: 150000, color: 4280391411, partnerEmail: ' Bia@X.com ',
    });
    assert.equal(r.status, 201);
    assert.deepEqual(r.body.partner, { userId: bia.id, name: 'Bia' });
    acc = r.body.id;
    const s = await state(ana);
    assert.equal(s.accounts.length, 1);
    const a = s.accounts[0];
    assert.equal(a.id, acc);
    assert.equal(a.ownerId, ana.id);
    assert.equal(a.ownerName, 'Ana');
    assert.equal(a.initialBalance, 150000);
    assert.equal(a.color, 4280391411);
    assert.equal(a.archived, false);
    assert.equal(a.role, 'owner');
    assert.deepEqual(a.members.map((m) => [m.userId, m.role, m.status]), [
      [ana.id, 'owner', 'active'],
      [bia.id, 'member', 'invited'],
    ]);
    assert.deepEqual(a.entries, []);
    // Convidada só vê o convite.
    const sb = await state(bia);
    assert.equal(sb.accounts.length, 0);
    assert.deepEqual(sb.accountInvites, [
      { accountId: acc, accountName: 'Conta casal', ownerName: 'Ana', invitedBy: 'Ana' },
    ]);
    // Convidada ainda não lança.
    assert.equal((await call('POST', `/shared/accounts/${acc}/entries`, bia.token, {
      type: 'expense', amount: 100, date: '2026-12-01', description: 'x',
    })).status, 404);
  });

  await t.test('criação sem parceiro', async () => {
    const r = await call('POST', '/shared/accounts', caio.token, { name: 'Só minha' });
    assert.equal(r.status, 201);
    assert.equal(r.body.partner, null);
    const s = await state(caio);
    assert.equal(s.accounts[0].initialBalance, 0);
    assert.equal(s.accounts[0].color, null);
    assert.equal(s.accounts[0].members.length, 1);
  });

  await t.test('recusa, novo convite e aceite', async () => {
    assert.equal((await call('POST', `/shared/accounts/${acc}/reject`, bia.token)).status, 204);
    assert.equal((await call('POST', `/shared/accounts/${acc}/reject`, bia.token)).status, 404);
    let s = await state(bia);
    assert.equal(s.accountInvites.length, 0);
    assert.equal((await state(ana)).accounts[0].members.length, 1);
    // Só o dono convida; e-mail desconhecido é 404.
    assert.equal((await call('POST', `/shared/accounts/${acc}/members`, caio.token, { email: 'bia@x.com' })).status, 404);
    assert.equal((await call('POST', `/shared/accounts/${acc}/members`, ana.token, { email: 'zz@x.com' })).status, 404);
    const inv = await call('POST', `/shared/accounts/${acc}/members`, ana.token, { email: 'bia@x.com' });
    assert.equal(inv.status, 201);
    assert.deepEqual(inv.body, { userId: bia.id, name: 'Bia' });
    // Máximo de um(a) parceiro(a).
    const dup = await call('POST', `/shared/accounts/${acc}/members`, ana.token, { email: 'dani@x.com' });
    assert.equal(dup.status, 409);
    assert.equal(dup.body.error, 'Esta conta já tem um(a) parceiro(a)');
    // Outra pessoa não aceita convite que não é dela.
    assert.equal((await call('POST', `/shared/accounts/${acc}/accept`, dani.token)).status, 404);
    assert.equal((await call('POST', `/shared/accounts/${acc}/accept`, bia.token)).status, 204);
    s = await state(bia);
    assert.equal(s.accountInvites.length, 0);
    assert.equal(s.accounts.length, 1);
    assert.equal(s.accounts[0].role, 'member');
    assert.equal(s.accounts[0].members.find((m) => m.userId === bia.id).status, 'active');
  });

  await t.test('lançamentos: criação, idempotência, edição e exclusão', async () => {
    const e1 = await call('POST', `/shared/accounts/${acc}/entries`, ana.token, {
      type: 'expense', amount: 12345, date: '2026-12-05', description: 'Mercado',
      category: 'Alimentação', sourceKey: 'tx-1',
    });
    assert.equal(e1.status, 201);
    entryId = e1.body.id;
    const again = await call('POST', `/shared/accounts/${acc}/entries`, ana.token, {
      type: 'expense', amount: 999, date: '2026-12-05', description: 'Outro', sourceKey: 'tx-1',
    });
    assert.equal(again.status, 200);
    assert.deepEqual(again.body, { id: entryId });
    const e2 = await call('POST', `/shared/accounts/${acc}/entries`, bia.token, {
      type: 'income', amount: 50000, date: '2026-12-01', dueDate: '2026-12-10', status: 'pending',
      description: 'Salário',
    });
    assert.equal(e2.status, 201);
    // Validações.
    for (const body of [
      { type: 'x', amount: 1, date: '2026-12-01', description: 'a' },
      { type: 'income', amount: 0, date: '2026-12-01', description: 'a' },
      { type: 'income', amount: 1.5, date: '2026-12-01', description: 'a' },
      { type: 'income', amount: 1, date: '01/12/2026', description: 'a' },
      { type: 'income', amount: 1, date: '2026-02-30', description: 'a' },
      { type: 'income', amount: 1, date: '0000-01-01', description: 'a' },
      { type: 'income', amount: 1, date: '2026-12-01', description: '' },
      { type: 'income', amount: 1, date: '2026-12-01', description: 'a', status: 'paid' },
    ]) {
      assert.equal((await call('POST', `/shared/accounts/${acc}/entries`, ana.token, body)).status, 400);
    }
    // A parceira vê tudo, em ordem de data.
    let s = await state(bia);
    let list = s.accounts[0].entries;
    assert.deepEqual(list.map((e) => e.description), ['Salário', 'Mercado']);
    const merc = list[1];
    assert.equal(merc.id, entryId);
    assert.equal(merc.authorId, ana.id);
    assert.equal(merc.authorName, 'Ana');
    assert.equal(merc.type, 'expense');
    assert.equal(merc.amount, 12345);
    assert.equal(merc.date, '2026-12-05');
    assert.equal(merc.dueDate, null);
    assert.equal(merc.status, 'completed');
    assert.equal(merc.category, 'Alimentação');
    assert.equal(merc.sourceKey, 'tx-1');
    assert.ok(merc.createdAt);
    assert.equal(list[0].dueDate, '2026-12-10');
    assert.equal(list[0].status, 'pending');
    // Edição pela parceira (inclusive limpar o vencimento).
    assert.equal((await call('PATCH', `/shared/account-entries/${list[0].id}`, bia.token, {
      status: 'completed', dueDate: null, amount: 51000,
    })).status, 204);
    assert.equal((await call('PATCH', `/shared/account-entries/${entryId}`, bia.token, {
      description: 'Mercado do mês', category: null,
    })).status, 204);
    assert.equal((await call('PATCH', `/shared/account-entries/${entryId}`, bia.token, { amount: -1 })).status, 400);
    s = await state(ana);
    list = s.accounts[0].entries;
    assert.equal(list[0].dueDate, null);
    assert.equal(list[0].status, 'completed');
    assert.equal(list[0].amount, 51000);
    assert.equal(list[1].description, 'Mercado do mês');
    assert.equal(list[1].category, null);
    // Exclusão (lógica) libera a chave de origem.
    assert.equal((await call('DELETE', `/shared/account-entries/${entryId}`, bia.token)).status, 204);
    assert.equal((await call('DELETE', `/shared/account-entries/${entryId}`, bia.token)).status, 404);
    assert.equal((await call('PATCH', `/shared/account-entries/${entryId}`, ana.token, { amount: 1 })).status, 404);
    s = await state(ana);
    assert.deepEqual(s.accounts[0].entries.map((e) => e.description), ['Salário']);
    const re = await call('POST', `/shared/accounts/${acc}/entries`, ana.token, {
      type: 'expense', amount: 100, date: '2026-12-06', description: 'Mercado', sourceKey: 'tx-1',
    });
    assert.equal(re.status, 201);
    assert.notEqual(re.body.id, entryId);
    entryId = re.body.id;
  });

  await t.test('quem não participa recebe 404 em tudo', async () => {
    const s = await state(dani);
    assert.equal(s.accounts.length, 0);
    assert.equal(s.accountInvites.length, 0);
    assert.equal((await call('PATCH', `/shared/accounts/${acc}`, dani.token, { name: 'x' })).status, 404);
    assert.equal((await call('POST', `/shared/accounts/${acc}/entries`, dani.token, {
      type: 'income', amount: 1, date: '2026-12-01', description: 'a',
    })).status, 404);
    assert.equal((await call('PATCH', `/shared/account-entries/${entryId}`, dani.token, { amount: 1 })).status, 404);
    assert.equal((await call('DELETE', `/shared/account-entries/${entryId}`, dani.token)).status, 404);
    assert.equal((await call('DELETE', `/shared/accounts/${acc}/members/${bia.id}`, dani.token)).status, 404);
    assert.equal((await call('PATCH', '/shared/accounts/nao-uuid', dani.token, { name: 'x' })).status, 404);
    assert.equal((await call('PATCH', '/shared/account-entries/nao-uuid', dani.token, {})).status, 404);
  });

  await t.test('saldo inicial, nome e arquivamento', async () => {
    assert.equal((await call('PATCH', `/shared/accounts/${acc}`, bia.token, {
      initialBalance: -2500, name: 'Conta conjunta', color: 123,
    })).status, 204);
    let a = (await state(ana)).accounts[0];
    assert.equal(a.initialBalance, -2500);
    assert.equal(a.name, 'Conta conjunta');
    assert.equal(a.color, 123);
    assert.equal((await call('PATCH', `/shared/accounts/${acc}`, bia.token, { initialBalance: 1.5 })).status, 400);
    // Só o dono arquiva.
    assert.equal((await call('PATCH', `/shared/accounts/${acc}`, bia.token, { archived: true })).status, 403);
    assert.equal((await call('PATCH', `/shared/accounts/${acc}`, ana.token, { archived: true })).status, 204);
    a = (await state(bia)).accounts[0];
    assert.equal(a.archived, true);
    assert.equal((await call('PATCH', `/shared/accounts/${acc}`, ana.token, { archived: false })).status, 204);
  });

  await t.test('sair e remover escondem a conta da parceira', async () => {
    // Dono não sai da própria conta.
    assert.equal((await call('DELETE', `/shared/accounts/${acc}/members/${ana.id}`, ana.token)).status, 400);
    // Parceira não remove o dono.
    assert.equal((await call('DELETE', `/shared/accounts/${acc}/members/${ana.id}`, bia.token)).status, 403);
    // Parceira sai.
    assert.equal((await call('DELETE', `/shared/accounts/${acc}/members/${bia.id}`, bia.token)).status, 204);
    let s = await state(bia);
    assert.equal(s.accounts.length, 0);
    assert.equal((await call('POST', `/shared/accounts/${acc}/entries`, bia.token, {
      type: 'income', amount: 1, date: '2026-12-01', description: 'a',
    })).status, 404);
    let a = (await state(ana)).accounts[0];
    assert.equal(a.members.length, 1);
    // Os lançamentos continuam com o dono.
    assert.equal(a.entries.length, 2);
    // Novo convite após sair, aceite e remoção pelo dono.
    assert.equal((await call('POST', `/shared/accounts/${acc}/members`, ana.token, { email: 'bia@x.com' })).status, 201);
    assert.equal((await call('POST', `/shared/accounts/${acc}/accept`, bia.token)).status, 204);
    assert.equal((await state(bia)).accounts.length, 1);
    assert.equal((await call('DELETE', `/shared/accounts/${acc}/members/${bia.id}`, ana.token)).status, 204);
    s = await state(bia);
    assert.equal(s.accounts.length, 0);
    assert.equal(s.accountInvites.length, 0);
    // Remover de novo: não há participante ativo/convidado.
    assert.equal((await call('DELETE', `/shared/accounts/${acc}/members/${bia.id}`, ana.token)).status, 404);
    // Convite pendente também pode ser cancelado pelo dono (revoked).
    assert.equal((await call('POST', `/shared/accounts/${acc}/members`, ana.token, { email: 'dani@x.com' })).status, 201);
    assert.equal((await state(dani)).accountInvites.length, 1);
    assert.equal((await call('DELETE', `/shared/accounts/${acc}/members/${dani.id}`, ana.token)).status, 204);
    assert.equal((await state(dani)).accountInvites.length, 0);
    a = (await state(ana)).accounts[0];
    assert.deepEqual(a.members.map((m) => m.userId), [ana.id]);
  });

  await t.test('state de quem tem grupos continua igual (mais os campos novos)', async () => {
    const g = await call('POST', '/shared/groups', dani.token, { name: 'Casa', kind: 'household' });
    assert.equal(g.status, 201);
    const s = await state(dani);
    assert.deepEqual(Object.keys(s), ['userId', 'invites', 'groups', 'accounts', 'accountInvites']);
    assert.equal(s.groups.length, 1);
    assert.equal(s.groups[0].name, 'Casa');
    assert.equal(s.groups[0].categories.length, 10);
    assert.deepEqual(s.accounts, []);
    // Com grupo e conta ao mesmo tempo.
    assert.equal((await call('POST', '/shared/groups', ana.token, { name: 'Viagem', kind: 'other' })).status, 201);
    const sa = await state(ana);
    assert.equal(sa.groups.length, 1);
    assert.equal(sa.accounts.length, 1);
    assert.equal(sa.accounts[0].id, acc);
  });
});
