// Telefone de contato do usuário.
//
// Guardado só com dígitos e DDI (ex.: 5547999991234). Obrigatório nos
// cadastros novos; contas antigas podem ficar sem ele (null = nunca
// informado, '' = apagado de propósito).
//
// Confirmação: `phone_verified` guarda o número que foi confirmado (como
// `email_verified`). Mudou o telefone, deixa de valer sozinho. Hoje o número
// só fica confirmado quando a própria pessoa já fala com o bot por esse
// WhatsApp (código VINCULAR ou cadastro pelo convite). O envio de um código
// de confirmação pelo WhatsApp entra em `requestConfirmation` quando for
// ligado.

const { normalizePhone, formatPhone } = require('./whatsapp/invites');
const { phoneKey } = require('./whatsapp/ledger');

class PhoneError extends Error {
  constructor(message) {
    super(message);
    this.status = 400;
  }
}

/**
 * Lê o telefone vindo do app. `undefined` = não mexer (cliente antigo);
 * '' = sem telefone (só aceito quando não é obrigatório).
 */
function parsePhone(raw, { required = false } = {}) {
  const s = raw === undefined || raw === null ? null : String(raw).trim();
  if (!s) {
    if (required) throw new PhoneError('Informe o telefone de contato');
    return s === null ? undefined : '';
  }
  const d = normalizePhone(s);
  if (!d) {
    throw new PhoneError('Telefone inválido. Use DDD + número, ex.: (47) 99999-1234');
  }
  return d;
}

/**
 * Número do WhatsApp (wa_id) como telefone: a Meta às vezes manda celular
 * brasileiro sem o 9 (55 47 9918-9293); devolve com ele.
 */
function phoneFromWaId(waId) {
  const d = String(waId ?? '').replace(/\D/g, '');
  if (d.length === 12 && d.startsWith('55') && /[6-9]/.test(d[4])) {
    return `${d.slice(0, 4)}9${d.slice(4)}`;
  }
  return d;
}

/// none (sem telefone) | pending (não confirmado) | verified.
function phoneStatus(row) {
  if (!row?.phone) return 'none';
  return row.phone_verified && phoneKey(row.phone_verified) === phoneKey(row.phone)
    ? 'verified'
    : 'pending';
}

/// Campos do telefone na resposta da API (ver toUser em app.js).
function phoneFields(row) {
  const status = phoneStatus(row);
  return {
    phone: row.phone || null,
    phoneLabel: row.phone ? formatPhone(row.phone) : null,
    phoneStatus: status,
    phoneVerified: status === 'verified',
  };
}

/**
 * Confere o WhatsApp ligado ao bot pela conta `userId`: se for o mesmo
 * número do telefone de contato, ele fica confirmado; quem ainda não tinha
 * telefone (contas antigas) recebe esse número já confirmado.
 */
async function syncFromWhatsApp(db, userId) {
  const { rows } = await db.query(
    `select u.phone, u.phone_verified, l.wa_id
       from users u join whatsapp_links l on l.user_id = u.id
      where u.id = $1`,
    [userId],
  );
  const r = rows[0];
  if (!r) return false;
  const wa = phoneFromWaId(r.wa_id);
  if (r.phone === null || r.phone === undefined) {
    await db.query(
      `update users set phone = $2, phone_verified = $2, phone_verified_at = now() where id = $1`,
      [userId, wa],
    );
    return true;
  }
  if (r.phone && phoneKey(r.phone) === phoneKey(wa) && phoneStatus(r) !== 'verified') {
    await db.query(
      `update users set phone_verified = phone, phone_verified_at = now() where id = $1`,
      [userId],
    );
    return true;
  }
  return false;
}

/// Contas antigas ligadas ao bot ganham o telefone (roda ao iniciar).
async function backfillFromWhatsApp(db) {
  const { rows } = await db.query(
    `select u.id from users u join whatsapp_links l on l.user_id = u.id where u.phone is null`,
  );
  for (const r of rows) await syncFromWhatsApp(db, r.id);
  return rows.length;
}

/**
 * Ponto de extensão da confirmação pelo WhatsApp (ainda desligada): mandar
 * um código para o número e, ao receber a resposta, gravar
 * `phone_verified = phone`. Por enquanto só informa a situação.
 */
async function requestConfirmation(db, userId) {
  const { rows } = await db.query('select phone, phone_verified from users where id = $1', [userId]);
  return { available: false, status: phoneStatus(rows[0]) };
}

module.exports = {
  parsePhone,
  phoneFromWaId,
  phoneStatus,
  phoneFields,
  syncFromWhatsApp,
  backfillFromWhatsApp,
  requestConfirmation,
  PhoneError,
};
