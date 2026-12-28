import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/other_entry.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import 'other_shared.dart';

/// Parte de uma pessoa numa despesa que eu paguei e que ela ainda me deve
/// (avulsa de "Outras despesas" ou compartilhada do grupo).
class Receivable {
  final OtherEntry entry;

  /// Despesa do grupo, nas compartilhadas.
  final SharedExpense? shared;
  final String personId;

  /// Pessoa real (mesma pessoa em vários cadastros, ver [PersonUnifier]).
  final String personKey;
  final String personName;
  final String origin;
  final int owed;
  final int paid;
  final DateTime due;

  const Receivable({
    required this.entry,
    required this.personId,
    required this.personKey,
    required this.personName,
    required this.origin,
    required this.owed,
    required this.paid,
    required this.due,
    this.shared,
  });

  int get open => owed - paid;
  String get id => '${entry.id}|$personId';
  YearMonth get month => entry.month;

  /// Usuário do grupo, nas compartilhadas.
  String? get userId => OtherExtras.userIdOf(personId);

  /// Tudo o que me devem: avulsas (pessoas das outras despesas) e
  /// compartilhadas que eu paguei. [settled] inclui as partes já pagas.
  static List<Receivable> collect({
    required List<OtherEntry> local,
    required List<OtherEntry> sharedEntries,
    required OtherExtras extras,
    required PersonUnifier who,
    required Set<String> meIds,
    required String Function(String personId) nameOf,
    bool settled = false,
  }) {
    final out = <Receivable>[];
    void add(OtherEntry e, String origin, SharedExpense? se) {
      for (final s in e.othersShares(meIds)) {
        if (who.isMe(s.personId)) continue;
        if (s.balance <= 0 && !(settled && s.paid > 0)) continue;
        final key = who.keyOf(s.personId);
        out.add(
          Receivable(
            entry: e,
            shared: se,
            personId: s.personId,
            personKey: key,
            personName: who.labelOf(key) ?? nameOf(s.personId),
            origin: origin,
            owed: s.owed,
            paid: s.paid,
            due: e.dueDate ?? e.month.firstDay,
          ),
        );
      }
    }

    for (final e in local) {
      if (e.isDeleted || e.isIncome || e.settled) continue;
      add(e, 'Outras despesas', null);
    }
    for (final e in sharedEntries) {
      final m = extras.meta(e);
      if (e.isDeleted || m == null || !m.iPaid) continue;
      add(e, m.groupName, m.expense);
    }
    return out;
  }

  /// Reparte [amount] entre [rows], do vencimento mais antigo para o mais
  /// novo, sem passar do que cada uma tem em aberto.
  static List<(Receivable, int)> plan(List<Receivable> rows, int amount) {
    final sorted = [...rows]
      ..sort((a, b) {
        final c = a.due.compareTo(b.due);
        return c != 0 ? c : a.entry.description.compareTo(b.entry.description);
      });
    final out = <(Receivable, int)>[];
    var left = amount;
    for (final r in sorted) {
      if (left <= 0) break;
      final v = left < r.open ? left : r.open;
      if (v > 0) out.add((r, v));
      left -= v;
    }
    return out;
  }
}

/// Dar baixa no que foi atribuído a outras pessoas: grade com tudo o que
/// me devem, filtros por pessoa e período, seleção e valor recebido
/// (total ou parcial, abatendo do mais antigo).
class ReceivablesScreen extends StatefulWidget {
  /// Abre só com estas partes, já marcadas ([keyOf]); nulo = tudo.
  final Set<String>? only;
  const ReceivablesScreen({super.key, this.only});

  /// Só as partes das linhas "a receber" do orçamento.
  ReceivablesScreen.of(Iterable<InvoiceReceivable> list, {super.key})
    : only = {
        for (final r in list)
          for (final (e, _) in r.items) keyOf(e.id, r.userId),
      };

  static String keyOf(String expenseId, String? userId) => '$expenseId|$userId';

  @override
  State<ReceivablesScreen> createState() => _ReceivablesScreenState();
}

class _ReceivablesScreenState extends State<ReceivablesScreen> {
  /// Pessoa filtrada (chave real); nulo = todas.
  String? person;

  /// Só o que já venceu ou vence neste mês.
  late bool onlyDue = only == null;
  late Set<String>? only = widget.only;
  late bool preselect = only != null;
  final picked = <String>{};
  final amountCtrl = TextEditingController();
  bool amountEdited = false;
  late DateTime date = Dates.today();
  bool saving = false;

  @override
  void dispose() {
    amountCtrl.dispose();
    super.dispose();
  }

  List<Receivable> _all(FinanceController fc, SharedController? sc) {
    final withShared = sc != null && sc.loaded;
    final (sharedEntries, extras) = withShared
        ? OtherExtras.fromShared(sc.state)
        : (const <OtherEntry>[], OtherExtras.none);
    final who = PersonUnifier.of(fc.people, extras);
    return Receivable.collect(
      local: fc.otherEntries,
      sharedEntries: sharedEntries,
      extras: extras,
      who: who,
      meIds: {...fc.meIds, ...extras.meIds},
      nameOf: (id) => fc.personById(id)?.name ?? extras.name(id) ?? '?',
    );
  }

  void _syncAmount(int total) {
    if (!amountEdited) amountCtrl.text = Money(total).formatPlain();
  }

  Future<void> _apply(List<Receivable> selected) async {
    final fc = context.read<FinanceController>();
    final sc = sharedControllerOf(context, listen: false);
    final total = selected.fold(0, (a, r) => a + r.open);
    final amount = Money.tryEval(amountCtrl.text)?.cents ?? total;
    if (amount <= 0) {
      showMessage(context, 'Informe o valor recebido.', error: true);
      return;
    }
    final plan = Receivable.plan(selected, amount);
    setState(() => saving = true);
    final ok = await runAction(
      context,
      () async {
        final shared = [
          for (final (r, v) in plan)
            if (r.shared != null && r.userId != null) (r.shared!, r.userId!, v),
        ];
        if (shared.isNotEmpty) {
          if (sc == null) throw StateError('Compartilhadas indisponíveis');
          await sc.receiveMany(shared, date: date, note: 'Baixa do a receber');
        }
        // Avulsas: um pagamento por pessoa, relendo a despesa a cada um para
        // não perder o anterior na mesma despesa.
        for (final (r, v) in plan) {
          if (r.shared != null) continue;
          final e =
              fc.otherEntries.where((x) => x.id == r.entry.id).firstOrNull ??
              r.entry;
          await fc.saveOtherPayment(
            e,
            OtherPayment(
              id: newId('pay_'),
              personId: r.personId,
              amount: v,
              date: date,
              note: 'Baixa do a receber',
            ),
          );
        }
      },
      success: 'Baixa de ${Money(amount.clamp(0, total)).format()} registrada',
    );
    if (!mounted) return;
    setState(() {
      saving = false;
      if (ok) {
        picked.clear();
        amountEdited = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final sc = sharedControllerOf(context);
    final all = _all(fc, sc);
    final limit = YearMonth.of(fc.today);
    final people = <String, (String, int)>{};
    for (final r in all) {
      final cur = people[r.personKey];
      people[r.personKey] = (r.personName, (cur?.$2 ?? 0) + r.open);
    }
    final rows = [
      for (final r in all)
        if ((person == null || r.personKey == person) &&
            (only == null ||
                only!.contains(
                  ReceivablesScreen.keyOf(r.shared?.id ?? '', r.userId),
                )) &&
            (!onlyDue || !(r.month > limit)))
          r,
    ];
    final ids = {for (final r in rows) r.id};
    if (preselect && ids.isNotEmpty) {
      preselect = false;
      picked.addAll(ids);
    }
    picked.removeWhere((id) => !ids.contains(id));
    final selected = [
      for (final r in rows)
        if (picked.contains(r.id)) r,
    ];
    final selTotal = selected.fold(0, (a, r) => a + r.open);
    _syncAmount(selTotal);
    final allPicked = rows.isNotEmpty && picked.length == rows.length;

    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w800,
    );
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    Widget money(int v, {TextStyle? style}) =>
        Text(Money(v).format(), style: style);
    int sum(List<Receivable> l, int Function(Receivable) f) =>
        l.fold(0, (a, r) => a + f(r));
    void toggle(Receivable r) => setState(
      () => picked.contains(r.id) ? picked.remove(r.id) : picked.add(r.id),
    );

    final names = people.entries.toList()
      ..sort((a, b) => text(a.value.$1, b.value.$1));
    final filters = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          key: const ValueKey('rcv-person-all'),
          label: const Text('Todas as pessoas'),
          selected: person == null,
          onSelected: (_) => setState(() => person = null),
        ),
        for (final p in names)
          ChoiceChip(
            key: ValueKey('rcv-person-${p.key}'),
            label: Text('${p.value.$1} · ${Money(p.value.$2).format()}'),
            selected: person == p.key,
            onSelected: (_) =>
                setState(() => person = person == p.key ? null : p.key),
          ),
        const SizedBox(width: 8),
        FilterChip(
          key: const ValueKey('rcv-only-due'),
          label: Text('Até ${limit.shortLabel}'),
          tooltip: 'Só o que já venceu ou vence neste mês',
          selected: onlyDue,
          onSelected: (v) => setState(() => onlyDue = v),
        ),
        if (only != null)
          InputChip(
            key: const ValueKey('rcv-only-budget'),
            label: const Text('Só as faturas escolhidas'),
            selected: true,
            deleteButtonTooltipMessage: 'Ver tudo o que me devem',
            onDeleted: () => setState(() => only = null),
          ),
      ],
    );

    final grid = SortGrid<Receivable>(
      keyPrefix: 'receivables',
      noun: ('valor a receber', 'valores a receber'),
      rows: rows,
      rowId: (r) => r.id,
      accent: (context, r) => r.month < limit
          ? context.fin.negative
          : r.month == limit
          ? context.fin.warning
          : context.fin.subtle,
      onOpen: toggle,
      initialSort: 'due',
      tieBreak: (a, b) => text(a.personName, b.personName),
      columns: [
        SortCol(
          id: 'pick',
          label: '',
          width: 48,
          cell: (context, r) => GridCell(
            child: Checkbox(
              key: ValueKey('rcv-pick-${r.id}'),
              value: picked.contains(r.id),
              onChanged: (_) => toggle(r),
            ),
          ),
        ),
        SortCol(
          id: 'person',
          label: 'Pessoa',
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
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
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
          id: 'origin',
          label: 'Grupo',
          width: 150,
          minWidth: 90,
          flexible: true,
          text: (r) => r.origin,
          compare: (a, b) => text(a.origin, b.origin),
          cell: (context, r) => GridCell(
            child: Text(
              r.origin,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtle,
            ),
          ),
        ),
        SortCol(
          id: 'due',
          label: 'Vencimento',
          width: 112,
          compare: (a, b) => a.due.compareTo(b.due),
          text: (r) => Dates.format(r.due),
          cell: (context, r) =>
              GridCell(child: Text(Dates.format(r.due), style: subtle)),
        ),
        SortCol(
          id: 'owed',
          label: 'Parte',
          width: 120,
          right: true,
          compare: (a, b) => a.owed.compareTo(b.owed),
          cell: (context, r) => GridCell(
            right: true,
            child: money(r.owed, style: context.text.bodySmall),
          ),
          footer: (context, l) =>
              money(sum(l, (r) => r.owed), style: context.text.bodySmall),
        ),
        SortCol(
          id: 'paid',
          label: 'Recebido',
          width: 120,
          right: true,
          compare: (a, b) => a.paid.compareTo(b.paid),
          cell: (context, r) => GridCell(
            right: true,
            child: money(
              r.paid,
              style: context.text.bodySmall?.copyWith(
                color: r.paid > 0 ? context.fin.positive : context.fin.subtle,
              ),
            ),
          ),
          footer: (context, l) =>
              money(sum(l, (r) => r.paid), style: context.text.bodySmall),
        ),
        SortCol(
          id: 'open',
          label: 'A receber',
          width: 132,
          right: true,
          highlight: true,
          locked: true,
          compare: (a, b) => a.open.compareTo(b.open),
          cell: (context, r) =>
              GridCell(right: true, child: money(r.open, style: strong)),
          footer: (context, l) => money(sum(l, (r) => r.open), style: strong),
        ),
        SortCol(
          id: 'status',
          label: 'Situação',
          width: 120,
          text: (r) => r.paid > 0 ? 'Parcial' : 'Pendente',
          compare: (a, b) => a.paid.compareTo(b.paid),
          cell: (context, r) => GridCell(
            child: NeonStatus(
              label: r.paid > 0 ? 'Parcial' : 'Pendente',
              color: r.paid > 0 ? context.fin.warning : context.fin.negative,
            ),
          ),
        ),
      ],
      compactRow: (context, r) => Row(
        children: [
          Checkbox(value: picked.contains(r.id), onChanged: (_) => toggle(r)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${r.personName} · ${r.entry.description}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '${r.origin} · vence ${Dates.format(r.due)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtle,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          money(r.open, style: strong),
        ],
      ),
      footerLabel: (context, l) => Text(
        'Total · ${l.length} ${l.length == 1 ? 'valor' : 'valores'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gridFooterLabelStyle(context),
      ),
      compactFooter: (context, l) =>
          money(sum(l, (r) => r.open), style: strong),
    );

    final bar = Material(
      elevation: 6,
      color: context.colors.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              key: const ValueKey('rcv-select-all'),
              onPressed: rows.isEmpty
                  ? null
                  : () => setState(() {
                      amountEdited = false;
                      allPicked
                          ? picked.clear()
                          : picked.addAll(rows.map((r) => r.id));
                    }),
              icon: Icon(allPicked ? Icons.deselect : Icons.select_all),
              label: Text(allPicked ? 'Limpar seleção' : 'Selecionar todos'),
            ),
            Text(
              '${selected.length} '
              '${selected.length == 1 ? 'selecionado' : 'selecionados'} · '
              '${Money(selTotal).format()}',
              key: const ValueKey('rcv-selected'),
              style: context.text.titleSmall,
            ),
            SizedBox(
              width: 170,
              child: MoneyField(
                key: const ValueKey('rcv-amount'),
                controller: amountCtrl,
                label: 'Valor recebido',
                onChanged: (_) => amountEdited = true,
              ),
            ),
            SizedBox(
              width: 170,
              child: DateField(
                label: 'Data',
                value: date,
                onChanged: (d) => setState(() => date = d ?? date),
              ),
            ),
            FilledButton.icon(
              key: const ValueKey('rcv-confirm'),
              onPressed: selected.isEmpty || saving
                  ? null
                  : () => _apply(selected),
              icon: const Icon(Icons.done_all),
              label: const Text('Dar baixa'),
            ),
          ],
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Dar baixa no valor a receber')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              'Marque o que cada pessoa já te pagou. Com um valor menor que '
              'o selecionado, a baixa abate do vencimento mais antigo.',
              style: subtle,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: filters,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: grid,
            ),
          ),
        ],
      ),
      // Barra fixa embaixo: o aviso de baixa aparece acima dela.
      bottomNavigationBar: SafeArea(child: bar),
    );
  }
}
