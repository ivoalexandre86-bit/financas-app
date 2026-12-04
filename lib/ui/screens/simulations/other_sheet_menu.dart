import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/models/other_entry.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../shared/shared_expense_screen.dart' show canDeleteSharedExpense;
import 'other_shared.dart';
import 'other_sheet.dart' show SheetRow;
import 'other_sheet_edit.dart';

/// Um lançamento que pode ser excluído pelo menu do "Mês a mês": uma
/// outra despesa/receita ou uma despesa de grupo compartilhado.
class SheetItem {
  final OtherEntry? other;
  final SharedExpense? shared;
  const SheetItem.other(OtherEntry this.other) : shared = null;
  const SheetItem.shared(SharedExpense this.shared) : other = null;

  String get id => other?.id ?? 'sh:${shared!.id}';
  YearMonth get month => other?.month ?? shared!.month;
  int get amount => other?.amount ?? shared!.total;
  String get description => other?.description ?? shared!.description;
  int get payments => other?.payments.length ?? shared!.payments.length;
}

/// O que a linha permite excluir: só o mês clicado, daquele mês em diante,
/// a linha inteira (o que aparece no período) ou tudo, inclusive o que
/// está fora do período (séries inteiras).
class SheetRowTargets {
  final List<SheetItem> row;
  final List<SheetItem> month;
  final List<SheetItem> fromAnchor;
  final List<SheetItem> everything;
  final YearMonth? anchor;
  final bool isSeries;
  const SheetRowTargets({
    required this.row,
    required this.month,
    required this.fromAnchor,
    required this.everything,
    required this.anchor,
    required this.isSeries,
  });

  /// Monta os alvos da linha [r] (clicada no mês [m], se foi numa célula).
  static SheetRowTargets of(
    SheetRow r,
    OtherExtras x,
    List<OtherEntry> allOthers, {
    YearMonth? m,
    YearMonth? now,
  }) {
    SheetItem item(OtherEntry e) => switch (x.meta(e)) {
      final meta? => SheetItem.shared(meta.expense),
      null => SheetItem.other(e),
    };
    int byMonth(SheetItem a, SheetItem b) {
      final c = a.month.compareTo(b.month);
      if (c != 0) return c;
      return (a.other?.seriesIndex ?? 0).compareTo(b.other?.seriesIndex ?? 0);
    }

    final rowEntries = r.all.values.where((e) => !e.isDeleted).toList();
    final row = rowEntries.map(item).toList()..sort(byMonth);
    final month = m == null
        ? <SheetItem>[]
        : row.where((i) => i.month == m).toList();

    // Séries completas (recorrências e parcelas), inclusive fora do período.
    final everything = <String, SheetItem>{};
    final seriesKeys = <String>{};
    for (final e in rowEntries) {
      final meta = x.meta(e);
      if (meta != null && meta.seriesKey != null) {
        seriesKeys.add(meta.seriesKey!);
        for (final s in x.shared.values) {
          if (s.seriesKey == meta.seriesKey && !s.expense.isDeleted) {
            final i = SheetItem.shared(s.expense);
            everything[i.id] = i;
          }
        }
      } else if (meta == null && e.inSeries) {
        seriesKeys.add(e.seriesId!);
        for (final o in allOthers) {
          if (o.seriesId == e.seriesId && !o.isDeleted) {
            everything[o.id] = SheetItem.other(o);
          }
        }
      }
      final i = item(e);
      everything[i.id] = i;
    }
    final all = everything.values.toList()..sort(byMonth);

    final today = now ?? YearMonth.now();
    final anchor = m != null && month.isNotEmpty
        ? m
        : row.where((i) => i.month.compareTo(today) >= 0).firstOrNull?.month ??
              row.firstOrNull?.month;
    final from = anchor == null
        ? <SheetItem>[]
        : all.where((i) => i.month.compareTo(anchor) >= 0).toList();
    return SheetRowTargets(
      row: row,
      month: month,
      fromAnchor: from,
      everything: all,
      anchor: anchor,
      isSeries: seriesKeys.isNotEmpty,
    );
  }
}

String _count(int n) => n == 1 ? '1 lançamento' : '$n lançamentos';

String _range(List<SheetItem> list) {
  if (list.isEmpty) return '';
  final a = list.first.month, b = list.last.month;
  return a == b ? a.shortLabel : '${a.shortLabel} a ${b.shortLabel}';
}

/// Menu do botão direito (ou toque longo) numa linha do "Mês a mês".
Future<void> showSheetRowMenu(
  BuildContext context, {
  required Offset position,
  required SheetRow row,
  required int depth,
  required OtherExtras extras,
  required bool byPerson,
  required bool expanded,
  required VoidCallback onToggle,
  VoidCallback? onExpandDeep,
  required ValueChanged<OtherEntry> onOpen,
  YearMonth? month,
}) async {
  final fc = context.read<FinanceController>();
  final t = SheetRowTargets.of(row, extras, fc.otherEntries, m: month);
  OtherEntry? toOpen;
  if (month != null && row.entries[month] != null) {
    toOpen = row.entries[month];
  } else if (row.all.length == 1) {
    toOpen = row.all.values.first;
  }
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final size = overlay.size;
  final m = month;
  final anchor = t.anchor;
  final items = <PopupMenuEntry<Future<void> Function()>>[
    if (row.children.isNotEmpty)
      PopupMenuItem(
        key: const ValueKey('oe-sheet-menu-toggle'),
        value: () async => onToggle(),
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(expanded ? Icons.unfold_less : Icons.unfold_more),
          title: Text(
            expanded
                ? 'Recolher'
                : depth == 0 && byPerson
                ? 'Abrir despesas'
                : 'Abrir lançamentos',
          ),
        ),
      ),
    if (onExpandDeep != null &&
        row.children.values.any((c) => c.children.isNotEmpty))
      PopupMenuItem(
        key: const ValueKey('oe-sheet-menu-expand-deep'),
        value: () async => onExpandDeep(),
        child: const ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.account_tree_outlined),
          title: Text('Abrir todos os níveis'),
        ),
      ),
    if (toOpen != null)
      PopupMenuItem(
        key: const ValueKey('oe-sheet-menu-open'),
        value: () async => onOpen(toOpen!),
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.open_in_new),
          title: Text(
            m != null && row.entries[m] != null
                ? 'Abrir / editar (${m.shortLabel})'
                : 'Abrir / editar lançamento',
          ),
        ),
      ),
    if (toOpen != null && extras.meta(toOpen) == null)
      PopupMenuItem(
        key: const ValueKey('oe-sheet-menu-quick'),
        value: () => quickEditOther(context, toOpen!),
        child: const ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.tune),
          title: Text('Ajustar valor, despesa e vencimento…'),
        ),
      ),
    if (t.row.isNotEmpty) ...[
      const PopupMenuDivider(),
      PopupMenuItem(
        key: const ValueKey('oe-sheet-menu-pay'),
        value: () => editSheetRowField(
          context,
          row: row,
          extras: extras,
          field: SheetField.pay,
          month: m,
        ),
        child: const ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.credit_card),
          title: Text('Trocar cartão/conta…'),
        ),
      ),
      PopupMenuItem(
        key: const ValueKey('oe-sheet-menu-category'),
        value: () => editSheetRowField(
          context,
          row: row,
          extras: extras,
          field: SheetField.category,
          month: m,
        ),
        child: const ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.category_outlined),
          title: Text('Trocar categoria…'),
        ),
      ),
    ],
    if (t.row.isNotEmpty) const PopupMenuDivider(),
    if (m != null && t.month.isNotEmpty && t.month.length < t.row.length)
      _deleteItem(
        context,
        key: 'oe-sheet-menu-delete-month',
        title: 'Excluir só ${m.shortLabel}',
        subtitle: _count(t.month.length),
        run: () => _confirmAndDelete(
          context,
          row: row,
          byPerson: byPerson,
          depth: depth,
          what: 'só ${m.shortLabel}',
          list: t.month,
        ),
      ),
    if (t.isSeries &&
        anchor != null &&
        t.fromAnchor.isNotEmpty &&
        t.fromAnchor.length < t.everything.length &&
        !_same(t.fromAnchor, t.month))
      _deleteItem(
        context,
        key: 'oe-sheet-menu-delete-next',
        title: 'Excluir de ${anchor.shortLabel} em diante',
        subtitle: '${_count(t.fromAnchor.length)} · encerra a repetição',
        run: () => _confirmAndDelete(
          context,
          row: row,
          byPerson: byPerson,
          depth: depth,
          what: 'de ${anchor.shortLabel} em diante',
          list: t.fromAnchor,
          endSeries: true,
        ),
      ),
    if (t.row.isNotEmpty)
      _deleteItem(
        context,
        key: 'oe-sheet-menu-delete-row',
        title: 'Excluir a linha inteira',
        subtitle: '${_count(t.row.length)} · ${_range(t.row)}',
        run: () => _confirmAndDelete(
          context,
          row: row,
          byPerson: byPerson,
          depth: depth,
          what: 'a linha inteira',
          list: t.row,
          endSeries: true,
          whole: true,
        ),
      ),
    if (t.isSeries && t.everything.length > t.row.length)
      _deleteItem(
        context,
        key: 'oe-sheet-menu-delete-all',
        title: 'Excluir toda a série',
        subtitle: '${_count(t.everything.length)} · inclusive fora do período',
        run: () => _confirmAndDelete(
          context,
          row: row,
          byPerson: byPerson,
          depth: depth,
          what: 'toda a série',
          list: t.everything,
          endSeries: true,
          whole: true,
        ),
      ),
  ];
  if (items.isEmpty) return;
  final run = await showMenu<Future<void> Function()>(
    context: context,
    position: RelativeRect.fromLTRB(
      position.dx,
      position.dy,
      size.width - position.dx,
      size.height - position.dy,
    ),
    items: items,
  );
  if (run != null && context.mounted) await run();
}

bool _same(List<SheetItem> a, List<SheetItem> b) =>
    a.length == b.length &&
    a.map((i) => i.id).toSet().containsAll(b.map((i) => i.id));

PopupMenuItem<Future<void> Function()> _deleteItem(
  BuildContext context, {
  required String key,
  required String title,
  required String subtitle,
  required Future<void> Function() run,
}) {
  final color = Theme.of(context).colorScheme.error;
  return PopupMenuItem(
    key: ValueKey(key),
    value: run,
    child: ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.delete_outline, color: color),
      title: Text(title, style: TextStyle(color: color)),
      subtitle: Text(subtitle),
    ),
  );
}

/// Pede confirmação e exclui [list]. Com [endSeries], as recorrências
/// compartilhadas também param de gerar as próximas.
Future<void> _confirmAndDelete(
  BuildContext context, {
  required SheetRow row,
  required bool byPerson,
  required int depth,
  required String what,
  required List<SheetItem> list,
  bool endSeries = false,
  bool whole = false,
}) async {
  final sc = sharedControllerOf(context, listen: false);
  final shared = list.where((i) => i.shared != null).toList();
  final blocked = <SheetItem>[];
  if (sc != null) {
    for (final i in shared) {
      final g = sc.group(i.shared!.groupId);
      if (g == null || !canDeleteSharedExpense(g, i.shared!, sc.me)) {
        blocked.add(i);
      }
    }
  } else {
    blocked.addAll(shared);
  }
  final go = list.where((i) => !blocked.contains(i)).toList();
  final total = go.fold<int>(0, (a, i) => a + i.amount);
  final paid = go.where((i) => i.payments > 0).length;
  final names = go.map((i) => i.description.trim()).toSet();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('oe-sheet-delete-dialog'),
      title: Text('Excluir $what?'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                go.isEmpty
                    ? 'Você não pode excluir nenhum destes lançamentos.'
                    : '${_count(go.length)} (${_range(go)}) · '
                          '${Money(total).formatVisible()}',
                style: ctx.text.titleSmall,
              ),
              if (names.length == 1 && go.isNotEmpty)
                Text('“${names.first}”')
              else if (names.length > 1)
                Text(
                  names.take(6).join(', ') +
                      (names.length > 6 ? ' e mais ${names.length - 6}' : ''),
                  style: ctx.text.bodySmall,
                ),
              const SizedBox(height: 10),
              if (byPerson)
                Text(
                  'A despesa inteira é excluída (de todas as pessoas da '
                  'divisão), não só a parte de ${depth == 0 ? row.label : 'quem está nesta linha'}.',
                  style: ctx.text.bodySmall,
                ),
              if (go.any((i) => i.other != null))
                Text(
                  'Outras despesas saem do orçamento e podem ser restauradas '
                  'depois em "Excluídos".',
                  style: ctx.text.bodySmall,
                ),
              if (go.any((i) => i.shared != null))
                Text(
                  'Compartilhadas deixam de ser divididas e saem do orçamento '
                  'dos outros participantes${endSeries ? '; a recorrência '
                            'para de gerar as próximas' : ''}.',
                  style: ctx.text.bodySmall,
                ),
              if (paid > 0)
                Text(
                  '$paid com pagamento registrado: os pagamentos e o '
                  'histórico são mantidos.',
                  style: ctx.text.bodySmall,
                ),
              if (blocked.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${_count(blocked.length)} de grupo não ${blocked.length == 1 ? 'pode' : 'podem'} '
                    'ser excluído(s) por você (só quem pagou ou um gestor) e '
                    '${blocked.length == 1 ? 'fica' : 'ficam'}.',
                    style: ctx.text.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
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
          key: const ValueKey('oe-sheet-delete-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
            foregroundColor: Theme.of(ctx).colorScheme.onError,
          ),
          onPressed: go.isEmpty ? null : () => Navigator.pop(ctx, true),
          child: const Text('Excluir'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final fc = context.read<FinanceController>();
  await runAction(
    context,
    () async {
      final others = [for (final i in go) ?i.other];
      if (others.isNotEmpty) await fc.deleteOtherEntries(others);
      final sh = [for (final i in go) ?i.shared];
      if (sh.isEmpty || sc == null) return;
      // Linha inteira / série inteira: exclui tudo e encerra as recorrências.
      if (whole) {
        await sc.deleteMany(sh);
        return;
      }
      // Recorrências: a 1ª excluída encerra a repetição dali em diante.
      // As outras são excluídas antes, uma a uma (também as que já têm
      // pagamento, que o encerramento da recorrência manteria).
      sh.sort((a, b) => a.date.compareTo(b.date));
      final firsts = <String, (SharedExpense, ShareRecurrence)>{};
      for (final e in sh) {
        final rec = endSeries
            ? sc.group(e.groupId)?.recurrence(e.recurrenceId)
            : null;
        if (rec != null && !firsts.containsKey(rec.id))
          firsts[rec.id] = (e, rec);
      }
      final firstIds = {for (final f in firsts.values) f.$1.id};
      for (final e in sh.reversed) {
        if (!firstIds.contains(e.id)) await sc.deleteExpense(e);
      }
      for (final (e, rec) in firsts.values) {
        await sc.deleteExpenseAndNext(e, rec);
      }
    },
    success: go.length == 1
        ? 'Lançamento excluído'
        : '${go.length} lançamentos excluídos',
  );
}
