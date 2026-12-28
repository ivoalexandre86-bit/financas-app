// Telas que só o administrador vê: ele marca quais, e elas somem do menu dos
// demais usuários. A lista vai junto com os dados do usuário (adminScreens),
// para o app já abrir com o menu certo. É só a tela que some: os dados que a
// pessoa já lançou continuam nos cálculos e aparecem nas outras telas.

const KEY = 'admin_screens';
const ID_RE = /^[a-z][a-z0-9-]{0,39}$/;
/// Sempre visíveis: o Início e Preferências (senha, exclusão da conta e dados).
const ALWAYS = new Set(['home', 'settings']);
const MAX = 100;

function mountAdminScreens(app, { pool, admin, wrap, HttpError }) {
  /// Última lista lida, para as respostas de entrada (login, cadastro).
  let list = [];

  async function load() {
    const { rows } = await pool.query('select value from app_settings where key = $1', [KEY]);
    list = Array.isArray(rows[0]?.value) ? rows[0].value : [];
    return list;
  }

  app.get('/admin/screens', admin, wrap(async (req, res) => {
    res.json({ screens: await load() });
  }));

  app.put('/admin/screens', admin, wrap(async (req, res) => {
    const ids = req.body?.screens;
    if (!Array.isArray(ids) || ids.length > MAX ||
        !ids.every((id) => typeof id === 'string' && ID_RE.test(id))) {
      throw new HttpError(400, 'Lista de telas inválida');
    }
    if (ids.some((id) => ALWAYS.has(id))) {
      throw new HttpError(400, 'Início e Preferências ficam sempre visíveis');
    }
    const next = [...new Set(ids)].sort();
    await pool.query(
      `insert into app_settings (key, value, updated_by) values ($1, $2, $3)
       on conflict (key) do update
         set value = excluded.value, updated_by = excluded.updated_by, updated_at = now()`,
      [KEY, JSON.stringify(next), req.user.id],
    );
    list = next;
    res.json({ screens: next });
  }));

  return { load, current: () => list };
}

module.exports = { mountAdminScreens };
