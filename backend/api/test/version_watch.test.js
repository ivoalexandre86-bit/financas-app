// Testa a rotina de versão sem banco: pool falso (registra as queries) e fetch
// stubado para o build-id.txt.

const test = require('node:test');
const assert = require('node:assert/strict');
const { createVersionWatch } = require('../version_watch');

function fakePool(rows = []) {
  const calls = [];
  return {
    calls,
    query: async (sql, params) => {
      calls.push({ sql, params });
      return { rows, rowCount: rows.length };
    },
  };
}

function stubFetch(body, { ok = true, status = 200 } = {}) {
  const prev = global.fetch;
  global.fetch = async () => ({ ok, status, text: async () => body });
  return () => {
    global.fetch = prev;
  };
}

test('version_watch', async (t) => {
  await t.test('record ignora build vazio', async () => {
    const pool = fakePool();
    const vw = createVersionWatch({ pool, log: () => {} });
    await vw.record('u1', '   ', 'web');
    assert.equal(pool.calls.length, 0);
  });

  await t.test('record grava build e plataforma (web por padrão)', async () => {
    const pool = fakePool();
    const vw = createVersionWatch({ pool, log: () => {} });
    await vw.record('u1', ' 6fe738a ', null);
    assert.equal(pool.calls.length, 1);
    assert.deepEqual(pool.calls[0].params, ['u1', 'web', '6fe738a']);
    assert.match(pool.calls[0].sql, /insert into app_clients/);
  });

  await t.test('record trunca build e plataforma longos', async () => {
    const pool = fakePool();
    const vw = createVersionWatch({ pool, log: () => {} });
    await vw.record('u1', 'x'.repeat(60), 'y'.repeat(60));
    const [, platform, build] = pool.calls[0].params;
    assert.equal(build.length, 40);
    assert.equal(platform.length, 20);
  });

  await t.test('interruptor force: começa desligado, liga e desliga', () => {
    const vw = createVersionWatch({ pool: fakePool(), log: () => {} });
    assert.equal(vw.isForce(), false);
    assert.equal(vw.setForce(true), true);
    assert.equal(vw.isForce(), true);
    // Só liga com booleano true (não com valores "verdadeiros" quaisquer).
    assert.equal(vw.setForce('sim'), false);
    assert.equal(vw.isForce(), false);
  });

  await t.test('record remove quebras de linha e controle do header', async () => {
    const pool = fakePool();
    const vw = createVersionWatch({ pool, log: () => {} });
    await vw.record('u1', '1\n• admin — web HACKED', 'we b\r\nX');
    const [, platform, build] = pool.calls[0].params;
    assert.ok(!/[\s\r\n•—]/.test(build), `build sujo: ${JSON.stringify(build)}`);
    assert.ok(!/[\s\r\n]/.test(platform), `plataforma suja: ${JSON.stringify(platform)}`);
  });

  await t.test('record nunca lança, mesmo se o pool falhar', async () => {
    const pool = {
      query: async () => {
        throw new Error('db fora');
      },
    };
    const vw = createVersionWatch({ pool, log: () => {} });
    await vw.record('u1', '6fe738a', 'web'); // não deve lançar
  });

  await t.test('staleReport compara com o build publicado', async () => {
    const restore = stubFetch('6fe738a\n');
    try {
      const rows = [
        { user_id: 'u2', name: 'Robson', platform: 'web', build_id: 'bd1d91d' },
      ];
      const pool = fakePool(rows);
      const vw = createVersionWatch({
        pool,
        buildUrl: 'https://x/build-id.txt',
        log: () => {},
      });
      const out = await vw.staleReport({ days: 7 });
      assert.equal(out.current, '6fe738a');
      assert.deepEqual(out.stale, rows);
      // a query recebe o build atual e a janela de dias.
      const last = pool.calls.at(-1);
      assert.deepEqual(last.params, ['6fe738a', 7]);
      assert.match(last.sql, /build_id <> \$1/);
    } finally {
      restore();
    }
  });

  await t.test('runOnce avisa quando há desatualizados', async () => {
    const restore = stubFetch('6fe738a');
    try {
      const rows = [
        { user_id: 'u2', name: 'Robson', platform: 'web', build_id: 'bd1d91d' },
      ];
      let notified = null;
      const vw = createVersionWatch({
        pool: fakePool(rows),
        buildUrl: 'https://x/build-id.txt',
        notify: (current, stale) => {
          notified = { current, stale };
        },
        log: () => {},
      });
      const out = await vw.runOnce();
      assert.equal(out.current, '6fe738a');
      assert.equal(out.stale.length, 1);
      assert.equal(notified.current, '6fe738a');
      assert.equal(notified.stale[0].name, 'Robson');
    } finally {
      restore();
    }
  });

  await t.test('runOnce não avisa quando todos estão atualizados', async () => {
    const restore = stubFetch('6fe738a');
    try {
      let notified = false;
      const vw = createVersionWatch({
        pool: fakePool([]),
        buildUrl: 'https://x/build-id.txt',
        notify: () => {
          notified = true;
        },
        log: () => {},
      });
      const out = await vw.runOnce();
      assert.equal(out.stale.length, 0);
      assert.equal(notified, false);
    } finally {
      restore();
    }
  });

  await t.test('runOnce não lança se o build-id.txt falhar', async () => {
    const restore = stubFetch('', { ok: false, status: 503 });
    try {
      const vw = createVersionWatch({
        pool: fakePool([]),
        buildUrl: 'https://x/build-id.txt',
        log: () => {},
      });
      const out = await vw.runOnce();
      assert.equal(out, null);
    } finally {
      restore();
    }
  });
});
