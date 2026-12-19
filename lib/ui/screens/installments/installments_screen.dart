import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/billing_cycle.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/active_filter.dart';
import '../../widgets/common.dart';
import '../../widgets/filters_panel.dart';
import '../../widgets/remembered_filters.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import '../../widgets/view_mode.dart';
import '../simulations/sim_common.dart' show SimKpi;
import '../transactions/transaction_form_screen.dart';
import 'installment_details_screen.dart';
import '../../app_shell.dart';

/// Quantas parcelas já foram faturadas/vencidas (para "3/12").
int installmentsElapsed(FinanceController fc, List<FinTransaction> parts) {
  final today = fc.today;
  var n = 0;
  for (final t in parts) {
    if (t.status == TransactionStatus.cancelled) continue;
    final card = fc.data.cardById[t.cardId];
    final due = card == null
        ? t.date
        : BillingCycle.closingDate(
            card,
            BillingCycle.invoiceForTransaction(card, t),
          );
    if (!due.isAfter(today)) n++;
  }
  return n;
}

/// Números de uma compra parcelada usados na grade e nos indicadores.
class InstallmentSummary {
  final InstallmentGroup group;
  final String where;
  final String category;

  /// Parcelas não canceladas.
  final int count;
  final int elapsed;
  final int total;
  final int paid;
  final int parcel;
  final DateTime? next;

  InstallmentSummary._(
    this.group,
    this.where,
    this.category,
    this.count,
    this.elapsed,
    this.total,
    this.paid,
    this.parcel,
    this.next,
  );

  factory InstallmentSummary.of(FinanceController fc, InstallmentGroup g) {
    final parts = fc
        .installmentsOf(g.id)
        .where((t) => t.status != TransactionStatus.cancelled)
        .toList();
    final today = fc.today;
    var elapsed = 0, total = 0, paid = 0;
    DateTime? next;
    for (final t in parts) {
      total += t.amount.cents;
      final card = fc.data.cardById[t.cardId];
      final billed = card == null
          ? t.date
          : BillingCycle.closingDate(
              card,
              BillingCycle.invoiceForTransaction(card, t),
            );
      if (!billed.isAfter(today)) {
        elapsed++;
        paid += t.amount.cents;
      } else {
        final due = fc.engine.dueDateOf(t);
        if (next == null || due.isBefore(next)) next = due;
      }
    }
    final where = g.cardId != null
        ? fc.data.cardById[g.cardId]?.name
        : fc.data.accountById[g.accountId]?.name;
    final upcoming = parts.where((t) => !t.date.isBefore(today));
    return InstallmentSummary._(
      g,
      where ?? '—',
      fc.engine.categoryLabel(g.categoryId),
      parts.length,
      elapsed,
      total,
      paid,
      (upcoming.isNotEmpty ? upcoming.first : parts.lastOrNull)?.amount.cents ??
          0,
      next,
    );
  }

  int get remaining => total - paid;
  bool get finished => elapsed >= count;

  /// `c:<cartão>` ou `a:<conta>`, para o filtro.
  String get whereKey =>
      group.cardId != null ? 'c:${group.cardId}' : 'a:${group.accountId ?? ''}';
}

enum _Situation {
  open('Em andamento'),
  done('Quitados');

  final String label;
  const _Situation(this.label);
}

class InstallmentsScreen extends StatefulWidget {
  /// Embutida como aba de uma central: sem Scaffold/AppBar/FAB próprios;
  /// os controles de filtro/visão vão para o topo do corpo.
  final bool embedded;
  const InstallmentsScreen({super.key, this.embedded = false});

  @override
  State<InstallmentsScreen> createState() => _InstallmentsScreenState();
}

class _InstallmentsScreenState extends State<InstallmentsScreen>
    with RememberedFilters {
  String query = '';
  Set<String> wheres = {};
  Set<String> categoryIds = {};
  _Situation? situation;
  bool showInactive = false;
  ViewMode view = ViewMode.grid;

  final searchCtrl = TextEditingController();

  @override
  String get filterKey => 'installments';

  @override
  Map<String, Object?> filtersToJson() => {
    'where': FilterJson.ids(wheres),
    'category': FilterJson.ids(categoryIds),
    'situation': situation?.name,
    'inactive': showInactive,
    'view': view.name,
  };

  @override
  void restoreFilters(Map<String, Object?> j, FinanceController fc) {
    wheres = FilterJson.idsOrOne(j['where']);
    categoryIds = FilterJson.idsOrOne(j['category']);
    situation = FilterJson.enumOrNull(_Situation.values, j['situation']);
    showInactive = j['inactive'] as bool? ?? false;
    view = FilterJson.enumOrNull(ViewMode.values, j['view']) ?? view;
  }

  @override
  void dispose() {
    searchCtrl.dispose();
    super.dispose();
  }

  int get _activeFilters => [
    query.trim().isNotEmpty,
    wheres.isNotEmpty,
    categoryIds.isNotEmpty,
    situation != null,
    showInactive,
  ].where((b) => b).length;

  void _clearFilters() => setFilters(() {
    searchCtrl.clear();
    query = '';
    wheres = {};
    categoryIds = {};
    situation = null;
    showInactive = false;
  });

  /// Parcelamentos de conta ou cartão inativo só aparecem com a opção
  /// "Mostrar" de inativos (histórico).
  bool _visible(FinanceController fc, InstallmentGroup g) =>
      showInactive ||
      (g.cardId != null
          ? !fc.isInactiveCard(g.cardId)
          : !fc.isInactiveAccount(g.accountId));

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final all = [
      for (final g in fc.data.installmentGroups)
        if (!g.isIncome && _visible(fc, g)) InstallmentSummary.of(fc, g),
    ];
    final q = query.trim().toLowerCase();
    final list = all.where((s) {
      if (wheres.isNotEmpty && !wheres.contains(s.whereKey)) return false;
      if (categoryIds.isNotEmpty && !categoryIds.contains(s.group.categoryId)) {
        return false;
      }
      if (situation == _Situation.open && s.finished) return false;
      if (situation == _Situation.done && !s.finished) return false;
      return q.isEmpty ||
          s.group.description.toLowerCase().contains(q) ||
          s.group.notes.toLowerCase().contains(q);
    }).toList();
    final open = list.where((s) => !s.finished).toList();
    int sum(
      Iterable<InstallmentSummary> l,
      int Function(InstallmentSummary) f,
    ) => l.fold(0, (a, s) => a + f(s));
    final whereOpts = <String, String>{
      for (final s in all) s.whereKey: s.where,
    };
    // Filtro salvo que deixou de existir sai da seleção.
    wheres = wheres.where(whereOpts.containsKey).toSet();
    final cats = <String, String>{
      for (final s in all)
        if (s.group.categoryId != null) s.group.categoryId!: s.category,
    };
    categoryIds = categoryIds.where(cats.containsKey).toSet();

    final actions = <Widget>[
      ViewModeToggle(
        keyPrefix: 'installments',
        mode: view,
        onChanged: (v) => setFilters(() => view = v),
      ),
      FilterButton(
        keyPrefix: 'inst',
        active: _activeFilters,
        panel: FilterPanel(
          keyPrefix: 'inst',
          active: _activeFilters,
          onClear: _clearFilters,
          fields: (context) => [
            FilterSearchField(
              keyName: 'inst-search',
              controller: searchCtrl,
              onChanged: (v) => setFiltersUnsaved(() => query = v),
            ),
            FilterSelect<String>(
              keyName: 'inst-where',
              label: 'Cartão/conta',
              selected: wheres,
              options: whereOpts,
              onChanged: (v) => setFilters(() => wheres = v),
            ),
            FilterSelect<String>(
              keyName: 'inst-category',
              label: 'Categoria',
              allLabel: 'Todas',
              selected: categoryIds,
              options: cats,
              onChanged: (v) => setFilters(() => categoryIds = v),
            ),
            FilterSelect<_Situation>(
              keyName: 'inst-situation',
              label: 'Situação',
              allLabel: 'Todas',
              multiple: false,
              selected: {?situation},
              options: {for (final s in _Situation.values) s: s.label},
              onChanged: (v) => setFilters(() => situation = v.firstOrNull),
            ),
            ShowInactiveField(
              keyName: 'inst-inactive',
              value: showInactive,
              onChanged: (v) => setFilters(() => showInactive = v),
            ),
          ],
        ),
      ),
    ];
    final body = all.isEmpty
        ? const EmptyState(
            icon: Icons.view_week_outlined,
            title: 'Nenhuma compra parcelada',
            message: 'Ao registrar uma despesa, ative “Compra parcelada” para gerar as parcelas.',
          )
        : ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              KpiWrap(
                children: (kpiW) => [
                  SimKpi(
                    width: kpiW,
                    label: 'Em andamento',
                    value: '${open.length}',
                    detail:
                        '${list.length - open.length} quitado'
                        '${list.length - open.length == 1 ? '' : 's'}',
                    icon: Icons.view_week_outlined,
                  ),
                  SimKpi(
                    width: kpiW,
                    label: 'Parcelas por mês',
                    value: fmtMoney(sum(open, (s) => s.parcel)),
                    detail: 'compras em andamento',
                    icon: Icons.event_repeat,
                  ),
                  SimKpi(
                    width: kpiW,
                    label: 'Restante a pagar',
                    value: fmtMoney(sum(list, (s) => s.remaining)),
                    icon: Icons.schedule,
                    color: context.fin.negative,
                  ),
                  SimKpi(
                    width: kpiW,
                    label: 'Total parcelado',
                    value: fmtMoney(sum(list, (s) => s.total)),
                    detail: 'pago ${fmtMoney(sum(list, (s) => s.paid))}',
                    icon: Icons.receipt_long_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 24),
                  child: EmptyState(
                    icon: Icons.view_week_outlined,
                    title: 'Nada com esses filtros',
                  ),
                )
              else if (view == ViewMode.grid)
                InstallmentsGrid(
                  rows: list,
                  onOpen: (s) => push(
                    context,
                    InstallmentDetailsScreen(groupId: s.group.id),
                  ),
                )
              else
                InstallmentsCards(
                  rows: list,
                  onOpen: (s) => push(
                    context,
                    InstallmentDetailsScreen(groupId: s.group.id),
                  ),
                ),
            ],
          );
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: actions,
            ),
          ),
          Expanded(child: body),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Parcelamentos'),
        actions: [...actions],
      ),
      floatingActionButton: FloatingActionButton.extended(
        isExtended: !isPhone(context),
        heroTag: 'fab-inst',
        onPressed: () => push(context, const TransactionFormScreen()),
        icon: const Icon(Icons.add),
        label: const Text('Nova compra'),
      ),
      body: body,
    );
  }
}

String fmtMoney(int cents) => Money(cents).format();

/// Compras parceladas em cartões, um por compra.
class InstallmentsCards extends StatelessWidget {
  final List<InstallmentSummary> rows;
  final ValueChanged<InstallmentSummary> onOpen;
  const InstallmentsCards({
    super.key,
    required this.rows,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    // Mesma ordem inicial da grade: compra mais recente primeiro.
    final sorted = [...rows]
      ..sort((a, b) => b.group.purchaseDate.compareTo(a.group.purchaseDate));
    return Column(
      children: [for (final s in sorted) _card(context, s, p, subtle)],
    );
  }

  Widget _card(
    BuildContext context,
    InstallmentSummary s,
    GridPalette p,
    TextStyle? subtle,
  ) {
    final accent = s.finished ? context.fin.positive : p.neon;
    return Card(
      key: ValueKey('inst-card-${s.group.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onOpen(s),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.group.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            s.where,
                            s.category,
                            'compra ${Dates.format(s.group.purchaseDate)}',
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: subtle,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        fmtMoney(s.total),
                        style: context.text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (!s.finished)
                        Text('${fmtMoney(s.parcel)}/mês', style: subtle),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    '${s.elapsed.clamp(0, s.count)}/${s.count}',
                    style: context.text.bodySmall?.copyWith(
                      color: p.neon,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: s.count == 0 ? 0 : s.elapsed / s.count,
                        minHeight: 6,
                        backgroundColor: context.fin.gridLine,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        if (s.next != null) 'Próxima ${Dates.format(s.next!)}',
                        if (s.remaining > 0) 'falta ${fmtMoney(s.remaining)}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subtle,
                    ),
                  ),
                  NeonStatus(
                    label: s.finished ? 'Quitado' : 'Em andamento',
                    color: accent,
                    done: s.finished,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compras parceladas numa grade única, ordenável e com totais.
class InstallmentsGrid extends StatelessWidget {
  final List<InstallmentSummary> rows;
  final ValueChanged<InstallmentSummary> onOpen;
  const InstallmentsGrid({super.key, required this.rows, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final tab = context.text.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w600,
    );
    final small = context.text.bodySmall?.copyWith(fontWeight: FontWeight.w700);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w800,
      color: p.neon,
    );
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    int sum(List<InstallmentSummary> l, int Function(InstallmentSummary) f) =>
        l.fold(0, (a, s) => a + f(s));
    Color accent(InstallmentSummary s) =>
        s.finished ? context.fin.positive : p.neon;
    Widget status(InstallmentSummary s) => NeonStatus(
      label: s.finished ? 'Quitado' : 'Em andamento',
      color: accent(s),
      done: s.finished,
    );
    Widget money(int v, {TextStyle? style, Color? color}) => v == 0
        ? Text('—', style: subtle)
        : Text(
            fmtMoney(v),
            style: (style ?? context.text.bodySmall)?.copyWith(color: color),
          );
    Widget progress(InstallmentSummary s) => Row(
      children: [
        Text(
          '${s.elapsed.clamp(0, s.count)}/${s.count}',
          style: tab?.copyWith(color: p.neon, fontWeight: FontWeight.w800),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: s.count == 0 ? 0 : s.elapsed / s.count,
              minHeight: 5,
              backgroundColor: context.fin.gridLine,
              color: accent(s),
            ),
          ),
        ),
      ],
    );

    return SortGrid<InstallmentSummary>(
      keyPrefix: 'inst',
      noun: ('parcelamento', 'parcelamentos'),
      rows: rows,
      rowId: (s) => s.group.id,
      accent: (context, s) => accent(s),
      onOpen: onOpen,
      initialSort: 'purchase',
      initialAscending: false,
      tieBreak: (a, b) => text(a.group.description, b.group.description),
      columns: [
        SortCol(
          id: 'description',
          label: 'Descrição',
          width: 180,
          minWidth: 120,
          flexible: true,
          fill: true,
          text: (a) => a.group.description,
          compare: (a, b) => text(a.group.description, b.group.description),
          cell: (context, s) => GridCell(
            child: Text(
              s.group.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        SortCol(
          id: 'where',
          label: 'Cartão/conta',
          width: 120,
          minWidth: 90,
          flexible: true,
          text: (a) => a.where,
          compare: (a, b) => text(a.where, b.where),
          cell: (context, s) => GridCell(
            child: Text(
              s.where,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            ),
          ),
        ),
        SortCol(
          id: 'category',
          label: 'Categoria',
          width: 130,
          minWidth: 90,
          flexible: true,
          text: (a) => a.category,
          compare: (a, b) => text(a.category, b.category),
          cell: (context, s) => GridCell(
            child: Text(
              s.category,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtle,
            ),
          ),
        ),
        SortCol(
          id: 'purchase',
          label: 'Compra',
          width: 92,
          compare: (a, b) =>
              a.group.purchaseDate.compareTo(b.group.purchaseDate),
          cell: (context, s) => GridCell(
            child: Text(Dates.format(s.group.purchaseDate), style: tab),
          ),
        ),
        SortCol(
          id: 'progress',
          label: 'Parcelas',
          width: 110,
          compare: (a, b) => (a.count == 0 ? 1.0 : a.elapsed / a.count)
              .compareTo(b.count == 0 ? 1.0 : b.elapsed / b.count),
          cell: (context, s) => GridCell(child: progress(s)),
        ),
        SortCol(
          id: 'parcel',
          label: 'Parcela',
          width: 100,
          right: true,
          compare: (a, b) => a.parcel.compareTo(b.parcel),
          cell: (context, s) => GridCell(right: true, child: money(s.parcel)),
          footer: (context, l) => Text(
            fmtMoney(
              sum(l.where((s) => !s.finished).toList(), (s) => s.parcel),
            ),
            style: small,
          ),
        ),
        SortCol(
          id: 'total',
          label: 'Total',
          width: 112,
          right: true,
          highlight: true,
          compare: (a, b) => a.total.compareTo(b.total),
          cell: (context, s) => GridCell(
            right: true,
            child: Text(
              fmtMoney(s.total),
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          footer: (context, l) =>
              Text(fmtMoney(sum(l, (s) => s.total)), style: strong),
        ),
        SortCol(
          id: 'remaining',
          label: 'Restante',
          width: 104,
          right: true,
          compare: (a, b) => a.remaining.compareTo(b.remaining),
          cell: (context, s) => GridCell(
            right: true,
            child: money(
              s.remaining,
              color: context.fin.negative,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          footer: (context, l) =>
              Text(fmtMoney(sum(l, (s) => s.remaining)), style: small),
        ),
        SortCol(
          id: 'next',
          label: 'Próxima',
          width: 92,
          compare: (a, b) =>
              (a.next ?? DateTime(9999)).compareTo(b.next ?? DateTime(9999)),
          cell: (context, s) => GridCell(
            child: s.next == null
                ? Text('—', style: subtle)
                : Text(Dates.format(s.next!), style: tab),
          ),
        ),
        SortCol(
          id: 'status',
          label: 'Situação',
          width: 134,
          compare: (a, b) => (a.finished ? 1 : 0).compareTo(b.finished ? 1 : 0),
          cell: (context, s) => GridCell(child: status(s)),
        ),
      ],
      compactRow: (context, s) => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.group.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [
                    s.where,
                    'compra ${Dates.formatShort(s.group.purchaseDate)}',
                    if (s.next != null) 'próx. ${Dates.formatShort(s.next!)}',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtle,
                ),
                const SizedBox(height: 4),
                SizedBox(width: 160, child: progress(s)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                fmtMoney(s.total),
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (!s.finished)
                Text('falta ${fmtMoney(s.remaining)}', style: subtle),
              const SizedBox(height: 3),
              status(s),
            ],
          ),
        ],
      ),
      footerLabel: (context, l) => Text(
        'Total · ${l.length} ${l.length == 1 ? 'compra' : 'compras'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gridFooterLabelStyle(context),
      ),
      compactFooter: (context, l) {
        final rest = sum(l, (s) => s.remaining);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (rest > 0) ...[
              Text('falta ', style: context.text.bodySmall),
              Text(fmtMoney(rest), style: small),
              const SizedBox(width: 10),
            ],
            Text(fmtMoney(sum(l, (s) => s.total)), style: strong),
          ],
        );
      },
    );
  }
}
