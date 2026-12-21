import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Fuso horário IANA do navegador (Intl.DateTimeFormat().resolvedOptions()).
String? browserTimeZone() {
  try {
    final intl = globalContext['Intl'] as JSObject;
    final ctor = intl['DateTimeFormat'] as JSFunction;
    final fmt = ctor.callAsConstructor<JSObject>();
    final opts = fmt.callMethod<JSObject>('resolvedOptions'.toJS);
    final tz = (opts['timeZone'] as JSString?)?.toDart;
    return (tz == null || tz.isEmpty) ? null : tz;
  } catch (_) {
    return null;
  }
}

/// Tira [names] da barra de endereço sem recarregar a página.
void removeQueryParams(List<String> names) {
  try {
    final uri = Uri.base;
    if (!names.any(uri.queryParameters.containsKey)) return;
    final q = Map.of(uri.queryParameters)
      ..removeWhere((k, _) => names.contains(k));
    final next = uri.replace(queryParameters: q.isEmpty ? null : q);
    var url = next.toString();
    if (q.isEmpty) url = url.replaceFirst('?', '');
    final history = globalContext['history'] as JSObject;
    history.callMethod('replaceState'.toJS, null, ''.toJS, url.toJS);
  } catch (_) {}
}

/// Recarrega a página pegando mesmo a versão nova: antes de recarregar,
/// desregistra os service workers e apaga os caches, senão o service worker do
/// Flutter pode continuar servindo o `main.dart.js` antigo (nome fixo) e o
/// usuário ficaria preso na versão velha. Só é chamado pelo banner de
/// atualização, que já confirmou que há rede.
void reloadPage() {
  () async {
    await _clearServiceWorkersAndCaches();
    try {
      final location = globalContext['location'] as JSObject;
      location.callMethod('reload'.toJS);
    } catch (_) {}
  }();
}

Future<void> _clearServiceWorkersAndCaches() async {
  // Desregistra todos os service workers.
  try {
    final navigator = globalContext['navigator'] as JSObject?;
    final sw = navigator?['serviceWorker'] as JSObject?;
    if (sw != null) {
      final regs = await sw
          .callMethod<JSPromise<JSArray<JSObject>>>('getRegistrations'.toJS)
          .toDart;
      for (final reg in regs.toDart) {
        try {
          await (reg.callMethod('unregister'.toJS) as JSPromise).toDart;
        } catch (_) {}
      }
    }
  } catch (_) {}
  // Apaga todos os caches (onde o service worker guarda os arquivos do app).
  try {
    final caches = globalContext['caches'] as JSObject?;
    if (caches != null) {
      final keys = await caches
          .callMethod<JSPromise<JSArray<JSString>>>('keys'.toJS)
          .toDart;
      for (final key in keys.toDart) {
        try {
          await (caches.callMethod('delete'.toJS, key) as JSPromise).toDart;
        } catch (_) {}
      }
    }
  } catch (_) {}
}
