import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/tx_grid.dart';
import '../../widgets/tx_inline_edit.dart';
import '../installments/installment_edit_screen.dart';
import '../shared/invoice_split.dart';
import '../shared/share_dialog.dart';
import '../shared/shared_expense_screen.dart';
import '../shared/shared_widgets.dart' show watchShared;
import '../shared/split_inline.dart'
    show PersonSplitCell, splitDrafts, splitImbalance;
import '../recurring/recurring_form_screen.dart';
import '../transactions/transaction_details_screen.dart';
import '../transactions/transaction_form_screen.dart';

/// Indicadores da fatura: quantidade e ticket médio, maior compra, quanto
/// é parcelado (e quanto ainda vem nas próximas faturas) e recorrências.
class InvoiceKpis extends StatelessWidget {
  final Invoice invoice;
  final FinancialEngine engine;
  const InvoiceKpis({super.key, required this.invoice, required this.engine});

  @override
  Widget build(BuildContext context) {
    final txs = invoice.transactions;
    final expenses = txs.where((t) => t.type == TransactionType.expense);
    final n = expenses.length;
    final spent = expenses.map((t) => t.amount).sum();
    final biggest = expenses.isEmpty
        ? null
        : expenses.reduce((a, b) => a.amount >= b.amount ? a : b);
    final inst = expenses.where((t) => t.isInstallment).toList();
    final future = inst.map((t) => futureInstallments(engine, t)).sum();
    final rec = expenses.where((t) => t.isRecurring).toList();
    final credits = txs
        .where((t) => t.type == TransactionType.income)
        .map((t) => t.amount)
        .sum();
    final tiles = [
      _KpiTile(
        key: const ValueKey('invoice-kpi-count'),
        label: 'Compras',
        value: '$n',
        detail: n == 0
            ? 'Nenhuma compra'
            : 'ticket médio ${Money(spent.cents ~/ n).format()}',
        icon: Icons.receipt_long_outlined,
        color: context.colors.primary,
      ),
      _KpiTile(
        key: const ValueKey('invoice-kpi-biggest'),
        label: 'Maior compra',
        value: biggest?.amount.format() ?? '—',
        detail: biggest?.description ?? '—',
        icon: Icons.trending_up,
        color: context.fin.expense,
      ),
      _KpiTile(
        key: const ValueKey('invoice-kpi-installments'),
        label: 'Parcelado',
        value: inst.map((t) => t.amount).sum().format(),
        detail: inst.isEmpty
            ? 'Nenhuma parcela'
            : '${inst.length} ${inst.length == 1 ? 'parcela' : 'parcelas'} · '
                  '${future.format()} nas próximas',
        icon: Icons.view_week_outlined,
        color: GridPalette.of(context).neon2,
      ),
      _KpiTile(
        key: const ValueKey('invoice-kpi-recurring'),
        label: credits.isPositive ? 'Recorrentes · estornos' : 'Recorrentes',
        value: rec.map((t) => t.amount).sum().format(),
        detail: [
          '${rec.length} ${rec.length == 1 ? 'cobrança' : 'cobranças'}',
          if (credits.isPositive) 'estornos ${credits.format()}',
        ].join(' · '),
        icon: Icons.autorenew,
        color: GridPalette.of(context).neon,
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
  final IconData icon;
  final Color color;
  const _KpiTile({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
    required this.icon,
    required this.color,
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
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
        ],
      ),
    ),
  );
}

/// Soma das parcelas seguintes de uma compra parcelada (as que ainda vão
/// cair nas próximas faturas).
Money futureInstallments(FinancialEngine e, FinTransaction t) {
  final g = t.installmentGroupId;
  final n = t.installmentNumber;
  if (g == null || n == null) return Money.zero;
  final rest = e.data.transactions.where(
    (x) =>
        x.installmentGroupId == g &&
        (x.installmentNumber ?? 0) > n &&
        x.status != TransactionStatus.cancelled,
  );
  if (rest.isNotEmpty) return rest.map((x) => x.amount).sum();
  final count = t.installmentCount ?? n;
  return t.amount * (count - n);
}

/// Colunas da grade de compras da fatura.
enum InvoiceColumn {
  date('Data', 92, 84),
  category('Categoria', 160, 96, flexible: true),
  subcategory('Subcategoria', 150, 84, flexible: true),
  description('Descrição', 280, 140, flexible: true),
  kind('Tipo', 128, 116),
  notes('Observações', 190, 90, flexible: true),
  future(
    'Próximas',
    118,
    100,
    right: true,
    tooltip: 'Parcelas que ainda virão nas próximas faturas',
  ),
  amount('Valor', 124, 104, right: true),
  share('% fatura', 96, 88, right: true),
  split(
    'Grupo',
    150,
    110,
    tooltip:
        'Despesa compartilhada: grupo e % (toque para ajustar) ou '
        'Compartilhar',
  );

  final String label;
  final double width;
  final double minWidth;
  final bool right;
  final bool flexible;
  final String? tooltip;
  const InvoiceColumn(
    this.label,
    this.width,
    this.minWidth, {
    this.right = false,
    this.flexible = false,
    this.tooltip,
  });
}

/// Coluna da grade da fatura: uma das fixas ou uma pessoa dos grupos
/// compartilhados (% e valor dela em cada compra).
class ICol {
  final InvoiceColumn? base;
  final String? person;
  final String personName;
  const ICol.base(InvoiceColumn this.base) : person = null, personName = '';
  const ICol.person(String this.person, this.personName) : base = null;

  static const personPrefix = 'p:';
  String get id => base?.name ?? '$personPrefix$person';
  String get label => base?.label ?? personName;
  double get width => base?.width ?? 150;
  double get minWidth => base?.minWidth ?? 110;
  bool get right => base?.right ?? true;
  bool get flexible => base?.flexible ?? false;
  String? get tooltip =>
      base?.tooltip ??
      '% e valor de $personName nas compras compartilhadas (digite o %)';

  @override
  bool operator ==(Object other) => other is ICol && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

/// Preferência de uma coluna da grade da fatura (pelo id da coluna).
class InvoiceColSetting {
  final String id;
  final bool visible;
  final double width;
  const InvoiceColSetting(this.id, {this.visible = true, required this.width});

  InvoiceColSetting copyWith({bool? visible, double? width}) =>
      InvoiceColSetting(
        id,
        visible: visible ?? this.visible,
        width: width ?? this.width,
      );
}

/// Ordem, visibilidade e largura das colunas da grade da fatura (a mesma
/// na tela da fatura e nas compras abertas na lista de Faturas), inclusive
/// as colunas de cada pessoa dos grupos. Fica nas preferências do usuário
/// (filtro de grade [key]).
class InvoiceColumnsConfig {
  final List<InvoiceColSetting> columns;
  const InvoiceColumnsConfig(this.columns);

  static const key = 'invoice-cols';
  static const maxWidth = 640.0;

  static final standard = InvoiceColumnsConfig([
    for (final c in InvoiceColumn.values)
      InvoiceColSetting(c.name, width: c.width),
  ]);

  InvoiceColSetting? setting(String id) =>
      columns.where((s) => s.id == id).firstOrNull;

  InvoiceColumnsConfig _map(
    String id,
    InvoiceColSetting Function(InvoiceColSetting) f,
  ) => InvoiceColumnsConfig([for (final s in columns) s.id == id ? f(s) : s]);

  InvoiceColumnsConfig withWidth(ICol c, double w) =>
      _map(c.id, (s) => s.copyWith(width: w.clamp(c.minWidth, maxWidth)));

  /// Ao menos uma coluna fixa continua visível.
  InvoiceColumnsConfig withVisible(ICol c, bool v) {
    final fixed = columns.where(
      (s) => s.visible && !s.id.startsWith(ICol.personPrefix),
    );
    if (!v && c.base != null && fixed.length <= 1) return this;
    return _map(c.id, (s) => s.copyWith(visible: v));
  }

  /// Garante uma preferência para cada pessoa (logo depois de "Grupo", na
  /// ordem dos grupos), visível e com a largura padrão.
  InvoiceColumnsConfig withPeople(Map<String, String> people) {
    final missing = [
      for (final id in people.keys)
        if (setting('${ICol.personPrefix}$id') == null)
          InvoiceColSetting('${ICol.personPrefix}$id', width: 150),
    ];
    if (missing.isEmpty) return this;
    final list = [...columns];
    var at = list.lastIndexWhere(
      (s) =>
          s.id == InvoiceColumn.split.name ||
          s.id.startsWith(ICol.personPrefix),
    );
    at = at < 0 ? list.length : at + 1;
    list.insertAll(at, missing);
    return InvoiceColumnsConfig(list);
  }

  /// Colunas que existem agora (pessoas de [people]), na ordem salva.
  List<(ICol, InvoiceColSetting)> available(Map<String, String> people) => [
    for (final s in withPeople(people).columns)
      if (_resolve(s.id, people) case final c?) (c, s),
  ];

  static ICol? _resolve(String id, Map<String, String> people) {
    if (id.startsWith(ICol.personPrefix)) {
      final u = id.substring(ICol.personPrefix.length);
      final name = people[u];
      return name == null ? null : ICol.person(u, name);
    }
    final b = InvoiceColumn.values.where((c) => c.name == id).firstOrNull;
    return b == null ? null : ICol.base(b);
  }

  /// Aplica a nova ordem/visibilidade das colunas disponíveis, mantendo as
  /// preferências das pessoas que não aparecem agora.
  InvoiceColumnsConfig merged(List<InvoiceColSetting> shown) {
    final ids = {for (final s in shown) s.id};
    return InvoiceColumnsConfig([
      ...shown,
      for (final s in columns)
        if (!ids.contains(s.id)) s,
    ]);
  }

  List<Map<String, Object?>> toJson() => [
    for (final s in columns)
      {'id': s.id, 'visible': s.visible, 'width': s.width},
  ];

  /// Tolerante: ignora colunas desconhecidas e acrescenta as novas na
  /// posição padrão.
  factory InvoiceColumnsConfig.fromJson(Object? json) {
    if (json is! List) return standard;
    final out = <InvoiceColSetting>[];
    for (final j in json) {
      if (j is! Map) continue;
      final id = j['id'];
      if (id is! String || out.any((s) => s.id == id)) continue;
      final base = InvoiceColumn.values.where((c) => c.name == id).firstOrNull;
      if (base == null && !id.startsWith(ICol.personPrefix)) continue;
      final min = base?.minWidth ?? 110;
      var w = (j['width'] as num?)?.toDouble() ?? base?.width ?? 150;
      // "Divisão" antiga (todas as pessoas numa coluna) virou "Grupo".
      if (base == InvoiceColumn.split && w >= 300) w = base!.width;
      out.add(
        InvoiceColSetting(
          id,
          visible: j['visible'] as bool? ?? true,
          width: w.clamp(min, maxWidth),
        ),
      );
    }
    for (final c in InvoiceColumn.values) {
      if (out.any((s) => s.id == c.name)) continue;
      out.insert(
        c.index.clamp(0, out.length),
        InvoiceColSetting(c.name, width: c.width),
      );
    }
    if (!out.any((s) => s.visible)) return standard;
    return InvoiceColumnsConfig(out);
  }

  /// Preferência salva (ou o padrão).
  static InvoiceColumnsConfig of(FinanceController fc) =>
      InvoiceColumnsConfig.fromJson(fc.gridFilter(key)?['cols']);

  Future<void> save(FinanceController fc) =>
      fc.saveGridFilter(key, {'cols': toJson()});
}

/// Pessoas dos grupos compartilhados que eu gerencio (colunas próprias na
/// grade da fatura): userId → nome.
///
/// Com [cardId], se o cartão está vinculado a grupo(s) compartilhado(s), só
/// entram as pessoas desse(s) grupo(s) — a fatura de um cartão não deve mostrar
/// colunas de gente de outros grupos (era o que duplicava nomes iguais, ex.:
/// a mesma pessoa aparecendo por dois grupos). Cartão sem vínculo mantém todas
/// as pessoas, para o compartilhamento avulso de compras.
Map<String, String> invoicePeople(SharedController? sc, {String? cardId}) {
  if (!showsInvoiceSplit(sc)) return const {};
  final linked = cardId == null
      ? const <String>{}
      : sc!.finance.sharedGroupsOfCard(cardId);
  final out = <String, String>{};
  for (final g in sc!.managedGroups) {
    if (linked.isNotEmpty && !linked.contains(g.id)) continue;
    for (final id in g.splitIds) {
      out[id] ??= g.nameOf(id);
    }
  }
  return out;
}

/// Compras da fatura: distribuição e filtro por categoria, busca e uma
/// grade como a de Transações (ordenável, com edição direta das células).
class InvoicePurchases extends StatefulWidget {
  final Invoice invoice;
  final FinancialEngine engine;
  const InvoicePurchases({
    super.key,
    required this.invoice,
    required this.engine,
  });

  @override
  State<InvoicePurchases> createState() => _InvoicePurchasesState();
}

typedef _Row = ({
  FinTransaction tx,
  String root,
  String category,
  String sub,
  Color color,
  Money signed,
  Money future,
});

class _InvoicePurchasesState extends State<InvoicePurchases> {
  bool byCategory = false;
  String? categoryFilter; // categoria raiz
  String query = '';
  ICol sort = const ICol.base(InvoiceColumn.date);
  bool ascending = false;
  SharedController? _sc;
  Map<String, String> _people = const {};
  final _hScroll = ScrollController();

  /// Colunas (lidas das preferências ao abrir; mudam na hora ao arrastar).
  late InvoiceColumnsConfig cols = InvoiceColumnsConfig.of(
    context.read<FinanceController>(),
  );
  _Layout? _lastLayout;

  void _onResize(ICol c, double delta) {
    final shown = _lastLayout?.cells
        .where((x) => x.$1 == c)
        .map((x) => x.$2)
        .firstOrNull;
    final base = shown ?? cols.setting(c.id)?.width ?? c.width;
    setState(() => cols = cols.withPeople(_people).withWidth(c, base + delta));
  }

  Future<void> _saveCols() async {
    try {
      await cols.save(context.read<FinanceController>());
    } catch (_) {}
  }

  Future<void> _configureCols() async {
    final cfg = await showModalBottomSheet<InvoiceColumnsConfig>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => InvoiceColumnsSheet(initial: cols, people: _people),
    );
    if (cfg == null || !mounted) return;
    setState(() => cols = cfg);
    await _saveCols();
  }

  /// Só as compras com a divisão fora de 100%.
  bool onlyOff = false;

  void _draftsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    splitDrafts.addListener(_draftsChanged);
  }

  @override
  void dispose() {
    splitDrafts.removeListener(_draftsChanged);
    _hScroll.dispose();
    super.dispose();
  }

  _Row _row(FinTransaction t) {
    final e = widget.engine;
    final cat = e.data.categoryById[t.categoryId];
    final parent = e.data.categoryById[cat?.parentId];
    final rootCat = parent ?? cat;
    return (
      tx: t,
      root: e.rootCategoryId(t.categoryId),
      category: rootCat?.name ?? 'Sem categoria',
      sub: parent == null ? '' : cat!.name,
      color: Color(rootCat?.color ?? 0xFF94A3B8),
      signed: Invoice.signedOf(t),
      future: futureInstallments(e, t),
    );
  }

  static int _kindRank(FinTransaction t) => t.type == TransactionType.income
      ? 4
      : t.isVirtual
      ? 3
      : t.isInstallment
      ? 1
      : t.isRecurring
      ? 2
      : 0;

  int _cmp(_Row a, _Row b) {
    int text(String x, String y) => x.toLowerCase().compareTo(y.toLowerCase());
    final c = sort.person != null
        ? _personAmount(
            a.tx,
            sort.person!,
          ).compareTo(_personAmount(b.tx, sort.person!))
        : switch (sort.base!) {
            InvoiceColumn.date => a.tx.date.compareTo(b.tx.date),
            InvoiceColumn.category => text(a.category, b.category),
            InvoiceColumn.subcategory => text(a.sub, b.sub),
            InvoiceColumn.description => text(
              a.tx.description,
              b.tx.description,
            ),
            InvoiceColumn.kind => _kindRank(a.tx).compareTo(_kindRank(b.tx)),
            InvoiceColumn.notes => text(a.tx.notes, b.tx.notes),
            InvoiceColumn.future => a.future.cents.compareTo(b.future.cents),
            InvoiceColumn.amount ||
            InvoiceColumn.share => a.signed.cents.compareTo(b.signed.cents),
            InvoiceColumn.split => 0,
          };
    final r = ascending ? c : -c;
    return r != 0 ? r : b.tx.date.compareTo(a.tx.date);
  }

  /// Quanto cabe a [userId] na compra compartilhada [t] (0 se não está).
  int _personAmount(FinTransaction t, String userId) {
    final shared = sharedOfPurchase(_sc, t);
    if (shared != null) {
      return shared.$2.allocations
              .where((a) => a.userId == userId)
              .firstOrNull
              ?.amount ??
          0;
    }
    // Soma também a divisão prevista (compra de cartão de grupo não gravada).
    final planned = plannedSplitOfPurchase(_sc, t);
    return planned?.$2.where((a) => a.userId == userId).firstOrNull?.amount ??
        0;
  }

  void _onSort(ICol c) => setState(() {
    if (c == sort) {
      ascending = !ascending;
    } else {
      sort = c;
      // Datas e valores começam do maior; textos, de A a Z.
      final b = c.base;
      ascending =
          !(b == null ||
              b == InvoiceColumn.date ||
              b == InvoiceColumn.amount ||
              b == InvoiceColumn.share ||
              b == InvoiceColumn.future);
    }
  });

  @override
  Widget build(BuildContext context) {
    final inv = widget.invoice;
    final e = widget.engine;
    _sc = watchShared(context);
    _people = invoicePeople(_sc, cardId: inv.card.id);
    final all = [for (final t in inv.transactions) _row(t)];
    final byRoot = <String, List<_Row>>{};
    for (final r in all) {
      byRoot.putIfAbsent(r.root, () => []).add(r);
    }
    Money subtotal(List<_Row> l) => l.map((r) => r.signed).sum();
    final roots = byRoot.keys.toList()
      ..sort((a, b) => subtotal(byRoot[b]!).compareTo(subtotal(byRoot[a]!)));
    final total = inv.total;
    String pct(Money m) {
      if (!total.isPositive) return '—';
      final v = m.cents * 100 / total.cents;
      return '${v.toStringAsFixed(v.abs() < 10 ? 1 : 0).replaceAll('.', ',')}%';
    }

    final q = query.trim().toLowerCase();
    final rows = all.where((r) {
      if (categoryFilter != null && r.root != categoryFilter) return false;
      if (q.isEmpty) return true;
      return r.tx.description.toLowerCase().contains(q) ||
          r.tx.notes.toLowerCase().contains(q) ||
          r.category.toLowerCase().contains(q) ||
          r.sub.toLowerCase().contains(q) ||
          r.tx.amount.formatPlain().contains(q);
    }).toList()..sort(_cmp);
    // Compras com a divisão digitada fora de 100% (ainda não gravadas).
    bool isOff(_Row r) {
      final sh = sharedOfPurchase(_sc, r.tx);
      return sh != null &&
          splitImbalance(splitDrafts.value, sh.$1, sh.$2) != null;
    }

    final offCount = all.where(isOff).length;
    if (offCount == 0) onlyOff = false;
    if (onlyOff) rows.retainWhere(isOff);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: LayoutBuilder(
            builder: (context, box) {
              final search = SizedBox(
                height: 40,
                child: TextField(
                  key: const ValueKey('invoice-search'),
                  onChanged: (v) => setState(() => query = v),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Buscar compra',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              );
              final narrow = box.maxWidth < 640;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Compras (${inv.transactions.length})',
                          style: context.text.titleMedium,
                        ),
                      ),
                      if (!narrow) ...[
                        SizedBox(width: 260, child: search),
                        const SizedBox(width: 8),
                      ],
                      FilterChip(
                        key: const ValueKey('invoice-by-category'),
                        label: const Text('Por categoria'),
                        selected: byCategory,
                        onSelected: (v) => setState(() => byCategory = v),
                      ),
                    ],
                  ),
                  if (narrow) ...[const SizedBox(height: 8), search],
                ],
              );
            },
          ),
        ),
        if (roots.length > 1 && total.isPositive)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _CategoryBar(
              parts: [
                for (final r in roots)
                  if (subtotal(byRoot[r]!).isPositive)
                    (
                      label: e.categoryLabel(r.isEmpty ? null : r),
                      value: subtotal(byRoot[r]!),
                      color: byRoot[r]!.first.color,
                      selected: categoryFilter == null || categoryFilter == r,
                    ),
              ],
            ),
          ),
        if (roots.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: const Text('Todas'),
                    selected: categoryFilter == null,
                    onSelected: (_) => setState(() => categoryFilter = null),
                  ),
                ),
                for (final r in roots)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('invoice-cat-$r'),
                      avatar: CircleAvatar(
                        radius: 5,
                        backgroundColor: byRoot[r]!.first.color,
                      ),
                      label: Text(
                        '${e.categoryLabel(r.isEmpty ? null : r)} · '
                        '${subtotal(byRoot[r]!).format()} · '
                        '${pct(subtotal(byRoot[r]!))}',
                      ),
                      selected: categoryFilter == r,
                      onSelected: (_) => setState(
                        () => categoryFilter = categoryFilter == r ? null : r,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        if (offCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Container(
              key: const ValueKey('invoice-split-off-banner'),
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              decoration: BoxDecoration(
                color: context.fin.negative.withValues(alpha: 0.10),
                border: Border.all(
                  color: context.fin.negative.withValues(alpha: 0.5),
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline, color: context.fin.negative),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      offCount == 1
                          ? '1 compra com a divisão fora de 100%. Ela fica em '
                                'vermelho e só é gravada quando somar 100%: '
                                'ajuste os % ou toque na coluna Grupo para '
                                'corrigir.'
                          : '$offCount compras com a divisão fora de 100%. '
                                'Elas ficam em vermelho e só são gravadas '
                                'quando somarem 100%: ajuste os % ou toque '
                                'na coluna Grupo para corrigir.',
                      style: context.text.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    key: const ValueKey('invoice-only-off'),
                    label: const Text('Só estas'),
                    selected: onlyOff,
                    onSelected: (v) => setState(() => onlyOff = v),
                  ),
                ],
              ),
            ),
          ),
        if (inv.transactions.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Nenhuma compra nesta fatura.'),
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              final pad = box.maxWidth < 640 ? 8.0 : 16.0;
              final width = box.maxWidth - 2 * pad - 2;
              final List<(String?, List<_Row>)> groups = byCategory
                  ? [
                      for (final r in roots)
                        if (rows.any((x) => x.root == r))
                          (r, rows.where((x) => x.root == r).toList()),
                    ]
                  : [(null, rows)];
              final compact = width < 640;
              final layout = compact ? null : _Layout.of(width, cols, _people);
              _lastLayout = layout;
              var index = 0;
              final body = <Widget>[];
              for (final (root, list) in groups) {
                if (root != null) {
                  body.add(
                    _GroupHeader(
                      label: e.categoryLabel(root.isEmpty ? null : root),
                      color: list.first.color,
                      count: list.length,
                      total: subtotal(list),
                      share: pct(subtotal(list)),
                    ),
                  );
                }
                for (final r in list) {
                  body.add(
                    compact
                        ? _CompactRow(
                            row: r,
                            index: index++,
                            share: pct(r.signed),
                          )
                        : _GridRow(
                            row: r,
                            index: index++,
                            layout: layout!,
                            share: pct(r.signed),
                          ),
                  );
                }
              }
              if (rows.isEmpty) {
                body.add(
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Nenhuma compra encontrada.'),
                  ),
                );
              }
              body.add(
                _Footer(
                  personTotals: {
                    for (final id in _people.keys)
                      id: rows.fold(0, (a, r) => a + _personAmount(r.tx, id)),
                  },
                  layout: layout,
                  count: rows.length,
                  total: subtotal(rows),
                  future: rows.map((r) => r.future).sum(),
                  share: pct(subtotal(rows)),
                ),
              );
              final content = Column(children: body);
              return Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: GridPanel(
                  child: compact
                      ? content
                      : Scrollbar(
                          controller: _hScroll,
                          child: SingleChildScrollView(
                            controller: _hScroll,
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
                                    onResize: _onResize,
                                    onResizeEnd: _saveCols,
                                    onConfigure: _configureCols,
                                  ),
                                  content,
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// Larguras finais das colunas: a sobra vai para Descrição; se faltar
/// espaço, as colunas de texto encolhem até o mínimo e depois a grade
/// rola na horizontal.
class _Layout {
  final List<(ICol, double)> cells;
  final double totalWidth;
  const _Layout(this.cells, this.totalWidth);

  static const stripeW = GridLayout.stripeW;
  static const actionW = 44.0;

  /// A sobra vai para Descrição; faltando espaço, as colunas de texto
  /// encolhem até o mínimo e depois a grade rola na horizontal. "Grupo" e
  /// as pessoas só aparecem com grupos que eu gerencio ([people]).
  factory _Layout.of(
    double width,
    InvoiceColumnsConfig cfg,
    Map<String, String> people,
  ) {
    final cols = [
      for (final (c, st) in cfg.available(people))
        if (st.visible && (people.isNotEmpty || c.base != InvoiceColumn.split))
          (c, st.width),
    ];
    if (cols.isEmpty) {
      cols.add((
        const ICol.base(InvoiceColumn.description),
        InvoiceColumn.description.width,
      ));
    }
    var sum = stripeW + actionW;
    var slack = 0.0;
    for (final (c, w) in cols) {
      sum += w;
      if (c.flexible) slack += w - c.minWidth;
    }
    const desc = ICol.base(InvoiceColumn.description);
    final grow = cols.any((x) => x.$1 == desc) ? desc : cols.last.$1;
    final extra = width > sum ? width - sum : 0.0;
    final deficit = width < sum ? sum - width : 0.0;
    final shrink = slack <= 0 ? 0.0 : (deficit / slack).clamp(0.0, 1.0);
    double sized(ICol c, double w) {
      if (c == grow && extra > 0) return w + extra;
      if (!c.flexible) return w;
      return w - (w - c.minWidth) * shrink;
    }

    return _Layout([
      for (final (c, w) in cols) (c, sized(c, w)),
    ], sum + extra - slack * shrink);
  }
}

class _Header extends StatelessWidget {
  final _Layout layout;
  final ICol sort;
  final bool ascending;
  final ValueChanged<ICol> onSort;
  final void Function(ICol column, double delta) onResize;
  final VoidCallback onResizeEnd;
  final VoidCallback onConfigure;
  const _Header({
    required this.layout,
    required this.sort,
    required this.ascending,
    required this.onSort,
    required this.onResize,
    required this.onResizeEnd,
    required this.onConfigure,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    Widget cell(ICol c) {
      final active = c == sort;
      final label = InkWell(
        key: ValueKey('invoice-sort-${c.id}'),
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
      final tip = c.tooltip == null
          ? label
          : Tooltip(message: c.tooltip!, child: label);
      return Stack(
        children: [
          Positioned.fill(child: tip),
          // Alça para ajustar a largura (borda direita).
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: 9,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              child: GestureDetector(
                key: ValueKey('invoice-resize-${c.id}'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) => onResize(c, d.delta.dx),
                onHorizontalDragEnd: (_) => onResizeEnd(),
                child: Center(
                  child: Container(
                    width: 1,
                    height: 16,
                    color: p.headerText.withValues(alpha: 0.25),
                  ),
                ),
              ),
            ),
          ),
        ],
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
          SizedBox(
            width: _Layout.actionW,
            child: IconButton(
              key: const ValueKey('invoice-columns'),
              tooltip: 'Colunas: largura, ordem e quais exibir',
              iconSize: 17,
              color: p.headerText,
              icon: const Icon(Icons.view_column_outlined),
              onPressed: onConfigure,
            ),
          ),
        ],
      ),
    );
  }
}

/// Folha para escolher, ordenar e dimensionar as colunas da fatura,
/// inclusive uma coluna para cada pessoa dos grupos compartilhados.
class InvoiceColumnsSheet extends StatefulWidget {
  final InvoiceColumnsConfig initial;
  final Map<String, String> people;
  const InvoiceColumnsSheet({
    super.key,
    required this.initial,
    this.people = const {},
  });

  @override
  State<InvoiceColumnsSheet> createState() => _InvoiceColumnsSheetState();
}

class _InvoiceColumnsSheetState extends State<InvoiceColumnsSheet> {
  late InvoiceColumnsConfig base = widget.initial.withPeople(widget.people);

  /// Colunas disponíveis agora, na ordem da folha.
  late List<(ICol, InvoiceColSetting)> cols = _available(base);

  List<(ICol, InvoiceColSetting)> _available(InvoiceColumnsConfig c) => [
    for (final x in c.available(widget.people))
      if (widget.people.isNotEmpty || x.$1.base != InvoiceColumn.split) x,
  ];

  void _update(ICol c, InvoiceColSetting Function(InvoiceColSetting) f) =>
      setState(() {
        cols = [for (final x in cols) x.$1 == c ? (x.$1, f(x.$2)) : x];
      });

  void _visible(ICol c, bool v) {
    final fixed = cols.where((x) => x.$1.base != null && x.$2.visible);
    if (!v && c.base != null && fixed.length <= 1) return;
    _update(c, (s) => s.copyWith(visible: v));
  }

  InvoiceColumnsConfig get _result =>
      base.merged([for (final (_, st) in cols) st]);

  @override
  Widget build(BuildContext context) {
    final hasPeople = widget.people.isNotEmpty;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Colunas da fatura', style: context.text.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Marque as colunas que quer ver, arraste para mudar a ordem e '
              'ajuste a largura. Na grade, você também pode arrastar a borda '
              'do cabeçalho. Vale para todas as faturas.'
              '${hasPeople ? ' Cada pessoa do grupo tem a própria coluna, '
                        'com o % (editável na grade) e o valor.' : ''}',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                itemCount: cols.length,
                onReorderItem: (a, b) => setState(() {
                  final list = [...cols];
                  final item = list.removeAt(a);
                  list.insert(b.clamp(0, list.length), item);
                  cols = list;
                }),
                itemBuilder: (context, i) {
                  final (c, s) = cols[i];
                  return Row(
                    key: ValueKey('invoice-col-${c.id}'),
                    children: [
                      ReorderableDragStartListener(
                        index: i,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.drag_indicator),
                        ),
                      ),
                      Checkbox(
                        key: ValueKey('invoice-col-visible-${c.id}'),
                        value: s.visible,
                        onChanged: (v) => _visible(c, v ?? false),
                      ),
                      if (c.person != null) ...[
                        Icon(
                          Icons.person_outline,
                          size: 16,
                          color: context.colors.primary,
                        ),
                        const SizedBox(width: 4),
                      ],
                      SizedBox(
                        width: c.person != null ? 90 : 110,
                        child: Text(c.label, overflow: TextOverflow.ellipsis),
                      ),
                      Expanded(
                        child: Slider(
                          value: s.width.clamp(
                            c.minWidth,
                            InvoiceColumnsConfig.maxWidth,
                          ),
                          min: c.minWidth,
                          max: InvoiceColumnsConfig.maxWidth,
                          onChanged: s.visible
                              ? (v) => _update(c, (x) => x.copyWith(width: v))
                              : null,
                        ),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '${s.width.round()}',
                          textAlign: TextAlign.right,
                          style: context.text.labelSmall,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    base = InvoiceColumnsConfig.standard.withPeople(
                      widget.people,
                    );
                    cols = _available(base);
                  }),
                  child: const Text('Restaurar padrão'),
                ),
                const Spacer(),
                FilledButton(
                  key: const ValueKey('invoice-columns-save'),
                  onPressed: () => Navigator.pop(context, _result),
                  child: const Text('Aplicar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Rótulo e cor do tipo da compra (à vista, parcela, recorrente...).
(String, Color) purchaseKind(BuildContext context, FinTransaction t) {
  final p = GridPalette.of(context);
  if (t.type == TransactionType.income) {
    return ('Estorno', context.fin.positive);
  }
  if (t.isVirtual) return ('Prevista', context.fin.warning);
  if (t.isInstallment) return ('Parcela ${t.installmentLabel}', p.neon2);
  if (t.isRecurring) return ('Recorrente', p.neon);
  return ('À vista', context.fin.subtle);
}

Widget _money(BuildContext context, FinTransaction t, {bool bold = true}) {
  final credit = t.type == TransactionType.income;
  return MoneyText(
    credit ? t.amount : -t.amount,
    showPlus: credit,
    color: credit ? context.fin.positive : null,
    style: context.text.bodyMedium?.copyWith(
      fontWeight: bold ? FontWeight.w700 : null,
    ),
  );
}

class _GridRow extends StatelessWidget {
  final _Row row;
  final int index;
  final _Layout layout;
  final String share;
  const _GridRow({
    required this.row,
    required this.index,
    required this.layout,
    required this.share,
  });

  @override
  Widget build(BuildContext context) {
    final fc = context.read<FinanceController>();
    final tx = row.tx;
    final p = GridPalette.of(context);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final tab = context.text.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w600,
    );
    final key = '${tx.id}-${tx.date.toIso8601String()}';
    Future<void> save(FinTransaction t) => saveTxInline(context, fc, t);
    final (kind, kindColor) = purchaseKind(context, tx);
    final credit = tx.type == TransactionType.income;
    final cat = fc.data.categoryById[tx.categoryId];

    final sc = watchShared(context);
    final shared = sharedOfPurchase(sc, tx);
    // Compra de cartão de grupo ainda não gravada como despesa (prevista/fatura
    // não paga): mostra a divisão projetada pela categoria do grupo.
    final planned = shared == null ? plannedSplitOfPurchase(sc, tx) : null;
    Widget person(String userId) {
      if (shared case (final g, final e)
          when g.splitIds.contains(userId) ||
              e.allocations.any((a) => a.userId == userId)) {
        return PersonSplitCell(group: g, expense: e, userId: userId);
      }
      if (planned case (final g, final allocs)
          when g.splitIds.contains(userId)) {
        final amt =
            allocs.where((a) => a.userId == userId).firstOrNull?.amount ?? 0;
        if (amt > 0) {
          return GridCell(
            right: true,
            child: Tooltip(
              message:
                  'Divisão prevista pela categoria do grupo. Entra no grupo '
                  'quando a fatura for paga.',
              child: Text(
                Money(amt).format(),
                key: ValueKey('invoice-planned-${tx.id}-$userId'),
                style: tab?.copyWith(
                  fontStyle: FontStyle.italic,
                  color: context.fin.subtle,
                ),
              ),
            ),
          );
        }
      }
      return GridCell(right: true, child: Text('—', style: subtle));
    }

    Widget cell(ICol col) => col.person != null
        ? person(col.person!)
        : switch (col.base!) {
            InvoiceColumn.date => InlinePickerCell(
              key: ValueKey('invoice-edit-date-$key'),
              tooltip: 'Alterar data da compra',
              onPick: (_) => pickTxDate(context, fc, tx),
              display: Text(Dates.format(tx.date), style: tab),
            ),
            InvoiceColumn.category => InlinePickerCell(
              key: ValueKey('invoice-edit-category-$key'),
              tooltip: 'Alterar categoria',
              onPick: (cell) => pickTxCategory(cell, fc, tx, onlyRoots: true),
              display: Row(
                children: [
                  GlowDot(row.color),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      row.category,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
            InvoiceColumn.subcategory =>
              cat == null
                  ? GridCell(child: Text('—', style: subtle))
                  : InlinePickerCell(
                      key: ValueKey('invoice-edit-subcategory-$key'),
                      tooltip: 'Alterar subcategoria',
                      onPick: (cell) => pickTxSubcategory(cell, fc, tx),
                      display: Text(
                        row.sub.isEmpty ? '—' : row.sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: row.sub.isEmpty
                            ? subtle
                            : context.text.bodyMedium,
                      ),
                    ),
            InvoiceColumn.description => InlineTextCell(
              key: ValueKey('invoice-edit-description-$key'),
              value: tx.description,
              hint: 'Descrição',
              validate: (v) => v.isEmpty ? 'Informe uma descrição' : null,
              onSubmit: (v) => save(tx.copyWith(description: v)),
              display: Text(
                tx.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            InvoiceColumn.kind => GridCell(
              child: NeonStatus(label: kind, color: kindColor, done: false),
            ),
            InvoiceColumn.notes => InlineTextCell(
              key: ValueKey('invoice-edit-notes-$key'),
              value: tx.notes,
              hint: 'Observações',
              onSubmit: (v) => save(tx.copyWith(notes: v)),
              display: Text(
                tx.notes.trim().isEmpty ? '—' : tx.notes.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tx.notes.trim().isEmpty
                    ? subtle
                    : context.text.bodySmall?.copyWith(
                        fontStyle: FontStyle.italic,
                      ),
              ),
            ),
            InvoiceColumn.future => GridCell(
              right: true,
              child: row.future.isPositive
                  ? Tooltip(
                      message:
                          'Faltam ${(tx.installmentCount ?? 0) - (tx.installmentNumber ?? 0)} parcelas',
                      child: MoneyText(row.future, style: subtle),
                    )
                  : Text('—', style: subtle),
            ),
            InvoiceColumn.amount => InlineTextCell(
              key: ValueKey('invoice-edit-amount-$key'),
              value: tx.amount.formatPlain(),
              right: true,
              hint: '0,00',
              background: p.valueBg,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validate: validateInlineAmount,
              onSubmit: (v) => save(tx.copyWith(amount: Money.tryEval(v))),
              display: _money(context, tx),
            ),
            InvoiceColumn.split => InvoiceSplitCell(tx: tx, groupOnly: true),
            InvoiceColumn.share => GridCell(
              right: true,
              child: Text(
                credit ? '—' : share,
                style: subtle?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          };

    return ValueListenableBuilder(
      valueListenable: splitDrafts,
      builder: (context, drafts, _) {
        final off =
            shared != null &&
            splitImbalance(drafts, shared.$1, shared.$2) != null;
        return GridRowShell(
          key: ValueKey('invoice-row-${tx.id}'),
          tint: off ? context.fin.negative : null,
          accent: off
              ? context.fin.negative
              : credit
              ? context.fin.positive
              : row.color,
          zebra: index.isOdd,
          height: GridLayout.rowH,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (c, w) in layout.cells)
                SizedBox(width: w, child: cell(c)),
              SizedBox(
                width: _Layout.actionW,
                child: Center(child: InvoicePurchaseMenu(tx: tx)),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Linha de duas linhas para o celular: tocar abre os detalhes.
class _CompactRow extends StatelessWidget {
  final _Row row;
  final int index;
  final String share;
  const _CompactRow({
    required this.row,
    required this.index,
    required this.share,
  });

  @override
  Widget build(BuildContext context) {
    final tx = row.tx;
    final (kind, kindColor) = purchaseKind(context, tx);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final credit = tx.type == TransactionType.income;
    final shared = sharedOfPurchase(watchShared(context), tx);
    final off =
        shared != null &&
        splitImbalance(splitDrafts.value, shared.$1, shared.$2) != null;
    return GridRowShell(
      tint: off ? context.fin.negative : null,
      accent: off
          ? context.fin.negative
          : credit
          ? context.fin.positive
          : row.color,
      zebra: index.isOdd,
      onTap: () => push(context, TransactionDetailsScreen(tx: tx)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tx.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      GlowDot(row.color),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          [
                            Dates.formatShort(tx.date),
                            row.sub.isEmpty
                                ? row.category
                                : '${row.category} › ${row.sub}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: subtle,
                        ),
                      ),
                    ],
                  ),
                  if (shared case (final g, final e))
                    Text(
                      'Dividida: ${splitLabel(g, e)}',
                      key: ValueKey('invoice-compact-split-${tx.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subtle?.copyWith(color: context.colors.primary),
                    ),
                  if (shared == null)
                    if (plannedSplitOfPurchase(watchShared(context), tx) case (
                      final g,
                      final _,
                    ))
                      Text(
                        'Divisão prevista · ${g.name}',
                        key: ValueKey('invoice-compact-planned-${tx.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: subtle?.copyWith(fontStyle: FontStyle.italic),
                      ),
                  if (tx.notes.trim().isNotEmpty)
                    Text(
                      tx.notes.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subtle?.copyWith(fontStyle: FontStyle.italic),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _money(context, tx),
                const SizedBox(height: 3),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!credit) ...[
                      Text(share, style: subtle),
                      const SizedBox(width: 6),
                    ],
                    NeonStatus(label: kind, color: kindColor),
                  ],
                ),
              ],
            ),
            InvoicePurchaseMenu(tx: tx),
          ],
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  final String label;
  final Color color;
  final int count;
  final Money total;
  final String share;
  const _GroupHeader({
    required this.label,
    required this.color,
    required this.count,
    required this.total,
    required this.share,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border(bottom: BorderSide(color: p.line, width: 0.6)),
      ),
      child: Row(
        children: [
          GlowDot(color),
          const SizedBox(width: 8),
          Text(
            label,
            style: context.text.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count ${count == 1 ? 'compra' : 'compras'} · $share',
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
          const Spacer(),
          MoneyText(
            -total,
            style: context.text.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 40),
        ],
      ),
    );
  }
}

/// Rodapé com o total das compras exibidas (com filtro/busca aplicados).
class _Footer extends StatelessWidget {
  final Map<String, int> personTotals;
  final _Layout? layout;
  final int count;
  final Money total;
  final Money future;
  final String share;
  const _Footer({
    required this.personTotals,
    required this.layout,
    required this.count,
    required this.total,
    required this.future,
    required this.share,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w800,
      color: p.neon,
    );
    final label = Text(
      'Total · $count ${count == 1 ? 'compra' : 'compras'}',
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
        key: const ValueKey('invoice-footer'),
        decoration: decoration,
        padding: const EdgeInsets.fromLTRB(13, 10, 48, 10),
        child: Row(
          children: [
            Expanded(child: label),
            MoneyText(-total, style: strong),
          ],
        ),
      );
    }
    final first = l.cells.first.$1;
    Widget cell2(InvoiceColumn c) => switch (c) {
      InvoiceColumn.future => GridCell(
        right: true,
        child: future.isPositive
            ? MoneyText(future, style: context.text.bodySmall)
            : const SizedBox.shrink(),
      ),
      InvoiceColumn.amount => GridCell(
        right: true,
        background: p.valueBg,
        child: MoneyText(-total, style: strong),
      ),
      InvoiceColumn.share => GridCell(
        right: true,
        child: Text(share, style: context.text.bodySmall),
      ),
      _ => const SizedBox.shrink(),
    };
    Widget cell(ICol col) {
      if (col == first) return GridCell(child: label);
      if (col.person case final u?) {
        final v = personTotals[u] ?? 0;
        return GridCell(
          right: true,
          child: v == 0
              ? const SizedBox.shrink()
              : Text(
                  Money(v).format(),
                  key: ValueKey('invoice-footer-person-$u'),
                  style: context.text.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
        );
      }
      return cell2(col.base!);
    }

    return Container(
      key: const ValueKey('invoice-footer'),
      height: 40,
      decoration: decoration,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: _Layout.stripeW),
          for (final (c, w) in l.cells)
            SizedBox(
              width: w,
              child: c == first
                  ? OverflowBox(
                      alignment: Alignment.centerLeft,
                      maxWidth: 260,
                      child: cell(c),
                    )
                  : cell(c),
            ),
          const SizedBox(width: _Layout.actionW),
        ],
      ),
    );
  }
}

/// Barra horizontal com a fatia de cada categoria no total da fatura.
class _CategoryBar extends StatelessWidget {
  final List<({String label, Money value, Color color, bool selected})> parts;
  const _CategoryBar({required this.parts});

  @override
  Widget build(BuildContext context) {
    if (parts.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 10,
        child: Row(
          children: [
            for (final (i, part) in parts.indexed)
              Expanded(
                flex: part.value.cents,
                child: Tooltip(
                  message: '${part.label} · ${part.value.format()}',
                  child: Container(
                    margin: EdgeInsets.only(left: i == 0 ? 0 : 1.5),
                    color: part.color.withValues(
                      alpha: part.selected ? 0.9 : 0.25,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Ponto luminoso com a cor da categoria ou do cartão.
class GlowDot extends StatelessWidget {
  final Color color;
  const GlowDot(this.color, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      boxShadow: [
        BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 5),
      ],
    ),
  );
}

/// Ações de uma compra da fatura: detalhes, editar, parcelar / editar
/// parcelamento, tornar recorrente / editar recorrência e excluir.
class InvoicePurchaseMenu extends StatelessWidget {
  final FinTransaction tx;
  const InvoicePurchaseMenu({super.key, required this.tx});

  @override
  Widget build(BuildContext context) {
    final fc = context.read<FinanceController>();
    final t = tx;
    final rule = fc.data.ruleById[t.recurringId];
    final group = fc.data.groupById[t.installmentGroupId];
    final plain = TransactionFormScreen.canConvert(t);
    final expense = t.type == TransactionType.expense;
    final sc = watchShared(context);
    final shared = sharedOfPurchase(sc, t);
    final canShare = canSharePurchase(sc, t);
    return PopupMenuButton<String>(
      key: ValueKey('purchase-menu-${t.id}'),
      tooltip: 'Ações da compra',
      icon: const Icon(Icons.more_vert, size: 20),
      onSelected: (v) async {
        switch (v) {
          case 'open':
            push(context, TransactionDetailsScreen(tx: t));
          case 'shared-split':
            if (shared case (final g, final e)) {
              await adjustSharedSplit(context, g, e);
            }
          case 'shared-open':
            if (shared case (_, final e)) {
              push(context, SharedExpenseScreen(expenseId: e.id));
            }
          case 'share':
            await showShareDialog(context, tx: t);
          case 'edit':
            push(context, TransactionFormScreen(tx: t));
          case 'split':
            push(
              context,
              TransactionFormScreen(tx: t, initialInstallment: true),
            );
          case 'group':
            push(context, InstallmentEditScreen(groupId: group!.id));
          case 'recurring':
            push(context, TransactionFormScreen(tx: t, initialRecurring: true));
          case 'rule':
            push(context, RecurringFormScreen(rule: rule));
          case 'delete':
            final ok = await confirmDialog(
              context,
              title: t.isVirtual ? 'Pular ocorrência?' : 'Excluir compra?',
              message: t.isVirtual
                  ? [
                      'Esta cobrança prevista sai da fatura. A recorrência continua ativa.',
                      if (shared case (final g, final e)) skipSharedNote(g, e),
                    ].join('\n\n')
                  : t.isInstallment
                  ? 'Somente esta parcela será excluída. Para mudar o parcelamento use “Editar parcelamento”.'
                  : 'Esta ação não pode ser desfeita.',
              confirm: t.isVirtual ? 'Pular' : 'Excluir',
              destructive: true,
            );
            if (ok && context.mounted) {
              await runAction(
                context,
                () => fc.deleteTransaction(t),
                success: t.isVirtual ? 'Ocorrência pulada' : 'Compra excluída',
              );
            }
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'open',
          child: _MenuRow(Icons.open_in_new, 'Ver detalhes'),
        ),
        if (shared != null && shared.$1.myRole.canManage)
          const PopupMenuItem(
            key: ValueKey('purchase-shared-split'),
            value: 'shared-split',
            child: _MenuRow(Icons.tune, 'Ajustar divisão (%)'),
          ),
        if (shared != null)
          const PopupMenuItem(
            value: 'shared-open',
            child: _MenuRow(Icons.group_outlined, 'Ver despesa compartilhada'),
          ),
        if (canShare)
          const PopupMenuItem(
            key: ValueKey('purchase-share'),
            value: 'share',
            child: _MenuRow(Icons.group_add_outlined, 'Compartilhar'),
          ),
        PopupMenuItem(
          value: 'edit',
          child: _MenuRow(
            Icons.edit_outlined,
            t.isVirtual ? 'Editar esta cobrança' : 'Editar compra',
          ),
        ),
        if (group != null)
          const PopupMenuItem(
            value: 'group',
            child: _MenuRow(Icons.view_week_outlined, 'Editar parcelamento'),
          )
        else if (plain && expense)
          const PopupMenuItem(
            value: 'split',
            child: _MenuRow(Icons.view_week_outlined, 'Parcelar'),
          ),
        if (rule != null)
          const PopupMenuItem(
            value: 'rule',
            child: _MenuRow(Icons.autorenew, 'Editar recorrência'),
          )
        else if (plain)
          const PopupMenuItem(
            value: 'recurring',
            child: _MenuRow(Icons.autorenew, 'Tornar recorrente'),
          ),
        PopupMenuItem(
          value: 'delete',
          child: _MenuRow(
            Icons.delete_outline,
            t.isVirtual ? 'Pular esta cobrança' : 'Excluir',
          ),
        ),
      ],
    );
  }
}

class _MenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  const _MenuRow(this.icon, this.label);
  @override
  Widget build(BuildContext context) => Row(
    children: [Icon(icon, size: 18), const SizedBox(width: 12), Text(label)],
  );
}
