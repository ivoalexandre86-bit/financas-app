// Rateio de uma despesa compartilhada no WhatsApp: monta a lista de quem
// participa, mostra percentual e valor de cada um e entende respostas
// simples para mudar os percentuais ("70 30", "Ana 70", "igual").
// Percentuais em pontos-base (10000 = 100%); valores em centavos.

const { allocate } = require('../shared/allocation');
const { brl } = require('./ledger');

const FULL = 10000;

/// Participantes na ordem mostrada: você primeiro, depois quem já tem
/// percentual na categoria e, por fim, os demais membros (com 0%).
/// `names`: {userId: nome} de quem está ativo ou convidado no grupo.
function participants(userId, shares, names) {
  const ids = [];
  const add = (id) => {
    if (id in names && !ids.includes(id)) ids.push(id);
  };
  add(userId);
  for (const s of shares) add(s.userId);
  for (const id of Object.keys(names)) add(id);
  const bp = Object.fromEntries(shares.map((s) => [s.userId, s.bp]));
  return ids.map((id) => ({
    userId: id,
    name: id === userId ? 'Você' : firstName(names[id]) || 'Participante',
    fullName: String(names[id] ?? ''),
    me: id === userId,
    bp: bp[id] ?? 0,
  }));
}

const pct = (bp) =>
  `${(bp / 100).toLocaleString('pt-BR', { maximumFractionDigits: 2 })}%`;

/// "1. Você · 60% · R$ 60,00" para cada participante.
function formatSplit(total, people) {
  const amounts = Object.fromEntries(
    allocate(total, people).map((a) => [a.userId, a.amount]),
  );
  return people
    .map((p, i) => `${i + 1}. ${p.name} · ${pct(p.bp)} · ${brl(amounts[p.userId] ?? 0)}`)
    .join('\n');
}

/// Exemplo de resposta para mudar o rateio, com os números do grupo.
function splitHint(people) {
  if (people.length < 2) return 'Só você está neste grupo por enquanto: convide alguém pelo app para dividir.';
  if (people.length === 2) {
    const other = people[1].name;
    return `Para mudar, responda com os percentuais na ordem, ex.: *70 30*, ou *${other} 30*, ou *igual*.`;
  }
  const eq = equalSplit(people.length).map((bp) => Math.round(bp / 100));
  return (
    `Para mudar, responda com os percentuais na ordem, ex.: *${eq.join(' ')}*, ` +
    `ou só quem muda, ex.: *${people[1].name} 30* (os outros dividem o resto), ou *igual*.`
  );
}

/// Divisão igual sem perder pontos-base (o resto vai para os primeiros).
function equalSplit(n) {
  const base = Math.floor(FULL / n);
  return Array.from({ length: n }, (_, i) => base + (i < FULL - base * n ? 1 : 0));
}

const strip = (s) =>
  String(s ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .trim();

const firstName = (name) => String(name ?? '').trim().split(/\s+/)[0] || '';

const toBp = (raw) => Math.round(Number(String(raw).replace(',', '.')) * 100);

const ME = ['eu', 'voce', 'mim', 'meu', 'minha', 'minha parte'];

/// Entende uma resposta que muda o rateio. Devolve `null` quando o texto não
/// parece um rateio (segue o fluxo normal), `{error}` quando parece mas não
/// fecha, ou `{shares: [{userId, bp}]}` na ordem de `people`.
function parseSplit(text, people) {
  const t = strip(text).replace(/\s+/g, ' ');
  if (!t || !people.length) return null;
  const n = people.length;

  if (/^(dividir |divide |rateio |tudo )?(igual|iguais|igualmente|meio a meio|em partes iguais)$/.test(t)) {
    return finish(people, equalSplit(n));
  }

  // Só números: "70 30", "70/30", "70% 30%", "33,3 33,3 33,4".
  if (/^[\d\s.,%/;|+-]+$/.test(t.replace(/\be\b/g, ' ')) && /\d/.test(t)) {
    let nums;
    const pair = t.match(/^(\d{1,3}),(\d{1,3})$/);
    if (pair && Number(pair[1]) + Number(pair[2]) === 100) nums = [pair[1], pair[2]];
    else nums = t.match(/\d+(?:[.,]\d{1,2})?/g) ?? [];
    const bps = nums.map(toBp);
    if (bps.some((b) => b > FULL)) return { error: 'Cada percentual vai de 0 a 100.' };
    if (bps.length === n) return finish(people, bps);
    if (bps.length === n - 1) {
      const rest = FULL - bps.reduce((a, b) => a + b, 0);
      if (rest < 0) return { error: `A soma passou de 100% (deu ${pct(FULL - rest)}).` };
      return finish(people, [...bps, rest]);
    }
    return {
      error:
        `São ${n} pessoas no rateio: mande ${n} percentuais na ordem da lista ` +
        `(ou ${n - 1}, e o último fica com o resto).`,
    };
  }

  // Por nome: "Ana 70", "eu 40 e Ana 60", "Bia: 25%, Caio 25".
  const pairs = [...t.matchAll(/([a-z][a-z ]*?)\s*[:=]?\s*(\d+(?:[.,]\d{1,2})?)\s*%?/g)];
  if (!pairs.length) return null;
  const leftover = pairs.reduce((s, m) => s.replace(m[0], ' '), t).replace(/[\s,;e]+/g, '');
  if (leftover) return null;
  const set = {};
  const unknown = [];
  for (const m of pairs) {
    const name = m[1].replace(/^(e|,)\s+/, '').trim();
    const who = findPerson(name, people);
    if (!who) unknown.push(name);
    else set[who.userId] = toBp(m[2]);
  }
  if (!Object.keys(set).length) return null;
  if (unknown.length) {
    return {
      error:
        `Não achei ${unknown.map((u) => `"${u}"`).join(', ')} neste grupo. ` +
        `Quem está no rateio: ${people.map((p) => p.name).join(', ')}.`,
    };
  }
  if (Object.values(set).some((b) => b > FULL)) return { error: 'Cada percentual vai de 0 a 100.' };
  const fixed = Object.values(set).reduce((a, b) => a + b, 0);
  const rest = FULL - fixed;
  if (rest < 0) return { error: `A soma passou de 100% (deu ${pct(fixed)}).` };
  const others = people.filter((p) => !(p.userId in set));
  if (!others.length) return finish(people, people.map((p) => set[p.userId]));
  // Quem não foi citado divide o resto na proporção que já tinha.
  const base = others.reduce((a, p) => a + p.bp, 0);
  const weights = others.map((p) => (base > 0 ? p.bp : 1));
  const wsum = weights.reduce((a, b) => a + b, 0);
  const parts = weights.map((w) => Math.floor((rest * w) / wsum));
  let left = rest - parts.reduce((a, b) => a + b, 0);
  for (let i = 0; left > 0; i = (i + 1) % parts.length, left--) parts[i]++;
  const byId = { ...set };
  others.forEach((p, i) => (byId[p.userId] = parts[i]));
  return finish(people, people.map((p) => byId[p.userId]));
}

function findPerson(name, people) {
  const n = strip(name);
  if (ME.includes(n)) return people.find((p) => p.me);
  const words = (p) => strip(p.fullName || p.name).split(/\s+/);
  return (
    people.find((p) => !p.me && strip(p.name) === n) ??
    people.find((p) => !p.me && words(p).join(' ').startsWith(n)) ??
    people.find((p) => !p.me && words(p).some((w) => w.startsWith(n)))
  );
}

/// Confere a soma (tolera arredondamento de até 0,05%: vai para o maior).
function finish(people, bps) {
  const sum = bps.reduce((a, b) => a + b, 0);
  const diff = FULL - sum;
  if (diff !== 0) {
    if (Math.abs(diff) > 5) {
      return { error: `A soma dos percentuais precisa dar 100% (deu ${pct(sum)}).` };
    }
    const i = bps.indexOf(Math.max(...bps));
    bps = bps.map((b, j) => (j === i ? b + diff : b));
  }
  if (!bps.some((b) => b > 0)) return { error: 'Alguém precisa ficar com a despesa.' };
  return { shares: people.map((p, i) => ({ userId: p.userId, bp: bps[i] })) };
}

module.exports = { participants, formatSplit, splitHint, parseSplit, equalSplit, pct };
