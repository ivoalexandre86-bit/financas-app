// Recuperação de senha: a pessoa pede um código de 6 números por e-mail e o
// informa no app com a senha nova. O código (e não um link) serve igual na
// web, no Android e no iOS.
//
// Proteções:
// * a resposta do pedido é a mesma com ou sem conta (não revela cadastros);
// * o banco guarda só o HMAC do código, que vale 30 minutos e uma única vez;
// * 5 tentativas por código, 1 pedido por minuto e 5 por dia em cada conta,
//   contados no banco (valem mesmo depois de reiniciar o servidor);
// * trocar a senha encerra as sessões abertas (users.session_version).

const crypto = require('crypto');
const bcrypt = require('bcryptjs');

const CODE_MINUTES = 30;
const MAX_ATTEMPTS = 5;
const RESEND_SECONDS = 60;
const MAX_PER_DAY = 5;

const esc = (s) =>
  String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

function renderCodeEmail(name, code) {
  const first = String(name ?? '').trim().split(/\s+/)[0];
  const hello = first ? `Olá, ${first}!` : 'Olá!';
  const validity = `O código vale por ${CODE_MINUTES} minutos. Se não foi você que pediu, ignore esta mensagem: a sua senha continua a mesma.`;
  return {
    subject: 'Código para criar uma nova senha no Finanças',
    text: [
      hello,
      '',
      'Use este código no app para criar uma nova senha:',
      code,
      '',
      validity,
      'Não passe este código a ninguém.',
    ].join('\n'),
    html: `<p>${esc(hello)}</p>
<p>Use este código no app para criar uma nova senha:</p>
<p style="font-size:28px;font-weight:bold;letter-spacing:6px;color:#1b2a4a">${code}</p>
<p style="color:#777;font-size:12px">${esc(validity)} Não passe este código a ninguém.</p>`,
  };
}

/**
 * @param {{transport?: object|null, startSession: (user: object) => Promise<object>}} deps
 *   `startSession`: resposta de login (token + usuário) da conta.
 */
function mountPasswordReset(app, {
  pool, wrap, HttpError, jwtSecret, limit, normEmail, checkEmail, checkPassword,
  transport = null, startSession,
}) {
  // O transporte "log" não entrega nada: a pessoa ficaria esperando.
  const available = !!transport && transport.name !== 'log';

  const hashOf = (userId, code) =>
    crypto.createHmac('sha256', jwtSecret).update(`password-reset:${userId}:${code}`).digest('hex');

  /// Reserva o envio e devolve o código, ou null se passou do limite.
  async function issueCode(userId) {
    const code = String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
    const { rowCount } = await pool.query(
      `insert into password_resets as r (user_id, code_hash, expires_at)
       values ($1, $2, now() + make_interval(mins => $3))
       on conflict (user_id) do update set
         code_hash = excluded.code_hash, expires_at = excluded.expires_at,
         attempts = 0, sent_at = now(),
         day_start = case when r.day_start < now() - interval '1 day' then now() else r.day_start end,
         day_count = case when r.day_start < now() - interval '1 day' then 1 else r.day_count + 1 end
       where r.sent_at < now() - make_interval(secs => $4)
         and (r.day_count < $5 or r.day_start < now() - interval '1 day')`,
      [userId, hashOf(userId, code), CODE_MINUTES, RESEND_SECONDS, MAX_PER_DAY],
    );
    return rowCount ? code : null;
  }

  app.post('/auth/password/forgot', wrap(async (req, res) => {
    const email = normEmail(req.body?.email);
    checkEmail(email);
    if (!available) {
      throw new HttpError(409, 'A recuperação de senha por e-mail ainda não está ligada. Peça uma senha nova ao administrador.');
    }
    limit(`forgot|${req.ip}`);
    const { rows } = await pool.query('select id, name, email from users where email = $1', [email]);
    const user = rows[0];
    const code = user ? await issueCode(user.id) : null;
    if (code) {
      // Sem esperar o provedor: a demora revelaria que a conta existe.
      transport.send({ to: user.email, ...renderCodeEmail(user.name, code) })
        .catch((e) => console.error('E-mail de recuperação de senha:', e.message));
    }
    res.json({ ok: true, resendSeconds: RESEND_SECONDS });
  }));

  app.post('/auth/password/reset', wrap(async (req, res) => {
    const email = normEmail(req.body?.email);
    limit(`reset|${req.ip}|${email}`);
    checkPassword(req.body?.password);
    const code = String(req.body?.code ?? '').replace(/\D/g, '');
    const invalid = new HttpError(400, 'Código inválido ou vencido. Confira o e-mail ou peça outro código.');
    if (code.length !== 6) throw invalid;
    // Conta a tentativa antes de conferir: pedidos simultâneos não passam
    // do limite.
    const { rows } = await pool.query(
      `update password_resets r set attempts = attempts + 1
         from users u
        where u.email = $1 and r.user_id = u.id and r.code_hash is not null
          and r.expires_at > now() and r.attempts < $2
        returning r.user_id, r.code_hash`,
      [email, MAX_ATTEMPTS],
    );
    if (!rows.length) throw invalid;
    const { user_id: userId, code_hash: expected } = rows[0];
    const given = hashOf(userId, code);
    if (!crypto.timingSafeEqual(Buffer.from(given), Buffer.from(expected))) throw invalid;
    const passwordHash = await bcrypt.hash(String(req.body.password), 10);
    // Gasta o código e troca a senha num comando só (vale uma única vez).
    const done = await pool.query(
      `with used as (
         update password_resets set code_hash = null
          where user_id = $1 and code_hash = $2 returning user_id)
       update users u set password_hash = $3, session_version = session_version + 1
         from used where u.id = used.user_id returning u.*`,
      [userId, expected, passwordHash],
    );
    if (!done.rows.length) throw invalid;
    res.json(await startSession(done.rows[0]));
  }));
}

module.exports = { mountPasswordReset, renderCodeEmail };
