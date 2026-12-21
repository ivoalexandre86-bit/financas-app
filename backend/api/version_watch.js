// Acompanha qual versão (BUILD_ID) do app cada cliente está usando e avisa
// quando há usuários ativos numa versão desatualizada. O app manda o build no
// cabeçalho X-App-Build de cada requisição (ver authed em app.js); aqui a gente
// registra por usuário/plataforma e, de tempos em tempos, compara com a versão
// publicada (build-id.txt) para listar quem está para trás.

/// `buildUrl`: URL do build-id.txt publicado (a versão "atual" de referência).
/// `notify(current, stale)`: callback opcional (ex.: avisar o dono); recebe a
///   versão atual e a lista de clientes desatualizados. Erros nele são
///   engolidos para não derrubar a rotina.
/// `activeDays`: só conta clientes vistos nos últimos N dias (usuários ativos).
function createVersionWatch({
  pool,
  buildUrl,
  notify,
  activeDays = 7,
  log = console.log,
} = {}) {
  // Interruptor do dono: quando ligado, o app manda os clientes que estão numa
  // versão antiga recarregarem sozinhos na próxima checagem (ver update_banner
  // no app). Fica em memória de propósito: um novo deploy reinicia o processo
  // e zera o interruptor — e, aí, os clientes já batem na versão nova.
  let force = false;

  /// Registra (sem lançar) a versão vista num cliente. Atualiza no máximo a
  /// cada 10 min por usuário/plataforma para não escrever a cada requisição.
  async function record(userId, build, platform) {
    // O header vem do cliente (não confiável): só caracteres seguros, sem
    // quebras de linha nem controle, para não injetar no log nem no resumo.
    const clean = (v, max) =>
      String(v ?? '').replace(/[^A-Za-z0-9._+-]/g, '').slice(0, max);
    const b = clean(build, 40);
    if (!userId || !b) return;
    const p = clean(platform, 20) || 'web';
    try {
      await pool.query(
        `insert into app_clients (user_id, platform, build_id, seen_at)
         values ($1, $2, $3, now())
         on conflict (user_id, platform) do update
           set build_id = excluded.build_id, seen_at = now()
           where app_clients.build_id <> excluded.build_id
              or app_clients.seen_at < now() - interval '10 minutes'`,
        [userId, p, b],
      );
    } catch (e) {
      // Não é crítico: nunca atrapalha a requisição do usuário.
      log(`Versões: falha ao registrar build (${e.message})`);
    }
  }

  /// Versão publicada agora (build-id.txt). Lança se não conseguir ler.
  async function currentBuild() {
    if (!buildUrl) throw new Error('buildUrl não configurado');
    const res = await fetch(`${buildUrl}?t=${Date.now()}`, {
      signal: AbortSignal.timeout(10_000),
      headers: { 'cache-control': 'no-cache' },
    });
    if (!res.ok) throw new Error(`build-id.txt respondeu ${res.status}`);
    const build = (await res.text()).trim();
    if (!build) throw new Error('build-id.txt vazio');
    return build;
  }

  /// Clientes ativos numa versão diferente da atual.
  async function staleReport({ days = activeDays } = {}) {
    const current = await currentBuild();
    const { rows } = await pool.query(
      `select c.user_id, u.name, u.is_admin, c.platform, c.build_id, c.seen_at
         from app_clients c
         join users u on u.id = c.user_id
        where c.build_id <> $1
          and c.seen_at > now() - make_interval(days => $2)
        order by c.seen_at desc`,
      [current, days],
    );
    return { current, stale: rows };
  }

  /// Uma rodada da rotina: lê a versão atual, lista os desatualizados, loga e
  /// (se houver) chama o notify. Nunca lança.
  async function runOnce() {
    try {
      const { current, stale } = await staleReport();
      if (!stale.length) {
        log(`Versões: todos os clientes ativos na versão atual (${current})`);
        return { current, stale };
      }
      // Não loga nomes (dado pessoal): a identidade fica só no notify ao dono
      // e no endpoint /admin/stale-clients.
      log(
        `Versões: ${stale.length} cliente(s) em versão desatualizada ` +
          `(atual ${current})`,
      );
      if (notify) {
        await Promise.resolve(notify(current, stale)).catch((e) =>
          log(`Versões: falha ao notificar (${e.message})`),
        );
      }
      return { current, stale };
    } catch (e) {
      log(`Versões: falha ao verificar (${e.message})`);
      return null;
    }
  }

  return {
    record,
    currentBuild,
    staleReport,
    runOnce,
    /// Liga/desliga o "forçar atualização agora" e devolve o estado.
    setForce(on) {
      force = on === true;
      return force;
    },
    /// Estado atual do interruptor.
    isForce: () => force,
    /// Roda logo após subir e depois uma vez por dia (padrão).
    start(intervalMs = 24 * 60 * 60 * 1000) {
      const tick = () => runOnce().catch(() => {});
      setTimeout(tick, 60 * 1000).unref?.();
      setInterval(tick, intervalMs).unref?.();
    },
  };
}

module.exports = { createVersionWatch };
