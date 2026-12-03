const test = require('node:test');
const assert = require('node:assert/strict');
const { participants, formatSplit, parseSplit, splitHint } = require('../whatsapp/split');

const names = { me: 'Ivo Alexandre', ana: 'Ana Paula', bia: 'Bia Souza' };
const two = participants('me', [{ userId: 'me', bp: 6000 }, { userId: 'ana', bp: 4000 }], { me: names.me, ana: names.ana });
const three = participants('me', [{ userId: 'ana', bp: 5000 }, { userId: 'me', bp: 5000 }], names);
const bps = (r) => r.shares.map((s) => s.bp);

test('participantes: você primeiro, membros sem % entram com 0', () => {
  assert.deepEqual(three.map((p) => [p.name, p.bp]), [['Você', 5000], ['Ana', 5000], ['Bia', 0]]);
});

test('formata percentual e valor de cada um', () => {
  const s = formatSplit(10000, two);
  assert.match(s, /1\. Você · 60% · R\$\s?60,00/);
  assert.match(s, /2\. Ana · 40% · R\$\s?40,00/);
  assert.match(splitHint(two), /Ana 30/);
});

test('números na ordem', () => {
  assert.deepEqual(bps(parseSplit('70 30', two)), [7000, 3000]);
  assert.deepEqual(bps(parseSplit('70/30', two)), [7000, 3000]);
  assert.deepEqual(bps(parseSplit('70% 30%', two)), [7000, 3000]);
  assert.deepEqual(bps(parseSplit('70,30', two)), [7000, 3000]);
  assert.deepEqual(bps(parseSplit('70 e 30', two)), [7000, 3000]);
  assert.deepEqual(bps(parseSplit('80', two)), [8000, 2000]);
  assert.deepEqual(bps(parseSplit('33,33 33,33 33,34', three)), [3333, 3333, 3334]);
  assert.deepEqual(bps(parseSplit('50 25', three)), [5000, 2500, 2500]);
  assert.match(parseSplit('70 40', two).error, /100%/);
  assert.match(parseSplit('10 10 10 10', three).error, /3 pessoas/);
});

test('por nome: os outros dividem o resto', () => {
  assert.deepEqual(bps(parseSplit('Ana 30', two)), [7000, 3000]);
  assert.deepEqual(bps(parseSplit('eu 40 e Ana 60', two)), [4000, 6000]);
  assert.deepEqual(bps(parseSplit('Bia 20', three)), [4000, 4000, 2000]);
  assert.deepEqual(bps(parseSplit('bia: 25%, você 25', three)), [2500, 5000, 2500]);
  assert.match(parseSplit('Ana 30 Caio 10', three).error, /Não achei "caio"/);
});

test('igual', () => {
  assert.deepEqual(bps(parseSplit('igual', two)), [5000, 5000]);
  assert.deepEqual(bps(parseSplit('meio a meio', two)), [5000, 5000]);
  assert.deepEqual(bps(parseSplit('igual', three)), [3334, 3333, 3333]);
});

test('texto que não é rateio segue o fluxo normal', () => {
  assert.equal(parseSplit('mercado 50', two), null);
  assert.equal(parseSplit('uber ontem', two), null);
  assert.equal(parseSplit('cancelar', two), null);
});

test('menu de toque: opções prontas para 2 pessoas', () => {
  const { splitMenu } = require('../whatsapp/split');
  const rows = splitMenu('d1', 10000, two);
  assert.ok(rows.length <= 10);
  assert.deepEqual(rows.map((r) => r.title), [
    'Meio a meio', 'Padrão do grupo', 'Você 70% · Ana 30%', 'Você 60% · Ana 40%',
    'Você 40% · Ana 60%', 'Você 30% · Ana 70%', 'Só eu pago', 'Só Ana paga',
  ]);
  assert.ok(rows.every((r) => r.title.length <= 24 && (r.description ?? '').length <= 72));
  assert.match(rows[0].description, /Você R\$\s?50,00 · Ana R\$\s?50,00/);
  assert.equal(rows[2].id, 'sv:d1:0:7000');
});

test('menu de toque: várias pessoas e % de uma pessoa', () => {
  const { splitMenu, percentMenu, setPerson } = require('../whatsapp/split');
  const rows = splitMenu('d1', 9000, three);
  assert.deepEqual(rows.map((r) => r.title), [
    'Dividir igual', 'Padrão do grupo', 'Só eu pago',
    'Mudar a minha parte', 'Mudar a parte de Ana', 'Mudar a parte de Bia',
  ]);
  assert.match(rows[0].description, /3 pessoas/);
  assert.equal(rows[5].id, 'sp:d1:2');
  const pcts = percentMenu('d1', 9000, three, 2);
  assert.equal(pcts.length, 10);
  assert.equal(pcts[0].title, '0% · fica de fora');
  assert.ok(pcts.some((r) => r.id === 'sv:d1:2:2000'));
  // Bia 20%: Você e Ana (50/50 antes) dividem os 80% restantes.
  assert.deepEqual(bps(setPerson(three, 2, 2000)), [4000, 4000, 2000]);
  // Só eu pago.
  assert.deepEqual(bps(setPerson(three, 0, 10000)), [10000, 0, 0]);
  assert.ok(setPerson(three, 7, 1000).error);
});

test('menu de toque: nome longo cabe no título', () => {
  const { splitMenu } = require('../whatsapp/split');
  const long = participants('me', [{ userId: 'me', bp: 5000 }, { userId: 'x', bp: 5000 }], { me: 'Eu', x: 'Maximiliano Silva' });
  assert.ok(splitMenu('d', 100, long).every((r) => r.title.length <= 24));
});
