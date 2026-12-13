import 'package:flutter/material.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../domain/engine/financial_engine.dart';
import '../../domain/models/entities.dart';
import '../../state/finance_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'joint_choice.dart';
import 'form_fields.dart';
import '../screens/shared/invoice_receipt_dialog.dart';

/// Rótulo da ação conforme o tipo: "Dar baixa" serve para os dois, mas o
/// texto do botão diz pagamento ou recebimento quando todos são iguais.
String settleVerb(Iterable<FinTransaction> txs) {
  final types = txs.map((t) => t.type).toSet();
  if (types.length == 1 && types.first == TransactionType.income) {
    return 'Receber';
  }
  if (types.length == 1 && types.first == TransactionType.expense) {
    return 'Pagar';
  }
  return 'Dar baixa';
}

/// Abre o quadro de baixa para [txs] (títulos em aberto) e [invoices]
/// (faturas em aberto, pagas pelo saldo restante). Retorna `true` quando a
/// baixa foi gravada.
///
/// Com um único título dá para informar o valor pago: maior que o título
/// registra juros/multa; menor, desconto ou baixa parcial (o saldo continua
/// em aberto).
Future<bool> showSettleDialog(
  BuildContext context,
  FinanceController fc,
  List<FinTransaction> txs, {
  List<Invoice> invoices = const [],
}) async {
  final open = [
    for (final t in txs)
      if (FinanceController.canSettle(t)) t,
  ];
  final openInv = [
    for (final i in invoices)
      if (!i.isSettled && i.remaining.isPositive) i,
  ];
  if (open.isEmpty && openInv.isEmpty) {
    showMessage(context, 'Nenhum título em aberto na seleção.', error: true);
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _SettleDialog(fc: fc, txs: open, invoices: openInv),
  );
  // Fatura com compras compartilhadas: oferece a baixa do que os outros
  // me devem.
  if (ok == true) {
    for (final inv in openInv) {
      if (!context.mounted) break;
      await offerInvoiceReceipt(context, inv);
    }
  }
  return ok == true;
}

class _SettleDialog extends StatefulWidget {
  final FinanceController fc;
  final List<FinTransaction> txs;
  final List<Invoice> invoices;
  const _SettleDialog({
    required this.fc,
    required this.txs,
    required this.invoices,
  });

  @override
  State<_SettleDialog> createState() => _SettleDialogState();
}

class _SettleDialogState extends State<_SettleDialog> {
  final form = GlobalKey<FormState>();
  late DateTime date = widget.fc.today;

  /// `null` = manter a conta de cada lançamento (só no lote).
  String? account;
  late final amountCtrl = TextEditingController(
    text: single ? widget.txs.first.amount.formatPlain() : '',
  );
  bool partial = false;
  bool saving = false;

  bool get single => widget.txs.length == 1 && widget.invoices.isEmpty;

  Money get original =>
      widget.txs.fold(Money.zero, (s, t) => s + t.amount) +
      widget.invoices.fold(Money.zero, (s, i) => s + i.remaining);

  @override
  void initState() {
    super.initState();
    final accounts = {
      for (final t in widget.txs) t.accountId,
      for (final i in widget.invoices) i.card.paymentAccountId,
    }..remove(null);
    if (single || accounts.length == 1) account = accounts.firstOrNull;
    if (widget.txs.isEmpty && account == null) {
      account = widget.fc.activeAccounts.firstOrNull?.id;
    }
    // Com conta do casal, a baixa de um título pergunta sempre de qual
    // conta sai (ou em qual entra) o dinheiro.
    if (single && widget.fc.jointAccounts.isNotEmpty) account = null;
  }

  bool? joint;

  @override
  void dispose() {
    amountCtrl.dispose();
    super.dispose();
  }

  Money get receive => widget.txs
      .where((t) => t.type == TransactionType.income)
      .fold(Money.zero, (s, t) => s + t.amount);

  Money get pay => original - receive;

  Money? get paid => single ? Money.tryEval(amountCtrl.text) : null;

  Future<void> _save() async {
    if (!(form.currentState?.validate() ?? false)) return;
    final fc = widget.fc;
    setState(() => saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      var n = 0;
      if (widget.txs.isNotEmpty) {
        n += await fc.settleMany(
          widget.txs,
          date: date,
          accountId: account,
          amounts: single && paid != null ? {widget.txs.first.id: paid!} : null,
          partial: partial,
        );
      }
      for (final inv in widget.invoices) {
        final acc = account ?? inv.card.paymentAccountId;
        if (acc == null) continue;
        await fc.payInvoice(inv, inv.remaining, date: date, accountId: acc);
        n++;
      }
      nav.pop(true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            n == 1 ? 'Baixa registrada' : 'Baixa registrada em $n títulos',
          ),
        ),
      );
    } catch (e) {
      setState(() => saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Não foi possível dar baixa: ${e is ArgumentError ? e.message : e}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = widget.fc;
    final n = widget.txs.length + widget.invoices.length;
    final verb = widget.invoices.isNotEmpty && widget.txs.isEmpty
        ? 'Pagar'
        : settleVerb(widget.txs);
    final p = paid;
    final diff = p == null ? Money.zero : p - original;
    final needsAccount =
        account == null &&
        (widget.txs.any((t) => t.accountId == null) ||
            widget.invoices.any((i) => i.card.paymentAccountId == null));
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return AlertDialog(
      title: Text(single ? 'Dar baixa' : 'Dar baixa em $n títulos'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (single) ...[
                  Text(
                    widget.txs.first.description,
                    style: context.text.titleSmall,
                  ),
                  Text(
                    'Vencimento ${Dates.format(widget.txs.first.shownDueDate ?? widget.txs.first.date)} · '
                    'valor ${widget.txs.first.amount.format()}',
                    style: subtle,
                  ),
                ] else ...[
                  for (final t in widget.txs.take(6))
                    _line(context, t.description, t.amount),
                  for (final i in widget.invoices.take(6))
                    _line(context, i.title, i.remaining),
                  if (n > 12 ||
                      widget.txs.length > 6 ||
                      widget.invoices.length > 6)
                    Text('…', style: subtle),
                  const Divider(),
                  if (receive.isPositive && pay.isPositive) ...[
                    _line(context, 'A pagar', pay, bold: true),
                    _line(context, 'A receber', receive, bold: true),
                  ] else
                    _line(context, 'Total', original, bold: true),
                ],
                const SizedBox(height: 16),
                DateField(
                  key: const ValueKey('settle-date'),
                  label: 'Data do pagamento',
                  value: date,
                  onChanged: (d) => setState(() => date = d ?? date),
                ),
                const SizedBox(height: 12),
                if (single)
                  JointChoiceField(
                    fc: fc,
                    value: joint,
                    income: widget.txs.first.type == TransactionType.income,
                    onChanged: (v) => setState(() {
                      joint = v;
                      account = JointChoiceField.accountFor(
                        fc,
                        v,
                        account ?? widget.txs.first.accountId,
                      );
                    }),
                  ),
                if (single)
                  AccountDropdown(
                    key: ValueKey('settle-account-$account'),
                    fc: fc,
                    value: account,
                    label: widget.txs.first.type == TransactionType.income
                        ? 'Conta que recebeu'
                        : 'Conta que pagou',
                    onChanged: (v) => setState(() {
                      account = v;
                      joint = JointChoiceField.isJoint(fc, v) ?? joint;
                    }),
                  )
                else
                  DropdownButtonFormField<String?>(
                    key: const ValueKey('settle-account'),
                    initialValue: account,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Conta'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Manter a conta de cada título'),
                      ),
                      for (final a in fc.activeAccounts)
                        DropdownMenuItem<String?>(
                          value: a.id,
                          child: Text(a.name),
                        ),
                    ],
                    validator: (_) =>
                        needsAccount ? 'Escolha a conta do pagamento' : null,
                    onChanged: (v) => setState(() => account = v),
                  ),
                if (single) ...[
                  const SizedBox(height: 12),
                  MoneyField(
                    key: const ValueKey('settle-amount'),
                    controller: amountCtrl,
                    label: widget.txs.first.type == TransactionType.income
                        ? 'Valor recebido'
                        : 'Valor pago',
                    onChanged: (_) => setState(() {
                      if (!(paid != null && paid! < original)) partial = false;
                    }),
                  ),
                  if (diff.isPositive)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Juros/multa: ${diff.format()}',
                        style: subtle?.copyWith(color: context.fin.negative),
                      ),
                    ),
                  if (diff.cents < 0) ...[
                    const SizedBox(height: 6),
                    SwitchListTile(
                      key: const ValueKey('settle-partial'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: partial,
                      onChanged: (v) => setState(() => partial = v),
                      title: const Text('Baixa parcial'),
                      subtitle: Text(
                        partial
                            ? 'O saldo de ${(-diff).format()} continua em aberto, com o mesmo vencimento.'
                            : 'Desconto de ${(-diff).format()}. Ligue para manter o saldo em aberto.',
                      ),
                    ),
                  ],
                ] else
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Cada título é baixado pelo valor cheio. Para juros, desconto ou baixa parcial, dê baixa em um título por vez.',
                      style: subtle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          key: const ValueKey('settle-confirm'),
          onPressed: saving ? null : _save,
          icon: const Icon(Icons.check),
          label: Text(
            single || (receive.isPositive && pay.isPositive)
                ? verb
                : '$verb ${original.format()}',
          ),
        ),
      ],
    );
  }

  Widget _line(
    BuildContext context,
    String label,
    Money amount, {
    bool bold = false,
  }) {
    final style = bold
        ? context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w700)
        : context.text.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          Text(amount.format(), style: style),
        ],
      ),
    );
  }
}

/// Confirma e estorna a baixa de [txs] (voltam a ficar em aberto).
Future<bool> confirmUnsettle(
  BuildContext context,
  FinanceController fc,
  List<FinTransaction> txs,
) async {
  final done = [
    for (final t in txs)
      if (FinanceController.canUnsettle(t)) t,
  ];
  if (done.isEmpty) {
    showMessage(context, 'Nenhum título baixado na seleção.', error: true);
    return false;
  }
  final ok = await confirmDialog(
    context,
    title: done.length == 1
        ? 'Estornar baixa?'
        : 'Estornar a baixa de ${done.length} títulos?',
    message: 'Os títulos voltam a ficar em aberto, com a data, o vencimento, o valor e a conta de antes da baixa.',
    confirm: 'Estornar',
  );
  if (!ok || !context.mounted) return false;
  return runAction(
    context,
    () => fc.unsettleMany(done),
    success: done.length == 1
        ? 'Baixa estornada'
        : 'Baixa estornada em ${done.length} títulos',
  );
}
