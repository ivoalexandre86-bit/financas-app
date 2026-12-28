import 'package:flutter/material.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/shared.dart' show SharePayment;
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import '../simulations/other_receivables.dart';
import '../simulations/other_shared.dart';

/// O que os outros me devem num mês, das compras pagas com um mesmo cartão
/// (ou conta).
class SharedReceivableGroup {
  /// `k:cartão`, `c:conta` ou `-` (ver [otherPayWithOf]).
  final String key;
  final String name;
  final int? color;

  /// O que ainda está em aberto.
  final List<Receivable> rows;

  /// O que já foi todo pago.
  final List<Receivable> settled;
  const SharedReceivableGroup({
    required this.key,
    required this.name,
    required this.rows,
    this.color,
    this.settled = const [],
  });

  bool get paid => rows.isEmpty;

  /// Pagamentos das compras já pagas.
  List<SharePayment> get payments => [
    for (final r in settled)
      for (final p in r.shared!.payments)
        if (p.userId == r.userId) p,
  ];
  int get received => settled.fold(0, (a, r) => a + r.paid);

  bool get isCard => key.startsWith('k:');
  int get open => rows.fold(0, (a, r) => a + r.open);

  /// Compartilhadas a receber em [month], agrupadas por cartão. O mês é o
  /// mesmo do orçamento: o do pagamento, nas faturas que eu já paguei, ou o
  /// do vencimento da despesa (ou da fatura) nas demais. O que já foi pago
  /// continua aparecendo, em [settled].
  static List<SharedReceivableGroup> of(
    FinanceController fc,
    SharedController? sc,
    YearMonth month,
    ProjectionFilter filter,
  ) {
    if (sc == null || !sc.loaded) return const [];
    // O dinheiro entra na conta das compartilhadas.
    final account = fc.sharedAccount;
    if (fc.hasAccountScope &&
        !(fc.scopeAccountIds?.contains(account?.id) ?? true)) {
      return const [];
    }
    final (entries, extras) = OtherExtras.fromShared(sc.state);
    final all = Receivable.collect(
      local: const [],
      sharedEntries: entries,
      extras: extras,
      who: PersonUnifier.of(fc.people, extras),
      meIds: {...fc.meIds, ...extras.meIds},
      nameOf: (id) => extras.name(id) ?? '?',
      settled: true,
    );
    if (all.isEmpty) return const [];
    final paidOn = {
      for (final r in fc.invoiceReceivablesWithPaid)
        for (final (e, _) in r.items)
          ReceivablesScreen.keyOf(e.id, r.userId): r.date,
    };
    final names = <String, String>{};
    final rows = <String, List<Receivable>>{};
    final settled = <String, List<Receivable>>{};
    for (final r in all) {
      final date =
          paidOn[ReceivablesScreen.keyOf(r.shared!.id, r.userId)] ?? r.due;
      if (YearMonth.of(date) != month) continue;
      final (key, name) = otherPayWithOf(r.entry, extras, fc, sc);
      final line = FinTransaction(
        id: r.id,
        type: TransactionType.income,
        amount: Money(r.open > 0 ? r.open : r.paid),
        description: r.entry.description,
        categoryId: SharedBudgetSync.reimbursementCategoryId,
        date: date,
        accountId: account?.id,
        cardId: key.startsWith('k:') ? key.substring(2) : null,
        status: r.open > 0
            ? TransactionStatus.planned
            : TransactionStatus.completed,
      );
      if (!fc.engine.matches(filter, line)) continue;
      names[key] = name;
      ((r.open > 0 ? rows : settled)[key] ??= []).add(r);
    }
    int rank(String key) => key.startsWith('k:')
        ? 0
        : key.startsWith('c:')
        ? 1
        : 2;
    final keys = names.keys.toList()
      ..sort((a, b) {
        final c = rank(a).compareTo(rank(b));
        return c != 0
            ? c
            : names[a]!.toLowerCase().compareTo(names[b]!.toLowerCase());
      });
    return [
      for (final k in keys)
        SharedReceivableGroup(
          key: k,
          name: names[k]!,
          color: k.startsWith('k:')
              ? fc.data.cardById[k.substring(2)]?.color
              : k.startsWith('c:')
              ? fc.data.accountById[k.substring(2)]?.color
              : null,
          rows: rows[k] ?? const [],
          settled: settled[k] ?? const [],
        ),
    ];
  }
}

/// Compartilhadas a receber do mês, abaixo das receitas: um quadro por
/// cartão, com as compras dentro e o recebimento na própria tela.
///
/// Fica montada mesmo sem nada a receber, para o aviso da última baixa
/// aparecer.
class SharedReceivablesSection extends StatefulWidget {
  final List<SharedReceivableGroup> groups;

  /// Quanto disto já está somado nas receitas do mês (modo "Total da
  /// despesa").
  final Money inTotal;
  final SharedController? sc;

  /// Conta em que o dinheiro entra.
  final String? accountName;
  const SharedReceivablesSection({
    super.key,
    required this.groups,
    required this.inTotal,
    required this.sc,
    this.accountName,
  });

  @override
  State<SharedReceivablesSection> createState() =>
      _SharedReceivablesSectionState();
}

class _SharedReceivablesSectionState extends State<SharedReceivablesSection> {
  /// Abertos ou fechados à mão; sem escolha, abre quando há um só cartão.
  final _open = <String, bool>{};
  bool saving = false;

  Future<void> _receive(String title, List<Receivable> rows) async {
    final sc = widget.sc;
    if (sc == null || saving) return;
    final res = await showDialog<(List<(Receivable, int)>, DateTime)>(
      context: context,
      builder: (_) => _ReceiveDialog(
        title: title,
        rows: rows,
        accountName: widget.accountName,
      ),
    );
    if (res == null || !mounted) return;
    final (plan, date) = res;
    final total = plan.fold(0, (a, p) => a + p.$2);
    setState(() => saving = true);
    await runAction(
      context,
      () => sc.receiveMany(
        [for (final (r, v) in plan) (r.shared!, r.userId!, v)],
        date: date,
        note: 'Baixa do a receber',
      ),
      success: 'Recebimento de ${Money(total).format()} registrado',
    );
    if (mounted) setState(() => saving = false);
  }

  /// Troca o status do cartão com um toque: pendente → recebe hoje tudo o
  /// que falta; pago → desfaz os pagamentos, depois de confirmar.
  Future<void> _toggle(SharedReceivableGroup g) async {
    final sc = widget.sc;
    if (sc == null || saving) return;
    final paid = g.paid;
    // Pagamento que veio de um acerto só se desfaz no próprio acerto.
    final all = g.payments;
    final undo = [
      for (final p in all)
        if (p.settlementId == null) p,
    ];
    if (paid) {
      if (undo.isEmpty) {
        showMessage(
          context,
          'Este valor veio de um acerto do grupo. Desfaça o acerto para '
          'voltar a pendente.',
          error: true,
        );
        return;
      }
      final value = Money(undo.fold(0, (a, p) => a + p.amount));
      final ok = await confirmDialog(
        context,
        title: 'Voltar para pendente?',
        message:
            'Os pagamentos de ${value.format()} (${g.name}) são apagados: o '
            'valor sai do saldo da conta e volta a ficar a receber.'
            '${undo.length < all.length ? ' O que veio de um acerto do grupo continua pago.' : ''}',
        confirm: 'Voltar para pendente',
      );
      if (!ok || !mounted) return;
    }
    setState(() => saving = true);
    final ok = await runAction(
      context,
      () => paid
          ? sc.deletePayments(undo)
          : sc.receiveMany(
              [for (final r in g.rows) (r.shared!, r.userId!, r.open)],
              date: Dates.today(),
              note: 'Baixa do a receber',
            ),
      success: paid
          ? '${g.name}: voltou para pendente'
          : '${g.name}: ${Money(g.open).format()} marcado como pago',
    );
    // Falhou no meio: mostra o que de fato ficou gravado.
    if (!ok) await sc.refresh();
    if (mounted) setState(() => saving = false);
  }

  Widget _status(BuildContext context, SharedReceivableGroup g) {
    final color = g.paid ? context.fin.income : context.fin.warning;
    return Tooltip(
      message: g.paid
          ? 'Toque para voltar a pendente'
          : 'Toque para marcar tudo como pago, com a data de hoje',
      child: TextButton.icon(
        key: ValueKey('drill-shared-status-${g.key}'),
        style: TextButton.styleFrom(
          foregroundColor: color,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        onPressed: saving ? null : () => _toggle(g),
        icon: Icon(
          g.paid ? Icons.check_box : Icons.check_box_outline_blank,
          size: 18,
        ),
        label: Text(g.paid ? 'Pago' : 'Pendente'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups;
    if (groups.isEmpty) return const SizedBox.shrink();
    final total = groups.fold(0, (a, g) => a + g.open);
    final included = widget.inTotal.cents;
    final note = total == 0
        ? 'Tudo recebido.'
        : included <= 0
        ? 'Não entra no total acima: é a parte dos outros, que volta para a '
              'sua conta.'
        : included >= total
        ? 'Já está somado no total acima.'
        : '${widget.inTotal.format()} já está somado no total acima.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text('Compartilhadas a receber', style: context.text.titleMedium),
              Text(
                Money(total).format(),
                key: const ValueKey('drill-shared-total'),
                style: context.text.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            note,
            key: const ValueKey('drill-shared-note'),
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
          for (final g in groups) ...[
            const SizedBox(height: 12),
            _group(context, g, _open[g.key] ?? groups.length == 1),
          ],
        ],
      ),
    );
  }

  Widget _group(BuildContext context, SharedReceivableGroup g, bool open) {
    final color = Color(g.color ?? 0xFF6B7280);
    final shown = g.paid ? g.settled : g.rows;
    final people = {for (final r in shown) r.personName}.toList()..sort();
    final count = {for (final r in shown) r.entry.id}.length;
    final amount = Text(
      Money(g.paid ? g.received : g.open).format(),
      style: context.text.titleSmall?.copyWith(fontWeight: FontWeight.w800),
    );
    final button = FilledButton.tonal(
      key: ValueKey('drill-shared-receive-${g.key}'),
      onPressed: saving ? null : () => _receive(g.name, g.rows),
      child: const Text('Receber'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GridPanel(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey('drill-shared-group-${g.key}'),
              onTap: () => setState(() => _open[g.key] = !open),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: LayoutBuilder(
                  builder: (context, box) => Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundColor: color.withValues(alpha: 0.14),
                        child: Icon(
                          g.isCard
                              ? Icons.credit_card
                              : Icons.account_balance_outlined,
                          color: color,
                          size: 15,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              g.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '$count ${count == 1 ? 'despesa' : 'despesas'}'
                              ' · ${people.join(', ')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall?.copyWith(
                                color: context.fin.subtle,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (box.maxWidth < 560)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            amount,
                            _status(context, g),
                            if (!g.paid) button,
                          ],
                        )
                      else ...[
                        _status(context, g),
                        const SizedBox(width: 12),
                        amount,
                        if (!g.paid) ...[const SizedBox(width: 12), button],
                      ],
                      const SizedBox(width: 4),
                      Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        color: context.fin.subtle,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: g.paid ? _settled(context, g) : _grid(context, g),
          ),
      ],
    );
  }

  /// Compras de um cartão já pago.
  Widget _settled(BuildContext context, SharedReceivableGroup g) => Column(
    children: [
      for (final r in g.settled)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${r.entry.description} · ${r.personName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall,
                ),
              ),
              const SizedBox(width: 8),
              Text(Money(r.paid).format(), style: context.text.bodySmall),
            ],
          ),
        ),
    ],
  );

  Widget _grid(BuildContext context, SharedReceivableGroup g) {
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w800,
    );
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    int sum(List<Receivable> l) => l.fold(0, (a, r) => a + r.open);
    void receive(Receivable r) => _receive(r.entry.description, [r]);
    Widget button(Receivable r) => IconButton(
      key: ValueKey('drill-shared-receive-${r.id}'),
      tooltip: 'Receber de ${r.personName}',
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.price_check, color: context.fin.income),
      onPressed: saving ? null : () => receive(r),
    );
    return SortGrid<Receivable>(
      key: ValueKey('drill-shared-grid-${g.key}'),
      keyPrefix: 'drill-shared',
      noun: ('valor a receber', 'valores a receber'),
      rows: g.rows,
      rowId: (r) => r.id,
      accent: (context, r) =>
          r.paid > 0 ? context.fin.warning : context.fin.income,
      onOpen: receive,
      initialSort: 'due',
      compactBelow: 640,
      tieBreak: (a, b) => text(a.entry.description, b.entry.description),
      columns: [
        SortCol(
          id: 'desc',
          label: 'Despesa',
          width: 240,
          minWidth: 140,
          flexible: true,
          fill: true,
          text: (r) => r.entry.description,
          compare: (a, b) => text(a.entry.description, b.entry.description),
          cell: (context, r) => GridCell(
            child: Text(
              r.entry.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        SortCol(
          id: 'person',
          label: 'Quem deve',
          width: 150,
          minWidth: 100,
          flexible: true,
          text: (r) => r.personName,
          compare: (a, b) => text(a.personName, b.personName),
          cell: (context, r) => GridCell(
            child: Text(
              r.personName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        SortCol(
          id: 'due',
          label: 'Vencimento',
          width: 112,
          text: (r) => Dates.format(r.due),
          compare: (a, b) => a.due.compareTo(b.due),
          cell: (context, r) =>
              GridCell(child: Text(Dates.format(r.due), style: subtle)),
        ),
        SortCol(
          id: 'open',
          label: 'A receber',
          width: 132,
          right: true,
          highlight: true,
          locked: true,
          compare: (a, b) => a.open.compareTo(b.open),
          cell: (context, r) => GridCell(
            right: true,
            child: Text(Money(r.open).format(), style: strong),
          ),
          footer: (context, l) => Text(Money(sum(l)).format(), style: strong),
        ),
        SortCol(
          id: 'receive',
          label: '',
          width: 56,
          cell: (context, r) => GridCell(child: button(r)),
        ),
      ],
      compactRow: (context, r) => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  r.entry.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${r.personName} · vence ${Dates.format(r.due)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtle,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(Money(r.open).format(), style: strong),
          button(r),
        ],
      ),
      footerLabel: (context, l) => Text(
        'Total · ${l.length} ${l.length == 1 ? 'valor' : 'valores'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gridFooterLabelStyle(context),
      ),
      compactFooter: (context, l) =>
          Text(Money(sum(l)).format(), style: strong),
    );
  }
}

/// Confirma o recebimento: quem pagou, quanto e quando. O valor já vem
/// cheio; com uma pessoa só, dá para receber uma parte (abate do vencimento
/// mais antigo).
class _ReceiveDialog extends StatefulWidget {
  final String title;
  final List<Receivable> rows;
  final String? accountName;
  const _ReceiveDialog({
    required this.title,
    required this.rows,
    this.accountName,
  });

  @override
  State<_ReceiveDialog> createState() => _ReceiveDialogState();
}

class _ReceiveDialogState extends State<_ReceiveDialog> {
  late final people = <String, String>{
    for (final r in widget.rows) r.personKey: r.personName,
  };
  late final picked = {...people.keys};
  late final amountCtrl = TextEditingController(
    text: Money(total).formatPlain(),
  );
  late DateTime date = Dates.today();
  String? error;

  @override
  void dispose() {
    amountCtrl.dispose();
    super.dispose();
  }

  List<Receivable> get selected => [
    for (final r in widget.rows)
      if (picked.contains(r.personKey)) r,
  ];
  int get total => selected.fold(0, (a, r) => a + r.open);

  void _confirm() {
    var amount = total;
    if (picked.length == 1) {
      final v = Money.tryEval(amountCtrl.text)?.cents ?? 0;
      if (v <= 0 || v > total) {
        setState(
          () => error = v <= 0
              ? 'Informe o valor recebido.'
              : 'O valor passa do que falta receber '
                    '(${Money(total).format()}).',
        );
        return;
      }
      amount = v;
    }
    Navigator.pop(context, (Receivable.plan(selected, amount), date));
  }

  @override
  Widget build(BuildContext context) {
    final names = people.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final account = widget.accountName;
    return AlertDialog(
      key: const ValueKey('drill-shared-dialog'),
      title: Text('Receber · ${widget.title}'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (names.length == 1)
                Text(
                  '${names.single.value} deve ${Money(total).format()}',
                  style: context.text.bodyMedium,
                )
              else
                for (final p in names)
                  CheckboxListTile(
                    key: ValueKey('drill-shared-person-${p.key}'),
                    contentPadding: EdgeInsets.zero,
                    value: picked.contains(p.key),
                    title: Text('${p.value} pagou'),
                    secondary: Text(
                      Money(
                        widget.rows
                            .where((r) => r.personKey == p.key)
                            .fold(0, (a, r) => a + r.open),
                      ).format(),
                      style: context.text.titleSmall,
                    ),
                    onChanged: (v) => setState(() {
                      v == true ? picked.add(p.key) : picked.remove(p.key);
                      amountCtrl.text = Money(total).formatPlain();
                      error = null;
                    }),
                  ),
              const SizedBox(height: 12),
              if (picked.length == 1) ...[
                MoneyField(
                  key: const ValueKey('drill-shared-amount'),
                  controller: amountCtrl,
                  label: 'Valor recebido',
                  onChanged: (_) => setState(() => error = null),
                ),
                const SizedBox(height: 12),
              ],
              DateField(
                label: 'Data',
                value: date,
                onChanged: (d) => setState(() => date = d ?? date),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.error,
                  ),
                ),
              ],
              if (account != null) ...[
                const SizedBox(height: 8),
                Text(
                  'O dinheiro entra na conta $account.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
              ],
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
          key: const ValueKey('drill-shared-confirm'),
          onPressed: picked.isEmpty ? null : _confirm,
          child: const Text('Confirmar recebimento'),
        ),
      ],
    );
  }
}
