import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../domain/models/entities.dart';
import '../../state/finance_controller.dart';
import '../../state/joint_accounts.dart';
import '../theme.dart';

/// Seletor de contas no topo (ao lado do mês): Total (todas as contas),
/// Casal (contas compartilhadas) ou Múltiplas (contas escolhidas). A escolha
/// vale para todas as telas de leitura (ver [FinanceController.viewData]).
/// Só aparece quando há mais de uma conta.
class AccountScopeField extends StatelessWidget {
  const AccountScopeField({super.key});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final accounts = fc.activeAccounts;
    if (accounts.length < 2) return const SizedBox.shrink();

    final hasJoint = fc.jointAccounts.isNotEmpty;
    final mode = fc.scopeMode;
    final selection = fc.scopeSelection;

    final (icon, label, color) = _display(context, fc, mode, selection);

    return PopupMenuButton<String>(
      key: const ValueKey('account-scope-picker'),
      tooltip: 'Filtrar por conta',
      position: PopupMenuPosition.under,
      onSelected: (value) async {
        switch (value) {
          case 'total':
            fc.setAccountScopeMode(AccountScopeMode.total);
          case 'joint':
            fc.setAccountScopeMode(AccountScopeMode.joint);
          case 'multiple':
            final picked = await _pickAccounts(context, fc, selection);
            if (picked != null) {
              fc.setAccountScopeMode(AccountScopeMode.multiple, ids: picked);
            }
        }
      },
      itemBuilder: (context) => [
        _item(
          context,
          'total',
          'Todas as contas',
          context.colors.primary,
          mode == AccountScopeMode.total,
          Icons.all_inbox_outlined,
        ),
        if (hasJoint)
          _item(
            context,
            'joint',
            'Contas do casal',
            Color(JointOverlay.defaultColor),
            mode == AccountScopeMode.joint,
            Icons.people_alt_outlined,
          ),
        _item(
          context,
          'multiple',
          mode == AccountScopeMode.multiple
              ? 'Escolher contas…'
              : 'Várias contas…',
          context.colors.primary,
          mode == AccountScopeMode.multiple,
          Icons.checklist_outlined,
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: context.fin.gridLine),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelLarge,
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 18),
          ],
        ),
      ),
    );
  }

  (IconData, String, Color) _display(
    BuildContext context,
    FinanceController fc,
    AccountScopeMode mode,
    Set<String> selection,
  ) {
    switch (mode) {
      case AccountScopeMode.total:
        return (
          Icons.all_inbox_outlined,
          'Todas as contas',
          context.colors.primary,
        );
      case AccountScopeMode.joint:
        return (
          Icons.people_alt_outlined,
          'Contas do casal',
          Color(JointOverlay.defaultColor),
        );
      case AccountScopeMode.multiple:
        if (selection.length == 1) {
          final a = fc.data.accountById[selection.first];
          return (
            a != null && a.joint
                ? Icons.people_alt_outlined
                : Icons.account_balance_wallet_outlined,
            a?.name ?? 'Conta',
            a == null ? context.colors.primary : Color(a.color),
          );
        }
        return (
          Icons.checklist_outlined,
          '${selection.length} contas',
          context.colors.primary,
        );
    }
  }

  PopupMenuItem<String> _item(
    BuildContext context,
    String value,
    String name,
    Color color,
    bool selected,
    IconData icon,
  ) => PopupMenuItem<String>(
    key: ValueKey('scope-$value'),
    value: value,
    child: Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (selected)
          Icon(Icons.check, size: 18, color: context.colors.primary),
      ],
    ),
  );

  /// Diálogo com caixas de seleção das contas ativas. Devolve as escolhidas
  /// (ou null se cancelado).
  Future<Set<String>?> _pickAccounts(
    BuildContext context,
    FinanceController fc,
    Set<String> initial,
  ) {
    final accounts = fc.activeAccounts;
    final chosen = {...initial};
    return showDialog<Set<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Escolher contas'),
          content: SizedBox(
            width: 360,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final a in accounts)
                  CheckboxListTile(
                    key: ValueKey('scope-pick-${a.id}'),
                    value: chosen.contains(a.id),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        chosen.add(a.id);
                      } else {
                        chosen.remove(a.id);
                      }
                    }),
                    title: Text(a.name),
                    secondary: Icon(
                      a.joint
                          ? Icons.people_alt_outlined
                          : Icons.account_balance_wallet_outlined,
                      color: Color(a.color),
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              key: const ValueKey('scope-pick-apply'),
              onPressed: chosen.isEmpty
                  ? null
                  : () => Navigator.pop(context, chosen),
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Conta do escopo atual quando é uma só (ajuda telas a decidir se mostram
/// algo). Reexport prático para evitar import direto do controller.
Account? scopedAccountOf(BuildContext context) =>
    context.read<FinanceController>().scopedAccount;
