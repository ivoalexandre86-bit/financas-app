import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import 'accounts_screen.dart';

/// Conta negativa que outra conta minha pode cobrir: sugere a transferência e
/// só lança depois da confirmação.
class CoverNegativeCard extends StatelessWidget {
  final NegativeCover cover;
  final VoidCallback onDismiss;
  const CoverNegativeCard({
    super.key,
    required this.cover,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final a = cover.account;
    final best = cover.sources.first;
    final amount = cover.suggested(best);
    final whole = amount == cover.missing;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.swap_horiz, color: context.fin.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${a.name} está negativa em ${cover.missing.format()}',
                  style: context.text.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${best.account.name} tem ${best.free.format()} livres. Quer lançar '
            'uma transferência de ${amount.format()} para '
            '${whole ? 'zerar o negativo' : 'diminuir o negativo'}?',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            a.initialBalance.isZero
                ? 'O saldo inicial desta conta está em R\$ 0,00. Se o saldo do '
                      'banco for outro, use Ajustar saldo em vez de transferir.'
                : 'Se o saldo do banco for outro, use Ajustar saldo em vez de '
                      'transferir.',
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: ValueKey('cover-transfer-${a.id}'),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Transferir'),
                onPressed: () => showCoverNegativeDialog(context, cover),
              ),
              OutlinedButton.icon(
                key: ValueKey('cover-adjust-${a.id}'),
                icon: const Icon(Icons.tune),
                label: const Text('Ajustar saldo'),
                onPressed: () => showAdjustBalanceDialog(context, a),
              ),
              TextButton(
                key: ValueKey('cover-dismiss-${a.id}'),
                onPressed: onDismiss,
                child: const Text('Agora não'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Confirma conta de origem e valor e lança a transferência com a data de
/// hoje.
Future<void> showCoverNegativeDialog(
  BuildContext context,
  NegativeCover cover,
) async {
  final fc = context.read<FinanceController>();
  final r = await showDialog<(Account, Money)>(
    context: context,
    builder: (_) => _CoverDialog(cover: cover),
  );
  if (r == null || !context.mounted) return;
  final (from, amount) = r;
  await runAction(
    context,
    () => fc.saveTransaction(
      FinTransaction(
        id: newId('tx_'),
        type: TransactionType.transfer,
        amount: amount,
        description: 'Transferência para ${cover.account.name}',
        date: fc.today,
        accountId: from.id,
        destinationAccountId: cover.account.id,
      ),
    ),
    success: 'Transferência de ${amount.format()} lançada',
  );
}

class _CoverDialog extends StatefulWidget {
  final NegativeCover cover;
  const _CoverDialog({required this.cover});

  @override
  State<_CoverDialog> createState() => _CoverDialogState();
}

class _CoverDialogState extends State<_CoverDialog> {
  final _form = GlobalKey<FormState>();
  late CoverSource source = widget.cover.sources.first;
  late final amount = TextEditingController(
    text: widget.cover.suggested(source).formatPlain(),
  );

  @override
  void initState() {
    super.initState();
    amount.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cover = widget.cover;
    final value = Money.tryEval(amount.text) ?? Money.zero;
    final tooMuch = value > source.free;
    return AlertDialog(
      title: Text('Cobrir ${cover.account.name}'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<CoverSource>(
                key: const ValueKey('cover-source'),
                initialValue: source,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Tirar de'),
                items: [
                  for (final s in cover.sources)
                    DropdownMenuItem(
                      value: s,
                      child: Text(
                        '${s.account.name} · ${s.free.format()} livres',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (s) {
                  if (s == null) return;
                  source = s;
                  amount.text = cover.suggested(s).formatPlain();
                  setState(() {});
                },
              ),
              const SizedBox(height: 12),
              MoneyField(
                key: const ValueKey('cover-amount'),
                controller: amount,
              ),
              const SizedBox(height: 12),
              if (tooMuch)
                Text(
                  '${source.account.name} só tem ${source.free.format()} '
                  'livres.',
                  style: TextStyle(color: context.colors.error),
                )
              else ...[
                Text('Como fica', style: context.text.labelLarge),
                InfoRow(
                  cover.account.name,
                  MoneyText(value - cover.missing, colorize: true),
                ),
                InfoRow(
                  source.account.name,
                  MoneyText(source.balance - value, colorize: true),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'O app só registra a transferência. Para mover o dinheiro de '
                'verdade, faça também no app do banco.',
                style: context.text.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('cover-confirm'),
          onPressed: tooMuch
              ? null
              : () {
                  if (!_form.currentState!.validate()) return;
                  Navigator.pop(context, (source.account, value));
                },
          child: const Text('Lançar transferência'),
        ),
      ],
    );
  }
}
