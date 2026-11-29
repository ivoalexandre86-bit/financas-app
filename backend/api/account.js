// Conta com vários usuários: o dono convida outras pessoas (pelo e-mail) para
// usar o mesmo orçamento, cada uma com o próprio login. Quem aceita passa a
// ler e gravar os dados do dono (a função SQL data_owner resolve qual conta
// cada usuário enxerga). Os dados próprios de quem entrou ficam guardados e
// voltam quando a pessoa sai da conta.
//
// Regras:
// * Só o dono convida e remove pessoas; quem entrou pode sair quando quiser.
// * Cada pessoa usa no máximo uma conta de outra pessoa, e quem já divide a
//   própria conta não entra em outra (evita cadeias de contas).
// * Quem entrou usa o plano do dono quando ele é melhor que o seu.

const MAX_MEMBERS = 5;
const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const normEmail = (e) => String(e ?? '').trim().toLowerCase();

/**
 * Acesso de quem entra na conta: null = todo o orçamento; senão só o que a
 * lista libera (ver doc_visible em schema.sql):
 *   cards, accounts  cartões e contas (tudo o que é lançado neles);
 *   categories       lançamentos destas categorias, em qualquer cartão/conta;
 *   holders          lançamentos feitos por estes dependentes ("Quem usou");
 *   shared           despesas compartilhadas: { all, groups, expenses }.
 * Lança erro (mensagem) se o formato for inválido.
 */
function normScope(raw) {
  if (raw == null || raw === 'all') return null;
  if (typeof raw !== 'object' || Array.isArray(raw)) throw new Error('Acesso inválido');
  const ids = (v) => {
    if (v == null) return [];
    if (!Array.isArray(v) || v.length > 500) throw new Error('Acesso inválido');
    return [...new Set(v.map((x) => String(x)).filter((x) => x && x.length <= 200))];
  };
  const scope = { cards: ids(raw.cards), accounts: ids(raw.accounts) };
  const categories = ids(raw.categories);
  const holders = ids(raw.holders);
  if (categories.length) scope.categories = categories;
  if (holders.length) scope.holders = holders;
  const sh = raw.shared;
  if (sh != null) {
    if (typeof sh !== 'object' || Array.isArray(sh)) throw new Error('Acesso inválido');
    const shared = sh.all === true
      ? { all: true }
      : { groups: ids(sh.groups), expenses: ids(sh.expenses) };
    if (shared.all || shared.groups.length || shared.expenses.length) scope.shared = shared;
  }
  if (!scope.cards.length && !scope.accounts.length && !scope.categories &&
      !scope.holders && !scope.shared) {
    throw new Error('Escolha ao menos uma opção do que a pessoa pode ver.');
  }
  return scope;
}

/**
 * Completa a linha do usuário com a conta de outra pessoa em que ele entrou
 * (`account_owner`: linha do dono) e a quantidade de convites pendentes.
 */
async function attachAccount(db, user) {
  const { rows } = await db.query(
    `select o.*, m.scope as member_scope
       from account_members m join users o on o.id = m.account_id
      where m.user_id = $1 and m.status = 'active'`,
    [user.id],
  );
  user.account_owner = rows[0] ?? null;
  const inv = await db.query(
    `select count(*)::int as n from account_members
      where email = $1 and status = 'invited'`,
    [user.email],
  );
  user.pending_invites = inv.rows[0].n;
  return user;
}

/** Conta que o usuário enxerga, para o app (`null` = a própria). */
const accountOf = (u) =>
  u.account_owner
    ? {
        id: u.account_owner.id,
        ownerName: u.account_owner.name,
        ownerEmail: u.account_owner.email,
        // Acesso limitado: só estes cartões e contas (null = tudo).
        scope: u.account_owner.member_scope ?? null,
      }
    : null;

function mountAccount(app, { pool, authed, wrap, HttpError }) {
  const bad = (msg) => new HttpError(400, msg);
  const conflict = (msg) => new HttpError(409, msg);

  async function inTx(fn) {
    const c = await pool.connect();
    try {
      await c.query('begin');
      await c.query("select pg_advisory_xact_lock(hashtext('account_members'))");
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

  async function state(userId) {
    const { rows: me } = await pool.query('select * from users where id = $1', [userId]);
    const user = await attachAccount(pool, me[0]);
    const owner = user.account_owner ?? user;
    const { rows: members } = await pool.query(
      `select m.id, m.email, m.status, m.user_id, m.created_at, m.accepted_at, m.scope, u.name
         from account_members m left join users u on u.id = m.user_id
        where m.account_id = $1
        order by m.status = 'active' desc, coalesce(u.name, m.email)`,
      [owner.id],
    );
    const { rows: invites } = await pool.query(
      `select m.id, m.created_at, o.id as owner_id, o.name as owner_name, o.email as owner_email
         from account_members m join users o on o.id = m.account_id
        where m.email = $1 and m.status = 'invited'
        order by m.created_at`,
      [user.email],
    );
    return {
      account: {
        id: owner.id,
        ownerName: owner.name,
        ownerEmail: owner.email,
        isOwner: owner.id === user.id,
        scope: user.account_owner?.member_scope ?? null,
      },
      members: [
        { id: null, userId: owner.id, name: owner.name, email: owner.email, status: 'owner' },
        ...members.map((m) => ({
          id: m.id,
          userId: m.user_id,
          name: m.name ?? null,
          email: m.email,
          status: m.status,
          invitedAt: m.created_at,
          acceptedAt: m.accepted_at,
          scope: m.scope ?? null,
        })),
      ],
      invites: invites.map((i) => ({
        id: i.id,
        ownerId: i.owner_id,
        ownerName: i.owner_name,
        ownerEmail: i.owner_email,
        invitedAt: i.created_at,
      })),
      maxMembers: MAX_MEMBERS,
    };
  }

  app.get('/account', authed, wrap(async (req, res) => {
    res.json(await state(req.user.id));
  }));

  /// Pessoas já cadastradas que posso convidar escolhendo da lista: quem já
  /// usou a minha conta, quem convidei pelo WhatsApp, quem divide despesas
  /// comigo e, para administradores, todos os usuários. Fica de fora quem já
  /// está na conta ou com convite pendente.
  app.get('/account/people', authed, wrap(async (req, res) => {
    const { rows } = await pool.query(
      `select u.id, u.name, u.email from users u
        where u.id <> $1
          and ($2
               or exists (select 1 from account_known_people k
                           where k.account_id = $1 and k.user_id = u.id)
               or exists (select 1 from account_members m
                           where m.account_id = $1 and m.user_id = u.id)
               or exists (select 1 from user_invites i
                           where i.invited_by = $1 and i.user_id = u.id)
               or exists (select 1 from share_members a
                            join share_members b on b.group_id = a.group_id
                           where a.user_id = $1 and b.user_id = u.id
                             and a.status in ('active', 'invited')))
          and not exists (select 1 from account_members m
                           where m.account_id = $1 and (m.user_id = u.id or m.email = u.email))
        order by lower(u.name), u.email
        limit 500`,
      [req.user.id, !!req.user.is_admin],
    );
    res.json({ people: rows.map((r) => ({ userId: r.id, name: r.name, email: r.email })) });
  }));

  /// Convida uma pessoa (pelo e-mail) para usar a minha conta.
  app.post('/account/members', authed, wrap(async (req, res) => {
    const email = normEmail(req.body?.email);
    if (!EMAIL_RE.test(email)) throw bad('E-mail inválido');
    let scope;
    try {
      scope = normScope(req.body?.scope);
    } catch (e) {
      throw bad(e.message);
    }
    if (email === req.user.email) throw bad('Este é o seu próprio e-mail.');
    await inTx(async (c) => {
      const mine = await c.query(
        `select 1 from account_members where user_id = $1 and status = 'active'`,
        [req.user.id],
      );
      if (mine.rows.length) {
        throw conflict('Você está usando a conta de outra pessoa. Só o dono dela convida novos usuários.');
      }
      const { rows } = await c.query(
        'select email from account_members where account_id = $1',
        [req.user.id],
      );
      if (rows.some((r) => r.email === email)) {
        throw conflict('Esta pessoa já foi convidada.');
      }
      if (rows.length >= MAX_MEMBERS) {
        throw conflict(`A conta aceita até ${MAX_MEMBERS} pessoas além de você.`);
      }
      await c.query(
        `insert into account_members (account_id, email, invited_by, scope) values ($1, $2, $1, $3)`,
        [req.user.id, email, scope ? JSON.stringify(scope) : null],
      );
    });
    res.status(201).json(await state(req.user.id));
  }));

  /// Dono: muda o que a pessoa enxerga (todo o orçamento ou só alguns
  /// cartões e contas).
  app.patch('/account/members/:id', authed, wrap(async (req, res) => {
    if (!UUID_RE.test(req.params.id)) throw new HttpError(404, 'Não encontrado');
    let scope;
    try {
      scope = normScope(req.body?.scope);
    } catch (e) {
      throw bad(e.message);
    }
    const { rowCount } = await pool.query(
      `update account_members set scope = $3 where id = $1 and account_id = $2`,
      [req.params.id, req.user.id, scope ? JSON.stringify(scope) : null],
    );
    if (!rowCount) throw new HttpError(404, 'Não encontrado');
    res.json(await state(req.user.id));
  }));

  /// Dono: remove uma pessoa ou cancela o convite. Quem entrou: sai da conta.
  app.delete('/account/members/:id', authed, wrap(async (req, res) => {
    if (!UUID_RE.test(req.params.id)) throw new HttpError(404, 'Não encontrado');
    // Só o vínculo é apagado: o cadastro da pessoa continua. Quem já entrou
    // fica na lista de "pessoas já cadastradas" do dono, para reconvidar.
    const { rowCount } = await pool.query(
      `with gone as (
         delete from account_members
          where id = $1 and (account_id = $2 or user_id = $2)
          returning account_id, user_id
       ), known as (
         insert into account_known_people (account_id, user_id)
         select account_id, user_id from gone where user_id is not null
         on conflict (account_id, user_id) do update set seen_at = now()
       )
       select 1 from gone`,
      [req.params.id, req.user.id],
    );
    if (!rowCount) throw new HttpError(404, 'Não encontrado');
    res.json(await state(req.user.id));
  }));

  /// Sai da conta de outra pessoa e volta a usar a própria.
  app.post('/account/leave', authed, wrap(async (req, res) => {
    await pool.query(
      `with gone as (
         delete from account_members where user_id = $1 and status = 'active'
          returning account_id, user_id
       )
       insert into account_known_people (account_id, user_id)
       select account_id, user_id from gone
       on conflict (account_id, user_id) do update set seen_at = now()`,
      [req.user.id],
    );
    res.json(await state(req.user.id));
  }));

  async function invite(c, id, user) {
    if (!UUID_RE.test(id)) throw new HttpError(404, 'Convite não encontrado');
    const { rows } = await c.query(
      `select * from account_members where id = $1 and email = $2 and status = 'invited'`,
      [id, user.email],
    );
    if (!rows.length) throw new HttpError(404, 'Convite não encontrado');
    return rows[0];
  }

  app.post('/account/invites/:id/accept', authed, wrap(async (req, res) => {
    await inTx(async (c) => {
      const inv = await invite(c, req.params.id, req.user);
      const shared = await c.query(
        `select 1 from account_members where account_id = $1 and status = 'active'`,
        [req.user.id],
      );
      if (shared.rows.length) {
        throw conflict('Outras pessoas usam a sua conta. Remova-as antes de entrar na conta de outra pessoa.');
      }
      // Trocar de conta: sai da anterior.
      await c.query(
        `delete from account_members where user_id = $1 and status = 'active'`,
        [req.user.id],
      );
      // Convites da minha própria conta deixam de valer (não há cadeia).
      await c.query(
        `delete from account_members where account_id = $1 and status = 'invited'`,
        [req.user.id],
      );
      await c.query(
        `update account_members set status = 'active', user_id = $2, accepted_at = now()
          where id = $1`,
        [inv.id, req.user.id],
      );
      await c.query(
        `insert into account_known_people (account_id, user_id) values ($1, $2)
         on conflict (account_id, user_id) do update set seen_at = now()`,
        [inv.account_id, req.user.id],
      );
    });
    res.json(await state(req.user.id));
  }));

  app.post('/account/invites/:id/reject', authed, wrap(async (req, res) => {
    await inTx(async (c) => {
      const inv = await invite(c, req.params.id, req.user);
      await c.query('delete from account_members where id = $1', [inv.id]);
    });
    res.json(await state(req.user.id));
  }));
}

module.exports = { mountAccount, attachAccount, accountOf, normScope, MAX_MEMBERS };
