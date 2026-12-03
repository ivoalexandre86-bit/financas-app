// Cadastro de estabelecimentos (coleção `establishments` em app_docs, mesmo
// formato do app em lib/domain/models/establishment.dart): cada loja lida de
// uma nota fiscal, cupom ou áudio fica ligada a uma categoria, e as próximas
// compras nela já entram classificadas, no app e no WhatsApp.
//
// Também lê a chave de acesso da NFC-e / CF-e SAT (44 dígitos), que traz o
// CNPJ do emitente sem depender da IA.

const crypto = require('crypto');

const digits = (s) => String(s ?? '').replace(/\D/g, '');

/** CNPJ com os dígitos verificadores certos (só dígitos), ou null. */
function validCnpj(raw) {
  const d = digits(raw);
  if (d.length !== 14 || /^(\d)\1+$/.test(d)) return null;
  const dv = (base) => {
    let sum = 0;
    let w = base.length - 7;
    for (const ch of base) {
      sum += Number(ch) * w;
      w = w === 2 ? 9 : w - 1;
    }
    const r = sum % 11;
    return r < 2 ? 0 : 11 - r;
  };
  const d1 = dv(d.slice(0, 12));
  const d2 = dv(d.slice(0, 12) + d1);
  return d.endsWith(`${d1}${d2}`) ? d : null;
}

/** "12.345.678/0001-95". */
function formatCnpj(d) {
  const s = digits(d);
  if (s.length !== 14) return s;
  return `${s.slice(0, 2)}.${s.slice(2, 5)}.${s.slice(5, 8)}/${s.slice(8, 12)}-${s.slice(12)}`;
}

/** Dígito verificador (módulo 11, pesos 2..9) da chave de acesso. */
function keyDv(base) {
  let sum = 0;
  let w = 2;
  for (let i = base.length - 1; i >= 0; i--) {
    sum += Number(base[i]) * w;
    w = w === 9 ? 2 : w + 1;
  }
  const r = sum % 11;
  return r < 2 ? 0 : 11 - r;
}

/**
 * Chave de acesso válida (44 dígitos) e o que dá para tirar dela: CNPJ do
 * emitente, mês de emissão e modelo (65 = NFC-e, 59 = CF-e SAT, 55 = NF-e).
 */
function parseAccessKey(raw) {
  const d = digits(raw);
  if (d.length !== 44) return null;
  if (keyDv(d.slice(0, 43)) !== Number(d[43])) return null;
  const yy = Number(d.slice(2, 4));
  const mm = Number(d.slice(4, 6));
  if (mm < 1 || mm > 12) return null;
  return {
    key: d,
    uf: d.slice(0, 2),
    month: `20${String(yy).padStart(2, '0')}-${String(mm).padStart(2, '0')}`,
    cnpj: validCnpj(d.slice(6, 20)),
    model: d.slice(20, 22),
  };
}

/**
 * Procura uma chave de acesso num texto: o link do QR Code da NFC-e
 * (`?p=<chave>|2|1|...` ou `chNFe=<chave>`) ou os 44 dígitos impressos,
 * que costumam vir em grupos de 4.
 */
function findAccessKey(text) {
  const s = String(text ?? '');
  if (!s) return null;
  const candidates = [];
  const p = /[?&](?:p|chNFe|chave)=([0-9 ]{44,60})/i.exec(s);
  if (p) candidates.push(p[1]);
  for (const m of s.matchAll(/\d[\d .-]{42,70}\d/g)) candidates.push(m[0]);
  for (const c of candidates) {
    const d = digits(c);
    for (let i = 0; i + 44 <= d.length; i++) {
      const k = parseAccessKey(d.slice(i, i + 44));
      if (k) return k;
    }
  }
  return null;
}

/** Nome comparável: sem acento, minúsculo, sem pontuação e sufixos (LTDA…). */
function normalizeName(s) {
  return String(s ?? '')
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9 ]+/g, ' ')
    .replace(/\b(ltda|me|epp|eireli|s ?a|sa|cia|comercio|com)\b/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/** Estabelecimentos do usuário (docs da coleção, já sem os excluídos). */
function establishmentsOf(docs) {
  return docs
    .filter((d) => d.coll === 'establishments' && d.data && d.data.id)
    .map((d) => ({
      id: d.data.id,
      name: String(d.data.name ?? ''),
      cnpj: validCnpj(d.data.cnpj),
      aliases: Array.isArray(d.data.aliases) ? d.data.aliases.map(String) : [],
      categoryId: typeof d.data.categoryId === 'string' ? d.data.categoryId : null,
      useCnpjRoot: d.data.useCnpjRoot !== false,
    }));
}

/**
 * Estabelecimento do cadastro para o CNPJ e/ou nome lidos: CNPJ igual;
 * depois mesma empresa (raiz do CNPJ, 8 dígitos, outra filial); depois o
 * nome (ou um apelido) igual. Retorna `{est, by}` ou null.
 */
function matchEstablishment(list, { cnpj, name }) {
  if (!Array.isArray(list) || !list.length) return null;
  const c = validCnpj(cnpj);
  if (c) {
    const exact = list.find((e) => e.cnpj === c);
    if (exact) return { est: exact, by: 'cnpj' };
    const root = list.find((e) => e.cnpj && e.useCnpjRoot && e.cnpj.slice(0, 8) === c.slice(0, 8));
    if (root) return { est: root, by: 'root' };
  }
  const n = normalizeName(name);
  if (n.length >= 3) {
    const byName = list.find(
      (e) => normalizeName(e.name) === n || e.aliases.some((a) => normalizeName(a) === n),
    );
    if (byName) return { est: byName, by: 'name' };
  }
  return null;
}

/// Mesmo formato de `newId` do app.
function newId(prefix) {
  const ts = (BigInt(Date.now()) * 1000n).toString(36);
  let rnd = '';
  for (const b of crypto.randomBytes(8)) rnd += (b % 36).toString(36);
  return `${prefix}${ts}${rnd}`;
}

/// "SUPERMERCADO BOA VISTA LTDA" → "Supermercado Boa Vista Ltda".
function titleCase(s) {
  const t = String(s ?? '').trim().replace(/\s+/g, ' ');
  if (!t || t !== t.toUpperCase()) return t;
  return t.toLowerCase().replace(/(^|[\s/-])(\p{L})/gu, (m, a, b) => a + b.toUpperCase());
}

/**
 * Documento de um estabelecimento novo, aprendido de um lançamento
 * confirmado (com categoria). Null se já existe ou não há o que guardar.
 */
function learnedEstablishment(list, merchant, categoryId, now = new Date()) {
  if (!merchant || !categoryId) return null;
  const cnpj = validCnpj(merchant.cnpj);
  const name = titleCase(merchant.name).slice(0, 80);
  if (!cnpj && normalizeName(name).length < 3) return null;
  if (merchant.establishmentId || matchEstablishment(list, { cnpj, name })) return null;
  const id = newId('est_');
  const ts = now.toISOString();
  return {
    coll: 'establishments',
    id,
    data: {
      id,
      name: name || formatCnpj(cnpj),
      cnpj,
      aliases: [],
      categoryId,
      useCnpjRoot: true,
      notes: '',
      source: 'whatsapp',
      createdAt: ts,
      updatedAt: ts,
    },
  };
}

module.exports = {
  validCnpj,
  formatCnpj,
  parseAccessKey,
  findAccessKey,
  normalizeName,
  establishmentsOf,
  matchEstablishment,
  learnedEstablishment,
  titleCase,
};
