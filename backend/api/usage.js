// Uso do app no painel do negócio: acessos por tela, telas mais usadas e
// quais usuários usam com facilidade. Guarda só uma contagem por pessoa, dia
// e tela: nunca valores, descrições nem o que foi digitado.

const TZ = 'America/Sao_Paulo';
/// Id de tela do menu (ex.: transactions, wallet-manage).
const SCREEN_RE = /^[a-z][a-z0-9-]{0,39}$/;
/// Telas diferentes por pessoa no dia (o app tem cerca de 40).
const MAX_SCREENS_DAY = 80;

/// Quanto a pessoa precisa fazer por semana para a nota cheia.
const FULL = { activeDaysPerWeek: 3, entryDaysPerWeek: 2 };

/// Facilidade de uso (0 a 100): frequência (40), dias com lançamento (40) e
/// poucas dúvidas (20, menos 10 por dúvida ou problema). Quem é novo é medido
/// pelo tempo que tem de conta, com mínimo de uma semana.
function easeOf({ activeDays, entryDays, doubts, days, accountDays }) {
  if (!activeDays) return { score: 0, level: 'sem_uso', frequency: 0, tasks: 0, help: 0 };
  const weeks = Math.max(7, Math.min(days, accountDays)) / 7;
  const part = (n, full) => Math.round(Math.min(1, n / weeks / full) * 40);
  const frequency = part(activeDays, FULL.activeDaysPerWeek);
  const tasks = part(entryDays, FULL.entryDaysPerWeek);
  const help = Math.max(0, 20 - doubts * 10);
  const score = frequency + tasks + help;
  const level = score >= 70 ? 'facilidade' : score >= 40 ? 'adaptacao' : 'ajuda';
  return { score, level, frequency, tasks, help };
}

/**
 * @param {import('express').Express} app
 * @param {{pool: import('pg').Pool, authed: Function, admin: Function,
 *   wrap: Function, HttpError: Function}} deps
 */
function mountUsage(app, { pool, authed, admin, wrap, HttpError }) {
  /// Abertura de uma tela: soma 1 no dia.
  app.post('/usage/screen', authed, wrap(async (req, res) => {
    const screen = String(req.body?.screen ?? '');
    if (!SCREEN_RE.test(screen)) throw new HttpError(400, 'Tela inválida');
    await pool.query(
      `insert into screen_usage (user_id, day, screen, opens)
       select $1, (now() at time zone '${TZ}')::date, $2, 1
       where (select count(*) from screen_usage
              where user_id = $1 and day = (now() at time zone '${TZ}')::date
                and screen <> $2) < ${MAX_SCREENS_DAY}
       on conflict (user_id, day, screen) do update
         set opens = screen_usage.opens + 1`,
      [req.user.id, screen],
    );
    res.status(204).end();
  }));

  app.get('/admin/usage', admin, wrap(async (req, res) => {
    res.json(await usage({
      days: Math.min(Math.max(Math.trunc(Number(req.query.days)) || 30, 1), 366),
      admins: req.query.admins === '1',
    }));
  }));

  /// Uso nos últimos [days] dias (hoje incluído). Administradores só entram
  /// com [admins], para a equipe não distorcer os números.
  async function usage({ days = 30, admins = false } = {}) {
    const { rows: [w] } = await pool.query(
      `with t as (select (now() at time zone '${TZ}')::date as today)
       select today::text, (today - $1::int + 1)::text as since,
              (today - 2 * $1::int + 1)::text as prev,
              (select min(day)::text from screen_usage) as measured
       from t`,
      [days],
    );
    const args = [w.since, admins];

    const { rows: screens } = await pool.query(
      `select s.screen, sum(s.opens)::int as opens,
              count(distinct s.user_id)::int as users, max(s.day)::text as last
       from screen_usage s join users u on u.id = s.user_id
       where s.day >= $1::date and ($2 or not u.is_admin)
       group by s.screen order by opens desc, s.screen`,
      args,
    );

    // Dias com uso: o "ativo" do dia (já existia) e as telas abertas.
    const activeSql = `
      select e.user_id, (e.created_at at time zone '${TZ}')::date as day
        from funnel_events e where e.name = 'active' and e.user_id is not null
      union
      select user_id, day from screen_usage`;

    const { rows: daily } = await pool.query(
      `with a as (${activeSql}),
       act as (select a.day, count(distinct a.user_id)::int n
               from a join users u on u.id = a.user_id
               where a.day >= $1::date and ($2 or not u.is_admin) group by a.day),
       op as (select s.day, sum(s.opens)::int n
              from screen_usage s join users u on u.id = s.user_id
              where s.day >= $1::date and ($2 or not u.is_admin) group by s.day)
       select d::date::text as day, coalesce(act.n, 0) as users, coalesce(op.n, 0) as opens
       from generate_series($1::date, $3::date, interval '1 day') d
       left join act on act.day = d::date left join op on op.day = d::date
       order by d`,
      [...args, w.today],
    );

    const { rows: [before] } = await pool.query(
      `with a as (${activeSql})
       select
         (select count(distinct a.user_id)::int from a join users u on u.id = a.user_id
           where a.day >= $1::date and a.day < $3::date and ($2 or not u.is_admin)) as users,
         (select coalesce(sum(s.opens), 0)::int from screen_usage s
            join users u on u.id = s.user_id
           where s.day >= $1::date and s.day < $3::date and ($2 or not u.is_admin)) as opens`,
      [w.prev, admins, w.since],
    );

    // Por pessoa. Lançamentos: feitos ou editados no período, sem os que o
    // Open Finance criou; numa conta compartilhada, são os da conta toda.
    const { rows: people } = await pool.query(
      `with a as (${activeSql}),
       act as (select user_id, count(*) filter (where day >= $1::date)::int as days,
                      max(day)::text as last
               from a group by user_id),
       op as (select user_id, sum(opens)::int as opens, count(distinct screen)::int as screens
              from screen_usage where day >= $1::date group by user_id),
       entries as (
         select user_id, count(*)::int as n,
                count(distinct (updated_at at time zone '${TZ}')::date)::int as days
         from app_docs
         where coll in ('transactions', 'otherEntries') and not deleted
           and id not like 'tx\\_of\\_%'
           and updated_at >= ($1::date::timestamp at time zone '${TZ}')
         group by user_id),
       doubts as (
         select user_id, count(*)::int as n from suggestions
         where (origin = 'ivo' or kind in ('duvida', 'problema'))
           and created_at >= ($1::date::timestamp at time zone '${TZ}')
         group by user_id)
       select u.id, u.name, u.email, u.is_admin,
              data_owner(u.id) <> u.id as shared,
              greatest(0, $3::date - (u.created_at at time zone '${TZ}')::date)::int + 1 as account_days,
              coalesce(act.days, 0) as active_days, act.last,
              coalesce(op.opens, 0) as opens, coalesce(op.screens, 0) as screens,
              coalesce(en.n, 0) as entries, coalesce(en.days, 0) as entry_days,
              coalesce(du.n, 0) as doubts
       from users u
       left join act on act.user_id = u.id
       left join op on op.user_id = u.id
       left join entries en on en.user_id = data_owner(u.id)
       left join doubts du on du.user_id = u.id
       where $2 or not u.is_admin`,
      [...args, w.today],
    );
    const { rows: tops } = await pool.query(
      `select user_id, screen, sum(opens)::int as opens from screen_usage
       where day >= $1::date group by user_id, screen order by opens desc, screen`,
      [w.since],
    );
    const users = people.map((p) => ({
      id: p.id,
      name: p.name,
      email: p.email,
      isAdmin: p.is_admin,
      sharedAccount: p.shared,
      activeDays: p.active_days,
      lastSeen: p.last,
      opens: p.opens,
      screens: p.screens,
      entries: p.entries,
      entryDays: p.entry_days,
      doubts: p.doubts,
      topScreens: tops.filter((t) => t.user_id === p.id).slice(0, 5)
        .map((t) => ({ screen: t.screen, opens: t.opens })),
      ease: easeOf({
        activeDays: p.active_days,
        entryDays: p.entry_days,
        doubts: p.doubts,
        days,
        accountDays: p.account_days,
      }),
    })).sort((a, b) => b.ease.score - a.ease.score || b.opens - a.opens
      || a.name.localeCompare(b.name, 'pt-BR'));

    const opens = screens.reduce((s, x) => s + x.opens, 0);
    const activeUsers = users.filter((u) => u.activeDays > 0).length;
    return {
      periodDays: days,
      since: w.since,
      /// Primeiro dia com registro de telas (null = ainda não começou).
      measuredSince: w.measured,
      totals: {
        users: users.length,
        activeUsers,
        opens,
        easy: users.filter((u) => u.ease.level === 'facilidade').length,
        needHelp: users.filter((u) => u.ease.level === 'ajuda').length,
      },
      // Acessos do período anterior só valem se ele foi medido por inteiro.
      previous: {
        activeUsers: before.users,
        opens: w.measured && w.measured <= w.prev ? before.opens : null,
      },
      screens,
      daily,
      users,
    };
  }

  return { usage };
}

module.exports = { mountUsage, easeOf };
