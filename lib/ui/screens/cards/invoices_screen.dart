import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/billing_cycle.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/account_scope.dart';
import '../../widgets/active_filter.dart';
import '../../widgets/common.dart';
import '../../widgets/filters_panel.dart';
import '../../widgets/remembered_filters.dart';
import '../../widgets/settle_dialog.dart';
import '../../widgets/tx_grid.dart';
import '../../widgets/view_mode.dart';
import 'card_details_screen.dart';
import 'cards_screen.dart';
import 'invoice_details_screen.dart';
import 'invoice_purchases.dart';
import '../projection/projection_screen.dart';
import '../../app_shell.dart';

/// Visão consolidada das faturas de todos os cartões: indicadores no topo e
/// uma grade por cartão com o resumo de cada fatura (compras à vista,
/// parceladas e recorrentes, maior categoria, pago e restante). Cada fatura
/// pode ser expandida para ver as compras ali mesmo.
class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key});

  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

/// Resumo de uma fatura para a grade.
class _Summary {
  final Invoice inv;
  final int count;
  final Money cash;
  final Money installments;
  final Money recurring;
  final ({String name, Color color, Money value})? top;
  _Summary(
    this.inv,
    this.count,
    this.cash,
    this.installments,
    this.recurring,
    this.top,
  );

  factory _Summary.of(FinancialEngine e, Invoice inv) {
    var cash = Money.zero, inst = Money.zero, rec = Money.zero;
    var count = 0;
    final byRoot = <String, Money>{};
    for (final t in inv.transactions) {
      final root = e.rootCategoryId(t.categoryId);
      byRoot[root] = (byRoot[root] ?? Money.zero) + Invoice.signedOf(t);
      if (t.type != TransactionType.expense) continue;
      count++;
      if (t.isInstallment) {
        inst += t.amount;
      } else if (t.isRecurring) {
        rec += t.amount;
      } else {
        cash += t.amount;
      }
    }
    ({String name, Color color, Money value})? top;
    for (final MapEntry(:key, :value) in byRoot.entries) {
      if (!value.isPositive) continue;
      if (top != null && top.value >= value) continue;
      final cat = e.data.categoryById[key];
      top = (
        name: e.categoryLabel(key.isEmpty ? null : key),
        color: Color(cat?.color ?? 0xFF94A3B8),
        value: value,
      );
    }
    return _Summary(inv, count, cash, inst, rec, top);
  }

  String get key => '${inv.card.id}|${inv.key}';

  bool get unpaid =>
      inv.remaining.isPositive && inv.status != InvoiceStatus.future;
}

class _InvoicesScreenState extends State<InvoicesScreen>
    with RememberedFilters {
  /// Filtros (vazio = todos). Mês é o mês de vencimento da fatura.
  Set<String> cardFilter = {};
  Set<YearMonth>? monthFilter; // null = padrão (mês atual)
  Set<InvoiceStatus> statusFilter = {};

  /// Período exibido (mês de vencimento). Padrão: só o mês atual — a tela
  /// sempre abre no mês atual (ver [restoreFilters]) e o usuário avança/volta
  /// de mês pelas setas ou escolhe 3/6/12/24 meses.
  MonthRange range = MonthRange.starting(YearMonth.now(), 1);
  int? preset = 1; // 1 = mês atual; null = personalizado

  /// Faturas de cartões inativos (histórico). Padrão: ocultas.
  bool showInactive = false;
  _Col sort = _Col.due;
  bool ascending = true;
  ViewMode view = ViewMode.grid;
  final expanded = <String>{};

  /// Meses de fechamento de um cartão cujo **vencimento** cai dentro de
  /// [range]. Cada fatura é montada por [FinancialEngine.invoice], que já
  /// projeta as recorrências até o mês pedido — então todo o período
  /// escolhido aparece e os totais batem com a Projeção.
  static List<YearMonth> _window(CreditCard card, MonthRange range) {
    final out = <YearMonth>[];
    for (
      var m = range.from.add(-2);
      m.compareTo(range.to.add(2)) <= 0;
      m = m.next
    ) {
      final due = YearMonth.of(BillingCycle.dueDate(card, m));
      if (due.compareTo(range.from) >= 0 && due.compareTo(range.to) <= 0) {
        out.add(m);
      }
    }
    return out;
  }

  /// Um preset sempre reancora no mês atual: "Mês atual" mostra só o mês de
  /// hoje; "N meses" mostra os próximos N meses a partir do atual. As setas
  /// movem a janela a partir daí.
  void _setPreset(int months) => setFilters(() {
    preset = months;
    range = MonthRange.starting(YearMonth.now(), months);
  });

  void _shiftPeriod(int months) => setFilters(() {
    range = MonthRange(range.from.add(months), range.to.add(months));
  });

  /// Volta a janela para o mês atual, mantendo o tamanho escolhido.
  void _goToCurrentMonth() => setFilters(() {
    range = MonthRange.starting(YearMonth.now(), preset ?? range.length);
  });

  Future<void> _customRange() async {
    final r = await showDialog<MonthRange>(
      context: context,
      builder: (_) => MonthRangeDialog(initial: range),
    );
    if (r != null) {
      setFilters(() {
        range = r;
        preset = null;
      });
    }
  }

  /// Barra de período: "Mês atual" (padrão) + 3/6/12/24 meses + personalizado,
  /// com navegação de mês em pílula. A tela sempre abre no mês atual; as setas
  /// avançam/voltam e o rótulo central volta ao mês atual.
  Widget _periodBar(BuildContext context) {
    final accent = context.fin.accent;
    final outline = context.colors.outlineVariant;
    final atCurrent = range.from.compareTo(YearMonth.now()) == 0;
    final single = range.from.compareTo(range.to) == 0;
    final label = single
        ? range.from.shortLabel
        : '${range.from.shortLabel} – ${range.to.shortLabel}';

    Widget presetChip({required Key key, required String text, required bool selected, required VoidCallback onTap, IconData? icon}) =>
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            key: key,
            avatar: icon == null
                ? null
                : Icon(icon, size: 15, color: selected ? accent : context.fin.subtle),
            label: Text(text),
            selected: selected,
            showCheckmark: false,
            backgroundColor: Colors.transparent,
            selectedColor: accent.withValues(alpha: 0.16),
            side: BorderSide(color: selected ? accent : outline),
            shape: const StadiumBorder(),
            labelStyle: context.text.labelLarge?.copyWith(
              color: selected ? accent : context.fin.subtle,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
            onSelected: (_) => onTap(),
          ),
        );

    final chips = <Widget>[
      for (final m in const [1, 3, 6, 12, 24])
        presetChip(
          key: ValueKey('invoices-period-$m'),
          text: m == 1 ? 'Mês atual' : '$m meses',
          selected: preset == m,
          onTap: () => _setPreset(m),
        ),
      presetChip(
        key: const ValueKey('invoices-period-custom'),
        icon: Icons.date_range,
        text: 'Personalizado',
        selected: preset == null,
        onTap: _customRange,
      ),
    ];

    final pill = DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: outline),
      ),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('invoices-period-prev'),
            tooltip: 'Voltar 1 mês',
            visualDensity: VisualDensity.compact,
            onPressed: () => _shiftPeriod(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: atCurrent ? null : _goToCurrentMonth,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                    if (!atCurrent)
                      Text(
                        'tocar p/ mês atual',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelSmall?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('invoices-period-next'),
            tooltip: 'Avançar 1 mês',
            visualDensity: VisualDensity.compact,
            onPressed: () => _shiftPeriod(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );

    // Em telas largas a pílula de navegação fica na mesma linha, ao lado de
    // "Personalizado"; em telas estreitas empilha para não espremer os chips.
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth >= 900) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ...chips,
                const SizedBox(width: 2),
                SizedBox(width: 300, child: pill),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: chips),
            ),
            const SizedBox(height: 10),
            pill,
          ],
        );
      },
    );
  }

  @override
  String get filterKey => 'invoices';

  @override
  Map<String, Object?> filtersToJson() => {
    'from': range.from.key,
    'to': range.to.key,
    'preset': preset,
    'cards': FilterJson.ids(cardFilter),
    if (monthFilter != null) 'months': FilterJson.months(monthFilter!),
    'status': FilterJson.enums(statusFilter),
    'inactive': showInactive,
    'sort': sort.name,
    'asc': ascending,
    'view': view.name,
  };

  @override
  void restoreFilters(Map<String, Object?> j, FinanceController fc) {
    cardFilter = FilterJson.idSet(j['cards'], fc.data.cards.map((c) => c.id));
    // O período (range/preset) e o filtro de mês NÃO são restaurados de
    // propósito: a tela sempre abre no mês atual. O usuário navega a partir
    // daí. Os demais filtros (cartões, status, inativos, ordenação, visão)
    // são lembrados.
    statusFilter = FilterJson.enumSet(InvoiceStatus.values, j['status']);
    showInactive = j['inactive'] as bool? ?? false;
    sort = FilterJson.enumOrNull(_Col.values, j['sort']) ?? sort;
    ascending = j['asc'] as bool? ?? ascending;
    view = FilterJson.enumOrNull(ViewMode.values, j['view']) ?? view;
  }

  int get _activeFilters =>
      (cardFilter.isEmpty ? 0 : 1) +
      ((monthFilter?.isEmpty ?? true) ? 0 : 1) +
      (statusFilter.isEmpty ? 0 : 1) +
      (showInactive ? 1 : 0);

  void _onSort(_Col c) => setFilters(() {
    if (c == sort) {
      ascending = !ascending;
    } else {
      sort = c;
      ascending = c.right ? false : true;
    }
  });

  int _cmp(_Summary a, _Summary b) {
    int text(String x, String y) => x.toLowerCase().compareTo(y.toLowerCase());
    int money(Money x, Money y) => x.cents.compareTo(y.cents);
    final c = switch (sort) {
      _Col.card => text(a.inv.card.name, b.inv.card.name),
      _Col.invoice => a.inv.month.compareTo(b.inv.month),
      _Col.closing => a.inv.closingDate.compareTo(b.inv.closingDate),
      _Col.due => a.inv.dueDate.compareTo(b.inv.dueDate),
      _Col.count => a.count.compareTo(b.count),
      _Col.cash => money(a.cash, b.cash),
      _Col.installments => money(a.installments, b.installments),
      _Col.recurring => money(a.recurring, b.recurring),
      _Col.top => text(a.top?.name ?? '', b.top?.name ?? ''),
      _Col.total => money(a.inv.total, b.inv.total),
      _Col.paid => money(a.inv.paid, b.inv.paid),
      _Col.remaining => money(a.inv.remaining, b.inv.remaining),
      _Col.status => a.inv.status.index.compareTo(b.inv.status.index),
    };
    final r = ascending ? c : -c;
    if (r != 0) return r;
    final d = a.inv.dueDate.compareTo(b.inv.dueDate);
    return d != 0 ? d : text(a.inv.card.name, b.inv.card.name);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final e = fc.engine;
    final cards = fc.data.cards.where((c) => c.active || showInactive).toList();
    // Só cartões inativos: a tela abre vazia, com a opção de mostrá-los.
    if (cards.isEmpty && fc.data.cards.every((c) => c.active)) {
      return Scaffold(
        appBar: AppBar(
          leading: ShellMenuButton.maybe(context),
          title: const Text('Faturas'),
        ),
        body: EmptyState(
          icon: Icons.receipt_outlined,
          title: 'Nenhum cartão ativo',
          actionLabel: 'Cadastrar cartão',
          onAction: () => push(context, const CardFormScreen()),
        ),
      );
    }
    final months = monthFilter ?? <YearMonth>{};
    YearMonth dueMonth(CreditCard c, YearMonth m) =>
        YearMonth.of(BillingCycle.dueDate(c, m));
    final allMonths = {
      for (final c in cards)
        for (final m in _window(c, range)) dueMonth(c, m),
    }.toList()..sort();
    // Escopo de contas do topo: mostra os cartões pagos por essas contas.
    // Cartões sem conta de pagamento vinculada não pertencem a nenhuma conta,
    // então nenhum escopo por conta pode escondê-los — aparecem sempre (senão
    // sumiriam de todo escopo que não fosse "Todas", inclusive ao marcar todas
    // as contas, o que confundia: parecia que o filtro não carregava nada).
    final scopeIds = fc.scopeAccountIds;
    final shownCards = cards
        .where((c) => cardFilter.isEmpty || cardFilter.contains(c.id))
        .where(
          (c) =>
              scopeIds == null ||
              c.paymentAccountId == null ||
              scopeIds.contains(c.paymentAccountId),
        )
        .toList();
    final rows =
        [
              for (final card in shownCards)
                for (final m in _window(card, range))
                  if (months.isEmpty || months.contains(dueMonth(card, m)))
                    _Summary.of(e, e.invoice(card, m)),
            ]
            .where(
              (s) =>
                  statusFilter.isEmpty || statusFilter.contains(s.inv.status),
            )
            .toList()
          ..sort(_cmp);

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Faturas'),
        actions: [
          ViewModeToggle(
            keyPrefix: 'invoices',
            mode: view,
            onChanged: (v) => setFilters(() => view = v),
          ),
          FilterButton(
            keyPrefix: 'invoices',
            active: _activeFilters,
            panel: FilterPanel(
              keyPrefix: 'invoices',
              active: _activeFilters,
              onClear: () => setFilters(() {
                cardFilter = {};
                monthFilter = {};
                statusFilter = {};
                showInactive = false;
              }),
              fields: (context) => [
                FilterChipGroup(
                  keyName: 'invoices-filter-cards',
                  onClear: () => setFilters(() => cardFilter = {}),
                  label: 'Cartões',
                  options: [
                    for (final c in cards)
                      (
                        key: 'card-${c.id}',
                        label: c.name,
                        color: Color(c.color),
                        selected: cardFilter.contains(c.id),
                        onTap: () => setFilters(
                          () => cardFilter = _toggle(cardFilter, c.id),
                        ),
                      ),
                  ],
                ),
                FilterChipGroup(
                  keyName: 'invoices-filter-months',
                  onClear: () => setFilters(() => monthFilter = {}),
                  label: 'Mês de vencimento',
                  options: [
                    for (final m in allMonths)
                      (
                        key: 'month-${m.key}',
                        label: m.shortLabel,
                        color: null,
                        selected: months.contains(m),
                        onTap: () =>
                            setFilters(() => monthFilter = _toggle(months, m)),
                      ),
                  ],
                ),
                FilterChipGroup(
                  keyName: 'invoices-filter-status',
                  onClear: () => setFilters(() => statusFilter = {}),
                  label: 'Status',
                  options: [
                    for (final st in InvoiceStatus.values)
                      (
                        key: 'status-${st.name}',
                        label: st.label,
                        color: invoiceStatusColor(context, st),
                        selected: statusFilter.contains(st),
                        onTap: () => setFilters(
                          () => statusFilter = _toggle(statusFilter, st),
                        ),
                      ),
                  ],
                ),
                ShowInactiveField(
                  keyName: 'invoices-filter-inactive',
                  value: showInactive,
                  onChanged: (v) => setFilters(() {
                    showInactive = v;
                    if (!v) cardFilter.removeWhere(fc.isInactiveCard);
                  }),
                ),
              ],
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, box) {
          final pad = box.maxWidth < 640 ? 8.0 : 16.0;
          final width = box.maxWidth - 2 * pad - 2;
          final compact = width < 760;
          final layout = compact ? null : _Layout.of(width);
          final body = <Widget>[
            for (final (i, s) in rows.indexed) ..._rows(context, s, i, layout),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Nenhuma fatura com esses filtros.',
                  style: context.text.bodyMedium?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
              ),
            _Footer(rows: rows, layout: layout),
          ];
          return ListView(
            padding: EdgeInsets.fromLTRB(pad, 12, pad, 32),
            children: [
              if (fc.activeAccounts.length >= 2)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: const AccountScopeField(),
                  ),
                ),
              _periodBar(context),
              const SizedBox(height: 10),
              _Kpis(summaries: rows, engine: e, cards: shownCards),
              const SizedBox(height: 12),
              const SizedBox(height: 12),
              if (view == ViewMode.cards)
                if (rows.isEmpty)
                  body.first
                else
                  for (final s in rows) _InvoiceCard(s: s)
              else
                GridPanel(
                  child: compact
                      ? Column(children: body)
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: layout!.totalWidth,
                            child: Column(
                              children: [
                                _Header(
                                  layout: layout,
                                  sort: sort,
                                  ascending: ascending,
                                  onSort: _onSort,
                                ),
                                ...body,
                              ],
                            ),
                          ),
                        ),
                ),
            ],
          );
        },
      ),
    );
  }

  static Set<T> _toggle<T>(Set<T> set, T v) =>
      set.contains(v) ? ({...set}..remove(v)) : {...set, v};

  List<Widget> _rows(
    BuildContext context,
    _Summary s,
    int index,
    _Layout? layout,
  ) {
    final open = expanded.contains(s.key);
    void toggle() =>
        setState(() => open ? expanded.remove(s.key) : expanded.add(s.key));
    void openInvoice() => push(
      context,
      InvoiceDetailsScreen(cardId: s.inv.card.id, month: s.inv.month),
    );
    return [
      layout == null
          ? _CompactInvoiceRow(
              s: s,
              index: index,
              expanded: open,
              onToggle: toggle,
              onOpen: openInvoice,
            )
          : _InvoiceRow(
              s: s,
              index: index,
              layout: layout,
              expanded: open,
              onToggle: toggle,
              onOpen: openInvoice,
            ),
      if (open) _Purchases(s: s, onOpen: openInvoice),
    ];
  }
}

/// Indicadores das faturas exibidas: em aberto, próximo vencimento,
/// próximas faturas planejadas e parcelas ainda por vir.
class _Kpis extends StatelessWidget {
  final List<_Summary> summaries;
  final FinancialEngine engine;
  final List<CreditCard> cards;
  const _Kpis({
    required this.summaries,
    required this.engine,
    required this.cards,
  });

  @override
  Widget build(BuildContext context) {
    final e = engine;
    final unpaid = summaries.where((s) => s.unpaid).toList();
    final open = unpaid.map((s) => s.inv.remaining).sum();
    final overdue = unpaid
        .where((s) => s.inv.status == InvoiceStatus.overdue)
        .length;
    final upcoming =
        unpaid
            .where((s) => !Dates.dateOnly(s.inv.dueDate).isBefore(e.today))
            .toList()
          ..sort((a, b) => a.inv.dueDate.compareTo(b.inv.dueDate));
    final next = upcoming.firstOrNull;
    final planned = summaries
        .where((s) => s.inv.status == InvoiceStatus.future)
        .toList();
    // Parcelas que caem depois da fatura atual de cada cartão.
    var future = Money.zero;
    final current = {
      for (final c in cards) c.id: BillingCycle.currentInvoice(c, e.today),
    };
    for (final t in e.data.transactions) {
      final cur = current[t.cardId];
      if (cur == null ||
          !t.isInstallment ||
          t.status == TransactionStatus.cancelled ||
          t.type != TransactionType.expense) {
        continue;
      }
      final card = e.data.cardById[t.cardId]!;
      if (BillingCycle.invoiceForTransaction(card, t) > cur) {
        future += t.amount;
      }
    }
    final tiles = [
      _KpiTile(
        key: const ValueKey('invoices-kpi-open'),
        label: 'Em aberto',
        value: open.format(),
        detail: overdue > 0
            ? '$overdue ${overdue == 1 ? 'fatura vencida' : 'faturas vencidas'}'
            : '${unpaid.length} ${unpaid.length == 1 ? 'fatura' : 'faturas'}',
        detailColor: overdue > 0 ? context.fin.negative : null,
        icon: Icons.account_balance_wallet_outlined,
        color: overdue > 0 ? context.fin.negative : context.fin.warning,
      ),
      _KpiTile(
        key: const ValueKey('invoices-kpi-next'),
        label: 'Próximo vencimento',
        value: next?.inv.remaining.format() ?? '—',
        detail: next == null
            ? 'Nada a pagar'
            : '${next.inv.card.name} · ${Dates.format(next.inv.dueDate)}',
        icon: Icons.event_outlined,
        color: context.colors.primary,
      ),
      _KpiTile(
        key: const ValueKey('invoices-kpi-planned'),
        label: 'Próximas faturas',
        value: planned.map((s) => s.inv.total).sum().format(),
        detail: 'parcelas e recorrências já previstas',
        icon: Icons.upcoming_outlined,
        color: GridPalette.of(context).neon,
      ),
      _KpiTile(
        key: const ValueKey('invoices-kpi-installments'),
        label: 'Parcelas a vencer',
        value: future.format(),
        detail: 'após a fatura atual de cada cartão',
        icon: Icons.view_week_outlined,
        color: GridPalette.of(context).neon2,
      ),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final perRow = c.maxWidth >= 640 ? 4 : 2;
        const gap = 8.0;
        final w = (c.maxWidth - gap * (perRow - 1)) / perRow;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final t in tiles) SizedBox(width: w, child: t)],
        );
      },
    );
  }
}

class _KpiTile extends StatelessWidget {
  final String label;
  final String value;
  final String detail;
  final Color? detailColor;
  final IconData icon;
  final Color color;
  const _KpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
    required this.icon,
    required this.color,
    this.detailColor,
  });

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: context.colors.outlineVariant),
    ),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: color),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelMedium?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall?.copyWith(
              color: detailColor ?? context.fin.subtle,
            ),
          ),
        ],
      ),
    ),
  );
}

enum _Col {
  card('Cartão', 180, 130, flexible: true),
  invoice('Fatura', 96, 88),
  closing('Fechamento', 120, 116, flexible: true),
  due('Vencimento', 120, 116, flexible: true),
  count('Compras', 96, 88, right: true, flexible: true),
  cash('À vista', 112, 108, right: true, flexible: true),
  installments('Parcelado', 112, 108, right: true, flexible: true),
  recurring('Recorrente', 116, 112, right: true, flexible: true),
  top('Maior categoria', 180, 90, flexible: true),
  total('Total', 120, 112, right: true),
  paid('Pago', 110, 104, right: true, flexible: true),
  remaining('Restante', 116, 112, right: true, flexible: true),
  status('Status', 140, 132, flexible: true);

  final String label;
  final double width;
  final double minWidth;
  final bool right;
  final bool flexible;
  const _Col(
    this.label,
    this.width,
    this.minWidth, {
    this.right = false,
    this.flexible = false,
  });
}

class _Layout {
  final List<(_Col, double)> cells;
  final double totalWidth;
  const _Layout(this.cells, this.totalWidth);

  static const stripeW = GridLayout.stripeW;
  // Comporta os três botões da linha (pagar, expandir, abrir); o de pagar só
  // aparece quando a fatura está em aberto.
  static const actionW = 124.0;

  /// A sobra de espaço vai para "Maior categoria"; faltando espaço, as
  /// colunas de texto encolhem até o mínimo e depois a grade rola na
  /// horizontal.
  factory _Layout.of(double width) {
    var sum = stripeW + actionW;
    var slack = 0.0;
    for (final c in _Col.values) {
      sum += c.width;
      if (c.flexible) slack += c.width - c.minWidth;
    }
    final extra = width > sum ? width - sum : 0.0;
    final shrink = width < sum && slack > 0
        ? ((sum - width) / slack).clamp(0.0, 1.0)
        : 0.0;
    double sized(_Col c) {
      if (c == _Col.top && extra > 0) return c.width + extra;
      if (!c.flexible) return c.width;
      return c.width - (c.width - c.minWidth) * shrink;
    }

    return _Layout([
      for (final c in _Col.values) (c, sized(c)),
    ], sum + extra - slack * shrink);
  }
}

class _Header extends StatelessWidget {
  final _Layout layout;
  final _Col sort;
  final bool ascending;
  final ValueChanged<_Col> onSort;
  const _Header({
    required this.layout,
    required this.sort,
    required this.ascending,
    required this.onSort,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    Widget cell(_Col c) {
      final active = c == sort;
      return InkWell(
        key: ValueKey('invoices-sort-${c.name}'),
        onTap: () => onSort(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: c.right
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  c.label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelSmall?.copyWith(
                    color: active ? p.neon : p.headerText,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                active
                    ? (ascending ? Icons.arrow_drop_up : Icons.arrow_drop_down)
                    : Icons.unfold_more,
                size: active ? 18 : 13,
                color: active ? p.neon : p.headerText.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      height: 38,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: p.header),
        border: Border(bottom: BorderSide(color: p.neon, width: 2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: _Layout.stripeW),
          for (final (c, w) in layout.cells) SizedBox(width: w, child: cell(c)),
          const SizedBox(width: _Layout.actionW),
        ],
      ),
    );
  }
}

Widget _status(BuildContext context, Invoice inv) => NeonStatus(
  label: inv.isCredit ? 'Saldo credor' : inv.status.label,
  color: inv.isCredit
      ? context.fin.positive
      : invoiceStatusColor(context, inv.status),
  done: inv.status == InvoiceStatus.paid,
);

/// Fatura no modo cartões: um cartão por fatura; o toque abre a fatura.
class _InvoiceCard extends StatelessWidget {
  final _Summary s;
  const _InvoiceCard({required this.s});

  @override
  Widget build(BuildContext context) {
    final inv = s.inv;
    final color = Color(inv.card.color);
    final overdue = inv.status == InvoiceStatus.overdue;
    final info = [
      'vence ${Dates.format(inv.dueDate)}',
      '${s.count} ${s.count == 1 ? 'compra' : 'compras'}',
      if (inv.paid.isPositive && s.unpaid) 'falta ${inv.remaining.format()}',
    ].join(' · ');
    return Card(
      key: ValueKey('invoices-card-${s.key}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: () => push(
          context,
          InvoiceDetailsScreen(cardId: inv.card.id, month: inv.month),
        ),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.14),
          child: Icon(Icons.credit_card, color: color, size: 20),
        ),
        title: Text(
          '${inv.card.name} · ${inv.label}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          info,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodySmall?.copyWith(
            color: overdue ? context.fin.negative : context.fin.subtle,
          ),
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            MoneyText(
              inv.isCredit ? -inv.total : inv.total,
              color: inv.isCredit ? context.fin.positive : null,
              style: context.text.bodyLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            _status(context, inv),
          ],
        ),
      ),
    );
  }
}

class _InvoiceRow extends StatelessWidget {
  final _Summary s;
  final int index;
  final _Layout layout;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  const _InvoiceRow({
    required this.s,
    required this.index,
    required this.layout,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final inv = s.inv;
    final p = GridPalette.of(context);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final tab = context.text.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w600,
    );
    Widget money(Money m, {TextStyle? style}) => m.isZero
        ? Text('—', style: subtle)
        : MoneyText(m, style: style ?? context.text.bodySmall);
    final overdue = inv.status == InvoiceStatus.overdue;

    Widget cell(_Col c) => switch (c) {
      _Col.card => GridCell(
        child: Row(
          children: [
            GlowDot(Color(inv.card.color)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                inv.card.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
      _Col.invoice => GridCell(
        child: Text(
          inv.label,
          style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
      _Col.closing => GridCell(
        child: Text(Dates.format(inv.closingDate), style: tab),
      ),
      _Col.due => GridCell(
        child: Text(
          Dates.format(inv.dueDate),
          style: tab?.copyWith(color: overdue ? context.fin.negative : null),
        ),
      ),
      _Col.count => GridCell(
        right: true,
        child: Text(s.count == 0 ? '—' : '${s.count}', style: tab),
      ),
      _Col.cash => GridCell(right: true, child: money(s.cash)),
      _Col.installments => GridCell(right: true, child: money(s.installments)),
      _Col.recurring => GridCell(right: true, child: money(s.recurring)),
      _Col.top => GridCell(
        child: s.top == null
            ? Text('—', style: subtle)
            : Row(
                children: [
                  GlowDot(s.top!.color),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      s.top!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    inv.total.isPositive
                        ? '${(s.top!.value.cents * 100 / inv.total.cents).round()}%'
                        : '',
                    style: subtle,
                  ),
                ],
              ),
      ),
      _Col.total => GridCell(
        right: true,
        background: p.valueBg,
        child: MoneyText(
          inv.isCredit ? -inv.total : inv.total,
          color: inv.isCredit ? context.fin.positive : null,
          style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
      ),
      _Col.paid => GridCell(right: true, child: money(inv.paid, style: subtle)),
      _Col.remaining => GridCell(
        right: true,
        child: s.unpaid
            ? MoneyText(
                inv.remaining,
                color: overdue ? context.fin.negative : null,
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              )
            : Text('—', style: subtle),
      ),
      _Col.status => GridCell(child: _status(context, inv)),
    };

    return GridRowShell(
      key: ValueKey('invoices-row-${s.key}'),
      accent: Color(inv.card.color),
      zebra: index.isOdd,
      selected: expanded,
      height: 40,
      onTap: onToggle,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (c, w) in layout.cells) SizedBox(width: w, child: cell(c)),
          SizedBox(
            width: _Layout.actionW,
            child: _Actions(
              s: s,
              expanded: expanded,
              onToggle: onToggle,
              onOpen: onOpen,
            ),
          ),
        ],
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  final _Summary s;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  const _Actions({
    required this.s,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (s.unpaid)
          IconButton(
            key: ValueKey('invoices-pay-${s.key}'),
            tooltip: 'Marcar fatura como paga',
            visualDensity: VisualDensity.compact,
            iconSize: 20,
            color: context.fin.positive,
            icon: const Icon(Icons.price_check),
            onPressed: () => showSettleDialog(
              context,
              context.read<FinanceController>(),
              const [],
              invoices: [s.inv],
            ),
          ),
        IconButton(
          key: ValueKey('invoices-expand-${s.key}'),
          tooltip: expanded ? 'Recolher compras' : 'Ver compras',
          visualDensity: VisualDensity.compact,
          iconSize: 20,
          color: p.neon,
          icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
          onPressed: onToggle,
        ),
        IconButton(
          key: ValueKey('invoices-open-${s.key}'),
          tooltip: 'Abrir fatura',
          visualDensity: VisualDensity.compact,
          iconSize: 20,
          color: p.neon,
          icon: const Icon(Icons.chevron_right),
          onPressed: onOpen,
        ),
      ],
    );
  }
}

/// Linha da fatura no celular: duas linhas com o resumo.
class _CompactInvoiceRow extends StatelessWidget {
  final _Summary s;
  final int index;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  const _CompactInvoiceRow({
    required this.s,
    required this.index,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final inv = s.inv;
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final details = [
      '${s.count} ${s.count == 1 ? 'compra' : 'compras'}',
      if (s.installments.isPositive) 'parcelado ${s.installments.format()}',
      if (s.recurring.isPositive) 'recorrente ${s.recurring.format()}',
      if (s.top != null) 'maior: ${s.top!.name}',
    ].join(' · ');
    return GridRowShell(
      key: ValueKey('invoices-row-${s.key}'),
      accent: Color(inv.card.color),
      zebra: index.isOdd,
      selected: expanded,
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      GlowDot(Color(inv.card.color)),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${inv.card.name} · ${inv.label}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'vence ${Dates.format(inv.dueDate)}'
                    '${inv.paid.isPositive && s.unpaid ? ' · falta ${inv.remaining.format()}' : ''}',
                    style: subtle,
                  ),
                  if (s.count > 0)
                    Text(
                      details,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: subtle,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                MoneyText(
                  inv.isCredit ? -inv.total : inv.total,
                  color: inv.isCredit ? context.fin.positive : null,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                _status(context, inv),
              ],
            ),
            _Actions(
              s: s,
              expanded: expanded,
              onToggle: onToggle,
              onOpen: onOpen,
            ),
          ],
        ),
      ),
    );
  }
}

/// Compras da fatura expandida, logo abaixo da linha.
class _Purchases extends StatelessWidget {
  final _Summary s;
  final VoidCallback onOpen;
  const _Purchases({required this.s, required this.onOpen});

  /// Mesma grade da tela da fatura (colunas configuráveis, edição direta,
  /// divisão das compartilhadas).
  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final p = GridPalette.of(context);
    return Container(
      key: ValueKey('invoices-purchases-${s.key}'),
      decoration: BoxDecoration(
        color: p.neon.withValues(alpha: 0.04),
        border: Border(
          left: BorderSide(color: p.neon.withValues(alpha: 0.6), width: 3),
          bottom: BorderSide(color: p.line),
        ),
      ),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InvoicePurchases(
            key: ValueKey('invoices-grid-${s.key}'),
            invoice: fc.engine.invoice(s.inv.card, s.inv.month),
            engine: fc.engine,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Abrir fatura completa'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Totais das faturas exibidas.
class _Footer extends StatelessWidget {
  final List<_Summary> rows;
  final _Layout? layout;
  const _Footer({required this.rows, required this.layout});

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    Money sum(Money Function(_Summary) f) => rows.map(f).sum();
    final total = sum((s) => s.inv.total);
    final remaining = sum((s) => s.unpaid ? s.inv.remaining : Money.zero);
    final small = context.text.bodySmall?.copyWith(fontWeight: FontWeight.w700);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w800,
      color: p.neon,
    );
    final label = Text(
      'Total · ${rows.length} ${rows.length == 1 ? 'fatura' : 'faturas'}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    );
    final decoration = BoxDecoration(
      color: p.neon.withValues(alpha: 0.06),
      border: Border(
        top: BorderSide(color: p.neon.withValues(alpha: 0.5), width: 1),
      ),
    );
    final l = layout;
    if (l == null) {
      return Container(
        key: const ValueKey('invoices-footer'),
        decoration: decoration,
        padding: const EdgeInsets.fromLTRB(13, 10, 16, 10),
        child: Row(
          children: [
            Expanded(child: label),
            if (remaining.isPositive) ...[
              Text('falta ', style: context.text.bodySmall),
              MoneyText(remaining, style: small),
              const SizedBox(width: 10),
            ],
            MoneyText(total, style: strong),
          ],
        ),
      );
    }
    Widget money(Money m, {TextStyle? style}) => m.isZero
        ? const SizedBox.shrink()
        : MoneyText(m, style: style ?? small);
    Widget cell(_Col c) => switch (c) {
      _Col.card => GridCell(child: label),
      _Col.count => GridCell(
        right: true,
        child: Text('${rows.fold(0, (a, s) => a + s.count)}', style: small),
      ),
      _Col.cash => GridCell(right: true, child: money(sum((s) => s.cash))),
      _Col.installments => GridCell(
        right: true,
        child: money(sum((s) => s.installments)),
      ),
      _Col.recurring => GridCell(
        right: true,
        child: money(sum((s) => s.recurring)),
      ),
      _Col.total => GridCell(
        right: true,
        background: p.valueBg,
        child: MoneyText(total, style: strong),
      ),
      _Col.paid => GridCell(right: true, child: money(sum((s) => s.inv.paid))),
      _Col.remaining => GridCell(right: true, child: money(remaining)),
      _ => const SizedBox.shrink(),
    };
    return Container(
      key: const ValueKey('invoices-footer'),
      height: 42,
      decoration: decoration,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: _Layout.stripeW),
          for (final (c, w) in l.cells) SizedBox(width: w, child: cell(c)),
          const SizedBox(width: _Layout.actionW),
        ],
      ),
    );
  }
}
