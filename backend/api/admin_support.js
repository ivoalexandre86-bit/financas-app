// Suporte do administrador: consulta, só leitura, dos dados de um usuário
// (cartões, contas, lançamentos, grupos e Open Finance) e um verificador de
// lançamentos duplicados. Substitui o acesso direto ao banco. Cada consulta
// fica registrada em admin_access_log (quem viu, de quem e o quê).

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/// Diferença máxima de datas para considerar dois lançamentos iguais.
const DUP_DAYS = 3;
const MAX_PAIRS = 300;

function mountAdminSupport(app, { pool, admin, wrap, HttpError }) {
  async function target(req, action) {
    const id = req.params.id;
    if (!UUID_RE.test(id)) throw new HttpError(404, 'Usuário não encontrado');
    const { rows } = await pool.query(
      `select id, name, email, created_at, data_owner(id) as owner
       from users where id = $1`,
      [id],
    );
    if (!rows.length) throw new HttpError(404, 'Usuário não encontrado');
    await pool.query(
      `insert into admin_access_log (admin_id, target_user_id, action)
       values ($1, $2, $3)`,
      [req.user.id, id, action],
    );
    return rows[0];
  }

  const docName = (d) =>
    d?.name ?? d?.nickname ?? d?.description ?? null;

  /// Visão geral, só leitura.
  app.get('/admin/users/:id/overview', admin, wrap(async (req, res) => {
    const u = await target(req, 'overview');
    const owner = u.owner;
    const docs = await pool.query(
      `select coll, id, data from app_docs
       where user_id = $1 and not deleted and coll in ('cards', 'accounts')
       order by coll, id`,
      [owner],
    );
    const usage = await pool.query(
      `select coalesce(data->>'cardId', '') as card_id,
              coalesce(data->>'accountId', '') as account_id,
              count(*)::int as n,
              min(data->>'date') as first, max(data->>'date') as last,
              count(*) filter (where data->>'externalId' is not null)::int as from_bank
       from app_docs
       where user_id = $1 and coll = 'transactions' and not deleted
       group by 1, 2`,
      [owner],
    );
    const counts = await pool.query(
      `select coll, count(*) filter (where not deleted)::int as n,
              count(*) filter (where deleted)::int as deleted,
              max(updated_at) as updated_at
       from app_docs where user_id = $1 group by coll order by coll`,
      [owner],
    );
    const settings = await pool.query(
      `select data from app_docs
       where user_id = $1 and coll = 'settings' and not deleted limit 1`,
      [owner],
    );
    const groups = await pool.query(
      `select g.id, g.name, g.archived, g.created_at, m.role,
         (select count(*)::int from share_expenses x
           where x.group_id = g.id and x.deleted_at is null) as expenses,
         (select coalesce(json_agg(json_build_object(
             'name', u2.name, 'role', m2.role) order by u2.name), '[]')
           from share_members m2 join users u2 on u2.id = m2.user_id
           where m2.group_id = g.id) as members,
         (select coalesce(json_agg(json_build_object(
             'name', c.name, 'owner', u3.name, 'since', c.since)), '[]')
           from share_cards c join users u3 on u3.id = c.owner_id
           where c.group_id = g.id and c.removed_at is null) as cards
       from share_members m join share_groups g on g.id = m.group_id
       where m.user_id = $1 order by g.created_at`,
      [u.id],
    );
    const items = await pool.query(
      `select i.item_id, i.institution, i.status, i.execution_status,
              i.error_message, i.created_at, i.fetched_at,
              (select count(*)::int from of_transactions t
                where t.item_id = i.item_id and not t.deleted) as transactions
       from of_items i where i.user_id in ($1, $2) order by i.created_at`,
      [u.id, owner],
    );
    const s = settings.rows[0]?.data ?? {};
    const pick = (coll) => docs.rows
      .filter((d) => d.coll === coll)
      .map((d) => ({
        id: d.id,
        name: docName(d.data),
        bank: d.data?.bank ?? d.data?.institution ?? null,
        externalId: d.data?.externalId ?? null,
        active: d.data?.active !== false,
      }));
    res.json({
      user: { id: u.id, name: u.name, email: u.email, createdAt: u.created_at,
        sharesAccountOf: owner === u.id ? null : owner },
      cards: pick('cards'),
      accounts: pick('accounts'),
      usage: usage.rows.map((r) => ({
        cardId: r.card_id || null, accountId: r.account_id || null,
        transactions: r.n, first: r.first, last: r.last, fromBank: r.from_bank,
      })),
      collections: counts.rows.map((r) => ({
        coll: r.coll, count: r.n, deleted: r.deleted, updatedAt: r.updated_at,
      })),
      groupCards: {
        cards: s.sharedGroupCards ?? null,
        more: s.sharedGroupMoreCards ?? null,
        since: s.sharedGroupCardSince ?? null,
      },
      groups: groups.rows.map((g) => ({
        id: g.id, name: g.name, archived: g.archived, createdAt: g.created_at,
        role: g.role, expenses: g.expenses, members: g.members, cards: g.cards,
      })),
      openFinance: items.rows.map((i) => ({
        itemId: i.item_id, institution: i.institution, status: i.status,
        executionStatus: i.execution_status, error: i.error_message,
        createdAt: i.created_at, fetchedAt: i.fetched_at,
        transactions: i.transactions,
      })),
    });
  }));

  /// Lançamentos que parecem duplicados: mesmo tipo e valor, no mesmo
  /// cartão/conta, a até 3 dias; e despesas compartilhadas repetidas nos
  /// grupos do usuário (mesma descrição e valor, a até 3 dias).
  app.get('/admin/users/:id/duplicates', admin, wrap(async (req, res) => {
    const u = await target(req, 'duplicates');
    const tx = await pool.query(
      `with t as (
         select id, data, (data->>'date')::date as d from app_docs
         where user_id = $1 and coll = 'transactions' and not deleted
           and data->>'date' ~ '^\\d{4}-\\d{2}-\\d{2}')
       select a.id as a_id, b.id as b_id,
              a.data->>'description' as a_desc, b.data->>'description' as b_desc,
              a.data->>'date' as a_date, b.data->>'date' as b_date,
              (a.data->>'amount')::bigint as amount, a.data->>'type' as type,
              coalesce(a.data->>'cardId', a.data->>'accountId') as source,
              a.data->>'externalId' as a_ext, b.data->>'externalId' as b_ext
       from t a join t b on a.id < b.id
         and a.data->>'amount' = b.data->>'amount'
         and coalesce(a.data->>'type', '') = coalesce(b.data->>'type', '')
         and coalesce(a.data->>'cardId', a.data->>'accountId', '') =
             coalesce(b.data->>'cardId', b.data->>'accountId', '')
         and abs(a.d - b.d) <= $2
         and not (a.data->>'installmentGroupId' is not null
                  and a.data->>'installmentGroupId' = b.data->>'installmentGroupId')
       order by a.d desc limit $3`,
      [u.owner, DUP_DAYS, MAX_PAIRS],
    );
    const shared = await pool.query(
      `with x as (
         select e.id, e.group_id, g.name as group_name, e.description,
                e.total, e.date, e.source, ow.name as owner_name,
                exists (select 1 from share_payments p
                 where p.expense_id = e.id and p.deleted_at is null) as paid
         from share_expenses e
         join share_groups g on g.id = e.group_id
         join users ow on ow.id = e.owner_id
         where e.deleted_at is null and e.group_id in
           (select group_id from share_members where user_id = $1))
       select a.id as a_id, b.id as b_id, a.description, a.total,
              a.date as a_date, b.date as b_date,
              a.group_id as a_group, a.group_name as a_group_name,
              b.group_id as b_group, b.group_name as b_group_name,
              a.owner_name as a_owner, b.owner_name as b_owner,
              a.source as a_source, b.source as b_source,
              a.paid as a_paid, b.paid as b_paid
       from x a join x b on a.id < b.id
         and lower(trim(a.description)) = lower(trim(b.description))
         and a.total = b.total and abs(a.date - b.date) <= $2
       order by a.date desc limit $3`,
      [u.id, DUP_DAYS, MAX_PAIRS],
    );
    res.json({
      days: DUP_DAYS,
      transactions: tx.rows.map((r) => ({
        a: { id: r.a_id, description: r.a_desc, date: r.a_date, externalId: r.a_ext },
        b: { id: r.b_id, description: r.b_desc, date: r.b_date, externalId: r.b_ext },
        amount: Number(r.amount), type: r.type, source: r.source,
      })),
      shared: shared.rows.map((r) => ({
        description: r.description, total: Number(r.total),
        a: { id: r.a_id, date: r.a_date, groupId: r.a_group,
          group: r.a_group_name, owner: r.a_owner, source: r.a_source, paid: r.a_paid },
        b: { id: r.b_id, date: r.b_date, groupId: r.b_group,
          group: r.b_group_name, owner: r.b_owner, source: r.b_source, paid: r.b_paid },
      })),
    });
  }));

  /// Últimos acessos do suporte (auditoria).
  app.get('/admin/access-log', admin, wrap(async (req, res) => {
    const { rows } = await pool.query(
      `select l.at, l.action, a.name as admin_name, t.name as target_name
       from admin_access_log l
       join users a on a.id = l.admin_id
       join users t on t.id = l.target_user_id
       order by l.at desc limit 200`,
    );
    res.json({ log: rows.map((r) => ({
      at: r.at, action: r.action, admin: r.admin_name, user: r.target_name,
    })) });
  }));
}

module.exports = { mountAdminSupport, DUP_DAYS };
