// Ivo: o assistente só mostra resposta com fonte e valores conferidos; o que
// não sabe vira dúvida para o administrador, que pode ensinar a resposta.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { Pool } = require('pg');
const { createApp, migrate } = require('../app');
const { plainQuestion } = require('../ai');
const { createIvo, review, checkAmounts, amountsIn, numbersIn, pastTurns } = require('../ivo');
const { build, TARGET } = require('../scripts/build-manual');

const url = process.env.TEST_DATABASE_URL;
const cents = (t) => amountsIn(t).map((a) => a.cents);
const input = (o) => ({ question: '', snapshot: '', history: [], lessons: [], topics: [], screens: [], ...o });
const raw = (o) => ({
  status: 'responde', sources: ['dados'], topic: null, calculations: [], answer: 'Ok.', ...o,
});

test('o manual do Ivo está igual ao web/manual.html (npm run manual)', () => {
  assert.equal(fs.readFileSync(TARGET, 'utf8'), build());
});

test('lê valores em reais e números', () => {
  assert.deepEqual(cents('Tem R$ 1.234,56 e -R$ 10,00, mais R$ 50.'), [123456, 1000, 5000]);
  assert.deepEqual(cents('Meta de R$ 1 milhão e R$ 2,5 mil; 300 reais'), [100000000, 250000, 30000]);
  assert.deepEqual(cents('Em 12 meses, 10% do total de 2027'), []);
  assert.deepEqual(numbersIn('juntar 1 milhão até 08/2027')[0], 100000000);
});

test('valor fora das fontes ou conta errada é recusado', () => {
  const known = [100000, 25000];
  assert.equal(checkAmounts('Sobram R$ 1.000,00.', [], known), null);
  assert.match(checkAmounts('Sobram R$ 900,00.', [], known), /900/);
  const calc = (operation, values, result) => ({ operation, values, result });
  assert.equal(checkAmounts('Sobram R$ 750,00.', [calc('subtrai', [1000, 250], 750)], known), null);
  assert.match(checkAmounts('R$ 760,00', [calc('subtrai', [1000, 250], 760)], known), /conta errada/);
  assert.match(checkAmounts('R$ 1.300,00', [calc('soma', [1000, 300], 1300)], known), /300/);
  // Conta em cadeia e valor arredondado.
  assert.equal(
    checkAmounts('Dá R$ 83,33 por mês, uns R$ 83.', [
      calc('soma', [1000, 0.0 + 250], 1250),
      calc('divide', [1250, 15], 83.33),
    ], known),
    null,
  );
  assert.match(checkAmounts('x', [calc('divide', [1000, 0], 0)], known), /conta errada/);
});

test('resposta precisa de fonte que existe', () => {
  assert.ok(review(raw({ sources: [] }), input()).problem);
  assert.match(review(raw({ sources: ['tela-inventada'] }), input()).problem, /não existe/);
  assert.match(review(raw(), input()).problem, /dados/);
  assert.match(review(raw({ sources: ['aprendida:1'] }), input()).problem, /não existe/);
  const ok = review(
    raw({ sources: ['projetos'], topic: 'projeto', answer: 'Abra o projeto.' }),
    input({ topics: [{ id: 'projeto', title: 'x' }] }),
  ).reply;
  assert.equal(ok.status, 'responde');
  assert.equal(ok.sources[0].anchor, 'projetos');
  assert.equal(ok.topic, 'projeto');
  assert.equal(review(raw({ sources: ['projetos'], topic: 'outro' }), input()).reply.topic, null);
});

test('mostrar na tela: só tela da lista e botão citado na fonte', () => {
  const screens = [{ id: 'projects', title: 'Planejamento › Projetos' }];
  const ask = (o, i = { screens }) =>
    review(raw({ sources: ['projetos'], screen: 'projects', buttons: [], ...o }), input(i)).reply;
  const ok = ask({ buttons: ['Investir no projeto', 'Botão mágico', 'Investir no projeto'] });
  assert.equal(ok.screen, 'projects');
  assert.deepEqual(ok.buttons, ['Investir no projeto']);
  assert.equal(ask({ screen: 'inventada', buttons: ['Investir no projeto'] }).screen, null);
  // App antigo não manda as telas; conceito não tem tela.
  assert.deepEqual(ask({ buttons: ['Investir no projeto'] }, {}).buttons, []);
  assert.equal(ask({ sources: ['conceito'] }).screen, null);
});

test('não sabe ou fora do assunto: o texto da IA não aparece', () => {
  for (const status of ['nao_sei', 'fora_do_assunto']) {
    const { reply } = review(raw({ status, answer: 'Vá em Menu › Mágica' }), input());
    assert.equal(reply.status, status);
    assert.doesNotMatch(reply.answer, /Mágica/);
  }
});

test('refaz uma vez a resposta recusada e depois admite que não sabe', async () => {
  const sent = [];
  let queue;
  const client = {
    messages: {
      create: async (p) => {
        sent.push(p);
        const r = queue.shift();
        return { stop_reason: r.stop ?? 'end_turn', content: [{ type: 'text', text: JSON.stringify(r) }] };
      },
    },
  };
  const logs = [];
  const ask = createIvo({ client, model: 'claude-haiku-5-5', log: (l) => logs.push(l) });
  const q = { question: 'Quanto tenho?', snapshot: 'Saldo total: R$ 500,00' };

  queue = [raw({ answer: 'R$ 700,00' }), raw({ answer: 'R$ 500,00' })];
  assert.equal((await ask(q)).answer, 'R$ 500,00');
  assert.equal(sent.length, 2);
  assert.match(sent[1].messages.at(-1).content, /recusada na conferência/);
  assert.deepEqual(sent[0].system, sent[1].system);
  assert.doesNotMatch(logs.join('\n'), /700/);

  queue = [raw({ answer: 'R$ 700,00' }), raw({ answer: 'R$ 800,00' })];
  assert.equal((await ask(q)).status, 'nao_sei');
  // Recusa ou resposta cortada também não viram resposta.
  queue = [raw({ stop: 'refusal' }), raw({ stop: 'max_tokens' })];
  assert.equal((await ask(q)).status, 'nao_sei');
});

test('histórico alterna as falas e começa pela pessoa', () => {
  assert.deepEqual(
    pastTurns([{ role: 'assistant', text: 'a' }, { role: 'user', text: 'b' }, { role: 'user', text: 'c' }]),
    [{ role: 'user', content: 'b\n\nc' }, { role: 'assistant', content: 'Certo.' }],
  );
});

test('pergunta das versões antigas do app sai do texto de instruções', () => {
  assert.equal(plainQuestion('Você é o assistente de AJUDA do app. Pergunta: «Como saio?»'), 'Como saio?');
  assert.equal(plainQuestion('  Como saio? '), 'Como saio?');
});

test('dúvida registrada, ensinada e avisada', { skip: !url && 'TEST_DATABASE_URL não definido' }, async (t) => {
  const pool = new Pool({ connectionString: url });
  await pool.query('drop schema public cascade; create schema public');
  await migrate(pool);
  const asked = [];
  let reply = { status: 'nao_sei', answer: 'Não sei.', sources: [], topic: null };
  const ai = { ask: async (p) => { asked.push(p); if (reply instanceof Error) throw reply; return reply; } };
  const app = createApp({ pool, jwtSecret: 'x'.repeat(40), openSignup: true, ai });
  const server = app.listen(0);
  t.after(async () => { server.close(); await pool.end(); });
  async function call(method, path, token, body) {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
      method,
      headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: res.status, body: await res.json() };
  }
  const signup = async (name) =>
    (await call('POST', '/auth/register', '', {
      name, email: `${name}@ex.com`, password: 'Senha1234', phone: '(47) 99999-0000',
    })).body;
  const adm = await signup('admin');
  const ana = await signup('ana');
  const bia = await signup('bia');
  const used = async (u) =>
    (await pool.query('select calls from ai_usage where user_id = $1', [u.user.id])).rows[0]?.calls;

  let r = await call('POST', '/ai/ask', ana.token, { question: 'Como mudo a cor do gráfico?' });
  assert.equal(r.body.registered, true);
  assert.match(r.body.answer, /Registrei a sua dúvida/);
  assert.equal(await used(ana), 0, 'não gasta o limite do mês');
  // Repetida pela mesma pessoa não duplica; por outra, conta junto.
  await call('POST', '/ai/ask', ana.token, { question: 'como mudo a cor do grafico' });
  await call('POST', '/ai/ask', bia.token, { question: 'Como mudo a cor do gráfico' });
  r = await call('GET', '/admin/suggestions', adm.token);
  assert.equal(r.body.suggestions.length, 2);
  assert.deepEqual(r.body.suggestions.map((s) => [s.origin, s.kind, s.asks]), [
    ['ivo', 'duvida', 2], ['ivo', 'duvida', 2],
  ]);

  const id = r.body.suggestions.find((s) => s.user.name === 'ana').id;
  const patch = (body) => call('PATCH', `/admin/suggestions/${id}`, adm.token, body);
  assert.equal((await patch({ teach: true, teachQuestion: 'x' })).status, 400);
  assert.equal((await patch({ teach: true, reply: 'x' })).status, 400);
  r = await patch({ status: 'feita', reply: 'Ainda não dá.', teach: true, teachQuestion: 'Como mudar a cor do gráfico?' });
  assert.equal(r.body.suggestion.teach, true);

  // As duas recebem a resposta, uma vez.
  for (const u of [ana, bia]) {
    r = await call('GET', '/ai/doubts', u.token);
    assert.equal(r.body.doubts.length, 1);
    assert.equal(r.body.doubts[0].answer, 'Ainda não dá.');
    // Outra pessoa não consegue marcar como vista.
    await call('POST', '/ai/doubts/seen', adm.token, { ids: [r.body.doubts[0].id] });
    assert.equal((await call('GET', '/ai/doubts', u.token)).body.doubts.length, 1);
    await call('POST', '/ai/doubts/seen', u.token, { ids: [r.body.doubts[0].id, 'x'] });
    assert.equal((await call('GET', '/ai/doubts', u.token)).body.doubts.length, 0);
  }

  // O Ivo passa a receber a resposta ensinada; resposta dada gasta o limite.
  reply = { status: 'responde', answer: 'Ainda não dá.', sources: [], topic: null };
  r = await call('POST', '/ai/ask', bia.token, { question: 'E a cor?', topics: [{ id: 'a', title: 'A' }, 3], screens: [{ id: 's', title: 'S' }] });
  assert.equal(r.body.registered, false);
  assert.deepEqual(asked.at(-1).lessons, [{ question: 'Como mudar a cor do gráfico?', answer: 'Ainda não dá.' }]);
  assert.deepEqual(asked.at(-1).topics, [{ id: 'a', title: 'A' }]);
  assert.deepEqual(asked.at(-1).screens, [{ id: 's', title: 'S' }]);
  assert.equal(await used(bia), 1);

  // Falha da IA não gasta o limite; apagar a resposta desfaz o ensino.
  reply = new Error('fora do ar');
  assert.equal((await call('POST', '/ai/ask', bia.token, { question: 'Oi?' })).status, 500);
  assert.equal(await used(bia), 1);
  r = await patch({ reply: '' });
  assert.equal(r.body.suggestion.teach, false);
  reply = { status: 'responde', answer: 'Oi', sources: [], topic: null };
  await call('POST', '/ai/ask', bia.token, { question: 'Oi?' });
  assert.deepEqual(asked.at(-1).lessons, []);

  // Sugestão comum não vira resposta do Ivo.
  r = await call('POST', '/suggestions', ana.token, { message: 'Tela trava', kind: 'problema' });
  r = await call('PATCH', `/admin/suggestions/${r.body.suggestion.id}`, adm.token, {
    reply: 'Ok', teach: true, teachQuestion: 'q',
  });
  assert.equal(r.body.suggestion.teach, false);
});
