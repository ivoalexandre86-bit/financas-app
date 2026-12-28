import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/cloud_config.dart';
import '../../data/web_env.dart';

/// Identificador desta versão do app (passado no build web com
/// `--dart-define=BUILD_ID=<commit>`). O mesmo valor vai em `build-id.txt`
/// ao lado do app publicado.
const buildId = String.fromEnvironment('BUILD_ID');

/// Sinaliza que há uma versão nova pendente para aplicar. O app pode aplicá-la
/// em pontos seguros fora do banner — por exemplo ao trocar de página no menu.
final ValueNotifier<bool> updatePending = ValueNotifier<bool>(false);

/// Recarrega para aplicar a versão nova na troca de página (trocado nos testes).
@visibleForTesting
VoidCallback navigationReload = reloadPage;

bool _navReloadStarted = false;

/// Aplica a atualização pendente ao navegar, se houver (uma vez só). Seguro
/// chamar sempre: não faz nada quando não há versão nova aguardando.
void applyUpdateOnNavigation() {
  if (!updatePending.value || _navReloadStarted) return;
  _navReloadStarted = true;
  navigationReload();
}

/// Reseta o estado global entre testes.
@visibleForTesting
void resetUpdateNavForTest() {
  updatePending.value = false;
  _navReloadStarted = false;
  navigationReload = reloadPage;
}

/// Avisa quando há uma versão nova do app publicada (web) e a aplica sozinho,
/// sem o usuário precisar fazer nada:
/// - quando o usuário sai do app ou volta a ele (troca de aba, segundo plano,
///   reabre), recarrega — assim ele nunca fica preso numa versão antiga e não
///   perde nada do que estava em uso;
/// - se o dono ligar o interruptor "forçar atualização" (ver BusinessScreen e
///   /admin/force-update na API), recarrega na hora, mesmo em primeiro plano.
/// O banner continua como atalho para atualizar na hora, se o usuário quiser.
class UpdateBanner extends StatefulWidget {
  final Widget child;

  /// Lê o id da versão publicada (troca nos testes).
  final Future<String?> Function()? fetch;

  /// Lê se o dono acionou "forçar atualização" (troca nos testes).
  final Future<bool> Function()? forceFetch;

  /// Aplica a atualização recarregando a página (troca nos testes).
  final VoidCallback? onReload;

  final String current;
  const UpdateBanner({
    super.key,
    required this.child,
    this.fetch,
    this.forceFetch,
    this.onReload,
    this.current = buildId,
  });

  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _available = false;
  bool _dismissed = false;
  bool _reloading = false;

  bool get _enabled =>
      widget.current.isNotEmpty && (kIsWeb || widget.fetch != null);

  @override
  void initState() {
    super.initState();
    if (!_enabled) return;
    rememberOpenVersion(widget.current);
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => _check());
    scheduleMicrotask(_check);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_enabled) return;
    // Ao sair/ocultar o app com uma atualização pendente, recarrega enquanto o
    // usuário está fora: quando ele voltar, já está na versão nova.
    if (_available &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _apply();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      // Se já sabíamos da atualização, aplica ao voltar (caso o recarregamento
      // ao ocultar não tenha acontecido). E verifica de novo para a próxima.
      if (_available) {
        _apply();
      } else {
        _check();
      }
    }
  }

  Future<String?> _fetch() async {
    final uri = Uri.base.resolve(
      'build-id.txt?t=${DateTime.now().millisecondsSinceEpoch}',
    );
    final r = await http.get(uri).timeout(const Duration(seconds: 10));
    return r.statusCode == 200 ? r.body.trim() : null;
  }

  /// Consulta o interruptor "forçar atualização" na API. Sem API configurada
  /// ou sem rede, devolve false (nunca lança).
  Future<bool> _forceFetch() async {
    final base = CloudConfig.apiUrl;
    if (base.isEmpty) return false;
    final root = base.endsWith('/') ? base : '$base/';
    try {
      final r = await http
          .get(Uri.parse('${root}app/force-update'))
          .timeout(const Duration(seconds: 8));
      if (r.statusCode != 200) return false;
      final j = jsonDecode(r.body);
      return j is Map && j['force'] == true;
    } catch (_) {
      return false;
    }
  }

  void _apply() {
    if (_reloading) return;
    _reloading = true;
    (widget.onReload ?? reloadPage)();
  }

  Future<void> _check() async {
    if (_reloading || !mounted) return;
    try {
      final id = await (widget.fetch ?? _fetch)();
      final stale = id != null && id.isNotEmpty && id != widget.current;
      if (!stale) return;
      // Marca pendente para o app aplicar ao trocar de página (além do banner).
      updatePending.value = true;
      if (mounted && !_available) setState(() => _available = true);
      // Interruptor do dono ligado: aplica na hora, mesmo em primeiro plano.
      if (await (widget.forceFetch ?? _forceFetch)()) _apply();
    } catch (_) {
      // Sem rede: tenta de novo depois.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_available || _dismissed) return widget.child;
    final c = Theme.of(context).colorScheme;
    return Column(
      children: [
        Material(
          key: const ValueKey('update-banner'),
          color: c.primaryContainer,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
              child: Row(
                children: [
                  Icon(Icons.system_update_alt, color: c.onPrimaryContainer),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Há uma versão nova do app com correções.',
                      style: TextStyle(color: c.onPrimaryContainer),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _dismissed = true),
                    child: const Text('Depois'),
                  ),
                  FilledButton(
                    key: const ValueKey('update-now'),
                    onPressed: _apply,
                    child: const Text('Atualizar'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(child: widget.child),
      ],
    );
  }
}
