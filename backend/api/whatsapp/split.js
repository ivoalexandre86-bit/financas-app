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
  const amounts = amountsOf(total, people);
  return people
    .map((p, i) => `${i + 1}. ${p.name} · ${pct(p.bp)} · ${brl(amounts[p.userId] ?? 0)}`)
    .join('\n');
}

/// Como mudar o rateio quando a pessoa escreveu algo que não fechou: o
/// caminho principal é tocar em "Mudar divisão" (sem digitar nada).
function splitHint(people) {
  if (people.length < 2) return 'Só você está neste grupo por enquanto: convide alguém pelo app para dividir.';
  return (
    'Para mudar, toque em *Mudar divisão* e escolha uma opção, sem precisar digitar. ' +
    `Se preferir escrever: *igual*, *${people[1].name} 30* ou os percentuais na ordem, ex.: *${typedExample(people)}*.`
  );
}

function typedExample(people) {
  if (people.length === 2) return '70 30';
  return equalSplit(people.length).map((bp) => Math.round(bp / 100)).join(' ');
}

/// Valor de cada um, em centavos, por userId.
function amountsOf(total, people) {
  return Object.fromEntries(allocate(total, people).map((a) => [a.userId, a.amount]));
}

/// Nome curto para caber nos títulos de 24 caracteres da lista.
const short = (name, max) => (name.length > max ? `${name.slice(0, max - 1)}.` : name);

/// "Padrão": o da categoria do grupo ou, em cartão com categorias
/// configuradas, a divisão escolhida para o cartão.
const defaultRow = (draftId, preset) =>
  preset
    ? { id: `sdef:${draftId}`, title: 'Padrão do cartão', description: 'Volta à divisão configurada no cartão' }
    : { id: `sdef:${draftId}`, title: 'Padrão do grupo', description: 'Volta ao rateio padrão da categoria' };

/// Opções de toque do botão "Mudar divisão" (lista do WhatsApp, até 10
/// linhas). Ids: `seq:` igual, `sdef:` padrão da categoria,
/// `sv:<draft>:<i>:<bp>` define o % da pessoa i (os outros dividem o resto)
/// e `sp:<draft>:<i>` abre a escolha de % da pessoa i.
function splitMenu(draftId, total, people, { preset = false } = {}) {
  const n = people.length;
  const rows = [];
  const eq = equalSplit(n);
  const eqAmounts = amountsOf(total, people.map((p, i) => ({ ...p, bp: eq[i] })));
  if (n === 2) {
    const [me, other] = people;
    const o = short(other.name, 9);
    rows.push({
      id: `seq:${draftId}`,
      title: 'Meio a meio',
      description: `Você ${brl(eqAmounts[me.userId])} · ${other.name} ${brl(eqAmounts[other.userId])}`,
    });
    rows.push(defaultRow(draftId, preset));
    for (const bp of [7000, 6000, 4000, 3000]) {
      const mine = Math.round((total * bp) / FULL);
      rows.push({
        id: `sv:${draftId}:0:${bp}`,
        title: `Você ${bp / 100}% · ${o} ${(FULL - bp) / 100}%`,
        description: `Você ${brl(mine)} · ${other.name} ${brl(total - mine)}`,
      });
    }
    rows.push({ id: `sv:${draftId}:0:${FULL}`, title: 'Só eu pago', description: `${other.name} fica de fora desta despesa` });
    rows.push({
      id: `sv:${draftId}:1:${FULL}`,
      title: short(`Só ${other.name} paga`, 24),
      description: 'Você fica de fora desta despesa',
    });
    return rows;
  }
  rows.push({
    id: `seq:${draftId}`,
    title: 'Dividir igual',
    description: `${n} pessoas · ${pct(eq[0])} cada (${brl(eqAmounts[people[0].userId])})`,
  });
  rows.push(defaultRow(draftId, preset));
  rows.push({ id: `sv:${draftId}:0:${FULL}`, title: 'Só eu pago', description: 'Os outros ficam de fora desta despesa' });
  const amounts = amountsOf(total, people);
  people.slice(0, 10 - rows.length).forEach((p, i) => {
    rows.push({
      id: `sp:${draftId}:${i}`,
      title: p.me ? 'Mudar a minha parte' : short(`Mudar a parte de ${p.name}`, 24),
      description: `Hoje ${pct(p.bp)} · ${brl(amounts[p.userId] ?? 0)}`,
    });
  });
  return rows;
}

const PRESETS = [0, 1000, 2000, 2500, 3000, 4000, 5000, 6000, 7500, FULL];

/// Opções de percentual para uma pessoa (com o valor em reais).
function percentMenu(draftId, total, people, index) {
  const who = people[index];
  return PRESETS.map((bp) => ({
    id: `sv:${draftId}:${index}:${bp}`,
    title: bp === 0 ? '0% · fica de fora' : `${pct(bp)} · ${brl(Math.round((total * bp) / FULL))}`,
    description:
      bp === FULL
        ? `Só ${who.me ? 'você paga' : `${who.name} paga`}`
        : bp === who.bp
          ? 'Como está hoje'
          : 'Os outros dividem o resto',
  }));
}

/// Define o percentual de uma pessoa; quem não foi citado divide o resto
/// na proporção que já tinha (ou igual, se ninguém tinha nada).
function setPerson(people, index, bp) {
  const who = people[index];
  if (!who || !(bp >= 0 && bp <= FULL)) return { error: 'Opção inválida. Toque em Mudar divisão de novo.' };
  return withFixed(people, { [who.userId]: bp });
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
  if (fixed > FULL) return { error: `A soma passou de 100% (deu ${pct(fixed)}).` };
  return withFixed(people, set);
}

/// Fixa os percentuais de `set` ({userId: bp}) e reparte o resto entre os
/// demais na proporção que já tinham.
function withFixed(people, set) {
  const fixed = Object.values(set).reduce((a, b) => a + b, 0);
  const rest = FULL - fixed;
  const others = people.filter((p) => !(p.userId in set));
  if (!others.length) return finish(people, people.map((p) => set[p.userId]));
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

module.exports = {
  participants, formatSplit, splitHint, parseSplit, equalSplit, pct,
  splitMenu, percentMenu, setPerson,
};
