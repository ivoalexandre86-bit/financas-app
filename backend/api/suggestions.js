// Sugestões de melhoria: o usuário envia mensagens ao administrador
// (melhoria, problema ou dúvida) e acompanha a situação de cada uma; o
// administrador vê todas, muda a situação e responde.

const KINDS = ['melhoria', 'problema', 'duvida'];
const STATUSES = ['nova', 'em_analise', 'feita', 'recusada'];
const MAX_MESSAGE = 2000;
const MAX_REPLY = 2000;
/// Envios por usuário em 24 horas (evita abuso e cliques repetidos).
const MAX_PER_DAY = 20;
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
  ...(r.user_name !== undefined
    ? { user: { id: r.user_id, name: r.user_name, email: r.user_email } }
    : {}),
});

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
       where user_id = $1 and created_at > now() - interval '1 day'`,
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
      `select s.*, u.name as user_name, u.email as user_email
       from suggestions s join users u on u.id = s.user_id
       where $1::text is null or s.status = $1
       order by s.created_at desc limit 500`,
      [status],
    );
    res.json({ suggestions: rows.map(toSuggestion) });
  }));

  /// Muda a situação e/ou responde. `reply: ''` apaga a resposta.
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
    if (status === null && reply === undefined) {
      throw new HttpError(400, 'Informe a situação ou a resposta');
    }
    const { rows } = await pool.query(
      `update suggestions set
         status = coalesce($2, status),
         reply = case when $3::boolean then nullif($4, '') else reply end,
         replied_at = case when $3::boolean
           then (case when $4 = '' then null else now() end) else replied_at end,
         replied_by = case when $3::boolean then $5::uuid else replied_by end,
         updated_at = now()
       where id = $1 returning *`,
      [req.params.id, status, reply !== undefined, reply ?? '', req.user.id],
    );
    if (!rows.length) throw new HttpError(404, 'Sugestão não encontrada');
    const u = await pool.query('select name, email from users where id = $1', [
      rows[0].user_id,
    ]);
    res.json({
      suggestion: toSuggestion({
        ...rows[0],
        user_name: u.rows[0]?.name ?? null,
        user_email: u.rows[0]?.email ?? null,
      }),
    });
  }));
}

module.exports = { mountSuggestions, KINDS, STATUSES, MAX_MESSAGE, MAX_PER_DAY };
