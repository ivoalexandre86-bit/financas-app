// Categorias por usuário. O que cada pessoa cria fica nos dados dela
// (app_docs) e só chega a quem usa a mesma conta ou divide a conta do casal.
// O administrador pode criar uma categoria para todos (global_categories).
// As cópias são feitas pelas funções SQL sync_categories/put_category.

/// Id gerado pelo app para categoria criada por alguém (as padrão têm nome
/// fixo, ex.: cat_food).
const CUSTOM_ID = /^cat_[0-9a-z]{16,}$/;

/// Atualiza as cópias de cada pessoa. Uma falha aqui não pode impedir a
/// gravação de quem chamou: fica no log e a próxima sincronização refaz.
async function syncPeople(pool, userIds) {
  for (const id of new Set(userIds)) {
    try {
      await pool.query('select sync_categories($1)', [id]);
    } catch (e) {
      console.error('Categorias: falha ao sincronizar', e.message);
    }
  }
}

/// Depois que o usuário grava categorias: a conta em que ele está e quem
/// divide a conta do casal com o dono dela.
async function syncAround(pool, user) {
  const owner = user.account_owner?.id ?? user.id;
  const { rows } = await pool.query(
    `select distinct b.user_id from share_account_members a
       join share_account_members b on b.account_id = a.account_id and b.user_id <> a.user_id
      where a.user_id = $1 and a.status = 'active' and b.status = 'active'`,
    [owner],
  );
  await syncPeople(pool, [owner, ...rows.map((r) => r.user_id)]);
}

/// Ao iniciar: quem já dividia a conta do casal antes desta regra.
async function syncAllCategories(pool) {
  const { rows } = await pool.query(
    `select distinct user_id from share_account_members where status = 'active'`,
  );
  await syncPeople(pool, rows.map((r) => r.user_id));
}

function mountCategories(app, { pool, admin, wrap, HttpError }) {
  async function inTx(fn) {
    const c = await pool.connect();
    try {
      await c.query('begin');
      await c.query("select pg_advisory_xact_lock(hashtext('categories'))");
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

  /// Cria ou altera uma categoria de todos os usuários.
  app.put('/admin/categories/:id', admin, wrap(async (req, res) => {
    const id = String(req.params.id);
    if (!CUSTOM_ID.test(id)) {
      throw new HttpError(400, 'As categorias padrão já existem para todos os usuários.');
    }
    const raw = req.body?.data;
    if (raw == null || typeof raw !== 'object' || Array.isArray(raw)) {
      throw new HttpError(400, 'Categoria inválida');
    }
    const owner = req.user.account_owner?.id ?? req.user.id;
    await inTx(async (c) => {
      const { rows } = await c.query('select clean_category($1, $2::jsonb) as d', [
        id, JSON.stringify(raw),
      ]);
      const data = rows[0].d;
      if (!data) throw new HttpError(400, 'Informe o nome da categoria');
      if (data.parentId && CUSTOM_ID.test(data.parentId)) {
        const p = await c.query('select 1 from global_categories where id = $1', [data.parentId]);
        if (!p.rows.length) {
          throw new HttpError(400, 'A categoria principal também precisa estar disponível para todos.');
        }
      }
      await c.query(
        `insert into global_categories (id, data, created_by) values ($1, $2, $3)
         on conflict (id) do update set data = excluded.data, updated_at = now()`,
        [id, JSON.stringify(data), owner],
      );
      // Quem já tinha a cópia (conta do casal) passa a seguir a de todos.
      await c.query(
        `update app_docs set source = 'global'
          where coll = 'categories' and id = $1 and source is not null`,
        [id],
      );
      await c.query(
        `insert into app_docs (user_id, coll, id, data, source, created_by)
         values ($1, 'categories', $2, $3::jsonb - 'global', 'global', $4)
         on conflict (user_id, coll, id) do update
           set data = excluded.data, deleted = false, source = 'global', updated_at = now()`,
        [owner, id, JSON.stringify(raw), req.user.id],
      );
      await c.query('select sync_categories(id) from users');
    });
    res.status(204).end();
  }));

  /// Deixa de ser de todos: continua com o administrador e com quem já a usa
  /// em algum registro (vira categoria da própria pessoa); sai dos demais.
  app.delete('/admin/categories/:id', admin, wrap(async (req, res) => {
    const id = String(req.params.id);
    const owner = req.user.account_owner?.id ?? req.user.id;
    await inTx(async (c) => {
      const kids = await c.query(
        `select 1 from global_categories where data->>'parentId' = $1 limit 1`, [id]);
      if (kids.rows.length) {
        throw new HttpError(
          409,
          'Esta categoria tem subcategorias disponíveis para todos. Altere ou exclua as subcategorias antes.',
        );
      }
      await c.query(
        `update app_docs a set source = null
          where a.coll = 'categories' and a.id = $1 and a.source = 'global' and not a.deleted
            and (a.user_id = $2 or exists (
              select 1 from app_docs x
               where x.user_id = a.user_id and not x.deleted
                 and not (x.coll = 'categories' and x.id = $1)
                 and strpos(x.data::text, '"' || $1 || '"') > 0))`,
        [id, owner],
      );
      await c.query(
        `delete from app_docs where coll = 'categories' and id = $1 and source = 'global'`, [id]);
      await c.query('delete from global_categories where id = $1', [id]);
    });
    // Quem divide a conta do casal com o administrador continua vendo.
    await syncAround(pool, req.user);
    res.status(204).end();
  }));
}

module.exports = { mountCategories, syncPeople, syncAround, syncAllCategories };
