// Despesas compartilhadas: grupos, convites, percentuais por categoria,
// divisão das despesas, pagamentos das partes e acertos entre participantes.
//
// Privacidade: cada usuário só enxerga os grupos de que participa (ativo) e,
// neles, apenas o que foi compartilhado no grupo. Nada do orçamento
// particular (contas, cartões, receitas, outras despesas) passa por aqui.

const { types } = require('pg');
const { allocate, checkPercentages, toObject } = require('./allocation');
const { jointAccountsState } = require('./accounts');

// Colunas `date` como texto (AAAA-MM-DD), sem conversão de fuso.
types.setTypeParser(1082, (v) => v);

const DEFAULT_CATEGORIES = [
  'Moradia e aluguel',
  'Luz e água',
  'Internet e telefonia',
  'Mercado e alimentação',
  'Transporte',
  'Saúde',
  'Educação',
  'Lazer e entretenimento',
  'Assinaturas',
  'Outras despesas',
];
const KINDS = ['household', 'couple', 'family', 'roommates', 'other'];
const ROLES = ['manager', 'member'];
const SOURCES = ['account', 'card', 'manual', 'import', 'recurring'];
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_CENTS = 1e12;

const iso = (d) => (d == null ? null : d instanceof Date ? d.toISOString().slice(0, 10) : String(d));

/** Grupos que o plano Grátis pode criar (como dono). */
const FREE_GROUPS = 1;

/// Percentuais com [id] valendo [bp]: os demais encolhem na mesma proporção
/// para a soma continuar em 100% (o resto do arredondamento fica com o dono).
function withShare(percentages, ownerId, id, bp) {
  const rest = 10000 - bp;
  const out = {};
  let sum = 0;
  for (const [k, v] of Object.entries(percentages ?? {})) {
    if (k === id) continue;
    const n = Math.floor((Number(v) * rest) / 10000);
    if (n > 0) out[k] = n;
    sum += n;
  }
  out[ownerId] = (out[ownerId] ?? 0) + (rest - sum);
  if (!out[ownerId]) delete out[ownerId];
  if (bp > 0) out[id] = bp;
  return out;
}

function mountShared(app, { pool, authed, wrap, HttpError, accessOf }) {
  const bad = (msg) => new HttpError(400, msg);
  const notFound = () => new HttpError(404, 'Não encontrado ou sem acesso');

  const text = (v, field, max = 200) => {
    const s = String(v ?? '').trim();
    if (!s) throw bad(`Informe ${field}`);
    if (s.length > max) throw bad(`${field[0].toUpperCase()}${field.slice(1)} muito longo`);
    return s;
  };
  const cents = (v) => {
    const n = Number(v);
    if (!Number.isInteger(n) || n <= 0 || n > MAX_CENTS) throw bad('Valor inválido');
    return n;
  };
  const date = (v, field = 'a data') => {
    if (!DATE_RE.test(String(v ?? '')) || isNaN(Date.parse(v))) throw bad(`Informe ${field}`);
    return String(v);
  };
  const optDate = (v) => (v == null || v === '' ? null : date(v, 'uma data válida'));
  const uuid = (v) => {
    if (!UUID_RE.test(String(v ?? ''))) throw notFound();
    return String(v);
  };

  /// Transação com bloqueio por grupo (mudanças de um grupo em série).
  async function inGroupTx(groupId, fn) {
    const c = await pool.connect();
    try {
      await c.query('begin');
      if (groupId) {
        await c.query("select pg_advisory_xact_lock(hashtext('share:' || $1))", [groupId]);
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

  async function audit(c, groupId, actorId, action, details = {}) {
    await c.query(
      'insert into share_audit (group_id, actor_id, action, details) values ($1, $2, $3, $4)',
      [groupId, actorId, action, JSON.stringify(details)],
    );
  }

  /// Participação ativa do usuário no grupo (ou 404: não revela grupos alheios).
  async function membership(c, groupId, userId) {
    const { rows } = await c.query(
      `select m.*, g.owner_id, g.archived, g.name as group_name
       from share_members m join share_groups g on g.id = m.group_id
       where m.group_id = $1 and m.user_id = $2 and m.status = 'active'`,
      [uuid(groupId), userId],
    );
    if (!rows.length) throw notFound();
    return rows[0];
  }
  const canManage = (m) => m.role === 'owner' || m.role === 'manager';
  function requireManager(m) {
    if (!canManage(m)) {
      throw new HttpError(403, 'Somente o dono do grupo ou um gestor pode fazer isso');
    }
  }
  function requireOwner(m) {
    if (m.role !== 'owner') throw new HttpError(403, 'Somente o dono do grupo pode fazer isso');
  }

  /// Quem entra na divisão: participantes ativos e convidados que ainda não
  /// responderam (a parte deles aparece quando aceitam), dono primeiro (ordem
  /// estável da divisão).
  async function activeIds(c, groupId) {
    const { rows } = await c.query(
      `select user_id from share_members where group_id = $1 and status in ('active', 'invited')
       order by (role = 'owner') desc, created_at, user_id`,
      [groupId],
    );
    return rows.map((r) => r.user_id);
  }

  async function categoryOf(c, groupId, id) {
    const { rows } = await c.query(
      'select * from share_categories where id = $1 and group_id = $2',
      [uuid(id), groupId],
    );
    if (!rows.length) throw bad('Categoria não encontrada no grupo');
    return rows[0];
  }

  async function expenseFor(c, id, userId) {
    const { rows } = await c.query('select * from share_expenses where id = $1', [uuid(id)]);
    const e = rows[0];
    if (!e || e.deleted_at) throw notFound();
    const m = await membership(c, e.group_id, userId);
    return { e, m };
  }

  async function paidByUser(c, expenseId) {
    const { rows } = await c.query(
      `select user_id, sum(amount)::bigint as paid from share_payments
       where expense_id = $1 and deleted_at is null group by user_id`,
      [expenseId],
    );
    return Object.fromEntries(rows.map((r) => [r.user_id, Number(r.paid)]));
  }

  /// Regrava a divisão de uma despesa (percentuais + valores).
  async function writeAllocations(c, expenseId, total, shares) {
    await c.query('delete from share_allocations where expense_id = $1', [expenseId]);
    const rows = allocate(Number(total), shares);
    for (const r of rows) {
      await c.query(
        'insert into share_allocations (expense_id, user_id, bp, amount) values ($1, $2, $3, $4)',
        [expenseId, r.userId, r.bp, r.amount],
      );
    }
    return rows;
  }

  async function currentShares(c, expenseId) {
    const { rows } = await c.query(
      'select user_id, bp from share_allocations where expense_id = $1',
      [expenseId],
    );
    return rows.map((r) => ({ userId: r.user_id, bp: r.bp }));
  }

  /// Percentuais aplicáveis: exceção da despesa > da recorrência > categoria.
  async function defaultShares(c, groupId, category, recurrence) {
    const ids = await activeIds(c, groupId);
    const source = recurrence?.override ?? category.percentages;
    const r = checkPercentages(source, ids);
    if (r.error) {
      throw bad(`A categoria "${category.name}" está com percentuais inválidos: ${r.error}`);
    }
    return r.list;
  }

  // Estado -------------------------------------------------------------------

  /// Tudo o que o usuário pode ver: convites pendentes e os grupos ativos
  /// com participantes, categorias, recorrências, despesas e acertos.
  app.get('/shared/state', authed, wrap(async (req, res) => {
    const me = req.user.id;
    const { rows: mine } = await pool.query(
      `select m.group_id, m.role, m.status, m.category_map, g.name, g.kind, g.owner_id,
              g.archived, g.merged_into, g.merge_map, o.name as owner_name, i.name as inviter_name
       from share_members m
       join share_groups g on g.id = m.group_id
       join users o on o.id = g.owner_id
       left join users i on i.id = m.invited_by
       where m.user_id = $1 and m.status in ('active', 'invited')
       order by g.created_at`,
      [me],
    );
    const invites = mine
      .filter((m) => m.status === 'invited')
      .map((m) => ({
        groupId: m.group_id,
        groupName: m.name,
        ownerName: m.owner_name,
        invitedBy: m.inviter_name,
        role: m.role,
      }));
    const active = mine.filter((m) => m.status === 'active');
    const ids = active.map((m) => m.group_id);
    // Contas do casal: calculadas mesmo para quem não tem grupos.
    const out = { userId: me, invites, groups: [], ...(await jointAccountsState(pool, me)) };
    if (!ids.length) return res.json(out);

    const q = (sql) => pool.query(sql, [ids]).then((r) => r.rows);
    const [members, categories, recurrences, expenses, allocations, payments, settlements, skipped,
      cards] =
      await Promise.all([
        q(`select m.group_id, m.user_id, m.role, m.status, coalesce(m.guest_name, u.name) as name,
                  u.email, m.guest_name is not null as guest
           from share_members m left join users u on u.id = m.user_id
           where m.group_id = any($1) and (u.id is not null or m.guest_name is not null)
           order by (m.role = 'owner') desc, m.created_at, m.user_id`),
        q(`select * from share_categories where group_id = any($1) order by sort, name`),
        q(`select * from share_recurrences where group_id = any($1) and canceled_at is null
           order by created_at`),
        // Excluídas só aparecem se já tiveram pagamentos (o dinheiro saiu).
        q(`select * from share_expenses e where group_id = any($1)
             and (deleted_at is null or exists (
               select 1 from share_payments p
               where p.expense_id = e.id and p.deleted_at is null))
           order by date, created_at`),
        q(`select a.* from share_allocations a join share_expenses e on e.id = a.expense_id
           where e.group_id = any($1)`),
        q(`select p.* from share_payments p join share_expenses e on e.id = p.expense_id
           where e.group_id = any($1) and p.deleted_at is null order by p.date, p.created_at`),
        q(`select * from share_settlements where group_id = any($1) and deleted_at is null
           order by date, created_at`),
        // Ocorrências de recorrência excluídas uma a uma ("só esta"): o app do
        // dono não deve voltar a compartilhá-las.
        q(`select distinct recurrence_id, source_key from share_expenses
           where group_id = any($1) and recurrence_id is not null
             and source_key is not null and deleted_at is not null`),
        // Cartões do grupo: todos os participantes veem (nome, cor, de quem é).
        q(`select c.*, u.name as owner_name from share_cards c
           left join users u on u.id = c.owner_id
           where c.group_id = any($1) and c.removed_at is null
           order by c.created_at`),
      ]);
    const by = (list, key) => {
      const m = new Map();
      for (const r of list) {
        if (!m.has(r[key])) m.set(r[key], []);
        m.get(r[key]).push(r);
      }
      return m;
    };
    const allocBy = by(allocations, 'expense_id');
    const payBy = by(payments, 'expense_id');
    for (const g of active) {
      const gid = g.group_id;
      const isOwner = g.role === 'owner';
      out.groups.push({
        id: gid,
        name: g.name,
        kind: g.kind,
        ownerId: g.owner_id,
        archived: g.archived,
        mergedInto: g.merged_into ?? null,
        mergeMap: g.merged_into ? (g.merge_map ?? {}) : null,
        myRole: g.role,
        categoryMap: g.category_map,
        // Dono do grupo vê todos (com e-mail e situação); os demais veem
        // participantes e convidados e, de ex-participantes, só o nome.
        members: members
          .filter((m) => m.group_id === gid)
          .map((m) => ({
            userId: m.user_id,
            name: m.name,
            email: isOwner || m.user_id === me ? m.email : null,
            role: m.role,
            guest: m.guest,
            status: isOwner || m.status === 'active' || m.status === 'invited'
              ? m.status
              : 'former',
          })),
        categories: categories
          .filter((c) => c.group_id === gid)
          .map((c) => ({
            id: c.id,
            name: c.name,
            sort: c.sort,
            percentages: c.percentages,
            archived: c.archived,
          })),
        recurrences: recurrences
          .filter((r) => r.group_id === gid)
          .map((r) => ({
            id: r.id,
            ownerId: r.owner_id,
            // A regra de origem só interessa (e só é exposta) ao dono.
            sourceRuleId: r.owner_id === me ? r.source_rule_id : null,
            categoryId: r.category_id,
            description: r.description,
            override: r.override,
            paused: r.paused,
            createdAt: r.created_at,
            skippedKeys: r.owner_id === me
              ? skipped.filter((k) => k.recurrence_id === r.id).map((k) => k.source_key)
              : [],
          })),
        expenses: expenses
          .filter((e) => e.group_id === gid)
          .map((e) => ({
            id: e.id,
            ownerId: e.owner_id,
            categoryId: e.category_id,
            categoryName: e.category_name,
            description: e.description,
            total: Number(e.total),
            date: iso(e.date),
            dueDate: iso(e.due_date),
            source: e.source,
            sourceKey: e.owner_id === me ? e.source_key : null,
            recurrenceId: e.recurrence_id,
            occurrenceDate: iso(e.occurrence_date),
            overridden: e.overridden,
            notes: e.notes,
            cardId: e.card_id,
            deletedAt: e.deleted_at,
            createdAt: e.created_at,
            updatedAt: e.updated_at,
            allocations: (allocBy.get(e.id) ?? []).map((a) => ({
              userId: a.user_id,
              bp: a.bp,
              amount: Number(a.amount),
            })),
            payments: (payBy.get(e.id) ?? []).map((p) => ({
              id: p.id,
              userId: p.user_id,
              amount: Number(p.amount),
              date: iso(p.date),
              note: p.note,
              settlementId: p.settlement_id,
              recordedBy: p.recorded_by,
            })),
          })),
        cards: cards
          .filter((c) => c.group_id === gid)
          .map((c) => ({
            id: c.id,
            ownerId: c.owner_id,
            ownerName: c.owner_name,
            // O id do cartão no orçamento só interessa (e só é exposto) ao dono.
            cardKey: c.owner_id === me ? c.card_key : null,
            name: c.name,
            color: c.color == null ? null : Number(c.color),
            since: iso(c.since),
          })),
        settlements: settlements
          .filter((s) => s.group_id === gid)
          .map((s) => ({
            id: s.id,
            fromUserId: s.from_user,
            toUserId: s.to_user,
            amount: Number(s.amount),
            date: iso(s.date),
            note: s.note,
            recordedBy: s.recorded_by,
          })),
      });
    }
    res.json(out);
  }));

  // Grupos -------------------------------------------------------------------

  app.post('/shared/groups', authed, wrap(async (req, res) => {
    const name = text(req.body?.name, 'o nome do grupo', 80);
    const kind = KINDS.includes(req.body?.kind) ? req.body.kind : 'household';
    const names = Array.isArray(req.body?.categories) && req.body.categories.length
      ? req.body.categories.map((n) => text(n, 'o nome da categoria', 80))
      : DEFAULT_CATEGORIES;
    const id = await inGroupTx(null, async (c) => {
      if (accessOf?.(req.user).plan === 'gratis') {
        // Em série por usuário, para dois pedidos juntos não passarem do limite.
        await c.query("select pg_advisory_xact_lock(hashtext('share-owner:' || $1))", [req.user.id]);
        const owned = await c.query('select count(*)::int as n from share_groups where owner_id = $1', [req.user.id]);
        if (owned.rows[0].n >= FREE_GROUPS) {
          throw new HttpError(
            402,
            'O plano Grátis tem 1 grupo de despesas compartilhadas. Assine o Básico para criar mais.',
          );
        }
      }
      const { rows } = await c.query(
        'insert into share_groups (owner_id, name, kind) values ($1, $2, $3) returning id',
        [req.user.id, name, kind],
      );
      const gid = rows[0].id;
      await c.query(
        `insert into share_members (group_id, user_id, role, status, invited_by)
         values ($1, $2, 'owner', 'active', $2)`,
        [gid, req.user.id],
      );
      const pct = JSON.stringify({ [req.user.id]: 10000 });
      for (const [i, n] of [...new Set(names)].entries()) {
        await c.query(
          'insert into share_categories (group_id, name, sort, percentages) values ($1, $2, $3, $4)',
          [gid, n, i, pct],
        );
      }
      await audit(c, gid, req.user.id, 'group.created', { name, kind });
      return gid;
    });
    res.status(201).json({ id });
  }));

  app.patch('/shared/groups/:id', authed, wrap(async (req, res) => {
    await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireOwner(m);
      const name = req.body?.name != null ? text(req.body.name, 'o nome do grupo', 80) : m.group_name;
      const kind = KINDS.includes(req.body?.kind) ? req.body.kind : undefined;
      const archived = typeof req.body?.archived === 'boolean' ? req.body.archived : m.archived;
      await c.query(
        `update share_groups set name = $2, kind = coalesce($3, kind), archived = $4,
           updated_at = now() where id = $1`,
        [m.group_id, name, kind ?? null, archived],
      );
      await audit(c, m.group_id, req.user.id, 'group.updated', { name, kind, archived });
    });
    res.status(204).end();
  }));

  /// Junta o grupo :id no grupo `into` (os dois do mesmo dono). Tudo passa
  /// para o grupo de destino: participantes, categorias (mesmo nome = a
  /// mesma), recorrências, despesas com divisões e pagamentos, acertos e
  /// cartões. A mesma despesa nos dois grupos (mesma descrição e valor, a
  /// até 3 dias) fica uma só: a que tem pagamento, senão a do destino. O
  /// grupo de origem é arquivado e aponta para o destino (o app de cada
  /// participante ajusta as próprias referências).
  app.post('/shared/groups/:id/merge', authed, wrap(async (req, res) => {
    const fromId = uuid(req.params.id);
    const intoId = uuid(req.body?.into);
    if (fromId === intoId) throw bad('Escolha outro grupo');
    const out = await inGroupTx(null, async (c) => {
      for (const id of [fromId, intoId].sort()) {
        await c.query("select pg_advisory_xact_lock(hashtext('share:' || $1))", [id]);
      }
      const src = await membership(c, fromId, req.user.id);
      const dst = await membership(c, intoId, req.user.id);
      requireOwner(src);
      requireOwner(dst);
      if (dst.archived) throw bad('O grupo de destino está arquivado');
      if (src.archived) throw bad('Este grupo já está arquivado');

      // Participantes que só estão na origem.
      await c.query(
        `insert into share_members (group_id, user_id, role, status, invited_by, category_map, guest_name)
         select $2, m.user_id, case when m.role = 'owner' then 'manager' else m.role end,
                m.status, m.invited_by, '{}'::jsonb, m.guest_name
         from share_members m where m.group_id = $1
         on conflict (group_id, user_id) do nothing`,
        [fromId, intoId],
      );

      // Categorias: mesmo nome = a mesma; as demais passam para o destino.
      const catMap = {};
      const { rows: srcCats } = await c.query(
        'select * from share_categories where group_id = $1', [fromId]);
      const { rows: dstCats } = await c.query(
        'select * from share_categories where group_id = $1', [intoId]);
      const norm = (v) => String(v ?? '').trim().toLowerCase();
      for (const cat of srcCats) {
        const hit = dstCats.find((d) => norm(d.name) === norm(cat.name) && !d.archived) ??
          dstCats.find((d) => norm(d.name) === norm(cat.name));
        if (hit) {
          catMap[cat.id] = hit.id;
        } else {
          await c.query('update share_categories set group_id = $2, updated_at = now() where id = $1',
            [cat.id, intoId]);
          catMap[cat.id] = cat.id;
        }
      }
      // Escolhas de categoria de cada participante (orçamento → grupo).
      const { rows: maps } = await c.query(
        'select user_id, category_map from share_members where group_id = $1', [fromId]);
      for (const m of maps) {
        const mapped = {};
        for (const [k, v] of Object.entries(m.category_map ?? {})) {
          if (catMap[v]) mapped[k] = catMap[v];
        }
        if (Object.keys(mapped).length) {
          await c.query(
            `update share_members set category_map = $3::jsonb || category_map
             where group_id = $1 and user_id = $2`,
            [intoId, m.user_id, JSON.stringify(mapped)],
          );
        }
      }

      // Recorrências: a mesma regra do mesmo dono fica uma só.
      const recMap = {};
      const { rows: srcRecs } = await c.query(
        'select * from share_recurrences where group_id = $1 and canceled_at is null', [fromId]);
      for (const r of srcRecs) {
        const { rows: same } = await c.query(
          `select id from share_recurrences where group_id = $1 and owner_id = $2
             and source_rule_id = $3 and canceled_at is null`,
          [intoId, r.owner_id, r.source_rule_id]);
        if (same.length) {
          recMap[r.id] = same[0].id;
          await c.query('update share_recurrences set canceled_at = now(), updated_at = now() where id = $1',
            [r.id]);
        } else {
          await c.query(
            `update share_recurrences set group_id = $2, category_id = $3, updated_at = now()
             where id = $1`,
            [r.id, intoId, r.category_id ? (catMap[r.category_id] ?? null) : null]);
          recMap[r.id] = r.id;
        }
      }

      // Despesas.
      const paidSql = `exists (select 1 from share_payments p
        where p.expense_id = e.id and p.deleted_at is null)`;
      const { rows: srcExp } = await c.query(
        `select e.*, ${paidSql} as paid from share_expenses e
         where e.group_id = $1 and e.deleted_at is null order by e.date, e.created_at`,
        [fromId]);
      let moved = 0;
      let merged = 0;
      const kept = [];
      for (const e of srcExp) {
        const { rows: dup } = await c.query(
          `select e.*, ${paidSql} as paid,
             (e.owner_id = $2 and e.source_key is not null and e.source_key = $3) as strong,
             (e.date = $7::date) as samedate
           from share_expenses e
           where e.group_id = $1 and e.deleted_at is null and e.id <> all($6::uuid[]) and (
             (e.owner_id = $2 and e.source_key is not null and e.source_key = $3)
             or (lower(trim(e.description)) = lower(trim($4)) and e.total = $5
                 and abs(e.date - $7::date) <= 3))
           order by (e.owner_id = $2 and e.source_key = $3) desc, abs(e.date - $7::date)
           limit 1`,
          [intoId, e.owner_id, e.source_key, e.description, e.total, kept, e.date]);
        const d = dup[0];
        // Só colapsa (apaga uma das duas) quando é claramente a mesma compra:
        // mesmo dono + source_key, ou mesma data exata. Match só por
        // descrição + valor com datas diferentes mantém as duas (move), para
        // nunca apagar em silêncio uma despesa distinta de valor igual.
        const safeDup = !!d && (d.strong || d.samedate);
        if (d && d.paid && e.paid) {
          // Os dois têm pagamento: mantém os dois (a pessoa decide depois).
          const key = d.owner_id === e.owner_id && d.source_key === e.source_key
            ? (e.source_key ? `${e.source_key}#merge` : null) : e.source_key;
          await c.query(
            `update share_expenses set group_id = $2, source_key = $3,
               category_id = $4, recurrence_id = $5, updated_at = now() where id = $1`,
            [e.id, intoId, key, e.category_id ? (catMap[e.category_id] ?? null) : null,
              e.recurrence_id ? (recMap[e.recurrence_id] ?? null) : null]);
          moved++;
          kept.push(e.id);
          continue;
        }
        if (safeDup && !e.paid) {
          // Claramente a mesma compra e a da origem não tem pagamento: fica a
          // do destino.
          await c.query('update share_expenses set deleted_at = now(), updated_at = now() where id = $1',
            [e.id]);
          merged++;
          kept.push(d.id);
          continue;
        }
        if (safeDup) {
          // Claramente a mesma compra e a da origem tem pagamento: ela fica e a
          // do destino sai.
          await c.query('update share_expenses set deleted_at = now(), updated_at = now() where id = $1',
            [d.id]);
          merged++;
        }
        await c.query(
          `update share_expenses set group_id = $2, category_id = $3, recurrence_id = $4,
             updated_at = now() where id = $1`,
          [e.id, intoId, e.category_id ? (catMap[e.category_id] ?? null) : null,
            e.recurrence_id ? (recMap[e.recurrence_id] ?? null) : null]);
        moved++;
        kept.push(e.id);
      }

      // Acertos e cartões.
      await c.query('update share_settlements set group_id = $2 where group_id = $1', [fromId, intoId]);
      const { rows: cards } = await c.query(
        'select * from share_cards where group_id = $1 and removed_at is null', [fromId]);
      for (const card of cards) {
        const { rows: same } = await c.query(
          `select id from share_cards where group_id = $1 and owner_id = $2 and card_key = $3
             and removed_at is null`, [intoId, card.owner_id, card.card_key]);
        if (same.length) {
          await c.query('update share_expenses set card_id = $2 where card_id = $1', [card.id, same[0].id]);
          await c.query('update share_cards set removed_at = now() where id = $1', [card.id]);
        } else {
          await c.query('update share_cards set group_id = $2, updated_at = now() where id = $1',
            [card.id, intoId]);
        }
      }

      await c.query(
        `update share_groups set archived = true, merged_into = $2, merge_map = $3,
           updated_at = now() where id = $1`,
        [fromId, intoId, JSON.stringify({ categories: catMap })]);
      const summary = { into: intoId, moved, merged };
      await audit(c, fromId, req.user.id, 'group.merged', summary);
      await audit(c, intoId, req.user.id, 'group.merged_from', { from: fromId, moved, merged });
      return summary;
    });
    res.json(out);
  }));

  // Participantes -------------------------------------------------------------

  app.post('/shared/groups/:id/members', authed, wrap(async (req, res) => {
    const email = String(req.body?.email ?? '').trim().toLowerCase();
    const role = ROLES.includes(req.body?.role) ? req.body.role : 'member';
    const out = await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireOwner(m);
      const { rows: users } = await c.query('select id, name from users where email = $1', [email]);
      if (!users.length) {
        throw new HttpError(404, 'Não há usuário do app com este e-mail. Peça ao administrador para criar a conta.');
      }
      const u = users[0];
      if (u.id === req.user.id) throw bad('Você já participa do grupo');
      const { rows: cur } = await c.query(
        'select status from share_members where group_id = $1 and user_id = $2',
        [m.group_id, u.id],
      );
      if (cur[0] && (cur[0].status === 'active' || cur[0].status === 'invited')) {
        throw new HttpError(409, cur[0].status === 'active'
          ? 'Esta pessoa já participa do grupo'
          : 'Esta pessoa já foi convidada');
      }
      await c.query(
        `insert into share_members (group_id, user_id, role, status, invited_by)
         values ($1, $2, $3, 'invited', $4)
         on conflict (group_id, user_id) do update
           set role = excluded.role, status = 'invited', invited_by = excluded.invited_by,
               updated_at = now()`,
        [m.group_id, u.id, role, req.user.id],
      );
      await audit(c, m.group_id, req.user.id, 'member.invited', { userId: u.id, name: u.name, role });
      return { userId: u.id, name: u.name };
    });
    res.status(201).json(out);
  }));

  /// Participante sem login: só o nome e o percentual dele em todas as
  /// categorias ativas (os demais são reduzidos na mesma proporção). Pode ser
  /// vinculado depois a um usuário do app.
  app.post('/shared/groups/:id/guests', authed, wrap(async (req, res) => {
    const name = text(req.body?.name, 'o nome', 80);
    const bp = Number(req.body?.bp ?? 0);
    if (!Number.isInteger(bp) || bp < 0 || bp > 10000) throw bad('Percentual inválido');
    const out = await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireOwner(m);
      const { rows: dup } = await c.query(
        `select 1 from share_members where group_id = $1 and status in ('active', 'invited')
           and lower(guest_name) = lower($2)`,
        [m.group_id, name],
      );
      if (dup.length) throw new HttpError(409, 'Já existe um participante com este nome');
      const { rows } = await c.query(
        `insert into share_members (group_id, user_id, role, status, invited_by, guest_name)
         values ($1, gen_random_uuid(), 'member', 'active', $2, $3) returning user_id`,
        [m.group_id, req.user.id, name],
      );
      const id = rows[0].user_id;
      if (bp > 0) {
        const { rows: cats } = await c.query(
          'select id, percentages from share_categories where group_id = $1 and not archived',
          [m.group_id],
        );
        for (const cat of cats) {
          await c.query(
            'update share_categories set percentages = $2, updated_at = now() where id = $1',
            [cat.id, JSON.stringify(withShare(cat.percentages, m.owner_id, id, bp))],
          );
        }
      }
      await audit(c, m.group_id, req.user.id, 'member.guest', { userId: id, name, bp });
      return { userId: id, name };
    });
    res.status(201).json(out);
  }));

  /// Vincula o participante sem login a um usuário do app (pelo e-mail): tudo
  /// o que era dele (percentuais, partes, pagamentos, acertos) passa para o
  /// usuário, que recebe o convite para aceitar.
  app.post('/shared/groups/:id/guests/:guestId/link', authed, wrap(async (req, res) => {
    const email = String(req.body?.email ?? '').trim().toLowerCase();
    const role = ROLES.includes(req.body?.role) ? req.body.role : 'member';
    const out = await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireOwner(m);
      const guest = uuid(req.params.guestId);
      const { rows: g } = await c.query(
        `select guest_name from share_members where group_id = $1 and user_id = $2
           and guest_name is not null and status = 'active'`,
        [m.group_id, guest],
      );
      if (!g.length) throw notFound();
      const { rows: users } = await c.query('select id, name from users where email = $1', [email]);
      if (!users.length) {
        throw new HttpError(404, 'Não há usuário do app com este e-mail. Peça ao administrador para criar a conta.');
      }
      const u = users[0];
      if (u.id === req.user.id) throw bad('Você já participa do grupo');
      const { rows: cur } = await c.query(
        'select status from share_members where group_id = $1 and user_id = $2',
        [m.group_id, u.id],
      );
      if (cur[0] && (cur[0].status === 'active' || cur[0].status === 'invited')) {
        throw new HttpError(409, cur[0].status === 'active'
          ? 'Esta pessoa já participa do grupo'
          : 'Esta pessoa já foi convidada');
      }
      if (cur[0]) {
        // Ex-participante: a linha antiga sai; o histórico dele fica.
        const { rows: clash } = await c.query(
          `select 1 from share_allocations a join share_expenses e on e.id = a.expense_id
           where e.group_id = $1 and a.user_id = $2
             and exists (select 1 from share_allocations b
                         where b.expense_id = a.expense_id and b.user_id = $3)`,
          [m.group_id, u.id, guest],
        );
        if (clash.length) {
          throw new HttpError(409, 'Esta pessoa já tem parte em despesas em que o participante também tem');
        }
        await c.query('delete from share_members where group_id = $1 and user_id = $2', [
          m.group_id,
          u.id,
        ]);
      }
      const args = [m.group_id, guest, u.id];
      await c.query(
        `update share_members set user_id = $3, guest_name = null, status = 'invited',
           role = $4, invited_by = $5, updated_at = now()
         where group_id = $1 and user_id = $2`,
        [...args, role, req.user.id],
      );
      await c.query(
        `update share_categories
           set percentages = (percentages - $2::text)
                 || jsonb_build_object($3::text, percentages -> $2::text),
               updated_at = now()
         where group_id = $1 and percentages ? $2::text`,
        args,
      );
      await c.query(
        `update share_recurrences
           set override = (override - $2::text) || jsonb_build_object($3::text, override -> $2::text)
         where group_id = $1 and override ? $2::text`,
        args,
      );
      await c.query(
        `update share_allocations a set user_id = $3 from share_expenses e
         where e.id = a.expense_id and e.group_id = $1 and a.user_id = $2`,
        args,
      );
      await c.query(
        `update share_payments p set user_id = $3 from share_expenses e
         where e.id = p.expense_id and e.group_id = $1 and p.user_id = $2`,
        args,
      );
      await c.query(
        'update share_settlements set from_user = $3 where group_id = $1 and from_user = $2',
        args,
      );
      await c.query(
        'update share_settlements set to_user = $3 where group_id = $1 and to_user = $2',
        args,
      );
      await c.query(
        `update share_expenses set updated_at = now() where group_id = $1 and id in
           (select expense_id from share_allocations where user_id = $2)`,
        [m.group_id, u.id],
      );
      await audit(c, m.group_id, req.user.id, 'member.linked', {
        userId: u.id,
        name: u.name,
        guestName: g[0].guest_name,
        role,
      });
      return { userId: u.id, name: u.name };
    });
    res.status(201).json(out);
  }));

  /// Quem sai da divisão: o percentual dele nas categorias e recorrências
  /// passa para o dono. Com [reassign] (convite recusado ou cancelado, a
  /// pessoa nunca participou), as partes dele em despesas sem pagamento dele
  /// também passam para o dono. Devolve as categorias alteradas.
  async function releaseShares(c, groupId, ownerId, target, { reassign = false } = {}) {
    const moved = [];
    const { rows: cats } = await c.query(
      'select id, name, percentages from share_categories where group_id = $1',
      [groupId],
    );
    for (const cat of cats) {
      const p = { ...cat.percentages };
      const bp = Number(p[target] ?? 0);
      if (!bp) continue;
      delete p[target];
      p[ownerId] = Number(p[ownerId] ?? 0) + bp;
      await c.query(
        'update share_categories set percentages = $2, updated_at = now() where id = $1',
        [cat.id, JSON.stringify(p)],
      );
      moved.push(cat.name);
    }
    const { rows: recs } = await c.query(
      `select id, override from share_recurrences
       where group_id = $1 and override ? $2 and canceled_at is null`,
      [groupId, target],
    );
    for (const r of recs) {
      const p = { ...r.override };
      const bp = Number(p[target] ?? 0);
      delete p[target];
      p[ownerId] = Number(p[ownerId] ?? 0) + bp;
      await c.query('update share_recurrences set override = $2 where id = $1', [
        r.id,
        JSON.stringify(p),
      ]);
    }
    if (reassign) {
      const { rows: allocs } = await c.query(
        `select a.expense_id, a.bp, a.amount from share_allocations a
         join share_expenses e on e.id = a.expense_id
         where e.group_id = $1 and e.deleted_at is null and a.user_id = $2
           and not exists (select 1 from share_payments p where p.expense_id = a.expense_id
                           and p.user_id = $2 and p.deleted_at is null)`,
        [groupId, target],
      );
      for (const a of allocs) {
        await c.query('delete from share_allocations where expense_id = $1 and user_id = $2', [
          a.expense_id,
          target,
        ]);
        await c.query(
          `insert into share_allocations (expense_id, user_id, bp, amount) values ($1, $2, $3, $4)
           on conflict (expense_id, user_id) do update
             set bp = share_allocations.bp + excluded.bp,
                 amount = share_allocations.amount + excluded.amount`,
          [a.expense_id, ownerId, a.bp, a.amount],
        );
        await c.query('update share_expenses set updated_at = now() where id = $1', [a.expense_id]);
      }
    }
    return moved;
  }

  async function respondInvite(req, accept) {
    await inGroupTx(req.params.id, async (c) => {
      const { rows } = await c.query(
        `update share_members set status = $3, updated_at = now()
         where group_id = $1 and user_id = $2 and status = 'invited' returning role`,
        [uuid(req.params.id), req.user.id, accept ? 'active' : 'rejected'],
      );
      if (!rows.length) throw notFound();
      if (!accept) {
        const { rows: g } = await c.query('select owner_id from share_groups where id = $1', [
          req.params.id,
        ]);
        await releaseShares(c, req.params.id, g[0].owner_id, req.user.id, { reassign: true });
      }
      await audit(c, req.params.id, req.user.id, accept ? 'member.accepted' : 'member.rejected', {
        userId: req.user.id,
        name: req.user.name,
      });
    });
  }
  app.post('/shared/groups/:id/accept', authed, wrap(async (req, res) => {
    await respondInvite(req, true);
    res.status(204).end();
  }));
  app.post('/shared/groups/:id/reject', authed, wrap(async (req, res) => {
    await respondInvite(req, false);
    res.status(204).end();
  }));

  app.patch('/shared/groups/:id/members/:userId', authed, wrap(async (req, res) => {
    const role = req.body?.role;
    if (!ROLES.includes(role)) throw bad('Papel inválido');
    await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireOwner(m);
      const { rows } = await c.query(
        `update share_members set role = $3, updated_at = now()
         where group_id = $1 and user_id = $2 and role <> 'owner' and guest_name is null
           and status in ('active', 'invited') returning user_id`,
        [m.group_id, uuid(req.params.userId), role],
      );
      if (!rows.length) throw notFound();
      await audit(c, m.group_id, req.user.id, 'member.role', { userId: req.params.userId, role });
    });
    res.status(204).end();
  }));

  /// Dono revoga um participante, ou o próprio participante sai do grupo.
  /// O percentual de quem sai passa para o dono do grupo; as divisões já
  /// lançadas continuam como estavam.
  app.delete('/shared/groups/:id/members/:userId', authed, wrap(async (req, res) => {
    await inGroupTx(req.params.id, async (c) => {
      const target = uuid(req.params.userId);
      const self = target === req.user.id;
      const m = await membership(c, req.params.id, req.user.id);
      if (self && m.role === 'owner') throw bad('O dono não pode sair do próprio grupo');
      if (!self) requireOwner(m);
      const { rows: before } = await c.query(
        'select status from share_members where group_id = $1 and user_id = $2',
        [m.group_id, target],
      );
      const { rows } = await c.query(
        `update share_members set status = $3, updated_at = now()
         where group_id = $1 and user_id = $2 and status in ('active', 'invited')
         returning user_id`,
        [m.group_id, target, self ? 'left' : 'revoked'],
      );
      if (!rows.length) throw notFound();
      const moved = await releaseShares(c, m.group_id, m.owner_id, target, {
        reassign: before[0]?.status === 'invited',
      });
      await audit(c, m.group_id, req.user.id, self ? 'member.left' : 'member.revoked', {
        userId: target,
        movedCategories: moved,
      });
    });
    res.status(204).end();
  }));

  // Cartões do grupo -------------------------------------------------------------

  /// Põe (ou atualiza) um cartão meu entre os cartões do grupo. Todos os
  /// participantes passam a vê-lo, com as compras dele no grupo.
  app.put('/shared/groups/:id/cards', authed, wrap(async (req, res) => {
    const b = req.body ?? {};
    const cardKey = text(b.cardKey, 'o cartão', 200);
    const name = text(b.name, 'o nome do cartão', 80);
    const n = b.color == null ? null : Number(b.color);
    const color = Number.isInteger(n) && n >= 0 && n <= 0xffffffff ? n : null;
    const since = optDate(b.since);
    const out = await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireManager(m);
      if (m.archived) throw bad('Grupo arquivado');
      const { rows } = await c.query(
        `select * from share_cards where group_id = $1 and owner_id = $2 and card_key = $3
           and removed_at is null`,
        [m.group_id, req.user.id, cardKey],
      );
      if (rows.length) {
        const cur = rows[0];
        const changed = cur.name !== name || (cur.color == null ? null : Number(cur.color)) !== color ||
          iso(cur.since) !== since;
        if (changed) {
          await c.query(
            `update share_cards set name = $2, color = $3, since = $4, updated_at = now()
             where id = $1`,
            [cur.id, name, color, since],
          );
        }
        return { id: cur.id, created: false };
      }
      const { rows: ins } = await c.query(
        `insert into share_cards (group_id, owner_id, card_key, name, color, since)
         values ($1, $2, $3, $4, $5, $6) returning id`,
        [m.group_id, req.user.id, cardKey, name, color, since],
      );
      await audit(c, m.group_id, req.user.id, 'card.linked', { cardId: ins[0].id, name });
      return { id: ins[0].id, created: true };
    });
    res.status(out.created ? 201 : 200).json(out);
  }));

  /// Tira um cartão meu do grupo. As compras já compartilhadas continuam.
  app.delete('/shared/groups/:id/cards/:cardKey', authed, wrap(async (req, res) => {
    await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      const { rows } = await c.query(
        `update share_cards set removed_at = now(), updated_at = now()
         where group_id = $1 and owner_id = $2 and card_key = $3 and removed_at is null
         returning id, name`,
        [m.group_id, req.user.id, String(req.params.cardKey).slice(0, 200)],
      );
      if (!rows.length) throw notFound();
      await audit(c, m.group_id, req.user.id, 'card.unlinked', {
        cardId: rows[0].id,
        name: rows[0].name,
      });
    });
    res.status(204).end();
  }));

  /// Cartão do grupo de [userId] com o id [cardKey] do orçamento dele.
  async function shareCardOf(c, groupId, userId, cardKey) {
    if (cardKey == null || cardKey === '') return null;
    const { rows } = await c.query(
      `select id from share_cards where group_id = $1 and owner_id = $2 and card_key = $3
         and removed_at is null`,
      [groupId, userId, String(cardKey).slice(0, 200)],
    );
    return rows[0]?.id ?? null;
  }

  // Categorias e percentuais ----------------------------------------------------

  app.post('/shared/groups/:id/categories', authed, wrap(async (req, res) => {
    const name = text(req.body?.name, 'o nome da categoria', 80);
    const id = await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireManager(m);
      const r = checkPercentages(req.body?.percentages, await activeIds(c, m.group_id));
      if (r.error) throw bad(r.error);
      const { rows } = await c.query(
        `insert into share_categories (group_id, name, sort, percentages)
         values ($1, $2, (select coalesce(max(sort), 0) + 1 from share_categories where group_id = $1), $3)
         returning id`,
        [m.group_id, name, JSON.stringify(toObject(r.list))],
      );
      await audit(c, m.group_id, req.user.id, 'category.created', {
        categoryId: rows[0].id,
        name,
        percentages: toObject(r.list),
      });
      return rows[0].id;
    });
    res.status(201).json({ id });
  }));

  /// Altera nome/percentuais (valem para as próximas despesas) ou arquiva.
  app.patch('/shared/categories/:id', authed, wrap(async (req, res) => {
    const { rows } = await pool.query('select group_id from share_categories where id = $1', [
      uuid(req.params.id),
    ]);
    if (!rows.length) throw notFound();
    const gid = rows[0].group_id;
    await inGroupTx(gid, async (c) => {
      const m = await membership(c, gid, req.user.id);
      requireManager(m);
      const cat = await categoryOf(c, gid, req.params.id);
      const name = req.body?.name != null ? text(req.body.name, 'o nome da categoria', 80) : cat.name;
      let percentages = cat.percentages;
      if (req.body?.percentages !== undefined) {
        const r = checkPercentages(req.body.percentages, await activeIds(c, gid));
        if (r.error) throw bad(r.error);
        percentages = toObject(r.list);
      }
      const archived = typeof req.body?.archived === 'boolean' ? req.body.archived : cat.archived;
      await c.query(
        `update share_categories set name = $2, percentages = $3, archived = $4, updated_at = now()
         where id = $1`,
        [cat.id, name, JSON.stringify(percentages), archived],
      );
      await audit(c, gid, req.user.id, 'category.updated', {
        categoryId: cat.id,
        name,
        before: cat.percentages,
        after: percentages,
        archived,
      });
    });
    res.status(204).end();
  }));

  /// Aplica os percentuais atuais às despesas ainda sem pagamento (e sem
  /// exceção manual). As já pagas mantêm a divisão original.
  app.post('/shared/groups/:id/recalculate', authed, wrap(async (req, res) => {
    const updated = await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      requireManager(m);
      const onlyCat = req.body?.categoryId ? uuid(req.body.categoryId) : null;
      const { rows } = await c.query(
        `select e.* from share_expenses e
         where e.group_id = $1 and e.deleted_at is null and not e.overridden
           and e.category_id is not null and ($2::uuid is null or e.category_id = $2)
           and not exists (select 1 from share_payments p
                           where p.expense_id = e.id and p.deleted_at is null)`,
        [m.group_id, onlyCat],
      );
      let n = 0;
      for (const e of rows) {
        const cat = await categoryOf(c, m.group_id, e.category_id);
        const rec = e.recurrence_id
          ? (await c.query('select * from share_recurrences where id = $1', [e.recurrence_id])).rows[0]
          : null;
        const shares = await defaultShares(c, m.group_id, cat, rec);
        const before = await currentShares(c, e.id);
        const same = before.length === shares.length &&
          shares.every((s) => before.some((b) => b.userId === s.userId && b.bp === s.bp));
        if (same) continue;
        await writeAllocations(c, e.id, e.total, shares);
        await c.query('update share_expenses set updated_at = now() where id = $1', [e.id]);
        n++;
      }
      await audit(c, m.group_id, req.user.id, 'allocations.recalculated', {
        categoryId: onlyCat,
        updated: n,
      });
      return n;
    });
    res.json({ updated });
  }));

  /// Onde o usuário pode lançar uma despesa compartilhada: categorias com
  /// percentuais completos dos grupos ativos que ele administra. A categoria
  /// já usada para [budgetCategoryId] vem primeiro.
  async function shareOptions(userId, budgetCategoryId) {
    const { rows } = await pool.query(
      `select g.id as group_id, g.name as group_name, c.id, c.name, c.percentages,
              m.category_map
       from share_members m
       join share_groups g on g.id = m.group_id and not g.archived
       join share_categories c on c.group_id = g.id and not c.archived
       where m.user_id = $1 and m.status = 'active' and m.role in ('owner', 'manager')
       order by g.created_at, c.sort, c.name`,
      [userId],
    );
    const out = [];
    const ids = {};
    for (const r of rows) {
      ids[r.group_id] ??= await activeIds(pool, r.group_id);
      const chk = checkPercentages(r.percentages, ids[r.group_id]);
      if (chk.error) continue;
      out.push({
        groupId: r.group_id,
        groupName: r.group_name,
        categoryId: r.id,
        categoryName: r.name,
        shares: chk.list,
        suggested: !!budgetCategoryId && r.category_map?.[budgetCategoryId] === r.id,
      });
    }
    return out.sort((a, b) => b.suggested - a.suggested);
  }

  /// Nomes de quem está na divisão de um grupo.
  async function memberNames(groupId) {
    const { rows } = await pool.query(
      `select m.user_id, coalesce(m.guest_name, u.name) as name
       from share_members m left join users u on u.id = m.user_id
       where m.group_id = $1 and m.status in ('active', 'invited')`,
      [groupId],
    );
    return Object.fromEntries(rows.map((r) => [r.user_id, r.name]));
  }

  // Despesas -------------------------------------------------------------------

  /// Compartilha uma despesa (idempotente por origem: a mesma transação ou
  /// ocorrência devolve a despesa já existente, atualizando valor e datas).
  app.post('/shared/expenses', authed, wrap(async (req, res) => {
    const out = await upsertExpense(req.user.id, req.body ?? {});
    res.status(out.created ? 201 : 200).json(out);
  }));

  async function upsertExpense(userId, b) {
    const groupId = uuid(b.groupId);
    return inGroupTx(groupId, async (c) => {
      const m = await membership(c, groupId, userId);
      requireManager(m);
      if (m.archived) throw bad('Grupo arquivado');
      const description = text(b.description, 'a descrição');
      const total = cents(b.total);
      const d = date(b.date);
      const due = optDate(b.dueDate);
      const source = SOURCES.includes(b.source) ? b.source : 'manual';
      const sourceKey = b.sourceKey == null ? null : String(b.sourceKey).slice(0, 200);
      const notes = String(b.notes ?? '').slice(0, 1000);
      // Compra num cartão do grupo: guarda de qual (todos veem o cartão).
      const cardId = await shareCardOf(c, groupId, userId, b.cardKey);
      let rec = null;
      if (b.recurrenceId) {
        const { rows } = await c.query(
          `select * from share_recurrences where id = $1 and group_id = $2
             and owner_id = $3 and canceled_at is null`,
          [uuid(b.recurrenceId), groupId, userId],
        );
        if (!rows.length) throw bad('Recorrência compartilhada não encontrada');
        rec = rows[0];
      }
      if (sourceKey) {
        const { rows } = await c.query(
          `select * from share_expenses where group_id = $1 and owner_id = $2
             and source_key = $3 and deleted_at is null`,
          [groupId, userId, sourceKey],
        );
        if (!rows.length && rec) {
          // Ocorrência excluída do grupo ("só esta"): não volta a ser compartilhada.
          const { rows: gone } = await c.query(
            `select id from share_expenses where group_id = $1 and owner_id = $2
               and source_key = $3 and recurrence_id = $4 and deleted_at is not null
             order by deleted_at desc limit 1`,
            [groupId, userId, sourceKey, rec.id],
          );
          if (gone.length) return { id: gone[0].id, created: false, skipped: true };
        }
        if (rows.length) {
          const e = rows[0];
          // Já compartilhada: só acompanha a origem (valor, datas, descrição);
          // a divisão gravada é mantida.
          // A origem pode mudar de conta para cartão (ou o contrário) quando
          // quem pagou vincula a despesa a um cartão.
          const newSource = SOURCES.includes(b.source) ? b.source : e.source;
          const changed = Number(e.total) !== total || iso(e.date) !== d ||
            iso(e.due_date) !== due || e.description !== description ||
            e.source !== newSource;
          if (cardId && e.card_id !== cardId) {
            await c.query('update share_expenses set card_id = $2 where id = $1', [e.id, cardId]);
          }
          if (changed) {
            await c.query(
              `update share_expenses set total = $2, date = $3, due_date = $4, description = $5,
                 source = $6, updated_at = now() where id = $1`,
              [e.id, total, d, due, description, newSource],
            );
            if (Number(e.total) !== total) {
              await writeAllocations(c, e.id, total, await currentShares(c, e.id));
            }
            await audit(c, groupId, userId, 'expense.updated', {
              expenseId: e.id,
              description,
              before: { total: Number(e.total), date: iso(e.date) },
              after: { total, date: d },
            });
          }
          return { id: e.id, created: false };
        }
      }
      const cat = await categoryOf(c, groupId, b.categoryId ?? rec?.category_id);
      if (cat.archived) throw bad('Categoria arquivada');
      const ids = await activeIds(c, groupId);
      let shares;
      const override = b.override ?? null;
      if (override) {
        const r = checkPercentages(override, ids);
        if (r.error) throw bad(r.error);
        shares = r.list;
        if (b.updateDefault === true) {
          await c.query(
            'update share_categories set percentages = $2, updated_at = now() where id = $1',
            [cat.id, JSON.stringify(toObject(shares))],
          );
          await audit(c, groupId, userId, 'category.updated', {
            categoryId: cat.id,
            name: cat.name,
            before: cat.percentages,
            after: toObject(shares),
          });
        }
      } else {
        shares = await defaultShares(c, groupId, cat, rec);
      }
      const overridden = !!override && b.updateDefault !== true;
      const { rows } = await c.query(
        `insert into share_expenses (group_id, owner_id, category_id, category_name, description,
           total, date, due_date, source, source_key, recurrence_id, occurrence_date,
           overridden, notes, card_id)
         values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15) returning id`,
        [groupId, userId, cat.id, cat.name, description, total, d, due, source, sourceKey,
          rec?.id ?? null, optDate(b.occurrenceDate), overridden, notes, cardId],
      );
      const id = rows[0].id;
      const alloc = await writeAllocations(c, id, total, shares);
      if (b.budgetCategoryId) {
        await c.query(
          `update share_members set category_map = category_map || $3::jsonb
           where group_id = $1 and user_id = $2`,
          [groupId, userId, JSON.stringify({ [String(b.budgetCategoryId).slice(0, 200)]: cat.id })],
        );
      }
      await audit(c, groupId, userId, 'expense.created', {
        expenseId: id,
        description,
        total,
        category: cat.name,
        allocations: alloc,
        overridden,
      });
      return { id, created: true };
    });
  }

  /// Edita uma despesa. `override`: objeto = divisão manual só desta
  /// despesa; `null` = volta ao padrão da categoria.
  app.patch('/shared/expenses/:id', authed, wrap(async (req, res) => {
    const { rows } = await pool.query('select group_id from share_expenses where id = $1', [
      uuid(req.params.id),
    ]);
    if (!rows.length) throw notFound();
    await inGroupTx(rows[0].group_id, async (c) => {
      const { e, m } = await expenseFor(c, req.params.id, req.user.id);
      if (e.owner_id !== req.user.id) requireManager(m);
      const b = req.body ?? {};
      const description = b.description != null ? text(b.description, 'a descrição') : e.description;
      const total = b.total != null ? cents(b.total) : Number(e.total);
      const d = b.date != null ? date(b.date) : iso(e.date);
      const due = b.dueDate !== undefined ? optDate(b.dueDate) : iso(e.due_date);
      const notes = b.notes != null ? String(b.notes).slice(0, 1000) : e.notes;
      let cat = e.category_id ? await categoryOf(c, e.group_id, e.category_id) : null;
      const catChanged = b.categoryId != null && b.categoryId !== e.category_id;
      if (catChanged) cat = await categoryOf(c, e.group_id, b.categoryId);
      let shares = await currentShares(c, e.id);
      let overridden = e.overridden;
      let reason = null;
      if (b.override !== undefined) {
        requireManager(m);
        if (b.override === null) {
          if (!cat) throw bad('Escolha uma categoria');
          const rec = e.recurrence_id
            ? (await c.query('select * from share_recurrences where id = $1', [e.recurrence_id])).rows[0]
            : null;
          shares = await defaultShares(c, e.group_id, cat, rec);
          overridden = false;
          reason = 'reset';
        } else {
          const r = checkPercentages(b.override, await activeIds(c, e.group_id));
          if (r.error) throw bad(r.error);
          shares = r.list;
          overridden = true;
          reason = 'override';
          if (b.updateDefault === true && cat) {
            await c.query(
              'update share_categories set percentages = $2, updated_at = now() where id = $1',
              [cat.id, JSON.stringify(toObject(shares))],
            );
            overridden = false;
            await audit(c, e.group_id, req.user.id, 'category.updated', {
              categoryId: cat.id,
              name: cat.name,
              before: cat.percentages,
              after: toObject(shares),
            });
          }
        }
      } else if (catChanged && !e.overridden) {
        shares = await defaultShares(c, e.group_id, cat, null);
        reason = 'category';
      }
      await c.query(
        `update share_expenses set description = $2, total = $3, date = $4, due_date = $5,
           notes = $6, category_id = $7, category_name = $8, overridden = $9, updated_at = now()
         where id = $1`,
        [e.id, description, total, d, due, notes, cat?.id ?? null, cat?.name ?? e.category_name,
          overridden],
      );
      const alloc = await writeAllocations(c, e.id, total, shares);
      await audit(c, e.group_id, req.user.id, reason === 'override' ? 'allocation.override' : 'expense.updated', {
        expenseId: e.id,
        description,
        before: { total: Number(e.total), date: iso(e.date), category: e.category_name },
        after: { total, date: d, category: cat?.name ?? e.category_name },
        allocations: alloc,
        reason,
      });
    });
    res.status(204).end();
  }));

  app.delete('/shared/expenses/:id', authed, wrap(async (req, res) => {
    const { rows } = await pool.query('select group_id from share_expenses where id = $1', [
      uuid(req.params.id),
    ]);
    if (!rows.length) throw notFound();
    await inGroupTx(rows[0].group_id, async (c) => {
      const { e, m } = await expenseFor(c, req.params.id, req.user.id);
      if (e.owner_id !== req.user.id) requireManager(m);
      await c.query('update share_expenses set deleted_at = now(), updated_at = now() where id = $1', [e.id]);
      await audit(c, e.group_id, req.user.id, 'expense.deleted', {
        expenseId: e.id,
        description: e.description,
        total: Number(e.total),
      });
    });
    res.status(204).end();
  }));

  // Pagamentos e acertos --------------------------------------------------------

  /// Quem pode registrar pagamento da parte de `payer`: o próprio, o dono
  /// da despesa (quem recebe) ou o dono/gestor do grupo.
  function canRecordFor(m, e, me, payer) {
    return me === payer || e.owner_id === me || canManage(m);
  }

  app.post('/shared/expenses/:id/payments', authed, wrap(async (req, res) => {
    const { rows } = await pool.query('select group_id from share_expenses where id = $1', [
      uuid(req.params.id),
    ]);
    if (!rows.length) throw notFound();
    const id = await inGroupTx(rows[0].group_id, async (c) => {
      const { e, m } = await expenseFor(c, req.params.id, req.user.id);
      const payer = String(req.body?.userId ?? req.user.id);
      if (!canRecordFor(m, e, req.user.id, payer)) {
        throw new HttpError(403, 'Você só pode registrar o pagamento da sua parte');
      }
      if (payer === e.owner_id) throw bad('A parte de quem pagou a conta já está quitada');
      const { rows: al } = await c.query(
        'select amount from share_allocations where expense_id = $1 and user_id = $2',
        [e.id, payer],
      );
      if (!al.length) throw bad('Esta pessoa não tem parte nesta despesa');
      const amount = cents(req.body?.amount);
      const paid = (await paidByUser(c, e.id))[payer] ?? 0;
      const open = Number(al[0].amount) - paid;
      if (amount > open) {
        throw bad(`O valor passa do saldo em aberto (R$ ${(open / 100).toFixed(2).replace('.', ',')})`);
      }
      const d = date(req.body?.date, 'a data do pagamento');
      const note = String(req.body?.note ?? '').slice(0, 500);
      const { rows: p } = await c.query(
        `insert into share_payments (expense_id, user_id, amount, date, note, recorded_by)
         values ($1, $2, $3, $4, $5, $6) returning id`,
        [e.id, payer, amount, d, note, req.user.id],
      );
      await audit(c, e.group_id, req.user.id, 'payment.recorded', {
        expenseId: e.id,
        description: e.description,
        userId: payer,
        amount,
        date: d,
      });
      return p[0].id;
    });
    res.status(201).json({ id });
  }));

  app.delete('/shared/payments/:id', authed, wrap(async (req, res) => {
    const { rows } = await pool.query(
      `select p.*, e.group_id from share_payments p join share_expenses e on e.id = p.expense_id
       where p.id = $1 and p.deleted_at is null`,
      [uuid(req.params.id)],
    );
    if (!rows.length) throw notFound();
    const p = rows[0];
    await inGroupTx(p.group_id, async (c) => {
      const m = await membership(c, p.group_id, req.user.id);
      const { rows: es } = await c.query('select * from share_expenses where id = $1', [p.expense_id]);
      if (!canRecordFor(m, es[0], req.user.id, p.user_id)) throw new HttpError(403, 'Sem permissão');
      if (p.settlement_id) throw bad('Este pagamento veio de um acerto: desfaça o acerto');
      await c.query('update share_payments set deleted_at = now() where id = $1', [p.id]);
      await audit(c, p.group_id, req.user.id, 'payment.deleted', {
        expenseId: p.expense_id,
        userId: p.user_id,
        amount: Number(p.amount),
      });
    });
    res.status(204).end();
  }));

  /// Acerto: `from` transfere a `to`. Quita, da mais antiga para a mais
  /// nova, as partes em aberto de `from` nas despesas pagas por `to`.
  app.post('/shared/groups/:id/settlements', authed, wrap(async (req, res) => {
    const out = await inGroupTx(req.params.id, async (c) => {
      const m = await membership(c, req.params.id, req.user.id);
      const from = uuid(req.body?.fromUserId);
      const to = uuid(req.body?.toUserId);
      if (from === to) throw bad('Escolha duas pessoas diferentes');
      if (req.user.id !== from && req.user.id !== to && !canManage(m)) {
        throw new HttpError(403, 'Você só pode registrar acertos em que participa');
      }
      const amount = cents(req.body?.amount);
      const d = date(req.body?.date, 'a data do acerto');
      const note = String(req.body?.note ?? '').slice(0, 500);
      const { rows: open } = await c.query(
        `select e.id, e.description, a.amount - coalesce((
             select sum(p.amount) from share_payments p
             where p.expense_id = e.id and p.user_id = $2 and p.deleted_at is null), 0) as open
         from share_expenses e join share_allocations a on a.expense_id = e.id and a.user_id = $2
         where e.group_id = $1 and e.owner_id = $3 and e.deleted_at is null
         order by coalesce(e.due_date, e.date), e.date, e.created_at`,
        [m.group_id, from, to],
      );
      const totalOpen = open.reduce((a, r) => a + Math.max(0, Number(r.open)), 0);
      if (amount > totalOpen) {
        throw bad(`O valor passa do que está em aberto (R$ ${(totalOpen / 100).toFixed(2).replace('.', ',')})`);
      }
      const { rows: s } = await c.query(
        `insert into share_settlements (group_id, from_user, to_user, amount, date, note, recorded_by)
         values ($1, $2, $3, $4, $5, $6, $7) returning id`,
        [m.group_id, from, to, amount, d, note, req.user.id],
      );
      let left = amount;
      const applied = [];
      for (const r of open) {
        if (left <= 0) break;
        const take = Math.min(left, Number(r.open));
        if (take <= 0) continue;
        await c.query(
          `insert into share_payments (expense_id, user_id, amount, date, note, settlement_id, recorded_by)
           values ($1, $2, $3, $4, $5, $6, $7)`,
          [r.id, from, take, d, note, s[0].id, req.user.id],
        );
        applied.push({ expenseId: r.id, description: r.description, amount: take });
        left -= take;
      }
      await audit(c, m.group_id, req.user.id, 'settlement.recorded', {
        settlementId: s[0].id,
        fromUserId: from,
        toUserId: to,
        amount,
        date: d,
        applied,
      });
      return { id: s[0].id, applied };
    });
    res.status(201).json(out);
  }));

  app.delete('/shared/settlements/:id', authed, wrap(async (req, res) => {
    const { rows } = await pool.query(
      'select * from share_settlements where id = $1 and deleted_at is null',
      [uuid(req.params.id)],
    );
    if (!rows.length) throw notFound();
    const s = rows[0];
    await inGroupTx(s.group_id, async (c) => {
      const m = await membership(c, s.group_id, req.user.id);
      if (req.user.id !== s.from_user && req.user.id !== s.to_user && !canManage(m)) {
        throw new HttpError(403, 'Sem permissão');
      }
      await c.query('update share_settlements set deleted_at = now() where id = $1', [s.id]);
      await c.query('update share_payments set deleted_at = now() where settlement_id = $1', [s.id]);
      await audit(c, s.group_id, req.user.id, 'settlement.deleted', {
        settlementId: s.id,
        fromUserId: s.from_user,
        toUserId: s.to_user,
        amount: Number(s.amount),
      });
    });
    res.status(204).end();
  }));

  // Recorrências -----------------------------------------------------------------

  app.post('/shared/recurrences', authed, wrap(async (req, res) => {
    const b = req.body ?? {};
    const groupId = uuid(b.groupId);
    const id = await inGroupTx(groupId, async (c) => {
      const m = await membership(c, groupId, req.user.id);
      requireManager(m);
      const cat = await categoryOf(c, groupId, b.categoryId);
      const ruleId = text(b.sourceRuleId, 'a regra recorrente');
      let override = null;
      if (b.override) {
        const r = checkPercentages(b.override, await activeIds(c, groupId));
        if (r.error) throw bad(r.error);
        override = toObject(r.list);
      }
      const description = text(b.description, 'a descrição');
      try {
        const { rows } = await c.query(
          `insert into share_recurrences (group_id, owner_id, source_rule_id, category_id,
             description, override) values ($1, $2, $3, $4, $5, $6) returning id`,
          [groupId, req.user.id, ruleId, cat.id, description, override && JSON.stringify(override)],
        );
        await audit(c, groupId, req.user.id, 'recurrence.created', {
          recurrenceId: rows[0].id,
          description,
          category: cat.name,
          override,
        });
        return rows[0].id;
      } catch (err) {
        if (err.code === '23505') throw new HttpError(409, 'Esta recorrência já está compartilhada no grupo');
        throw err;
      }
    });
    res.status(201).json({ id });
  }));

  async function recurrenceFor(c, id, userId) {
    const { rows } = await c.query(
      'select * from share_recurrences where id = $1 and canceled_at is null',
      [uuid(id)],
    );
    if (!rows.length) throw notFound();
    const r = rows[0];
    const m = await membership(c, r.group_id, userId);
    if (r.owner_id !== userId) requireOwner(m);
    return { r, m };
  }

  app.patch('/shared/recurrences/:id', authed, wrap(async (req, res) => {
    const { rows } = await pool.query('select group_id from share_recurrences where id = $1', [
      uuid(req.params.id),
    ]);
    if (!rows.length) throw notFound();
    await inGroupTx(rows[0].group_id, async (c) => {
      const { r } = await recurrenceFor(c, req.params.id, req.user.id);
      const b = req.body ?? {};
      const cat = b.categoryId != null ? await categoryOf(c, r.group_id, b.categoryId) : null;
      let override = r.override;
      if (b.override !== undefined) {
        if (b.override === null) override = null;
        else {
          const x = checkPercentages(b.override, await activeIds(c, r.group_id));
          if (x.error) throw bad(x.error);
          override = toObject(x.list);
        }
      }
      const paused = typeof b.paused === 'boolean' ? b.paused : r.paused;
      const description = b.description != null ? text(b.description, 'a descrição') : r.description;
      await c.query(
        `update share_recurrences set category_id = $2, override = $3, paused = $4,
           description = $5, updated_at = now() where id = $1`,
        [r.id, cat?.id ?? r.category_id, override && JSON.stringify(override), paused, description],
      );
      await audit(c, r.group_id, req.user.id, paused !== r.paused
        ? (paused ? 'recurrence.paused' : 'recurrence.resumed')
        : 'recurrence.updated', { recurrenceId: r.id, description, override });
    });
    res.status(204).end();
  }));

  /// Encerra o compartilhamento da recorrência. Ocorrências passadas e as
  /// que já têm pagamento ficam; as futuras sem pagamento saem. Com `from`
  /// ("esta e as próximas"), saem as sem pagamento a partir dessa data.
  app.delete('/shared/recurrences/:id', authed, wrap(async (req, res) => {
    const { rows } = await pool.query('select group_id from share_recurrences where id = $1', [
      uuid(req.params.id),
    ]);
    if (!rows.length) throw notFound();
    const today = date(req.query.today ?? new Date().toISOString().slice(0, 10));
    const from = req.query.from ? date(req.query.from) : null;
    const removed = await inGroupTx(rows[0].group_id, async (c) => {
      const { r } = await recurrenceFor(c, req.params.id, req.user.id);
      await c.query('update share_recurrences set canceled_at = now() where id = $1', [r.id]);
      const { rowCount } = await c.query(
        `update share_expenses e set deleted_at = now(), updated_at = now()
         where e.recurrence_id = $1 and e.deleted_at is null
           and (case when $3::date is null then e.date > $2 else e.date >= $3 end)
           and not exists (select 1 from share_payments p
                           where p.expense_id = e.id and p.deleted_at is null)`,
        [r.id, today, from],
      );
      await audit(c, r.group_id, req.user.id, 'recurrence.canceled', {
        recurrenceId: r.id,
        description: r.description,
        removedFuture: rowCount,
      });
      return rowCount;
    });
    res.json({ removed });
  }));

  // Histórico -------------------------------------------------------------------

  app.get('/shared/groups/:id/history', authed, wrap(async (req, res) => {
    const m = await membership(pool, req.params.id, req.user.id);
    const { rows } = await pool.query(
      `select a.id, a.action, a.details, a.at, a.actor_id, u.name as actor_name
       from share_audit a left join users u on u.id = a.actor_id
       where a.group_id = $1 order by a.at desc, a.id desc limit 500`,
      [m.group_id],
    );
    res.json({
      history: rows.map((r) => ({
        id: Number(r.id),
        action: r.action,
        details: r.details,
        at: r.at,
        actorId: r.actor_id,
        actorName: r.actor_name,
      })),
    });
  }));

  return { upsertExpense, shareOptions, memberNames };
}

module.exports = { mountShared, DEFAULT_CATEGORIES, withShare };
