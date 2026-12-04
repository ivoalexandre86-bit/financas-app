import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../data/web_env.dart';

/// Identificador desta versão do app (passado no build web com
/// `--dart-define=BUILD_ID=<commit>`). O mesmo valor vai em `build-id.txt`
/// ao lado do app publicado.
const buildId = String.fromEnvironment('BUILD_ID');

/// Avisa quando há uma versão nova do app publicada (web): o app aberto há
/// horas, ou instalado, continua com a versão antiga até recarregar.
class UpdateBanner extends StatefulWidget {
  final Widget child;

  /// Lê o id da versão publicada (troca nos testes).
  final Future<String?> Function()? fetch;
  final String current;
  const UpdateBanner({
    super.key,
    required this.child,
    this.fetch,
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

  bool get _enabled =>
      widget.current.isNotEmpty && (kIsWeb || widget.fetch != null);

  @override
  void initState() {
    super.initState();
    if (!_enabled) return;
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
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<String?> _fetch() async {
    final uri = Uri.base.resolve(
      'build-id.txt?t=${DateTime.now().millisecondsSinceEpoch}',
    );
    final r = await http.get(uri).timeout(const Duration(seconds: 10));
    return r.statusCode == 200 ? r.body.trim() : null;
  }

  Future<void> _check() async {
    if (_available || !mounted) return;
    try {
      final id = await (widget.fetch ?? _fetch)();
      if (id != null && id.isNotEmpty && id != widget.current && mounted) {
        setState(() => _available = true);
      }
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
                    onPressed: reloadPage,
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
