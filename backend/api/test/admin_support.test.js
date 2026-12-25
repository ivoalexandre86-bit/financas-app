// Suporte do administrador (consulta só leitura e duplicadas) e junção de
// grupos. Exige PostgreSQL em TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');

const url = process.env.TEST_DATABASE_URL;

test('suporte do admin e junção de grupos', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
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
  const signup = async (name) => {
    const r = await call('POST', '/auth/register', null, {
      name, email: `${name.toLowerCase()}@x.com`, password: 'Senha1234', phone: '(47) 99999-0000',
    });
    return { token: r.body.token, id: r.body.user.id };
  };
  const adm = await signup('Admin');
  const ivo = await signup('Ivo');
  const eli = await signup('Eli');
  const state = async (u) => (await call('GET', '/shared/state', u.token)).body;

  // Dois grupos do Ivo com a Eli.
  const g1 = (await call('POST', '/shared/groups', ivo.token, { name: 'Casa', kind: 'household' })).body.id;
  const g2 = (await call('POST', '/shared/groups', ivo.token, { name: 'Casa', kind: 'household' })).body.id;
  for (const g of [g1, g2]) {
    assert.equal((await call('POST', `/shared/groups/${g}/members`, ivo.token, { email: 'eli@x.com' })).status, 201);
    assert.equal((await call('POST', `/shared/groups/${g}/accept`, eli.token)).status, 204);
  }
  let s = await state(ivo);
  const cat = (g, name) => s.groups.find((x) => x.id === g).categories.find((c) => c.name === name);
  const outras1 = cat(g1, 'Outras despesas');
  const outras2 = cat(g2, 'Outras despesas');
  for (const c of [outras1, outras2]) {
    assert.equal((await call('PATCH', `/shared/categories/${c.id}`, ivo.token, {
      percentages: { [ivo.id]: 5000, [eli.id]: 5000 },
    })).status < 300, true);
  }
  const post = (g, catId, description, total, date, sourceKey, source = 'manual') =>
    call('POST', '/shared/expenses', ivo.token, {
      groupId: g, categoryId: catId, description, total, date, source, sourceKey,
    });
  // Só no antigo: compra de cartão. Nos dois: condomínio de dezembro.
  const mercado = (await post(g1, outras1.id, 'Mercado', 7724, '2026-11-01', 'tx-m', 'card')).body.id;
  const condoOld = (await post(g1, outras1.id, 'Condomínio', 54500, '2026-12-03', 'r:old:2026-12-03')).body.id;
  const condoNew = (await post(g2, outras2.id, 'Condomínio', 54500, '2026-12-03', 'r:new:2026-12-03')).body.id;
  // Luz: nos dois, mas a do antigo já tem pagamento da Eli.
  const luzOld = (await post(g1, outras1.id, 'Celesc', 40200, '2026-12-03', 'r:l1:2026-12-03')).body.id;
  const luzNew = (await post(g2, outras2.id, 'Celesc', 40200, '2026-12-03', 'r:l2:2026-12-03')).body.id;
  // Água: mesmo nome e valor em datas diferentes podem ser duas despesas.
  const aguaOld = (await post(g1, outras1.id, 'Água', 9000, '2026-12-03', 'r:a1:2026-12-03')).body.id;
  const aguaNew = (await post(g2, outras2.id, 'Água', 9000, '2026-12-05', 'r:a2:2026-12-05')).body.id;
  assert.equal((await call('POST', `/shared/expenses/${luzOld}/payments`, eli.token, {
    amount: 100, date: '2026-12-06', note: 'Pix',
  })).status, 201);

  await t.test('admin: visão geral e duplicadas, com registro de acesso', async () => {
    // Só administrador.
    assert.equal((await call('GET', `/admin/users/${eli.id}/overview`, ivo.token)).status, 403);
    assert.equal((await call('GET', '/admin/users/nao-e-id/overview', adm.token)).status, 404);
    // Lançamentos da Eli: dois iguais no mesmo cartão e um em outro cartão.
    const tx = (id, cardId, date) => ({
      coll: 'transactions', id,
      data: { id, type: 'expense', amount: 3079, description: 'Queijo', date, cardId },
    });
    assert.equal((await call('POST', '/docs/batch', eli.token, { docs: [
      { coll: 'cards', id: 'c1', data: { id: 'c1', name: 'Infinity', bank: 'Santander' } },
      tx('t1', 'c1', '2026-12-09'), tx('t2', 'c1', '2026-12-10'), tx('t3', 'c2', '2026-12-09'),
    ] })).status < 300, true);
    const o = await call('GET', `/admin/users/${eli.id}/overview`, adm.token);
    assert.equal(o.status, 200);
    assert.equal(o.body.user.name, 'Eli');
    assert.deepEqual(o.body.cards.map((c) => c.name), ['Infinity']);
    assert.equal(o.body.groups.length, 2);
    assert.equal(o.body.groups[0].members.length, 2);
    assert.deepEqual(o.body.openFinance, []);
    const d = await call('GET', `/admin/users/${eli.id}/duplicates`, adm.token);
    assert.equal(d.status, 200);
    assert.equal(d.body.transactions.length, 1);
    assert.deepEqual([d.body.transactions[0].a.id, d.body.transactions[0].b.id].sort(), ['t1', 't2']);
    // Água, Condomínio e Celesc aparecem repetidos entre os grupos.
    assert.deepEqual(d.body.shared.map((x) => x.description).sort(), ['Celesc', 'Condomínio', 'Água']);
    const log = await call('GET', '/admin/access-log', adm.token);
    assert.deepEqual(log.body.log.map((l) => l.action).sort(), ['duplicates', 'overview']);
    assert.equal(log.body.log[0].user, 'Eli');
  });

  await t.test('junção: só o dono, tudo passa para o destino sem repetir', async () => {
    assert.equal((await call('POST', `/shared/groups/${g1}/merge`, eli.token, { into: g2 })).status, 403);
    assert.equal((await call('POST', `/shared/groups/${g1}/merge`, ivo.token, { into: g1 })).status, 400);
    const r = await call('POST', `/shared/groups/${g1}/merge`, ivo.token, { into: g2 });
    assert.equal(r.status, 200);
    assert.deepEqual(r.body, { into: g2, moved: 3, merged: 2 });
    s = await state(eli);
    const old = s.groups.find((x) => x.id === g1);
    assert.equal(old.archived, true);
    assert.equal(old.mergedInto, g2);
    assert.equal(old.mergeMap.categories[outras1.id], outras2.id);
    const dst = s.groups.find((x) => x.id === g2);
    const live = dst.expenses.filter((e) => !e.deletedAt);
    const ids = live.map((e) => e.id).sort();
    // Fica: mercado (movido), condomínio do destino, Celesc paga da origem e
    // as duas de água (datas diferentes nunca são apagadas).
    assert.deepEqual(ids, [mercado, condoNew, luzOld, aguaOld, aguaNew].sort());
    assert.equal(live.find((e) => e.id === mercado).categoryId, outras2.id);
    const luz = live.find((e) => e.id === luzOld);
    assert.equal(luz.payments.length, 1);
    assert.equal(luz.allocations.length > 0, true);
    assert.ok(!ids.includes(condoOld) && !ids.includes(luzNew));
    // Não junta de novo.
    assert.equal((await call('POST', `/shared/groups/${g1}/merge`, ivo.token, { into: g2 })).status, 400);
  });
});
