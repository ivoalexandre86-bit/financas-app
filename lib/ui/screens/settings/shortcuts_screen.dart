import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/auth_controller.dart';
import '../../../state/finance_controller.dart';
import '../../app_shell.dart';
import '../../theme.dart';

/// Escolhe o que aparece na seção "Atalhos" do menu e em que ordem: as ações
/// do app (ocultar valores, calculadora…) e qualquer tela. Salva na hora.
class ShortcutsScreen extends StatelessWidget {
  const ShortcutsScreen({super.key});

  static ({IconData icon, String label})? _info(String id) {
    for (final a in menuShortcutActions) {
      if (a.id == id) return (icon: a.icon, label: a.label);
    }
    final d = menuDest(id);
    return d == null ? null : (icon: d.icon, label: d.label);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final isAdmin = context.watch<AuthController>().user?.isAdmin ?? false;
    final all = resolveShortcuts(fc.data.settings.shortcuts);
    bool allowed(String id) => isAdmin || !(menuDest(id)?.adminOnly ?? false);
    final ids = [
      for (final id in all)
        if (allowed(id)) id,
    ];
    void save(List<String> next) => fc.saveShortcuts([
      ...next,
      // Telas de administrador salvas antes não se perdem.
      for (final id in all)
        if (!allowed(id)) id,
    ]);
    void move(int from, int to) {
      final next = [...ids];
      next.insert(to, next.removeAt(from));
      save(next);
    }

    final available = [
      for (final a in menuShortcutActions) a.id,
      menuHome.id,
      for (final g in menuGroups)
        for (final d in g.items) d.id,
    ].where((id) => !ids.contains(id) && allowed(id));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Atalhos do menu'),
        actions: [
          TextButton.icon(
            key: const ValueKey('shortcuts-reset'),
            onPressed: fc.data.settings.shortcuts == null
                ? null
                : () => fc.saveShortcuts(null),
            icon: const Icon(Icons.restart_alt),
            label: const Text('Padrão'),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: CustomScrollView(
            slivers: [
              _title(context, 'No menu'),
              SliverReorderableList(
                itemCount: ids.length,
                onReorderItem: move,
                itemBuilder: (context, i) {
                  final id = ids[i];
                  final info = _info(id)!;
                  return Material(
                    key: ValueKey('shortcut-edit-$id'),
                    type: MaterialType.transparency,
                    child: ListTile(
                      leading: Icon(info.icon),
                      title: Text(info.label),
                      subtitle: id == 'menu-lock' && !fc.hasPin
                          ? const Text('Aparece quando houver um PIN')
                          : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: ValueKey('shortcut-up-$id'),
                            tooltip: 'Subir',
                            icon: const Icon(Icons.arrow_upward),
                            onPressed: i == 0 ? null : () => move(i, i - 1),
                          ),
                          IconButton(
                            key: ValueKey('shortcut-down-$id'),
                            tooltip: 'Descer',
                            icon: const Icon(Icons.arrow_downward),
                            onPressed: i == ids.length - 1
                                ? null
                                : () => move(i, i + 1),
                          ),
                          IconButton(
                            key: ValueKey('shortcut-remove-$id'),
                            tooltip: id == menuLogoutId
                                ? 'Sair fica sempre no menu'
                                : 'Tirar dos atalhos',
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: id == menuLogoutId
                                ? null
                                : () => save([
                                    for (final x in ids)
                                      if (x != id) x,
                                  ]),
                          ),
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              _title(context, 'Adicionar'),
              SliverList.list(
                children: [
                  for (final id in available)
                    ListTile(
                      key: ValueKey('shortcut-add-$id'),
                      leading: Icon(_info(id)!.icon),
                      title: Text(_info(id)!.label),
                      trailing: const Icon(Icons.add_circle_outline),
                      // Entra antes de "Sair" quando ele é o último.
                      onTap: () => save(
                        ids.last == menuLogoutId
                            ? [...ids.take(ids.length - 1), id, menuLogoutId]
                            : [...ids, id],
                      ),
                    ),
                  const SizedBox(height: 32),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _title(BuildContext context, String text) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    sliver: SliverToBoxAdapter(
      child: Text(text, style: context.text.titleSmall),
    ),
  );
}
