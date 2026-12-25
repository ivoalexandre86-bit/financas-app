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
/// (um pagamento em cada compra da fatura). Quem ainda não pagou fica nas
/// receitas a receber do orçamento.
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
  if (!context.mounted) return;
  final all = owed.values.expand((l) => l).fold(0, (a, i) => a + i.$2);
  final total = (items ?? const []).fold(0, (a, i) => a + i.$3);
  final open = Money(all - total);
  if (items == null || items.isEmpty) {
    showMessage(context, '${open.format()} em receitas a receber');
    return;
  }
  await runAction(
    context,
    () => sc!.receiveMany(
      items,
      date: when,
      note: 'Fatura ${inv.card.name} – ${inv.label}',
    ),
    success:
        'Baixa de ${Money(total).format()} no valor a receber'
        '${open.isPositive ? ' · ${open.format()} ainda a receber' : ''}',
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
      title: const Text('Os outros já pagaram a parte deles?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A ${widget.inv.title} tem compras divididas no grupo. '
              'Deixe marcado quem já te pagou '
              '(baixa em ${Dates.format(widget.date)}).',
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
              'Quem ainda não pagou entra nas receitas a receber do '
              'orçamento, para você dar baixa depois.',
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
          child: const Text('Ainda não pagaram'),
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
