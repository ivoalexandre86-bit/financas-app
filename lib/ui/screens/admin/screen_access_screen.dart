import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/cloud/api_client.dart';
import '../../../data/cloud/cloud_auth_service.dart';
import '../../../state/auth_controller.dart';
import '../../app_shell.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Quais telas ficam só para os administradores, no servidor.
abstract class ScreenAccessApi {
  Future<Set<String>> load();
  Future<Set<String>> save(Set<String> adminScreens);
}

class HttpScreenAccessApi implements ScreenAccessApi {
  final ApiClient api;
  HttpScreenAccessApi(this.api);

  static Set<String> _ids(Map<String, Object?> r) => {
    if (r['screens'] case final List l) ...l.whereType<String>(),
  };

  @override
  Future<Set<String>> load() async => _ids(await api.get('admin/screens'));

  @override
  Future<Set<String>> save(Set<String> adminScreens) async =>
      _ids(await api.put('admin/screens', {'screens': adminScreens.toList()}));
}

/// Telas dos usuários (administradores): liga e desliga cada tela do menu
/// para quem não é administrador. Salva na hora.
class ScreenAccessScreen extends StatefulWidget {
  final ScreenAccessApi? api;
  const ScreenAccessScreen({super.key, this.api});

  @override
  State<ScreenAccessScreen> createState() => _ScreenAccessScreenState();
}

class _ScreenAccessScreenState extends State<ScreenAccessScreen> {
  ScreenAccessApi? _api;

  /// Telas só dos administradores (nulo = carregando).
  Set<String>? _admin;
  Object? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _api = widget.api;
    if (_api == null) {
      final s = context.read<AuthController>().service;
      if (s is CloudAuthService) _api = HttpScreenAccessApi(s.api);
    }
    _load();
  }

  Future<void> _load() async {
    final api = _api;
    if (api == null) return;
    try {
      final ids = await api.load();
      if (!mounted) return;
      setState(() {
        _admin = ids;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(Set<String> next) async {
    final before = _admin!;
    setState(() {
      _admin = next;
      _saving = true;
    });
    var saved = before;
    await runAction(context, () async => saved = await _api!.save(next));
    if (!mounted) return;
    // Se não salvou, volta ao que está valendo.
    setState(() {
      _admin = saved;
      _saving = false;
    });
    context.read<AuthController?>()?.reloadUser().ignore();
  }

  @override
  Widget build(BuildContext context) {
    final admin = _admin;
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Telas dos usuários'),
        actions: [
          TextButton.icon(
            key: const ValueKey('screen-access-reset'),
            onPressed: _saving || (admin ?? const {}).isEmpty
                ? null
                : () => _save({}),
            icon: const Icon(Icons.restart_alt),
            label: const Text('Liberar todas'),
          ),
        ],
      ),
      body: _api == null
          ? const EmptyState(
              icon: Icons.visibility_outlined,
              title: 'Disponível com a conta na nuvem',
              message: 'A escolha vale para todos e fica no servidor.',
            )
          : _error != null
          ? ErrorState(message: '$_error', onRetry: _load)
          : admin == null
          ? const Center(child: CircularProgressIndicator())
          : _list(context, admin),
    );
  }

  Widget _list(BuildContext context, Set<String> admin) {
    final groups = [
      for (final g in menuGroups)
        (
          group: g,
          items: [
            for (final d in g.items)
              if (!d.adminOnly && !alwaysVisibleScreens.contains(d.id)) d,
          ],
        ),
    ].where((g) => g.items.isNotEmpty);
    final muted = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Desligue as telas que só os administradores devem ver. Elas '
                'somem do menu dos demais usuários na próxima vez que eles '
                'abrirem o app; os dados já lançados não são apagados.',
                style: context.text.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'Início e Preferências ficam sempre visíveis.',
                style: muted,
              ),
              for (final (:group, :items) in groups) ...[
                const SizedBox(height: 14),
                Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                        child: Text(
                          group.label,
                          style: context.text.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      for (final d in items)
                        SwitchListTile(
                          key: ValueKey('screen-access-${d.id}'),
                          secondary: Icon(d.icon),
                          title: Text(d.label),
                          subtitle: Text(
                            admin.contains(d.id)
                                ? 'Só administradores'
                                : 'Todos os usuários',
                            style: muted,
                          ),
                          value: !admin.contains(d.id),
                          onChanged: _saving
                              ? null
                              : (on) => _save(
                                  on
                                      ? ({...admin}..remove(d.id))
                                      : {...admin, d.id},
                                ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
