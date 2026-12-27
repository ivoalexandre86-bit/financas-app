// Sugestões de melhoria: o usuário envia mensagens ao administrador
// (melhoria, problema ou dúvida) e acompanha a situação de cada uma; o
// administrador vê todas, muda a situação e responde.
//
// As dúvidas que o assistente Ivo não soube responder também entram aqui
// (origin = 'ivo'). O administrador pode ensinar a resposta (teach): ela
// passa a valer para o Ivo e vai para todos que fizeram a mesma pergunta.

const KINDS = ['melhoria', 'problema', 'duvida'];
const STATUSES = ['nova', 'em_analise', 'feita', 'recusada'];
const MAX_MESSAGE = 2000;
const MAX_REPLY = 2000;
/// Envios por usuário em 24 horas (evita abuso e cliques repetidos).
const MAX_PER_DAY = 20;
/// Dúvidas do Ivo registradas por usuário em 24 horas.
const MAX_DOUBTS_PER_DAY = 30;
/// Respostas ensinadas enviadas ao Ivo em cada pergunta (as mais novas).
const MAX_LESSONS = 80;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const toSuggestion = (r) => ({
  id: r.id,
  kind: r.kind ?? null,
  message: r.message,
  status: r.status,
  reply: r.reply ?? null,
  repliedAt: r.replied_at ?? null,
  createdAt: r.created_at,
  updatedAt: r.updated_at,
  origin: r.origin ?? null,
  ...(r.asks !== undefined
    ? { asks: r.asks, teach: r.teach, teachQuestion: r.teach_question ?? null }
    : {}),
  ...(r.user_name !== undefined
    ? { user: { id: r.user_id, name: r.user_name, email: r.user_email } }
    : {}),
});

/// Mesma pergunta escrita de jeitos parecidos: sem acento, caixa e pontuação.
const questionKey = (q) =>
  q
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim()
    .slice(0, 300);

/**
 * Registra uma dúvida que o Ivo não soube responder. A mesma pergunta em
 * aberto da mesma pessoa não se repete. Devolve se ficou registrada.
 */
async function logDoubt(pool, userId, question) {
  const key = questionKey(question);
  if (!key) return false;
  const { rows } = await pool.query(
    `select count(*) filter (where question_key = $2 and reply is null
                              and status in ('nova', 'em_analise'))::int as same,
            count(*) filter (where created_at > now() - interval '1 day')::int as today
       from suggestions where user_id = $1 and origin = 'ivo'`,
    [userId, key],
  );
  if (rows[0].same) return true;
  if (rows[0].today >= MAX_DOUBTS_PER_DAY) return false;
  await pool.query(
    `insert into suggestions (user_id, kind, message, origin, question_key)
     values ($1, 'duvida', $2, 'ivo', $3)`,
    [userId, question.slice(0, MAX_MESSAGE), key],
  );
  return true;
}

/** Respostas que o administrador ensinou ao Ivo: [{ question, answer }]. */
async function lessons(pool) {
  const { rows } = await pool.query(
    `select question, answer from (
       select distinct on (question_key) teach_question as question,
              reply as answer, replied_at
         from suggestions
        where teach and reply is not null and teach_question is not null
        order by question_key, replied_at desc
     ) t order by replied_at desc limit ${MAX_LESSONS}`,
  );
  return rows.map(({ question, answer }) => ({ question, answer }));
}

/** Dúvidas do Ivo já respondidas que a pessoa ainda não viu. */
async function answeredDoubts(pool, userId) {
  const { rows } = await pool.query(
    `select id, message as question, reply as answer from suggestions
      where user_id = $1 and origin = 'ivo' and reply is not null
        and seen_at is null
      order by replied_at limit 10`,
    [userId],
  );
  return rows;
}

async function markDoubtsSeen(pool, userId, ids) {
  const valid = (Array.isArray(ids) ? ids : []).filter((i) => UUID_RE.test(i)).slice(0, 50);
  if (!valid.length) return;
  await pool.query(
    `update suggestions set seen_at = now() where user_id = $1 and id = any($2::uuid[])`,
    [userId, valid],
  );
}

function mountSuggestions(app, { pool, authed, admin, wrap, HttpError }) {
  function parseKind(v) {
    if (v == null || v === '') return null;
    const k = String(v);
    if (!KINDS.includes(k)) throw new HttpError(400, 'Tipo inválido');
    return k;
  }

  /// Envia uma sugestão.
  app.post('/suggestions', authed, wrap(async (req, res) => {
    const message = String(req.body?.message ?? '').trim();
    if (!message) throw new HttpError(400, 'Escreva a sua sugestão');
    if (message.length > MAX_MESSAGE) {
      throw new HttpError(400, `Use no máximo ${MAX_MESSAGE} caracteres`);
    }
    const kind = parseKind(req.body?.kind);
    const { rows: recent } = await pool.query(
      `select count(*)::int as n from suggestions
       where user_id = $1 and origin is null
         and created_at > now() - interval '1 day'`,
      [req.user.id],
    );
    if (recent[0].n >= MAX_PER_DAY) {
      throw new HttpError(429, 'Muitas sugestões hoje. Tente de novo amanhã.');
    }
    const { rows } = await pool.query(
      `insert into suggestions (user_id, kind, message) values ($1, $2, $3)
       returning *`,
      [req.user.id, kind, message],
    );
    res.status(201).json({ suggestion: toSuggestion(rows[0]) });
  }));

  /// As sugestões do próprio usuário, mais recentes primeiro.
  app.get('/suggestions', authed, wrap(async (req, res) => {
    const { rows } = await pool.query(
      'select * from suggestions where user_id = $1 order by created_at desc',
      [req.user.id],
    );
    res.json({ suggestions: rows.map(toSuggestion) });
  }));

  // Administradores --------------------------------------------------------

  /// Todas as sugestões (opcional: ?status=nova), com quem enviou.
  app.get('/admin/suggestions', admin, wrap(async (req, res) => {
    const status = req.query.status ? String(req.query.status) : null;
    if (status && !STATUSES.includes(status)) {
      throw new HttpError(400, 'Situação inválida');
    }
    const { rows } = await pool.query(
      `select s.*, u.name as user_name, u.email as user_email,
              case when s.question_key is null then 1 else
                (select count(*)::int from suggestions o
                  where o.question_key = s.question_key) end as asks
       from suggestions s join users u on u.id = s.user_id
       where $1::text is null or s.status = $1
       order by s.created_at desc limit 500`,
      [status],
    );
    res.json({ suggestions: rows.map(toSuggestion) });
  }));

  /// Muda a situação e/ou responde. `reply: ''` apaga a resposta. Nas dúvidas
  /// do Ivo, `teach: true` com `teachQuestion` ensina a resposta a ele e a
  /// envia a quem fez a mesma pergunta; `teach: false` desfaz o ensino.
  app.patch('/admin/suggestions/:id', admin, wrap(async (req, res) => {
    if (!UUID_RE.test(req.params.id)) {
      throw new HttpError(404, 'Sugestão não encontrada');
    }
    const b = req.body ?? {};
    const status = b.status === undefined ? null : String(b.status);
    if (status !== null && !STATUSES.includes(status)) {
      throw new HttpError(400, 'Situação inválida');
    }
    let reply;
    if (b.reply !== undefined) {
      reply = b.reply == null ? '' : String(b.reply).trim();
      if (reply.length > MAX_REPLY) {
        throw new HttpError(400, `Use no máximo ${MAX_REPLY} caracteres`);
      }
    }
    if (status === null && reply === undefined && b.teach === undefined) {
      throw new HttpError(400, 'Informe a situação ou a resposta');
    }
    const teach = b.teach === undefined ? null : b.teach === true;
    const teachQuestion = String(b.teachQuestion ?? '').trim().slice(0, 500);
    if (teach && !reply) {
      throw new HttpError(400, 'Escreva a resposta que o Ivo vai aprender');
    }
    if (teach && !teachQuestion) {
      throw new HttpError(400, 'Escreva a pergunta que o Ivo vai aprender');
    }
    const { rows } = await pool.query(
      `update suggestions set
         status = coalesce($2, status),
         reply = case when $3::boolean then nullif($4, '') else reply end,
         replied_at = case when $3::boolean
           then (case when $4 = '' then null else now() end) else replied_at end,
         replied_by = case when $3::boolean then $5::uuid else replied_by end,
         -- Resposta nova: a pessoa é avisada de novo. Sem resposta, o Ivo
         -- desaprende.
         seen_at = case when $3::boolean and reply is distinct from nullif($4, '')
           then null else seen_at end,
         teach = origin is not distinct from 'ivo'
           and case when $3::boolean and $4 = '' then false
                    else coalesce($6::boolean, teach) end,
         teach_question = case when $6::boolean then $7 else teach_question end,
         updated_at = now()
       where id = $1 returning *`,
      [req.params.id, status, reply !== undefined, reply ?? '', req.user.id, teach, teachQuestion],
    );
    if (!rows.length) throw new HttpError(404, 'Sugestão não encontrada');
    // Ensinou: quem fez a mesma pergunta e ainda não tinha resposta recebe.
    if (teach && rows[0].teach) {
      await pool.query(
        `update suggestions set reply = $3, replied_at = now(), replied_by = $4,
                status = $5, seen_at = null, updated_at = now()
          where origin = 'ivo' and question_key = $1 and id <> $2 and reply is null`,
        [rows[0].question_key, rows[0].id, reply, req.user.id, rows[0].status],
      );
    }
    const asks = await pool.query(
      'select count(*)::int as n from suggestions where question_key = $1',
      [rows[0].question_key],
    );
    const u = await pool.query('select name, email from users where id = $1', [
      rows[0].user_id,
    ]);
    res.json({
      suggestion: toSuggestion({
        ...rows[0],
        asks: asks.rows[0].n || 1,
        user_name: u.rows[0]?.name ?? null,
        user_email: u.rows[0]?.email ?? null,
      }),
    });
  }));
}

module.exports = {
  mountSuggestions,
  logDoubt,
  lessons,
  answeredDoubts,
  markDoubtsSeen,
  questionKey,
  KINDS,
  STATUSES,
  MAX_MESSAGE,
  MAX_PER_DAY,
};
