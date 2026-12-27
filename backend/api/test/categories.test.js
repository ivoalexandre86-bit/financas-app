// Categorias por usuário: cada um vê as próprias, as de quem divide a conta
// com ele e as que o administrador liberou para todos. Exige PostgreSQL em
// TEST_DATABASE_URL.

const test = require('node:test');
const assert = require('node:assert/strict');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');

const url = process.env.TEST_DATABASE_URL;
const cid = (n) => `cat_${String(n).padEnd(18, '0')}`;

test('categorias por usuário', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query(
    'drop table if exists global_categories, share_account_entries, share_account_members, share_accounts, user_invites, account_known_people, account_members, app_docs, users cascade',
  );
  await migrate(pool);
  const app = createApp({ pool, jwtSecret: 'x'.repeat(40), openSignup: true });
  const server = app.listen(0);
  t.after(async () => {
    server.close();
    await pool.query('delete from global_categories');
    await pool.end();
  });
  async function call(method, path, token, body) {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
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
  const cat = (id, name, extra = {}) => ({
    id, name, kind: 'expense', parentId: null, icon: 'other', color: 4280000000,
    createdAt: '2026-12-01T10:00:00.000', updatedAt: '2026-12-01T10:00:00.000', ...extra,
  });
  const push = (token, ...docs) => call('POST', '/docs/batch', token, { docs });
  const put = (token, c) => push(token, { coll: 'categories', id: c.id, data: c });
  const cats = async (token) => Object.fromEntries(
    (await call('GET', '/docs', token)).body.docs
      .filter((d) => d.coll === 'categories').map((d) => [d.id, d.data]));
  const signup = async (name, seed = true) => {
    const token = (await call('POST', '/auth/register', null, {
      name, email: `${name}@x.com`, password: 'Senha1234', phone: '(47) 99999-0000',
    })).body.token;
    if (seed) await put(token, cat('cat_transport', 'Transporte'));
    return token;
  };

  const admin = await signup('admin');
  const ze = await signup('ze');
  const maria = await signup('maria');
  const [A1, A2, Z1, Z2, G1, G2, G3] = ['a1', 'a2', 'z1', 'z2', 'g1', 'g2', 'g3'].map(cid);

  await t.test('o que um usuário cria não aparece para os outros, nem o do administrador', async () => {
    await put(admin, cat(A1, 'Barco'));
    await put(ze, cat(Z1, 'Pets'));
    assert.deepEqual(Object.keys(await cats(admin)).sort(), [A1, 'cat_transport'].sort());
    assert.deepEqual(Object.keys(await cats(ze)).sort(), ['cat_transport', Z1].sort());
    assert.deepEqual(Object.keys(await cats(maria)), ['cat_transport']);
  });

  await t.test('conta do casal: um vê as categorias do outro, e só eles', async () => {
    await put(admin, cat(A2, 'pets '));
    const acc = (await call('POST', '/shared/accounts', admin, {
      name: 'Casa', partnerEmail: 'ze@x.com',
    })).body;
    assert.equal((await cats(ze))[A1], undefined, 'convite pendente não mostra nada');
    assert.equal((await call('POST', `/shared/accounts/${acc.id}/accept`, ze)).status, 204);
    assert.equal((await cats(ze))[A1].name, 'Barco');
    // Mesmo nome dos dois lados: não duplica.
    assert.equal((await cats(ze))[A2], undefined);
    assert.equal((await cats(admin))[Z1], undefined);
    // Nova subcategoria numa principal de mesmo nome vai para a do outro.
    await put(ze, cat(Z2, 'Ração', { parentId: Z1 }));
    assert.equal((await cats(admin))[Z2].parentId, A2);
    // Renomear acompanha; quem muda a cópia fica com a sua versão.
    await put(admin, cat(A1, 'Lancha'));
    assert.equal((await cats(ze))[A1].name, 'Lancha');
    await put(ze, cat(A1, 'Barco da família'));
    await put(admin, cat(A1, 'Iate'));
    assert.equal((await cats(ze))[A1].name, 'Barco da família');
    // Excluída por um continua com o outro, e não volta para quem excluiu.
    await push(ze, { coll: 'categories', id: Z2, deleted: true });
    assert.equal((await cats(admin))[Z2].name, 'Ração');
    await put(admin, cat('cat_transport', 'Transporte'));
    assert.equal((await cats(ze))[Z2], undefined);
    assert.deepEqual(Object.keys(await cats(maria)), ['cat_transport']);
  });

  await t.test('administrador cria para todos', async () => {
    const pub = (token, c) => call('PUT', `/admin/categories/${c.id}`, token, { data: c });
    assert.equal((await pub(maria, cat(G1, 'Pedágio'))).status, 403);
    assert.equal((await pub(admin, cat(G1, 'Pedágio', { parentId: A1 }))).status, 400);
    assert.equal((await pub(admin, cat('cat_food', 'X'))).status, 400);
    assert.equal((await pub(admin, cat(G1, 'Pedágio', { parentId: 'cat_transport' }))).status, 204);
    assert.equal((await pub(admin, cat(G2, 'Doações', { global: true }))).status, 204);
    for (const u of [admin, ze, maria]) {
      const c = await cats(u);
      assert.equal(c[G1].parentId, 'cat_transport');
      assert.equal(c[G1].global, true);
      assert.equal(c[G2].name, 'Doações');
    }
    // O aplicativo regrava a mesma categoria: continua sendo de todos.
    await put(admin, cat(G2, 'Doações', { global: true, updatedAt: '2026-12-27T10:00:00.000' }));
    assert.equal((await cats(admin))[G2].global, true);
    await pub(admin, cat(G2, 'Doações e dízimo'));
    assert.equal((await cats(maria))[G2].name, 'Doações e dízimo');
  });

  await t.test('usuário novo recebe depois de criar as categorias padrão', async () => {
    const novo = await signup('novo', false);
    assert.deepEqual(await cats(novo), {});
    await put(novo, cat('cat_transport', 'Transporte'));
    assert.deepEqual(Object.keys(await cats(novo)).sort(), [G1, G2, 'cat_transport'].sort());
  });

  await t.test('deixar de ser de todos não some de quem já usa', async () => {
    const pub = (c) => call('PUT', `/admin/categories/${c.id}`, admin, { data: c });
    await push(maria, { coll: 'transactions', id: 't1', data: { id: 't1', categoryId: G2 } });
    await pub(cat(G3, 'Igreja', { parentId: G2 }));
    assert.equal((await call('DELETE', `/admin/categories/${G2}`, admin)).status, 409);
    assert.equal((await call('DELETE', `/admin/categories/${G3}`, admin)).status, 204);
    assert.equal((await cats(maria))[G3], undefined);
    assert.equal((await call('DELETE', `/admin/categories/${G2}`, maria)).status, 403);
    assert.equal((await call('DELETE', `/admin/categories/${G2}`, admin)).status, 204);
    const m = await cats(maria);
    assert.equal(m[G2].name, 'Doações e dízimo');
    assert.equal(m[G2].global, undefined);
    assert.ok((await cats(admin))[G2]);
    // Divide a conta do casal com o administrador: continua vendo.
    assert.ok((await cats(ze))[G2]);
  });

  await t.test('reiniciar a API não muda as categorias de ninguém', async () => {
    const before = [await cats(admin), await cats(ze), await cats(maria)];
    await migrate(pool);
    assert.deepEqual([await cats(admin), await cats(ze), await cats(maria)], before);
  });

  await t.test('acesso limitado: a categoria criada fica guardada na conta', async () => {
    await call('POST', '/account/members', maria, { email: 'bia@x.com', scope: { cards: ['c1'] } });
    const bia = await signup('bia');
    const inv = (await call('GET', '/account', bia)).body.invites[0];
    await call('POST', `/account/invites/${inv.id}/accept`, bia);
    const B1 = cid('b1');
    assert.equal((await put(bia, cat(B1, 'Escola'))).body.saved, 1);
    assert.equal((await put(bia, cat(B1, 'Colégio'))).body.saved, 1);
    assert.equal((await cats(maria))[B1].name, 'Colégio');
    assert.equal((await cats(bia))[B1].name, 'Colégio');
    // As do dono continuam protegidas.
    assert.equal((await put(bia, cat('cat_transport', 'X'))).body.saved, 0);
    assert.equal((await push(bia, { coll: 'categories', id: 'cat_transport', deleted: true })).body.saved, 0);
    assert.equal((await cats(ze))[B1], undefined);
  });
});
