// A web chama a API de outra origem: todo método usado por uma rota precisa
// estar liberado no CORS, senão o navegador bloqueia (não aparece no celular
// nem nos testes que chamam a API direto). Não precisa de banco.

const test = require('node:test');
const assert = require('node:assert/strict');
const { createApp } = require('../app');

test('CORS libera todos os métodos usados pelas rotas', async () => {
  const origin = 'https://ok.example';
  const app = createApp({
    pool: { query: async () => ({ rows: [], rowCount: 0 }) },
    jwtSecret: 'x'.repeat(40),
    allowedOrigins: [origin],
  });
  const used = new Set(
    app._router.stack
      .filter((l) => l.route)
      .flatMap((l) => Object.keys(l.route.methods))
      .filter((m) => m !== '_all')
      .map((m) => m.toUpperCase()),
  );
  assert.ok(used.has('PUT'));
  const server = app.listen(0);
  try {
    const { port } = server.address();
    const res = await fetch(`http://127.0.0.1:${port}/shared/groups/x/cards`, {
      method: 'OPTIONS',
      headers: { origin, 'access-control-request-method': 'PUT' },
    });
    const allowed = res.headers.get('access-control-allow-methods').split(',');
    assert.equal(res.headers.get('access-control-allow-origin'), origin);
    for (const m of used) assert.ok(allowed.includes(m), `${m} bloqueado no CORS`);
  } finally {
    server.close();
  }
});
