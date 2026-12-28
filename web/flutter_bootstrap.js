// Abertura do app: baixa os dois arquivos grandes mostrando a porcentagem
// real, guarda o motor gráfico entre versões e só então liga o Flutter.
// Qualquer falha aqui cai no carregamento normal do Flutter.
{{flutter_js}}
{{flutter_build_config}}

(function () {
  // Mantido por reloadPage() (lib/data/web_env_web.dart).
  var ENGINE_CACHE = 'motor-grafico';
  var nativeFetch = window.fetch.bind(window);
  var base = document.baseURI;

  // ---- Tela de abertura --------------------------------------------------

  var el = document.getElementById('splash');
  var label = el && el.querySelector('.label');
  var bar = el && el.querySelector('.bar');
  var hideTimer = 0;
  var splash = {
    /// pct nulo = barra em movimento, sem porcentagem.
    show: function (text, pct) {
      if (!el) return;
      clearTimeout(hideTimer);
      el.style.display = 'flex';
      el.style.opacity = '1';
      var known = typeof pct === 'number';
      label.textContent = known ? text + ' ' + pct + '%' : text;
      bar.classList.toggle('known', known);
      bar.style.setProperty('--pct', known ? pct + '%' : '0%');
    },
    hide: function () {
      if (!el || el.style.display === 'none') return;
      el.style.opacity = '0';
      clearTimeout(hideTimer);
      hideTimer = setTimeout(function () { el.style.display = 'none'; }, 250);
    }
  };
  // O app avisa quando está lendo os dados e quando a tela está pronta
  // (showLoadingSplash/hideLoadingSplash em web_env_web.dart).
  window.financasSplash = splash;
  // Se esse aviso não vier, a abertura não pode cobrir o app para sempre.
  window.addEventListener('flutter-first-frame', function () {
    setTimeout(splash.hide, 60000);
  });

  // ---- Download com progresso --------------------------------------------

  var files = [];
  var text = 'Carregando o app…';
  function paint() {
    var got = 0, total = 0;
    for (var f of files) {
      if (!f.total) return splash.show(text);
      got += Math.min(f.got, f.total);
      total += f.total;
    }
    splash.show(text, Math.floor(got / total * 100));
  }

  // Tamanho sem compressão, que é o que a leitura abaixo conta (o
  // Content-Length do arquivo inteiro é o do gzip).
  async function sizeOf(url) {
    try {
      var r = await nativeFetch(url, {
        headers: { Range: 'bytes=0-0' }, cache: 'no-store'
      });
      var m = /\/(\d+)$/.exec(r.headers.get('Content-Range') || '');
      if (r.body) r.body.cancel().catch(function () {});
      return r.status === 206 && m ? Number(m[1]) : 0;
    } catch (e) {
      return 0;
    }
  }

  async function download(url, cacheMode) {
    var f = { got: 0, total: 0 };
    files.push(f);
    sizeOf(url).then(function (n) { f.total = f.total || n; paint(); });
    var res = await nativeFetch(url, { cache: cacheMode });
    if (!res.ok) throw new Error('HTTP ' + res.status);
    var chunks = [];
    var reader = res.body.getReader();
    for (;;) {
      var step = await reader.read();
      if (step.done) break;
      chunks.push(step.value);
      f.got += step.value.length;
      paint();
    }
    f.total = f.got;
    paint();
    return new Blob(chunks);
  }

  // ---- Motor gráfico (canvaskit.wasm) ------------------------------------
  // O GitHub Pages renova o ETag de tudo a cada publicação, e o navegador
  // baixava de novo ~2 MB que não mudaram. Guardado pelo hash do conteúdo,
  // só baixa outra vez quando o Flutter muda.

  function wasmResponse(body) {
    return new Response(body, { headers: { 'Content-Type': 'application/wasm' } });
  }

  async function sha256(blob) {
    var d = new Uint8Array(
      await crypto.subtle.digest('SHA-256', await blob.arrayBuffer()));
    return Array.from(d, function (b) {
      return b.toString(16).padStart(2, '0');
    }).join('');
  }

  async function store(cache, key, hash, blob) {
    try {
      // Só guarda se chegou inteiro e é mesmo o motor desta versão.
      if (await sha256(blob) !== hash) return;
      for (var old of await cache.keys()) await cache.delete(old);
      await cache.put(key, wasmResponse(blob));
    } catch (e) {}
  }

  // Mesma escolha do carregador do Flutter. Se um dia divergir, ele baixa o
  // arquivo dele normalmente (só se perde o adiantamento).
  function engineFile() {
    var blink = navigator.vendor === 'Google Inc.' ||
      navigator.userAgent.includes('Edg/');
    return blink && typeof ImageDecoder !== 'undefined' &&
      typeof Intl.v8BreakIterator !== 'undefined' &&
      typeof Intl.Segmenter !== 'undefined'
      ? 'chromium/canvaskit.wasm' : 'canvaskit.wasm';
  }

  var engineUrl = null, engineBlob = null;
  async function loadEngine() {
    var name = engineFile();
    var hash = (_flutter.buildConfig.wasmHashes || {})[name];
    var url = new URL('canvaskit/' + name, base).href;
    var key = url + '?sha256=' + hash;
    var cache = null;
    if (hash && window.caches && window.crypto && crypto.subtle) {
      try {
        cache = await caches.open(ENGINE_CACHE);
        var hit = await cache.match(key);
        if (hit) {
          engineBlob = await hit.blob();
          engineUrl = url;
          return;
        }
      } catch (e) {}
    }
    var blob = await download(url, 'default');
    engineBlob = blob;
    engineUrl = url;
    if (cache) store(cache, key, hash, blob);
  }

  // Entrega ao Flutter o motor já baixado (uma vez), sem outra requisição.
  window.fetch = function (input) {
    var url = typeof input === 'string' ? input
      : input instanceof URL ? input.href : '';
    if (engineBlob && url && new URL(url, base).href === engineUrl) {
      var blob = engineBlob;
      engineBlob = null;
      window.fetch = nativeFetch;
      return Promise.resolve(wasmResponse(blob));
    }
    return nativeFetch.apply(null, arguments);
  };

  // ---- Versão ------------------------------------------------------------

  // O app grava em 'versao-aberta' a versão que abriu (rememberOpenVersion).
  async function hasNewVersion() {
    try {
      var last = localStorage.getItem('versao-aberta');
      if (!last) return false;
      var r = await nativeFetch('build-id.txt?t=' + Date.now(), {
        cache: 'no-store'
      });
      var now = r.ok ? (await r.text()).trim() : '';
      return now !== '' && now !== last;
    } catch (e) {
      return false;
    }
  }

  async function loadApp() {
    var limit = new Promise(function (ok) { setTimeout(ok, 3000, false); });
    var isNew = await Promise.race([hasNewVersion(), limit]);
    if (isNew) text = 'Atualizando para a versão nova…';
    // Baixa para o cache do navegador; a tag <script> do Flutter usa a cópia.
    // Com versão nova, não aceita a antiga que ainda esteja no prazo.
    await download(new URL('main.dart.js', base).href,
      isNew ? 'no-cache' : 'default');
  }

  splash.show(text);
  Promise.allSettled([loadApp(), loadEngine()]).then(function () {
    splash.show('Abrindo…');
    _flutter.loader.load({
      serviceWorkerSettings: {
        serviceWorkerVersion: {{flutter_service_worker_version}}
      }
    });
  });
})();
