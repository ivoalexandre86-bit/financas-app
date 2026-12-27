// Conta do casal: uma conta bancária compartilhada entre duas pessoas.
//
// Cada pessoa continua com o próprio orçamento; a conta do casal fica no
// servidor e aparece nos dois orçamentos com o mesmo saldo (saldo inicial +
// lançamentos de qualquer um dos dois). Independente dos grupos de despesas
// compartilhadas (share_groups): aqui são só a conta, os participantes (dono
// e, no máximo, um parceiro ou parceira) e os lançamentos.

const { syncPeople } = require('../categories');

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_CENTS = 1e12;
const TYPES = ['income', 'expense'];
const STATUSES = ['completed', 'pending'];
const NO_USER_MSG =
  'Não há usuário do app com este e-mail. Peça para a pessoa criar a conta no app com esse e-mail.';

const num = (v) => (v == null ? null : Number(v));

/// Contas do casal visíveis ao usuário (participação ativa) e convites
/// pendentes. Usado por GET /shared/state.
async function jointAccountsState(db, me) {
  const { rows: mine } = await db.query(
    `select m.account_id, m.role, m.status, a.owner_id, a.name, a.initial_balance, a.color,
            a.archived, o.name as owner_name, i.name as inviter_name
     from share_account_members m
     join share_accounts a on a.id = m.account_id
     join users o on o.id = a.owner_id
     left join users i on i.id = m.invited_by
     where m.user_id = $1 and m.status in ('active', 'invited')
     order by a.created_at, a.id`,
    [me],
  );
  const accountInvites = mine
    .filter((m) => m.status === 'invited')
    .map((m) => ({
      accountId: m.account_id,
      accountName: m.name,
      ownerName: m.owner_name,
      invitedBy: m.inviter_name,
    }));
  const active = mine.filter((m) => m.status === 'active');
  const ids = active.map((m) => m.account_id);
  if (!ids.length) return { accounts: [], accountInvites };

  const [members, entries] = await Promise.all([
    db.query(
      `select m.account_id, m.user_id, m.role, m.status, u.name, u.email
       from share_account_members m join users u on u.id = m.user_id
       where m.account_id = any($1) and m.status in ('active', 'invited')
       order by (m.role = 'owner') desc, m.created_at, m.user_id`,
      [ids],
    ).then((r) => r.rows),
    db.query(
      `select e.*, u.name as author_name
       from share_account_entries e left join users u on u.id = e.author_id
       where e.account_id = any($1) and e.deleted_at is null
       order by e.date, e.created_at, e.id`,
      [ids],
    ).then((r) => r.rows),
  ]);

  const accounts = active.map((a) => ({
    id: a.account_id,
    ownerId: a.owner_id,
    ownerName: a.owner_name,
    name: a.name,
    initialBalance: Number(a.initial_balance),
    color: num(a.color),
    archived: a.archived,
    role: a.role,
    members: members
      .filter((m) => m.account_id === a.account_id)
      .map((m) => ({
        userId: m.user_id,
        name: m.name,
        email: m.email,
        role: m.role,
        status: m.status,
      })),
    entries: entries
      .filter((e) => e.account_id === a.account_id)
      .map((e) => ({
        id: e.id,
        authorId: e.author_id,
        authorName: e.author_name,
        type: e.type,
        amount: Number(e.amount),
        date: e.date,
        dueDate: e.due_date,
        status: e.status,
        description: e.description,
        category: e.category,
        sourceKey: e.source_key,
        createdAt: e.created_at,
      })),
  }));
  return { accounts, accountInvites };
}

function mountJointAccounts(app, { pool, authed, wrap, HttpError }) {
  const bad = (msg) => new HttpError(400, msg);
  const notFound = () => new HttpError(404, 'Não encontrado ou sem acesso');
  const has = (o, k) => o != null && Object.prototype.hasOwnProperty.call(o, k);

  const text = (v, field, max = 200) => {
    const s = String(v ?? '').trim();
    if (!s) throw bad(`Informe ${field}`);
    if (s.length > max) throw bad(`${field[0].toUpperCase()}${field.slice(1)} muito longo`);
    return s;
  };
  const optText = (v, field, max) => (v == null || String(v).trim() === '' ? null : text(v, field, max));
  const cents = (v) => {
    const n = Number(v);
    if (!Number.isInteger(n) || n <= 0 || n > MAX_CENTS) throw bad('Valor inválido');
    return n;
  };
  const balance = (v) => {
    const n = Number(v ?? 0);
    if (!Number.isInteger(n) || Math.abs(n) > MAX_CENTS) throw bad('Saldo inicial inválido');
    return n;
  };
  const color = (v) => {
    if (v == null) return null;
    const n = Number(v);
    if (!Number.isInteger(n) || n < 0 || n > 0xffffffff) throw bad('Cor inválida');
    return n;
  };
  const date = (v, field = 'a data') => {
    const s = String(v ?? '');
    // Só datas que existem (31/02 e o ano 0 o Postgres recusa: seria erro 500).
    const ok = DATE_RE.test(s) && Number(s.slice(0, 4)) >= 1 &&
      !isNaN(Date.parse(s)) && new Date(`${s}T00:00:00Z`).toISOString().slice(0, 10) === s;
    if (!ok) throw bad(`Informe ${field}`);
    return String(v);
  };
  const optDate = (v) => (v == null || v === '' ? null : date(v, 'uma data de vencimento válida'));
  const oneOf = (v, list, msg) => {
    if (!list.includes(v)) throw bad(msg);
    return v;
  };
  const uuid = (v) => {
    if (!UUID_RE.test(String(v ?? ''))) throw notFound();
    return String(v);
  };
  const emailOf = (v) => {
    const s = String(v ?? '').trim().toLowerCase();
    if (!s) throw bad('Informe o e-mail');
    return s;
  };

  /// Transação com bloqueio por conta (mudanças de uma conta em série).
  async function inAccountTx(accountId, fn) {
    const c = await pool.connect();
    try {
      await c.query('begin');
      if (accountId) {
        await c.query("select pg_advisory_xact_lock(hashtext('shacct:' || $1))", [accountId]);
      }
      const out = await fn(c);
      await c.query('commit');
      return out;
    } catch (e) {
      await c.query('rollback');
      throw e;
    } finally {
      c.release();
    }
  }

  /// Participação ativa do usuário na conta (ou 404: não revela contas alheias).
  async function memberOf(c, accountId, userId) {
    const { rows } = await c.query(
      `select m.*, a.owner_id, a.archived
       from share_account_members m join share_accounts a on a.id = m.account_id
       where m.account_id = $1 and m.user_id = $2 and m.status = 'active'`,
      [uuid(accountId), userId],
    );
    if (!rows.length) throw notFound();
    return rows[0];
  }
  function requireOwner(m) {
    if (m.role !== 'owner') throw new HttpError(403, 'Somente o dono da conta pode fazer isso');
  }

  async function userByEmail(c, email, me) {
    const { rows } = await c.query(
      'select id, name from users where lower(email) = $1 limit 1',
      [email],
    );
    if (!rows.length) throw new HttpError(404, NO_USER_MSG);
    if (rows[0].id === me) throw bad('Você já é o dono desta conta');
    return rows[0];
  }

  async function invite(c, accountId, user, me) {
    await c.query(
      `insert into share_account_members (account_id, user_id, role, status, invited_by)
       values ($1, $2, 'member', 'invited', $3)
       on conflict (account_id, user_id) do update
         set role = 'member', status = 'invited', invited_by = excluded.invited_by,
             updated_at = now()`,
      [accountId, user.id, me],
    );
  }

  /// Lançamento não excluído + participação ativa de quem pede.
  async function entryFor(c, id, userId) {
    const { rows } = await c.query(
      'select * from share_account_entries where id = $1 and deleted_at is null',
      [uuid(id)],
    );
    if (!rows.length) throw notFound();
    await memberOf(c, rows[0].account_id, userId);
    return rows[0];
  }

  // Contas --------------------------------------------------------------------

  app.post('/shared/accounts', authed, wrap(async (req, res) => {
    const me = req.user.id;
    const b = req.body ?? {};
    const name = text(b.name, 'o nome da conta', 80);
    const initial = balance(b.initialBalance);
    const col = color(b.color);
    const partnerEmail = b.partnerEmail == null || String(b.partnerEmail).trim() === ''
      ? null
      : emailOf(b.partnerEmail);
    const out = await inAccountTx(null, async (c) => {
      // Parceiro(a) primeiro: e-mail desconhecido não cria nada.
      const partner = partnerEmail ? await userByEmail(c, partnerEmail, me) : null;
      const { rows } = await c.query(
        `insert into share_accounts (owner_id, name, initial_balance, color)
         values ($1, $2, $3, $4) returning id`,
        [me, name, initial, col],
      );
      const id = rows[0].id;
      await c.query(
        `insert into share_account_members (account_id, user_id, role, status)
         values ($1, $2, 'owner', 'active')`,
        [id, me],
      );
      if (partner) await invite(c, id, partner, me);
      return { id, partner: partner ? { userId: partner.id, name: partner.name } : null };
    });
    res.status(201).json(out);
  }));

  app.patch('/shared/accounts/:id', authed, wrap(async (req, res) => {
    const b = req.body ?? {};
    const sets = [];
    const vals = [];
    const put = (col, v) => {
      vals.push(v);
      sets.push(`${col} = $${vals.length + 1}`);
    };
    if (has(b, 'name')) put('name', text(b.name, 'o nome da conta', 80));
    if (has(b, 'initialBalance')) put('initial_balance', balance(b.initialBalance));
    if (has(b, 'color')) put('color', color(b.color));
    if (has(b, 'archived')) {
      if (typeof b.archived !== 'boolean') throw bad('Valor inválido para arquivada');
      put('archived', b.archived);
    }
    await inAccountTx(uuid(req.params.id), async (c) => {
      const m = await memberOf(c, req.params.id, req.user.id);
      if (has(b, 'archived')) requireOwner(m);
      if (!sets.length) return;
      await c.query(
        `update share_accounts set ${sets.join(', ')}, updated_at = now() where id = $1`,
        [m.account_id, ...vals],
      );
    });
    res.status(204).end();
  }));

  // Participantes -------------------------------------------------------------

  app.post('/shared/accounts/:id/members', authed, wrap(async (req, res) => {
    const me = req.user.id;
    const email = emailOf(req.body?.email);
    const out = await inAccountTx(uuid(req.params.id), async (c) => {
      const m = await memberOf(c, req.params.id, me);
      requireOwner(m);
      const u = await userByEmail(c, email, me);
      const { rows: others } = await c.query(
        `select 1 from share_account_members
         where account_id = $1 and user_id <> $2 and status in ('active', 'invited')`,
        [m.account_id, me],
      );
      if (others.length) throw new HttpError(409, 'Esta conta já tem um(a) parceiro(a)');
      await invite(c, m.account_id, u, me);
      return { userId: u.id, name: u.name };
    });
    res.status(201).json(out);
  }));

  app.delete('/shared/accounts/:id/members/:userId', authed, wrap(async (req, res) => {
    const me = req.user.id;
    const target = uuid(req.params.userId);
    await inAccountTx(uuid(req.params.id), async (c) => {
      const m = await memberOf(c, req.params.id, me);
      if (target === me) {
        if (m.role === 'owner') throw bad('O dono não pode sair da própria conta');
        await c.query(
          `update share_account_members set status = 'left', updated_at = now()
           where account_id = $1 and user_id = $2`,
          [m.account_id, me],
        );
        return;
      }
      requireOwner(m);
      const { rowCount } = await c.query(
        `update share_account_members set status = 'revoked', updated_at = now()
         where account_id = $1 and user_id = $2 and status in ('active', 'invited')`,
        [m.account_id, target],
      );
      if (!rowCount) throw notFound();
    });
    res.status(204).end();
  }));

  for (const [action, status] of [['accept', 'active'], ['reject', 'rejected']]) {
    app.post(`/shared/accounts/:id/${action}`, authed, wrap(async (req, res) => {
      const id = uuid(req.params.id);
      await inAccountTx(id, async (c) => {
        const { rowCount } = await c.query(
          `update share_account_members set status = $3, updated_at = now()
           where account_id = $1 and user_id = $2 and status = 'invited'`,
          [id, req.user.id, status],
        );
        if (!rowCount) throw notFound();
      });
      if (status === 'active') {
        // Cada um passa a ver as categorias que o outro criou.
        const { rows } = await pool.query(
          `select user_id from share_account_members where account_id = $1 and status = 'active'`,
          [id],
        );
        await syncPeople(pool, rows.map((r) => r.user_id));
      }
      res.status(204).end();
    }));
  }

  // Lançamentos ---------------------------------------------------------------

  app.post('/shared/accounts/:id/entries', authed, wrap(async (req, res) => {
    const me = req.user.id;
    const b = req.body ?? {};
    const type = oneOf(b.type, TYPES, 'Tipo inválido');
    const amount = cents(b.amount);
    const day = date(b.date);
    const due = optDate(b.dueDate);
    const status = b.status == null ? 'completed' : oneOf(b.status, STATUSES, 'Situação inválida');
    const description = text(b.description, 'a descrição', 200);
    const category = optText(b.category, 'a categoria', 80);
    const sourceKey = optText(b.sourceKey, 'a chave de origem', 200);
    const out = await inAccountTx(uuid(req.params.id), async (c) => {
      const m = await memberOf(c, req.params.id, me);
      if (sourceKey) {
        const { rows } = await c.query(
          `select id from share_account_entries
           where account_id = $1 and source_key = $2 and deleted_at is null`,
          [m.account_id, sourceKey],
        );
        if (rows.length) return { id: rows[0].id, created: false };
      }
      const { rows } = await c.query(
        `insert into share_account_entries
           (account_id, author_id, type, amount, date, due_date, status, description, category,
            source_key)
         values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10) returning id`,
        [m.account_id, me, type, amount, day, due, status, description, category, sourceKey],
      );
      return { id: rows[0].id, created: true };
    });
    res.status(out.created ? 201 : 200).json({ id: out.id });
  }));

  app.patch('/shared/account-entries/:id', authed, wrap(async (req, res) => {
    const b = req.body ?? {};
    const sets = [];
    const vals = [];
    const put = (col, v) => {
      vals.push(v);
      sets.push(`${col} = $${vals.length + 1}`);
    };
    if (has(b, 'type')) put('type', oneOf(b.type, TYPES, 'Tipo inválido'));
    if (has(b, 'amount')) put('amount', cents(b.amount));
    if (has(b, 'date')) put('date', date(b.date));
    if (has(b, 'dueDate')) put('due_date', optDate(b.dueDate));
    if (has(b, 'status')) put('status', oneOf(b.status, STATUSES, 'Situação inválida'));
    if (has(b, 'description')) put('description', text(b.description, 'a descrição', 200));
    if (has(b, 'category')) put('category', optText(b.category, 'a categoria', 80));
    const id = uuid(req.params.id);
    const c0 = await pool.query(
      'select account_id from share_account_entries where id = $1',
      [id],
    );
    await inAccountTx(c0.rows[0]?.account_id ?? null, async (c) => {
      const e = await entryFor(c, id, req.user.id);
      if (!sets.length) return;
      await c.query(
        `update share_account_entries set ${sets.join(', ')}, updated_at = now() where id = $1`,
        [e.id, ...vals],
      );
    });
    res.status(204).end();
  }));

  app.delete('/shared/account-entries/:id', authed, wrap(async (req, res) => {
    const id = uuid(req.params.id);
    const c0 = await pool.query(
      'select account_id from share_account_entries where id = $1',
      [id],
    );
    await inAccountTx(c0.rows[0]?.account_id ?? null, async (c) => {
      const e = await entryFor(c, id, req.user.id);
      await c.query(
        'update share_account_entries set deleted_at = now(), updated_at = now() where id = $1',
        [e.id],
      );
    });
    res.status(204).end();
  }));
}

module.exports = { mountJointAccounts, jointAccountsState };
