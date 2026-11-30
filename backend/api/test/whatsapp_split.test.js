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
