// Finanças · API: login (e-mail + senha, token JWT), gestão de usuários pelo
// administrador e sincronização dos dados do app (documentos JSON por
// usuário). Cada usuário só acessa os próprios dados.

const fs = require('fs');
const path = require('path');
const express = require('express');
const cors = require('cors');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { createOpenFinance, mountOpenFinance } = require('./openfinance');
const { mountWhatsApp } = require('./whatsapp/routes');
const { mountShared } = require('./shared/routes');
const { mountJointAccounts } = require('./shared/accounts');
const { mountAi } = require('./ai');
const { accessOf, mountBilling } = require('./billing');
const { mountGrowth } = require('./growth');
const { mountUsage } = require('./usage');
const { mountAdminScreens } = require('./admin_screens');
const { mountAccount, attachAccount, accountOf } = require('./account');
const { mountEmail } = require('./email/routes');
const { mountPasswordReset } = require('./password_reset');
const { mountSuggestions } = require('./suggestions');
const { mountAdminSupport } = require('./admin_support');
const { mountCategories, syncAround, syncAllCategories } = require('./categories');
const { createVersionWatch } = require('./version_watch');
const {
  parsePhone, phoneFields, syncFromWhatsApp, backfillFromWhatsApp, requestConfirmation, PhoneError,
} = require('./phone');

const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const TOKEN_DAYS = 30;
const MAX_BATCH = 1000;

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

const normEmail = (e) => String(e ?? '').trim().toLowerCase();

function checkEmail(email) {
  if (!EMAIL_RE.test(email)) throw new HttpError(400, 'E-mail inválido');
}

function checkPassword(p) {
  p = String(p ?? '');
  if (p.length < 8) {
    throw new HttpError(400, 'A senha deve ter ao menos 8 caracteres');
  }
  if (!/[A-Za-z]/.test(p) || !/\d/.test(p)) {
    throw new HttpError(400, 'Use letras e números');
  }
}

function checkName(n) {
  if (!String(n ?? '').trim()) throw new HttpError(400, 'Informe o nome');
}

const userFields = (r) => ({
  id: r.id,
  name: r.name,
  email: r.email,
  isAdmin: r.is_admin,
  access: accessOf(r),
  // Conta de outra pessoa em que o usuário entrou (null = a própria).
  account: accountOf(r),
  pendingInvites: r.pending_invites ?? 0,
  emailVerified: !!r.email_verified && r.email_verified === r.email,
  // Telefone de contato: phone, phoneLabel, phoneStatus, phoneVerified.
  ...phoneFields(r),
});

/// Limita tentativas de login por IP + e-mail (proteção contra força bruta).
function loginLimiter({ max = 10, windowMs = 15 * 60 * 1000 } = {}) {
  const hits = new Map();
  return (key) => {
    const now = Date.now();
    const h = hits.get(key);
    if (!h || now - h.start > windowMs) {
      hits.set(key, { start: now, count: 1 });
      return;
    }
    h.count++;
    if (h.count > max) {
      throw new HttpError(429, 'Muitas tentativas. Tente de novo em alguns minutos.');
    }
  };
}

/**
 * @param {{pool: import('pg').Pool, jwtSecret: string, allowedOrigins?: string[],
 *   pluggy?: ReturnType<typeof import('./pluggy').createPluggy> | null,
 *   whatsapp?: object, openSignup?: boolean,
 *   revenuecat?: ReturnType<typeof import('./billing').createRevenueCat>|null,
 *   revenuecatWebhookAuth?: string, prices?: {basico: number, premium: number},
 *   publicUrl?: string, startOpenFinanceSync?: boolean}} opts
 *   `publicUrl`: endereço público da API (webhook da Pluggy).
 *   `startOpenFinanceSync`: liga a varredura periódica das conexões.
 *   `email`: ver email/routes.js (transporte, link do app, tarefa diária).
 *   `prices`: preço mensal (centavos) de cada plano, para o MRR.  `whatsapp`: ver
 *   whatsapp/routes.js (opcional). `openSignup`: qualquer pessoa cria a
 *   própria conta; sem ele, só a 1ª conta (administradora).
 */
function createApp({
  pool,
  jwtSecret,
  allowedOrigins = [],
  pluggy = null,
  whatsapp,
  openSignup = false,
  revenuecat = null,
  revenuecatWebhookAuth,
  ai = null,
  prices,
  publicUrl,
  startOpenFinanceSync = false,
  email,
  version = {},
}) {
  if (!jwtSecret || jwtSecret.length < 32) {
    throw new Error('JWT_SECRET ausente ou curto demais (mínimo 32 caracteres)');
  }
  const app = express();

  // Rotina que acompanha a versão (BUILD_ID) do app em cada cliente e lista
  // quem está desatualizado (ver version_watch.js). O registro em `authed` é
  // "dispare e esqueça" para nunca atrasar a requisição do usuário.
  const versionWatch = createVersionWatch({
    pool,
    buildUrl: version.buildUrl,
    notify: version.notify,
  });
  app.disable('x-powered-by');
  app.use(
    cors({
      origin: (origin, cb) =>
        cb(null, !origin || allowedOrigins.includes(origin)),
      methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'],
      allowedHeaders: [
        'Authorization',
        'Content-Type',
        'X-App-Build',
        'X-App-Platform',
      ],
      maxAge: 86400,
    }),
  );
  app.use(
    express.json({
      limit: '10mb',
      // Corpo original para conferir a assinatura dos webhooks da Meta.
      verify: (req, res, buf) => {
        if (req.url.startsWith('/whatsapp/webhook')) req.rawBody = buf;
      },
    }),
  );

  const limit = loginLimiter();
  const wrap = (fn) => (req, res, next) =>
    Promise.resolve(fn(req, res)).catch(next);

  const sign = (user) =>
    jwt.sign({ sub: user.id, sv: user.session_version ?? 0 }, jwtSecret, {
      algorithm: 'HS256',
      expiresIn: `${TOKEN_DAYS}d`,
    });

  /// Usuário autenticado (lido do banco a cada requisição, para refletir
  /// exclusões e mudança de papel na hora).
  const authed = (req, res, next) => {
    (async () => {
      const h = req.get('authorization') ?? '';
      const token = h.startsWith('Bearer ') ? h.slice(7) : null;
      const expired = new HttpError(401, 'Sessão expirada. Entre novamente.');
      if (!token) throw expired;
      let claims;
      try {
        claims = jwt.verify(token, jwtSecret, { algorithms: ['HS256'] });
      } catch {
        throw expired;
      }
      // Links de uso único (ex.: confirmar e-mail) são assinados com o mesmo
      // segredo, mas não dão acesso à conta.
      if (claims.p) throw expired;
      const { rows } = await pool.query('select * from users where id = $1', [
        claims.sub,
      ]);
      if (!rows.length) throw expired;
      // Senha recuperada depois deste acesso: precisa entrar de novo.
      // (Acessos antigos, sem `sv`, valem como versão 0.)
      if ((claims.sv ?? 0) !== rows[0].session_version) throw expired;
      req.user = await attachAccount(pool, rows[0]);
      // Dispare e esqueça: registra a versão do app sem bloquear a resposta.
      versionWatch.record(
        req.user.id,
        req.get('x-app-build'),
        req.get('x-app-platform'),
      );
    })().then(() => next(), next);
  };
  const admin = (req, res, next) =>
    authed(req, res, (err) => {
      if (err) return next(err);
      if (!req.user.is_admin) {
        return next(new HttpError(403, 'Somente administradores gerenciam usuários'));
      }
      next();
    });

  /// Com token: como `authed`; sem token: segue anônimo.
  const optionalAuthed = (req, res, next) =>
    req.get('authorization') ? authed(req, res, next) : next();

  const growth = mountGrowth(app, {
    pool,
    authed,
    admin,
    optionalAuthed,
    wrap,
    HttpError,
    prices,
  });
  mountUsage(app, { pool, authed, admin, wrap, HttpError });

  // Telas só do administrador: vão nos dados do usuário.
  const adminScreens = mountAdminScreens(app, { pool, admin, wrap, HttpError });
  const toUser = (r) => ({ ...userFields(r), adminScreens: adminScreens.current() });

  const billing = mountBilling(app, {
    pool,
    authed,
    wrap,
    HttpError,
    revenuecat,
    webhookAuth: revenuecatWebhookAuth,
    growth,
  });

  async function insertUser(client, { name, email, password, phone, isAdmin, freeAccess = false }) {
    checkName(name);
    const e = normEmail(email);
    checkEmail(e);
    // Cadastros novos informam o telefone de contato.
    const p = parsePhone(phone, { required: true });
    checkPassword(password);
    const hash = await bcrypt.hash(String(password), 10);
    try {
      const { rows } = await client.query(
        `insert into users (name, email, password_hash, is_admin, free_access, phone)
         values ($1, $2, $3, $4, $5, $6) returning *`,
        [String(name).trim(), e, hash, !!isAdmin, !!freeAccess, p],
      );
      return rows[0];
    } catch (err) {
      if (err.code === '23505') {
        throw new HttpError(409, 'Já existe uma conta com este e-mail');
      }
      throw err;
    }
  }

  /// Impede deixar o servidor sem administrador enquanto houver outras contas.
  async function checkNotLastAdmin(client, id) {
    const { rows } = await client.query(
      `select
         (select is_admin from users where id = $1) as target_admin,
         (select count(*) from users where is_admin)::int as admins,
         (select count(*) from users)::int as total`,
      [id],
    );
    const r = rows[0];
    if (r.target_admin && r.admins === 1 && r.total > 1) {
      throw new HttpError(
        409,
        'Este é o único administrador. Torne outro usuário administrador antes.',
      );
    }
  }

  async function inTx(fn) {
    const client = await pool.connect();
    try {
      await client.query('begin');
      // Serializa mudanças de usuários (1º cadastro, último admin).
      await client.query("select pg_advisory_xact_lock(hashtext('users'))");
      const out = await fn(client);
      await client.query('commit');
      return out;
    } catch (e) {
      await client.query('rollback');
      throw e;
    } finally {
      client.release();
    }
  }

  // Saúde -------------------------------------------------------------------

  app.get('/health', wrap(async (req, res) => {
    await pool.query('select 1');
    res.json({ ok: true });
  }));

  // Login e conta -----------------------------------------------------------

  app.get('/auth/has-users', wrap(async (req, res) => {
    const { rows } = await pool.query('select exists (select 1 from users) as e');
    res.json({ hasUsers: rows[0].e, openSignup });
  }));

  /// A 1ª conta do servidor vira administradora. Depois, com `openSignup`,
  /// cada pessoa cria a sua; sem ele, quem cria é o administrador.
  app.post('/auth/register', wrap(async (req, res) => {
    limit(`register|${req.ip}`);
    const inviteToken = req.body?.inviteToken ? String(req.body.inviteToken) : null;
    const user = await inTx(async (c) => {
      const { rows } = await c.query('select exists (select 1 from users) as e');
      // Convite pelo WhatsApp (feito pelo administrador): vale mesmo com o
      // cadastro fechado, e a conta não paga.
      const invited = inviteToken
        ? (await c.query(
            `select 1 from user_invites where token = $1 and status = 'pending' and expires_at > now()`,
            [inviteToken],
          )).rows.length > 0
        : false;
      if (rows[0].e && !openSignup && !invited) {
        throw new HttpError(
          403,
          inviteToken
            ? 'Convite inválido ou vencido. Peça um novo a quem convidou.'
            : 'Novas contas são criadas pelo administrador, em Usuários.',
        );
      }
      let u = await insertUser(c, { ...req.body, isAdmin: !rows[0].e, freeAccess: invited });
      if (invited) {
        await app.locals.invites?.acceptOnSignup(c, inviteToken, u);
        // O WhatsApp do convite ficou ligado ao bot: mesmo número = confirmado.
        if (await syncFromWhatsApp(c, u.id)) {
          u = (await c.query('select * from users where id = $1', [u.id])).rows[0];
        }
      }
      // Canal de aquisição, convite (indicação) e eventos do funil.
      const b = req.body ?? {};
      return growth.onSignup(c, u, {
        channel: b.channel,
        ref: b.ref,
        deviceId: b.deviceId,
        ip: req.ip,
      });
    });
    await attachAccount(pool, user);
    res.status(201).json({ token: sign(user), user: toUser(user) });
  }));

  app.post('/auth/login', wrap(async (req, res) => {
    const email = normEmail(req.body?.email);
    limit(`${req.ip}|${email}`);
    const { rows } = await pool.query('select * from users where email = $1', [
      email,
    ]);
    const ok =
      rows.length &&
      (await bcrypt.compare(String(req.body?.password ?? ''), rows[0].password_hash));
    if (!ok) throw new HttpError(401, 'E-mail ou senha incorretos');
    const user = await attachAccount(pool, rows[0]);
    res.json({ token: sign(user), user: toUser(user) });
  }));

  mountPasswordReset(app, {
    pool, wrap, HttpError, jwtSecret, limit, normEmail, checkEmail, checkPassword,
    transport: email?.transport,
    startSession: async (row) => {
      const user = await attachAccount(pool, row);
      return { token: sign(user), user: toUser(user) };
    },
  });

  app.get('/me', authed, wrap(async (req, res) => {
    await adminScreens.load();
    res.json({ user: toUser(req.user) });
  }));

  app.post('/me/password', authed, wrap(async (req, res) => {
    const ok = await bcrypt.compare(
      String(req.body?.current ?? ''),
      req.user.password_hash,
    );
    if (!ok) throw new HttpError(400, 'Senha atual incorreta');
    checkPassword(req.body?.password);
    await pool.query('update users set password_hash = $2 where id = $1', [
      req.user.id,
      await bcrypt.hash(String(req.body.password), 10),
    ]);
    res.status(204).end();
  }));

  /// A própria pessoa informa ou troca o telefone de contato.
  app.patch('/me', authed, wrap(async (req, res) => {
    const p = parsePhone(req.body?.phone);
    if (p !== undefined) {
      await pool.query('update users set phone = $2 where id = $1', [req.user.id, p]);
      await syncFromWhatsApp(pool, req.user.id);
    }
    const { rows } = await pool.query('select * from users where id = $1', [req.user.id]);
    res.json({ user: toUser(await attachAccount(pool, rows[0])) });
  }));

  /// Confirmação do telefone pelo WhatsApp: ainda não ligada (só a situação).
  app.post('/me/phone/confirm', authed, wrap(async (req, res) => {
    res.json(await requestConfirmation(pool, req.user.id));
  }));

  app.delete('/me', authed, wrap(async (req, res) => {
    await inTx(async (c) => {
      await checkNotLastAdmin(c, req.user.id);
      await c.query('delete from users where id = $1', [req.user.id]);
    });
    res.status(204).end();
  }));

  // Gestão de usuários (administradores) ---------------------------------------

  app.get('/users', admin, wrap(async (req, res) => {
    const { rows } = await pool.query('select * from users order by lower(name)');
    res.json({ users: rows.map(toUser) });
  }));

  app.post('/users', admin, wrap(async (req, res) => {
    // Contas criadas pelo administrador (família, convidados) não pagam.
    const u = await inTx((c) => insertUser(c, { ...(req.body ?? {}), freeAccess: true }));
    res.status(201).json({ user: toUser(u) });
  }));

  app.patch('/users/:id', admin, wrap(async (req, res) => {
    const { name, email, isAdmin, phone } = req.body ?? {};
    checkName(name);
    const e = normEmail(email);
    checkEmail(e);
    // Opcional para quem já existia; ausente (app antigo) = não mexe.
    const p = parsePhone(phone);
    const u = await inTx(async (c) => {
      if (!isAdmin) await checkNotLastAdmin(c, req.params.id);
      try {
        const { rows } = await c.query(
          `update users set name = $2, email = $3, is_admin = $4,
             phone = case when $5::boolean then $6 else phone end
           where id = $1 returning *`,
          [req.params.id, String(name).trim(), e, !!isAdmin, p !== undefined, p ?? null],
        );
        if (!rows.length) throw new HttpError(404, 'Usuário não encontrado');
        if (p) await syncFromWhatsApp(c, req.params.id);
        return (await c.query('select * from users where id = $1', [req.params.id])).rows[0];
      } catch (err) {
        if (err.code === '23505') {
          throw new HttpError(409, 'Já existe uma conta com este e-mail');
        }
        throw err;
      }
    });
    res.json({ user: toUser(u) });
  }));

  app.post('/users/:id/password', admin, wrap(async (req, res) => {
    checkPassword(req.body?.password);
    const { rowCount } = await pool.query(
      'update users set password_hash = $2 where id = $1',
      [req.params.id, await bcrypt.hash(String(req.body.password), 10)],
    );
    if (!rowCount) throw new HttpError(404, 'Usuário não encontrado');
    res.status(204).end();
  }));

  app.delete('/users/:id', admin, wrap(async (req, res) => {
    if (req.params.id === req.user.id) {
      throw new HttpError(400, 'Para excluir a própria conta, use Configurações.');
    }
    await inTx(async (c) => {
      await checkNotLastAdmin(c, req.params.id);
      await c.query('delete from users where id = $1', [req.params.id]);
    });
    res.status(204).end();
  }));

  // Dados -------------------------------------------------------------------

  /// Todos os documentos do usuário (os excluídos não voltam).
  app.get('/docs', authed, wrap(async (req, res) => {
    // Dono e escopo resolvidos uma vez só (e não a cada documento).
    const { rows } = await pool.query(
      `select coll, id,
              case when coll = 'categories' and source = 'global'
                   then data || '{"global": true}'::jsonb else data end as data
         from app_docs
       where user_id = (select data_owner($1)) and not deleted
         and ((select member_scope($1)) is null
              or doc_visible($1, coll, id, data)) order by coll, id`,
      [req.user.id],
    );
    res.json({ docs: rows });
  }));

  /// Grava um lote (upsert). `data: null` ou `deleted: true` exclui.
  app.post('/docs/batch', authed, wrap(async (req, res) => {
    const docs = req.body?.docs;
    if (!Array.isArray(docs) || docs.length > MAX_BATCH) {
      throw new HttpError(400, `Envie de 1 a ${MAX_BATCH} documentos`);
    }
    for (const d of docs) {
      if (typeof d?.coll !== 'string' || typeof d?.id !== 'string' ||
          !d.coll || !d.id || d.coll.length > 64 || d.id.length > 200) {
        throw new HttpError(400, 'Documento inválido');
      }
    }
    let saved = 0;
    if (docs.length) {
      const deleted = docs.map((d) => d.deleted === true || d.data == null);
      // Acesso limitado (conta compartilhada): o que está fora dos cartões e
      // contas liberados é ignorado, sem erro (o app não fica travado).
      const r = await pool.query(
        `insert into app_docs (user_id, coll, id, data, deleted, updated_at, created_by)
         select data_owner($1), t.coll, t.id,
                case when t.coll = 'categories' then t.data - 'global' else t.data end,
                t.deleted, now(), $1
         from unnest($2::text[], $3::text[], $4::jsonb[], $5::bool[])
           as t(coll, id, data, deleted)
         where doc_writable($1, t.coll, t.id, t.data)
         on conflict (user_id, coll, id) do update
           set data = excluded.data, deleted = excluded.deleted,
               updated_at = now(),
               -- Categoria copiada que a pessoa mudou passa a ser dela.
               source = case
                 when excluded.deleted
                   or excluded.data - '{createdAt,updatedAt}'::text[]
                      = app_docs.data - '{createdAt,updatedAt}'::text[]
                 then app_docs.source end
           where doc_visible($1, app_docs.coll, app_docs.id, app_docs.data)`,
        [
          req.user.id,
          docs.map((d) => d.coll),
          docs.map((d) => d.id),
          docs.map((d, i) => (deleted[i] ? null : JSON.stringify(d.data))),
          deleted,
        ],
      );
      saved = r.rowCount;
      if (docs.some((d) => d.coll === 'categories')) await syncAround(pool, req.user);
    }
    res.json({ saved, skipped: docs.length - saved });
  }));

  // Open Finance (Pluggy) ---------------------------------------------------

  const openFinance = createOpenFinance({ pool, pluggy, jwtSecret, publicUrl });
  app.locals.openFinance = openFinance;
  mountOpenFinance(app, {
    pool, authed, wrap, HttpError, premium: billing.premium, pluggy, of: openFinance,
  });
  if (pluggy && startOpenFinanceSync) openFinance.start();

  mountAccount(app, { pool, authed, wrap, HttpError });
  const shared = mountShared(app, { pool, authed, wrap, HttpError, accessOf });
  mountCategories(app, { pool, admin, wrap, HttpError });
  mountJointAccounts(app, { pool, authed, wrap, HttpError });
  mountWhatsApp(app, { pool, authed, wrap, HttpError, whatsapp, shared, jwtSecret, pluggy });
  mountAi(app, { pool, authed, wrap, HttpError, ai });
  mountEmail(app, { pool, authed, wrap, HttpError, jwtSecret, email });
  mountSuggestions(app, { pool, authed, admin, wrap, HttpError });
  mountAdminSupport(app, { pool, admin, wrap, HttpError });

  // Clientes em versão desatualizada (só administrador). ?days=N ajusta a
  // janela de "ativos" (padrão 7).
  app.get(
    '/admin/stale-clients',
    admin,
    wrap(async (req, res) => {
      // make_interval espera inteiro: trunca para evitar 22P02 com ?days=7.5.
      const days = Math.trunc(Number(req.query.days));
      res.json(
        await versionWatch.staleReport(
          days > 0 ? { days } : undefined,
        ),
      );
    }),
  );
  // Interruptor "forçar atualização": o app consulta este endpoint (público,
  // sem login — o aviso de versão roda antes mesmo de entrar) e, se estiver
  // ligado e o cliente estiver numa versão antiga, recarrega na hora.
  app.get('/app/force-update', (req, res) => {
    res.json({ force: versionWatch.isForce() });
  });
  // Dono liga/desliga o interruptor (e consulta o estado).
  app.get(
    '/admin/force-update',
    admin,
    wrap(async (req, res) => {
      res.json({ force: versionWatch.isForce() });
    }),
  );
  app.post(
    '/admin/force-update',
    admin,
    wrap(async (req, res) => {
      res.json({ force: versionWatch.setForce(req.body?.on === true) });
    }),
  );

  if (version.startJob) versionWatch.start();

  // Erros -------------------------------------------------------------------

  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    if (err instanceof HttpError || err instanceof PhoneError) {
      return res.status(err.status).json({ error: err.message });
    }
    if (err?.type === 'entity.too.large') {
      return res.status(413).json({ error: 'Lote grande demais' });
    }
    if (err?.code === '22P02') {
      return res.status(404).json({ error: 'Usuário não encontrado' });
    }
    console.error(err);
    res.status(500).json({ error: 'Erro interno do servidor' });
  });

  return app;
}

async function migrate(pool) {
  const sql = fs.readFileSync(path.join(__dirname, 'schema.sql'), 'utf8');
  await pool.query(sql);
  // Contas antigas já ligadas ao bot ganham o telefone de contato.
  await backfillFromWhatsApp(pool);
  await syncAllCategories(pool);
}

module.exports = { createApp, migrate };
