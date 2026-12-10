import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/models/shared.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Depois de pagar a fatura de um cartão com compras compartilhadas:
/// pergunta quem já me pagou a parte dele e dá baixa no valor a receber
/// (um pagamento em cada compra da fatura).
Future<void> offerInvoiceReceipt(
  BuildContext context,
  Invoice inv, {
  DateTime? date,
}) async {
  SharedController? sc;
  try {
    sc = context.read<SharedController>();
  } on ProviderNotFoundException {
    return;
  }
  final owed = sc.receivablesOf(inv.transactions);
  if (owed.isEmpty || !context.mounted) return;
  final when = date ?? Dates.today();
  final items = await showDialog<List<(SharedExpense, String, int)>>(
    context: context,
    builder: (_) => _ReceiptDialog(sc: sc!, inv: inv, owed: owed, date: when),
  );
  if (items == null || items.isEmpty || !context.mounted) return;
  final total = items.fold(0, (a, i) => a + i.$3);
  await runAction(
    context,
    () => sc!.receiveMany(
      items,
      date: when,
      note: 'Fatura ${inv.card.name} – ${inv.month.shortLabel}',
    ),
    success: 'Baixa de ${Money(total).format()} no valor a receber',
  );
}

class _ReceiptDialog extends StatefulWidget {
  final SharedController sc;
  final Invoice inv;
  final Map<String, List<(SharedExpense, int)>> owed;
  final DateTime date;
  const _ReceiptDialog({
    required this.sc,
    required this.inv,
    required this.owed,
    required this.date,
  });

  @override
  State<_ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends State<_ReceiptDialog> {
  late final Set<String> picked = {...widget.owed.keys};

  String _name(String userId) {
    final e = widget.owed[userId]!.first.$1;
    return widget.sc.group(e.groupId)?.nameOf(userId) ?? 'Participante';
  }

  int _sum(String userId) => widget.owed[userId]!.fold(0, (a, i) => a + i.$2);

  @override
  Widget build(BuildContext context) {
    final people = widget.owed.keys.toList()
      ..sort((a, b) => _name(a).compareTo(_name(b)));
    final total = picked.fold(0, (a, u) => a + _sum(u));
    return AlertDialog(
      key: const ValueKey('invoice-receipt-dialog'),
      title: const Text('E a parte dos outros?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A ${widget.inv.title} tem compras divididas no grupo. '
              'Marque quem já te pagou para dar baixa no valor a receber '
              '(em ${Dates.format(widget.date)}).',
              style: context.text.bodyMedium,
            ),
            const SizedBox(height: 8),
            for (final u in people)
              CheckboxListTile(
                key: ValueKey('invoice-receipt-$u'),
                contentPadding: EdgeInsets.zero,
                value: picked.contains(u),
                onChanged: (v) => setState(
                  () => v == true ? picked.add(u) : picked.remove(u),
                ),
                title: Text('${_name(u)} já pagou'),
                subtitle: Text(
                  '${widget.owed[u]!.length} '
                  '${widget.owed[u]!.length == 1 ? 'compra' : 'compras'}',
                ),
                secondary: Text(
                  Money(_sum(u)).format(),
                  style: context.text.titleSmall,
                ),
              ),
            const SizedBox(height: 4),
            Text(
              'Quem ficar desmarcado continua em "A receber" '
              '(Outras despesas › Compartilhadas).',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('invoice-receipt-skip'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Agora não'),
        ),
        FilledButton(
          key: const ValueKey('invoice-receipt-confirm'),
          onPressed: picked.isEmpty
              ? null
              : () => Navigator.pop(context, [
                  for (final u in picked)
                    for (final (e, v) in widget.owed[u]!) (e, u, v),
                ]),
          child: Text('Dar baixa de ${Money(total).format()}'),
        ),
      ],
    );
  }
}
