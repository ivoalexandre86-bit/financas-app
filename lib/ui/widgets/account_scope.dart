import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../domain/models/entities.dart';
import '../../state/finance_controller.dart';
import '../theme.dart';

/// Seletor de conta no topo (ao lado do mês): "Todas as contas" ou uma conta
/// específica. A escolha vale para todas as telas de leitura (ver
/// [FinanceController.accountScope]). Só aparece quando há mais de uma conta.
class AccountScopeField extends StatelessWidget {
  const AccountScopeField({super.key});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final accounts = fc.activeAccounts;
    if (accounts.length < 2) return const SizedBox.shrink();

    final current = fc.scopedAccount;
    final label = current?.name ?? 'Todas as contas';
    final color = current == null
        ? context.colors.primary
        : Color(current.color);

    return PopupMenuButton<String?>(
      key: const ValueKey('account-scope-picker'),
      tooltip: 'Filtrar por conta',
      position: PopupMenuPosition.under,
      onSelected: (id) => fc.setAccountScope(id),
      itemBuilder: (context) => [
        _item(context, null, 'Todas as contas', context.colors.primary,
            fc.accountScope == null, Icons.all_inbox_outlined),
        const PopupMenuDivider(),
        for (final a in accounts)
          _item(context, a.id, a.name, Color(a.color),
              fc.accountScope == a.id,
              a.joint ? Icons.people_alt_outlined : Icons.account_balance_wallet_outlined),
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
            Icon(
              current == null
                  ? Icons.all_inbox_outlined
                  : current.joint
                  ? Icons.people_alt_outlined
                  : Icons.account_balance_wallet_outlined,
              size: 16,
              color: color,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 104),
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

  PopupMenuItem<String?> _item(
    BuildContext context,
    String? id,
    String name,
    Color color,
    bool selected,
    IconData icon,
  ) => PopupMenuItem<String?>(
    key: ValueKey(id == null ? 'scope-all' : 'scope-$id'),
    value: id,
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
}

/// Conta do escopo atual (ajuda telas a decidir se mostram algo). Reexport
/// prático para evitar import direto do controller em widgets simples.
Account? scopedAccountOf(BuildContext context) =>
    context.read<FinanceController>().scopedAccount;
