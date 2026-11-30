import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Texto curto do que está configurado, para o botão da tela.
String sharedBudgetLabel(FinanceController fc) {
  final acc = fc.sharedAccount?.name ?? 'nenhuma';
  final mode = fc.sharedBudgetMode == SharedBudgetMode.mine
      ? 'minha parte'
      : 'total';
  return 'Compartilhadas: $acc · $mode';
}

/// Escolhe a conta em que as despesas compartilhadas entram no orçamento e
/// se as que eu paguei contam pelo total ou só pela minha parte.
Future<void> editSharedBudget(BuildContext context) async {
  final fc = context.read<FinanceController>();
  final accounts = fc.activeAccounts;
  if (accounts.isEmpty) {
    showMessage(context, 'Cadastre uma conta primeiro', error: true);
    return;
  }
  var accountId = fc.sharedAccount?.id ?? accounts.first.id;
  var mode = fc.sharedBudgetMode;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Compartilhadas no orçamento'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  key: const ValueKey('shared-budget-account'),
                  initialValue: accountId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Conta'),
                  items: [
                    for (final a in accounts)
                      DropdownMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  onChanged: (v) => set(() => accountId = v ?? accountId),
                ),
                const SizedBox(height: 16),
                Text('Despesas que eu paguei', style: ctx.text.titleSmall),
                RadioGroup<SharedBudgetMode>(
                  groupValue: mode,
                  onChanged: (v) => set(() => mode = v ?? mode),
                  child: const Column(
                    children: [
                      RadioListTile<SharedBudgetMode>(
                        key: ValueKey('shared-budget-total'),
                        value: SharedBudgetMode.total,
                        contentPadding: EdgeInsets.zero,
                        title: Text('Total da despesa'),
                        subtitle: Text(
                          'Entra o valor cheio do que você pagou e a parte '
                          'dos outros fica "a receber" nesta conta até eles '
                          'pagarem.',
                        ),
                      ),
                      RadioListTile<SharedBudgetMode>(
                        key: ValueKey('shared-budget-mine'),
                        value: SharedBudgetMode.mine,
                        contentPadding: EdgeInsets.zero,
                        title: Text('Só a minha parte'),
                        subtitle: Text(
                          'Na previsão, no Início e nos relatórios a despesa '
                          'conta só pela sua parte, e nada fica "a receber". '
                          'Saldos das contas e faturas continuam com o valor '
                          'real.',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Despesas pagas por outra pessoa entram sempre só pela sua '
                  'parte, nesta conta. A despesa que você pagou continua na '
                  'conta ou cartão em que foi lançada.',
                  style: ctx.text.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const ValueKey('shared-budget-save'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await runAction(
    context,
    () => fc.setSharedBudget(accountId: accountId, mode: mode),
    success: 'Compartilhadas atualizadas no orçamento',
  );
}
