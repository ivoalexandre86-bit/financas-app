import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/engine/other_entries_engine.dart';
import '../../../domain/engine/shared_engine.dart';
import '../shared/invoice_split.dart'
    show InvoiceSplitCell, hasOwnSharedExpenses;
import '../shared/shared_widgets.dart' show watchShared;
import '../../../domain/models/entities.dart';
import '../../../domain/models/other_entry.dart';
import '../../../state/shared_controller.dart';
import '../shared/shared_budget_dialog.dart';
import '../shared/shared_expense_screen.dart';
import '../shared/shared_screen.dart' show SharedGroupsScreen, newSharedExpense;
import '../shared/split_inline.dart' show SplitSummaries;
import '../simulations/other_entries.dart';
import '../simulations/other_shared.dart';
import '../simulations/other_sheet.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../import/expense_import_screen.dart';
import '../../widgets/active_filter.dart';
import '../../widgets/category_icons.dart';
import '../../widgets/account_scope.dart';
import '../../widgets/common.dart';
import '../../widgets/entry_origin.dart';
import '../../widgets/filters_panel.dart';
import '../../widgets/header_actions.dart';
import '../../widgets/invoice_tile.dart';
import '../../widgets/kpi_tiles.dart';
import '../../widgets/remembered_filters.dart';
import '../../widgets/settle_dialog.dart';
import '../../widgets/tx_grid.dart';
import '../../widgets/tx_inline_edit.dart';
import '../cards/invoice_details_screen.dart';
import 'transaction_details_screen.dart';
import 'transaction_form_screen.dart';

/// Filtros da lista de transações. Cada conjunto vazio = sem filtro; com
/// vários valores, vale qualquer um deles.
class TxListFilter {
  final Set<TransactionType> types;
  final Set<TransactionStatus> statuses;
  final Set<String> locations; // 'a:id' | 'c:id'
  final Set<String> categoryIds;
  final Set<String> projectIds;
  final Set<String> tags;

  /// Quem usou: nomes dos dependentes e/ou [FinanceData.holderTitular].
  final Set<String> holders;

  /// Mostra lançamentos de cartão inativo e lista contas/cartões inativos
  /// no filtro "Conta ou cartão" (histórico). Padrão: ocultos.
  final bool showInactive;
  const TxListFilter({
    this.types = const {},
    this.statuses = const {},
    this.locations = const {},
    this.categoryIds = const {},
    this.projectIds = const {},
    this.tags = const {},
    this.holders = const {},
    this.showInactive = false,
  });
  int get count =>
      (showInactive ? 1 : 0) +
      [
        types,
        statuses,
        locations,
        categoryIds,
        projectIds,
        tags,
        holders,
      ].where((s) => s.isNotEmpty).length;

  TxListFilter copyWith({
    Set<TransactionType>? types,
    Set<TransactionStatus>? statuses,
    Set<String>? locations,
    Set<String>? categoryIds,
    Set<String>? projectIds,
    Set<String>? tags,
    Set<String>? holders,
    bool? showInactive,
  }) => TxListFilter(
    types: types ?? this.types,
    statuses: statuses ?? this.statuses,
    locations: locations ?? this.locations,
    categoryIds: categoryIds ?? this.categoryIds,
    projectIds: projectIds ?? this.projectIds,
    tags: tags ?? this.tags,
    holders: holders ?? this.holders,
    showInactive: showInactive ?? this.showInactive,
  );

  TxListFilter withoutTypes() => copyWith(types: const {});
  TxListFilter withoutStatuses() => copyWith(statuses: const {});
  TxListFilter withoutLocation() => copyWith(locations: const {});
  TxListFilter withoutCategory() => copyWith(categoryIds: const {});
  TxListFilter withoutProject() => copyWith(projectIds: const {});
  TxListFilter withoutTag() => copyWith(tags: const {});
  TxListFilter withoutHolder() => copyWith(holders: const {});
}

/// Opções do filtro "Quem usou": o titular e os nomes dos dependentes de
/// todas as contas e cartões (o mesmo nome em vários junta tudo).
List<String> holderNames(FinanceData d) {
  final names = <String>{
    for (final a in d.accounts) ...a.dependents.map((x) => x.name),
    for (final c in d.cards) ...c.dependents.map((x) => x.name),
  }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return [FinanceData.holderTitular, ...names];
}

/// Nome da conta ('a:id') ou do cartão ('c:id') de um filtro.
String locationName(FinanceData d, String loc) {
  final id = loc.substring(2);
  return (loc.startsWith('a:')
          ? d.accountById[id]?.name
          : d.cardById[id]?.name) ??
      '?';
}

String locationFilterLabel(FinanceData d, String loc) =>
    '${loc.startsWith('a:') ? 'Conta' : 'Cartão'}: ${locationName(d, loc)}';

const _openStatuses = {TransactionStatus.planned, TransactionStatus.pending};

bool _isOpenFilter(Set<TransactionStatus> statuses) =>
    statuses.length == _openStatuses.length &&
    statuses.containsAll(_openStatuses);

bool _isDoneFilter(Set<TransactionStatus> statuses) =>
    statuses.length == 1 && statuses.contains(TransactionStatus.completed);

enum _TxView {
  statement('Extrato visual', Icons.receipt_long_outlined),
  grid('Tabela detalhada', Icons.table_rows_outlined),
  cards('Cartões', Icons.view_agenda_outlined);

  final String label;
  final IconData icon;
  const _TxView(this.label, this.icon);
}

typedef _TxFilters = ({
  TxListFilter details,
  Set<EntryOrigin> origins,
  String? category,
});

class TransactionsScreen extends StatefulWidget {
  final ValueNotifier<Set<EntryOrigin>?>? originRequest;

  /// Dentro da tela unificada de lançamentos: sem barra de título; busca,
  /// filtros e modo de exibição vão para a linha do mês.
  final bool embedded;

  const TransactionsScreen({
    super.key,
    this.originRequest,
    this.embedded = false,
  });
  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen>
    with RememberedFilters {
  YearMonth month = YearMonth.now();
  bool allPeriods = false;
  bool showForecast = true;
  bool searching = false;
  String query = '';
  TxListFilter filter = const TxListFilter();
  Set<EntryOrigin> origins = const {};
  String? quickCategory;
  _TxView view = _TxView.statement;
  bool summaryOpen = false;
  String summaryGroup = 'person';
  final _closedSummaryGroups = <String>{};
  final searchCtrl = TextEditingController();
  final _filterFocus = FocusNode(debugLabel: 'Filtros de movimentações');

  static const _TxFilters _defaultFilters = (
    details: TxListFilter(),
    origins: {},
    category: null,
  );

  void _applyFilters(_TxFilters value) => setFilters(() {
    filter = value.details;
    origins = value.origins;
    quickCategory = value.category;
  });

  /// Fatura selecionada com clique simples (desktop).
  String? selectedInvoice;

  /// Modo de seleção para dar baixa (ou estornar) em lote.
  bool selecting = false;
  final Set<String> picked = {};

  static String _pickKey(_Entry it) => switch (it) {
    _TxEntry(:final other?) => 'o:${other.sharedId ?? other.entry.id}',
    _TxEntry(:final tx) => 't:${tx.id}|${tx.date.toIso8601String()}',
    _InvoiceEntry it => 'i:${it.key}',
    _CardGroupEntry it => 'g:${it.key}',
  };

  /// Pode entrar na seleção: título em conta (aberto ou baixado) ou fatura.
  static bool _pickable(_Entry it) => switch (it) {
    _CardGroupEntry() => false,
    _TxEntry(other: final _OtherDetail _) => false,
    _TxEntry(:final tx) =>
      FinanceController.canSettle(tx) || FinanceController.canUnsettle(tx),
    _InvoiceEntry(:final invoice) => !invoice.isCredit && !invoice.isEmpty,
  };

  void _toggleSelecting() => setState(() {
    selecting = !selecting;
    picked.clear();
  });

  void _togglePick(_Entry it) => setState(() {
    final k = _pickKey(it);
    if (!picked.remove(k)) picked.add(k);
  });

  /// Envolve a linha/cartão com a caixa de seleção; no modo de seleção o
  /// toque na linha marca/desmarca em vez de abrir ou editar.
  Widget _selectable(_Entry it, Widget child, {double? height}) {
    if (!selecting) return child;
    final can = _pickable(it);
    final on = picked.contains(_pickKey(it));
    final box = SizedBox(
      width: _checkW,
      height: height,
      child: Center(
        child: can
            ? Checkbox(
                key: ValueKey('pick-${_pickKey(it)}'),
                value: on,
                onChanged: (_) => _togglePick(it),
              )
            : const SizedBox.shrink(),
      ),
    );
    return Row(
      children: [
        box,
        Expanded(
          child: Stack(
            children: [
              child,
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: can ? () => _togglePick(it) : null),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static const _checkW = 40.0;

  /// Caixa do cabeçalho: marca/desmarca todas as linhas selecionáveis.
  Widget _selectAllBox(List<_Entry> items) {
    final all = [
      for (final it in items)
        if (_pickable(it)) _pickKey(it),
    ];
    final n = all.where(picked.contains).length;
    return SizedBox(
      width: _checkW,
      child: Checkbox(
        key: const ValueKey('pick-all'),
        tristate: true,
        value: n == 0 ? false : (n == all.length ? true : null),
        onChanged: (_) => setState(() {
          if (n == all.length) {
            picked.clear();
          } else {
            picked.addAll(all);
          }
        }),
      ),
    );
  }

  /// Ordenação da grade (clique no cabeçalho da coluna).
  GridColumn sort = GridColumn.date;
  bool ascending = false;

  /// Colunas enquanto o usuário arrasta a borda de uma delas (salvas ao
  /// soltar).
  GridColumnsConfig? _draftColumns;
  GridLayout? _lastLayout;

  GridColumnsConfig _columns(FinanceController fc) =>
      _draftColumns ??
      GridColumnsConfig.fromJson(fc.data.settings.txGridColumns);

  @override
  String get filterKey => 'transactions';

  @override
  Map<String, Object?> filtersToJson() => {
    'month': month.key,
    'allPeriods': allPeriods,
    'forecast': showForecast,
    'types': FilterJson.enums(filter.types),
    'statuses': FilterJson.enums(filter.statuses),
    'location': FilterJson.ids(filter.locations),
    'category': FilterJson.ids(filter.categoryIds),
    'project': FilterJson.ids(filter.projectIds),
    'tag': FilterJson.ids(filter.tags),
    'holder': FilterJson.ids(filter.holders),
    'inactive': filter.showInactive,
    'origins': FilterJson.enums(origins),
    'quickCategory': quickCategory,
    'sort': sort.name,
    'asc': ascending,
    'view': view.name,
  };

  @override
  void restoreFilters(Map<String, Object?> j, FinanceController fc) {
    final d = fc.data;
    month = FilterJson.month(j['month']) ?? month;
    allPeriods = j['allPeriods'] as bool? ?? allPeriods;
    showForecast = j['forecast'] as bool? ?? showForecast;
    final savedTypes = FilterJson.enumSet(TransactionType.values, j['types']);
    final savedStatuses = FilterJson.enumSet(
      TransactionStatus.values,
      j['statuses'],
    );
    // Em versões anteriores, os atalhos e o painel eram salvos em campos
    // separados. A seleção explícita do painel tem precedência.
    filter = TxListFilter(
      types: savedTypes.isNotEmpty
          ? savedTypes
          : switch (j['quickType']) {
              'income' => const {TransactionType.income},
              'expense' => const {TransactionType.expense},
              _ => const {},
            },
      statuses: savedStatuses.isNotEmpty
          ? savedStatuses
          : switch (j['quickStatus']) {
              'pending' => _openStatuses,
              'completed' => const {TransactionStatus.completed},
              _ => const {},
            },
      locations: FilterJson.idsOrOne(j['location'], [
        for (final a in d.accounts) 'a:${a.id}',
        for (final c in d.cards) 'c:${c.id}',
      ]),
      categoryIds: FilterJson.idsOrOne(
        j['category'],
        d.categories.map((c) => c.id),
      ),
      projectIds: FilterJson.idsOrOne(
        j['project'],
        d.projects.map((p) => p.id),
      ),
      tags: FilterJson.idsOrOne(j['tag'], fc.allTags),
      holders: FilterJson.idsOrOne(j['holder'], holderNames(d)),
      showInactive: j['inactive'] as bool? ?? false,
    );
    origins = FilterJson.enumSet(EntryOrigin.values, j['origins']);
    quickCategory = j['quickCategory'] as String?;
    sort = FilterJson.enumOrNull(GridColumn.values, j['sort']) ?? sort;
    ascending = j['asc'] as bool? ?? ascending;
    view = FilterJson.enumOrNull(_TxView.values, j['view']) ?? view;
  }

  @override
  void initState() {
    super.initState();
    // Movimentações abre na tabela, como a Projeção (a escolha salva vale).
    if (widget.embedded) view = _TxView.grid;
    final requests = widget.originRequest;
    if (requests == null) return;
    if (requests.value case final initial?) {
      origins = initial;
      requests.value = null;
    }
    requests.addListener(_takeOriginRequest);
  }

  void _takeOriginRequest() {
    final requests = widget.originRequest!;
    if (requests.value case final requested?) {
      requests.value = null;
      setFilters(() => origins = requested);
    }
  }

  @override
  void dispose() {
    widget.originRequest?.removeListener(_takeOriginRequest);
    searchCtrl.dispose();
    _filterFocus.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  List<_Entry> _items(
    FinanceController fc, {
    TxListFilter? draft,
    SharedController? shared,
    List<_Entry>? ledger,
  }) {
    final filter = draft ?? this.filter;
    // Lista e KPIs seguem o escopo de conta do topo (ver viewEngine).
    final e = fc.viewEngine;
    final until = allPeriods ? Dates.addMonths(e.today, 12) : month.lastDay;
    final from = allPeriods ? YearMonth(1970, 1) : month;
    final to = allPeriods ? YearMonth.of(until) : month;
    final q = query.trim().toLowerCase();
    final cats = <String>{};
    if (filter.categoryIds.isNotEmpty) {
      cats.addAll(filter.categoryIds);
      cats.addAll(
        fc.data.categories
            .where((c) => filter.categoryIds.contains(c.parentId))
            .map((c) => c.id),
      );
    }
    final individualCards = _individualCards(fc, filter);

    bool matches(FinTransaction t) {
      if (!showForecast && t.isVirtual) return false;
      if (filter.types.isNotEmpty && !filter.types.contains(t.type)) {
        return false;
      }
      if (filter.statuses.isNotEmpty && !filter.statuses.contains(t.status)) {
        return false;
      }
      // Cartão inativo: lançamentos só com "Mostrar" inativos.
      if (!filter.showInactive && fc.isInactiveCard(t.cardId)) return false;
      final locs = filter.locations;
      if (locs.isNotEmpty &&
          !locs.contains('a:${t.accountId}') &&
          !locs.contains('a:${t.destinationAccountId}') &&
          !locs.contains('c:${t.cardId}')) {
        return false;
      }
      if (cats.isNotEmpty && !cats.contains(t.categoryId)) return false;
      if (filter.projectIds.isNotEmpty &&
          !filter.projectIds.contains(t.projectId)) {
        return false;
      }
      if (filter.tags.isNotEmpty && !t.tags.any(filter.tags.contains)) {
        return false;
      }
      if (filter.holders.isNotEmpty &&
          !filter.holders.contains(fc.data.holderName(t))) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          t.description,
          t.notes,
          ...t.tags,
          e.categoryLabel(t.categoryId),
          e.locationLabel(t),
          if (t.holderId != null) fc.data.holderName(t),
          t.amount.formatPlain(),
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }

    final out = <_Entry>[];
    for (final t in e.transactionsUntil(until)) {
      if (t.cardId != null && !t.isTransfer) continue; // entram pela fatura
      final d = t.date;
      if (!allPeriods && !month.contains(d)) continue;
      if (allPeriods && t.isVirtual && d.isAfter(until)) continue;
      if (matches(t)) out.add(_TxEntry(t, d, t.amount));
    }

    for (final (:invoice, :slice) in e.invoiceSlicesIn(from, to)) {
      if (individualCards) {
        for (final t in invoice.transactions) {
          if (!matches(t)) continue;
          for (final sh in invoice.shares[t.id] ?? const <TxShare>[]) {
            if (!identical(sh.slice, slice)) continue;
            out.add(
              _TxEntry(
                t,
                slice.date,
                Money(sh.amount.cents.abs()),
                isCard: true,
              ),
            );
          }
        }
        continue;
      }
      if (!_invoiceMatches(invoice, slice, filter)) continue;
      out.add(_InvoiceEntry(invoice, slice));
    }
    final sharedSources = <String, _OtherDetail>{};
    final budgetRows = ledger == null ? null : List<_Entry>.of(out);
    if (widget.embedded) {
      final (sharedEntries, extras) = shared != null && shared.loaded
          ? OtherExtras.fromShared(shared.state)
          : (const <OtherEntry>[], OtherExtras.none);
      final me = {...fc.meIds, ...extras.meIds};
      final represented = <String>{};
      for (final other in [...fc.otherEntries, ...sharedEntries]) {
        if (other.isDeleted || other.month < from || other.month > to) continue;
        final meta = extras.meta(other);
        final values = OtherRowValues.of(other, me, extras);
        final paidWith = meta == null ? null : shared?.paidWith(meta.expense);
        final tx = FinTransaction(
          id: other.id,
          type: other.type,
          amount: Money(other.amount),
          description: other.description,
          date: other.dueDate ?? other.month.lastDay,
          dueDate: other.dueDate,
          categoryId:
              other.categoryId ??
              (meta != null
                  ? SharedBudgetSync.sharedCategoryId
                  : other.isIncome
                  ? OtherSync.incomeCategoryId
                  : OtherSync.expenseCategoryId),
          cardId: other.cardId ?? paidWith?.cardId,
          accountId:
              other.accountId ??
              paidWith?.accountId ??
              (other.cardId == null && meta == null && other.linked
                  ? fc.otherAccount?.id
                  : null),
          notes: other.notes,
          status: other.settled || values.status == PayStatus.paid
              ? TransactionStatus.completed
              : values.status == null
              ? TransactionStatus.planned
              : TransactionStatus.pending,
          createdAt: other.createdAt,
        );
        final detail = (
          entry: other,
          values: values,
          sharedId: meta?.expense.id,
          extras: extras,
        );
        if (meta == null && other.linked) {
          represented.add(OtherSync.lineIdOf(other));
        } else if (meta != null) {
          represented.add('sh_pr_${meta.expense.id}');
          final source = shared?.sourceTxOf(meta.expense);
          if (source != null &&
              source.amount == tx.amount &&
              source.type == tx.type) {
            represented.add(source.id);
            sharedSources[source.id] = detail;
          }
        }
        if (!matches(tx)) continue;
        out.add(_TxEntry(tx, tx.date, tx.amount, other: detail));
      }
      // As faturas mantêm o total original. Os espelhos individuais do
      // orçamento dão lugar aos seus lançamentos de origem.
      out.removeWhere(
        (item) =>
            item is _TxEntry &&
            item.other == null &&
            represented.contains(item.tx.id),
      );
    }
    if (budgetRows != null) {
      for (final row in budgetRows) {
        if (row is _TxEntry && sharedSources.containsKey(row.tx.id)) {
          ledger!.add(
            _TxEntry(
              row.tx,
              row.date,
              row.amount,
              isCard: row.isCard,
              other: sharedSources[row.tx.id],
            ),
          );
        } else {
          ledger!.add(row);
        }
      }
    }
    out.sort((a, b) {
      final c = b.date.compareTo(a.date);
      return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
    });
    return out;
  }

  /// Compras do cartão aparecem uma a uma quando a preferência pede, e
  /// sempre que o usuário busca ou filtra por categoria/projeto (para que
  /// relatórios e buscas encontrem cada compra).
  bool _individualCards(FinanceController fc, TxListFilter filter) =>
      !fc.data.settings.groupCardInvoices ||
      filter.categoryIds.isNotEmpty ||
      filter.projectIds.isNotEmpty ||
      filter.tags.isNotEmpty ||
      filter.holders.isNotEmpty ||
      query.trim().isNotEmpty;

  /// Reúne em uma linha por cartão e fatura as outras despesas e as
  /// compartilhadas pagas no cartão, como a fatura faz com as compras
  /// próprias. Só muda a exibição: totais e filtros usam as compras.
  static List<_Entry> _groupCardPurchases(
    FinancialEngine e,
    List<_Entry> items,
  ) {
    final groups = <String, List<_TxEntry>>{};
    for (final it in items) {
      if (it is _TxEntry && _groupable(it)) {
        groups.putIfAbsent(_cardGroupKey(e, it), () => []).add(it);
      }
    }
    final out = <_Entry>[];
    final done = <String>{};
    for (final it in items) {
      if (it is _TxEntry && _groupable(it)) {
        final key = _cardGroupKey(e, it);
        final group = groups[key]!;
        if (group.length < 2) {
          out.add(it);
        } else if (done.add(key)) {
          final card = e.data.cardById[it.tx.cardId];
          out.add(
            _CardGroupEntry(
              key: key,
              cardName: card?.name ?? 'Cartão do grupo',
              cardColor: card == null ? null : Color(card.color),
              dueDate: card == null ? null : e.invoiceOf(it.tx)?.dueDate,
              items: group,
            ),
          );
        }
        continue;
      }
      out.add(it);
    }
    out.sort((a, b) {
      final c = b.date.compareTo(a.date);
      return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
    });
    return out;
  }

  /// Outras despesas e compartilhadas pagas no cartão (receitas ficam
  /// fora).
  static bool _groupable(_Entry it) =>
      it is _TxEntry &&
      it.other != null &&
      it.tx.cardId != null &&
      !it.tx.isTransfer &&
      _originOf(it) != EntryOrigin.otherIncome;

  /// Cartão, fatura e origem: compartilhadas e outras despesas ficam em
  /// linhas separadas, para a coluna Origem dizer a verdade.
  static String _cardGroupKey(FinancialEngine e, _TxEntry it) {
    final tx = it.tx;
    final due = e.data.cardById[tx.cardId] == null
        ? null
        : e.invoiceOf(tx)?.dueDate;
    return '${_originOf(it).name}|${tx.cardId}|${due == null ? it.other!.entry.month.key : Dates.dateOnly(due).toIso8601String()}';
  }

  /// Linhas exibidas com os grupos de cartão abertos em suas compras.
  static Iterable<_TxEntry> _purchasesOf(_Entry it) => switch (it) {
    _CardGroupEntry(:final items) => items,
    final _TxEntry tx => [tx],
    _InvoiceEntry() => const [],
  };

  static String _holderOf(FinancialEngine e, _Entry it) => switch (it) {
    _InvoiceEntry() || _CardGroupEntry() => '',
    _TxEntry(:final tx) => e.data.holderName(tx).toLowerCase(),
  };

  static EntryOrigin _originOf(_Entry it) => switch (it) {
    _InvoiceEntry() => EntryOrigin.invoice,
    _CardGroupEntry(:final items) => _originOf(items.first),
    _TxEntry(:final other?) =>
      other.sharedId != null
          ? EntryOrigin.shared
          : other.entry.isIncome
          ? EntryOrigin.otherIncome
          : EntryOrigin.otherExpense,
    _TxEntry(:final tx) => EntryOrigin.of(tx),
  };

  /// Chave da categoria raiz de uma linha (a mesma da coluna Categoria):
  /// faturas = 'card', transferências = 'transfer', sem categoria = ''.
  static String _categoryKey(FinancialEngine e, _Entry it) => switch (it) {
    _InvoiceEntry() || _CardGroupEntry() => 'card',
    _TxEntry(:final tx) when tx.isTransfer => 'transfer',
    _TxEntry(:final tx) => e.rootCategoryId(tx.categoryId),
  };

  bool _quickMatches(FinancialEngine e, _Entry it) {
    if (origins.isNotEmpty && !origins.contains(_originOf(it))) return false;
    if (quickCategory != null && _categoryKey(e, it) != quickCategory) {
      return false;
    }
    return true;
  }

  String _summaryCategory(FinancialEngine e, String key) => switch (key) {
    'card' => 'Cartão',
    'transfer' => 'Transferência',
    '' => 'Sem categoria',
    _ => e.categoryLabel(key),
  };

  Future<void> _openFilters(FinanceController fc) async {
    var draft = (details: filter, origins: origins, category: quickCategory);
    final result = await showFilterPanel<_TxFilters>(
      context,
      StatefulBuilder(
        builder: (context, update) {
          final e = fc.engine;
          final originCount = <EntryOrigin, int>{
            for (final origin in draft.origins) origin: 0,
          };
          final categoryCount = <String, int>{
            if (draft.category case final selected?) selected: 0,
          };
          for (final item in _items(
            fc,
            draft: draft.details,
            shared: sharedControllerOf(this.context, listen: false),
          )) {
            final origin = _originOf(item);
            originCount.update(origin, (n) => n + 1, ifAbsent: () => 1);
            if (draft.origins.isNotEmpty && !draft.origins.contains(origin)) {
              continue;
            }
            final category = _categoryKey(e, item);
            categoryCount.update(category, (n) => n + 1, ifAbsent: () => 1);
          }
          final categories = categoryCount.keys.toList()
            ..sort((a, b) {
              final count = categoryCount[b]!.compareTo(categoryCount[a]!);
              return count != 0
                  ? count
                  : _summaryCategory(e, a).compareTo(_summaryCategory(e, b));
            });
          final count =
              draft.details.count +
              (draft.origins.isEmpty ? 0 : 1) +
              (draft.category == null ? 0 : 1);

          final standardFields = txFilterFields(
            context,
            fc,
            draft.details,
            (value) => update(
              () => draft = (
                details: value,
                origins: draft.origins,
                category: draft.category,
              ),
            ),
          );

          return FilterPanel(
            keyPrefix: 'tx',
            active: count,
            fillHeight: true,
            clearLabel: 'Limpar',
            onClear: () => update(() => draft = _defaultFilters),
            primary: FilledButton(
              key: const ValueKey('tx-filters-done'),
              onPressed: () => Navigator.of(context).pop(draft),
              child: const Text('Aplicar filtros'),
            ),
            fields: (context) => [
              ...standardFields.take(2),
              if (originCount.isNotEmpty)
                FilterChipGroup(
                  keyName: 'tx-filter-origins',
                  label: 'Origem',
                  onClear: () => update(
                    () => draft = (
                      details: draft.details,
                      origins: const {},
                      category: draft.category,
                    ),
                  ),
                  options: [
                    for (final origin in EntryOrigin.values)
                      if (originCount.containsKey(origin))
                        (
                          key: origin.name,
                          label: '${origin.label} (${originCount[origin]})',
                          color: null,
                          selected: draft.origins.contains(origin),
                          onTap: () => update(() {
                            final selected = {...draft.origins};
                            if (!selected.add(origin)) selected.remove(origin);
                            draft = (
                              details: draft.details,
                              origins: selected,
                              category: draft.category,
                            );
                          }),
                        ),
                  ],
                ),
              if (categories.isNotEmpty)
                FilterCheckList(
                  keyName: 'tx-filter-summary-category',
                  label: 'Categoria no resumo',
                  radio: true,
                  options: [
                    for (final category in categories)
                      (
                        key: category,
                        label:
                            '${_summaryCategory(e, category)} (${categoryCount[category]})',
                        color: null,
                        selected: draft.category == category,
                        onTap: () => update(
                          () => draft = (
                            details: draft.details,
                            origins: draft.origins,
                            category: draft.category == category
                                ? null
                                : category,
                          ),
                        ),
                      ),
                  ],
                  onClear: () => update(
                    () => draft = (
                      details: draft.details,
                      origins: draft.origins,
                      category: null,
                    ),
                  ),
                ),
              ...standardFields.skip(2),
            ],
          );
        },
      ),
      fullScreenOnNarrow: true,
    );
    if (!mounted) return;
    if (result != null) _applyFilters(result);
    _filterFocus.requestFocus();
  }

  Widget _activeFilters(BuildContext context, FinanceController fc) {
    final e = fc.engine;
    final d = fc.data;
    final active = <(String, String, VoidCallback)>[
      // Movimento e as situações Pendentes/Concluídas já aparecem marcados
      // nos filtros rápidos; só as outras combinações viram etiqueta.
      if (filter.statuses.isNotEmpty &&
          !_isOpenFilter(filter.statuses) &&
          !_isDoneFilter(filter.statuses))
        (
          'f-statuses',
          'Situação: ${filter.statuses.map((s) => s.label).join(', ')}',
          () => setFilters(() => filter = filter.withoutStatuses()),
        ),
      if (origins.isNotEmpty)
        (
          'f-origins',
          'Origem: ${origins.map((o) => o.label).join(', ')}',
          () => setFilters(() => origins = const {}),
        ),
      if (quickCategory case final category?)
        (
          'f-summary-category',
          'Resumo: ${_summaryCategory(e, category)}',
          () => setFilters(() => quickCategory = null),
        ),
      if (filter.locations.isNotEmpty)
        (
          'f-location',
          filter.locations.length == 1
              ? locationFilterLabel(d, filter.locations.first)
              : 'Contas/cartões: ${filter.locations.map((l) => locationName(d, l)).join(', ')}',
          () => setFilters(() => filter = filter.withoutLocation()),
        ),
      if (filter.categoryIds.isNotEmpty)
        (
          'f-category',
          'Categoria: ${filter.categoryIds.map(e.categoryLabel).join(', ')}',
          () => setFilters(() => filter = filter.withoutCategory()),
        ),
      if (filter.projectIds.isNotEmpty)
        (
          'f-project',
          'Projeto: ${filter.projectIds.map((p) => d.projectById[p]?.name ?? '?').join(', ')}',
          () => setFilters(() => filter = filter.withoutProject()),
        ),
      if (filter.tags.isNotEmpty)
        (
          'f-tag',
          filter.tags.map((t) => '#$t').join(' '),
          () => setFilters(() => filter = filter.withoutTag()),
        ),
      if (filter.holders.isNotEmpty)
        (
          'f-holder',
          'Quem usou: ${filter.holders.join(', ')}',
          () => setFilters(() => filter = filter.withoutHolder()),
        ),
      if (filter.showInactive)
        (
          'f-inactive',
          'Mostrando contas e cartões inativos',
          () => setFilters(() => filter = filter.copyWith(showInactive: false)),
        ),
    ];
    if (active.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LayoutBuilder(
        builder: (context, bounds) {
          const chipWidth = 152;
          final slots = (bounds.maxWidth ~/ chipWidth).clamp(1, active.length);
          final shown = slots == active.length
              ? slots
              : (slots - 1).clamp(1, slots);
          return Row(
            key: const ValueKey('tx-active-filters'),
            children: [
              for (final (key, label, remove) in active.take(shown))
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: label,
                    child: InputChip(
                      key: ValueKey(key),
                      visualDensity: VisualDensity.compact,
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 100),
                        child: Text(label, overflow: TextOverflow.ellipsis),
                      ),
                      onDeleted: remove,
                      deleteButtonTooltipMessage: 'Remover filtro',
                    ),
                  ),
                ),
              if (shown < active.length)
                ActionChip(
                  tooltip: 'Ver todos os filtros ativos',
                  label: Text('+${active.length - shown}'),
                  onPressed: () => _openFilters(fc),
                ),
            ],
          );
        },
      ),
    );
  }

  bool _invoiceMatches(Invoice inv, InvoiceSlice slice, TxListFilter filter) {
    if (!showForecast && inv.transactions.every((t) => t.isVirtual)) {
      if (inv.payments.isEmpty) return false;
    }
    if (!filter.showInactive && !inv.card.active) return false;
    if (filter.types.isNotEmpty &&
        !filter.types.contains(TransactionType.expense)) {
      return false;
    }
    final status = slice.settled
        ? TransactionStatus.completed
        : inv.status == InvoiceStatus.future
        ? TransactionStatus.planned
        : TransactionStatus.pending;
    if (filter.statuses.isNotEmpty && !filter.statuses.contains(status)) {
      return false;
    }
    final locs = filter.locations;
    if (locs.isNotEmpty && !locs.contains('c:${inv.card.id}')) {
      // Pagamentos feitos com uma das contas filtradas.
      if (!slice.settled ||
          !inv.payments.any(
            (p) =>
                locs.contains('a:${p.accountId}') &&
                YearMonth.of(p.date) == slice.month,
          )) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final e = fc.viewEngine;
    final shared = widget.embedded ? sharedControllerOf(context) : null;
    final ledger = <_Entry>[];
    final base = _items(fc, shared: shared, ledger: ledger);
    final matching = [
      for (final it in base)
        if (_quickMatches(e, it)) it,
    ];
    // Com categoria escolhida no resumo, as compras aparecem uma a uma (as
    // faturas continuam juntas: a categoria delas é Cartão).
    final items =
        widget.embedded &&
            !_individualCards(fc, filter) &&
            quickCategory == null
        ? _groupCardPurchases(e, matching)
        : matching;
    final hiddenFilters =
        filter.count +
        (origins.isEmpty ? 0 : 1) +
        (quickCategory == null ? 0 : 1);
    final filtered =
        query.trim().isNotEmpty || hiddenFilters > 0 || !showForecast;
    var inc = Money.zero, exp = Money.zero;
    var incOpen = Money.zero, expOpen = Money.zero;
    // A fatura conta uma única vez; as compras dentro dela não são somadas
    // de novo (na lista agrupada elas nem aparecem). Os totais são do
    // orçamento do titular: nas despesas compartilhadas e nos cartões do
    // grupo entra só a parte dele.
    for (final it in ledger.where((it) => _quickMatches(e, it))) {
      switch (it) {
        case _TxEntry(:final tx, amount: final full):
          if (tx.status == TransactionStatus.cancelled) continue;
          final amount = e.budgetPart(tx, full);
          final open = tx.status != TransactionStatus.completed;
          if (tx.type == TransactionType.income) {
            inc += amount;
            if (open) incOpen += amount;
          }
          if (tx.type == TransactionType.expense) {
            exp += amount;
            if (open) expOpen += amount;
          }
        case _InvoiceEntry(:final invoice, :final slice):
          final part = e.budgetShares.isEmpty
              ? slice.amount
              : e.invoiceBudgetPart(invoice, slice);
          exp += part;
          if (!slice.settled) expOpen += part;
        case _CardGroupEntry():
          break; // só existe na exibição; o razão traz as compras
      }
    }

    final actions = <Widget>[
      IconButton(
        key: const ValueKey('tx-select'),
        tooltip: selecting ? 'Sair da seleção' : 'Selecionar para dar baixa',
        isSelected: selecting,
        icon: const Icon(Icons.checklist),
        onPressed: _toggleSelecting,
      ),
      IconButton(
        tooltip: searching ? 'Fechar busca' : 'Buscar',
        icon: Icon(searching ? Icons.close : Icons.search),
        onPressed: () => setState(() {
          searching = !searching;
          if (!searching) {
            query = '';
            searchCtrl.clear();
          }
        }),
      ),
      if (!widget.embedded)
        PopupMenuButton<_TxView>(
          key: const ValueKey('tx-visualization'),
          tooltip: 'Visualização: ${view.label}',
          icon: Icon(view.icon),
          onSelected: (value) => setFilters(() => view = value),
          itemBuilder: (_) => [
            for (final mode in _TxView.values)
              CheckedPopupMenuItem(
                key: ValueKey('tx-view-${mode.name}'),
                value: mode,
                checked: view == mode,
                child: Text(mode.label),
              ),
          ],
        ),
      if (view == _TxView.grid)
        IconButton(
          key: const ValueKey('tx-columns'),
          tooltip: 'Colunas da tabela',
          icon: const Icon(Icons.view_column_outlined),
          onPressed: () => _configureColumns(fc),
        ),
      FilterButton(
        keyPrefix: 'tx',
        active: hiddenFilters,
        focusNode: _filterFocus,
        onPressed: () => _openFilters(fc),
      ),
    ];
    final menu = PopupMenuButton<String>(
      key: const ValueKey('tx-options'),
      tooltip: 'Opções',
      onSelected: (v) {
        if (v.startsWith('view-')) {
          final mode = _TxView.values.byName(v.substring(5));
          setFilters(() => view = mode);
          return;
        }
        if (v == 'other-expense' || v == 'other-income') {
          editOtherEntry(
            context,
            type: v == 'other-income'
                ? TransactionType.income
                : TransactionType.expense,
            month: month,
          );
          return;
        }
        if (v == 'shared-groups') {
          push(context, const SharedGroupsScreen());
          return;
        }
        if (v == 'shared-budget') {
          editSharedBudget(context);
          return;
        }
        if (v == 'new-shared') {
          newSharedExpense(context);
          return;
        }
        if (v == 'import') {
          push(context, const ExpenseImportScreen());
          return;
        }
        if (v == 'columns') {
          _configureColumns(fc);
          return;
        }
        if (v == 'select') {
          _toggleSelecting();
          return;
        }
        setFilters(() {
          if (v == 'all') allPeriods = !allPeriods;
          if (v == 'forecast') showForecast = !showForecast;
        });
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: 'all',
          checked: allPeriods,
          child: const Text('Todos os períodos'),
        ),
        CheckedPopupMenuItem(
          value: 'forecast',
          checked: showForecast,
          child: const Text('Mostrar recorrências previstas'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'select',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.checklist),
            title: Text(selecting ? 'Sair da seleção' : 'Dar baixa em vários'),
          ),
        ),
        if (widget.embedded) ...[
          for (final mode in _TxView.values)
            CheckedPopupMenuItem(
              key: ValueKey('tx-view-${mode.name}'),
              value: 'view-${mode.name}',
              checked: view == mode,
              child: Text(mode.label),
            ),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'other-expense',
            child: Text('Nova outra despesa'),
          ),
          const PopupMenuItem(
            value: 'other-income',
            child: Text('Nova outra receita'),
          ),
          if (shared != null && shared.managedGroups.isNotEmpty)
            const PopupMenuItem(
              value: 'new-shared',
              child: Text('Nova compartilhada'),
            ),
          if (shared != null)
            PopupMenuItem(
              value: 'shared-groups',
              child: Text(
                'Grupos compartilhados (${shared.state.invites.length} convites)',
              ),
            ),
          if (shared != null)
            PopupMenuItem(
              key: const ValueKey('tx-shared-budget'),
              value: 'shared-budget',
              child: Text(sharedBudgetLabel(fc)),
            ),
        ],
        if (view == _TxView.grid)
          const PopupMenuItem(
            value: 'columns',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.view_column_outlined),
              title: Text('Configurar colunas'),
            ),
          ),
        const PopupMenuItem(
          value: 'import',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.upload_file),
            title: Text('Importar despesas (Excel)'),
          ),
        ),
      ],
    );
    // Dentro de Movimentações os botões vão para a barra de título, com
    // Filtros no canto superior direito.
    final addTransaction = IconButton.filled(
      tooltip: 'Nova transação',
      icon: const Icon(Icons.add),
      onPressed: () => push(context, const TransactionFormScreen()),
    );
    final inHeader =
        widget.embedded &&
        HeaderActionsScope.publish(context, [
          ...actions.take(actions.length - 1),
          menu,
          actions.last,
          if (!selecting) addTransaction,
        ]);
    final searchField = TextField(
      controller: searchCtrl,
      autofocus: true,
      decoration: const InputDecoration(
        hintText: 'Buscar descrição, categoria, valor…',
        border: InputBorder.none,
        filled: false,
      ),
      onChanged: (v) => setState(() => query = v),
    );
    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              title: searching ? searchField : const Text('Transações'),
              actions: [...actions, if (!selecting) addTransaction],
            ),
      bottomNavigationBar: selecting
          ? _SelectionBar(
              entries: [
                for (final it in items)
                  if (_pickable(it) && picked.contains(_pickKey(it))) it,
              ],
              selectable: [
                for (final it in items)
                  if (_pickable(it)) it,
              ],
              onSelectAll: (list) => setState(() {
                picked
                  ..clear()
                  ..addAll(list.map(_pickKey));
              }),
              onClear: () => setState(picked.clear),
              onClose: _toggleSelecting,
              onSettle: (list) async {
                final ok = await showSettleDialog(
                  context,
                  fc,
                  [for (final x in list.whereType<_TxEntry>()) x.tx],
                  invoices: [
                    for (final x in list.whereType<_InvoiceEntry>()) x.invoice,
                  ],
                );
                if (ok && mounted) setState(picked.clear);
              },
              onUnsettle: (list) async {
                final ok = await confirmUnsettle(context, fc, [
                  for (final x in list.whereType<_TxEntry>()) x.tx,
                ]);
                if (ok && mounted) setState(picked.clear);
              },
            )
          : null,
      body: Column(
        children: [
          if (widget.embedded && searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
              child: searchField,
            ),
          LayoutBuilder(
            builder: (context, box) {
              // Com espaço, os filtros rápidos ficam na linha do mês; em tela
              // estreita, em uma linha própria logo abaixo.
              final inline = box.maxWidth >= (inHeader ? 980 : 1240);
              final period = !allPeriods
                  ? MonthSwitcher(
                      month: month,
                      onChanged: (m) => setFilters(() => month = m),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Todos os períodos',
                        style: context.text.titleMedium,
                      ),
                    );
              final quick = _QuickFilters(
                filter: filter,
                onChanged: (change) =>
                    setFilters(() => filter = change(filter)),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(8, 0, 8, inline ? 6 : 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              if (fc.activeAccounts.length >= 2) ...[
                                const AccountScopeField(),
                                const SizedBox(width: 8),
                              ],
                              if (inline) ...[
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 260,
                                  ),
                                  child: period,
                                ),
                                const SizedBox(width: 8),
                                Expanded(child: quick),
                              ] else
                                Flexible(child: period),
                            ],
                          ),
                        ),
                        if (!inHeader) ...[
                          if (widget.embedded) ...actions,
                          menu,
                          if (widget.embedded && !selecting) addTransaction,
                        ],
                      ],
                    ),
                  ),
                  if (!inline)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      child: quick,
                    ),
                ],
              );
            },
          ),
          _activeFilters(context, fc),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: _MovementKpis(
              income: inc,
              incomeOpen: incOpen,
              expenses: exp,
              expensesOpen: expOpen,
              budget: widget.embedded,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${items.length} ${items.length == 1 ? 'item' : 'itens'}'
                '${filtered ? ' no recorte' : ''}',
                key: const ValueKey('tx-item-count'),
                style: context.text.labelMedium?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ),
          ),
          if (widget.embedded)
            _otherOverview(context, [
              for (final item in items.expand(_purchasesOf))
                if (item.other case final other?) other,
            ]),
          const Divider(),
          Expanded(
            child: items.isEmpty
                ? EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: filtered
                        ? 'Nada encontrado'
                        : 'Sem transações neste período',
                    message: filtered
                        ? 'Ajuste a busca ou os filtros.'
                        : 'Registre receitas, despesas e transferências.',
                    actionLabel: 'Nova transação',
                    onAction: () =>
                        push(context, const TransactionFormScreen()),
                  )
                : view != _TxView.grid
                ? _movementList(context, e, items)
                : LayoutBuilder(
                    builder: (context, box) {
                      final pad = box.maxWidth < 640 ? 8.0 : 16.0;
                      final layout = GridLayout.of(
                        box.maxWidth - 2 * pad - 2,
                        _columns(fc)
                            .showingIf(GridColumn.holder, fc.data.hasDependents)
                            .showingIf(
                              GridColumn.mine,
                              e.budgetShares.isNotEmpty ||
                                  items
                                      .expand(_purchasesOf)
                                      .any((it) => it.other != null),
                            )
                            .showingIf(
                              GridColumn.split,
                              hasOwnSharedExpenses(watchShared(context)),
                            ),
                      );
                      _lastLayout = layout;
                      _sortItems(items, e);
                      final list = ListView.builder(
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: items.length,
                        itemBuilder: (context, i) =>
                            _selectable(items[i], switch (items[i]) {
                              final _TxEntry it => _txRow(
                                context,
                                fc,
                                it,
                                i,
                                layout,
                              ),
                              final _InvoiceEntry it => _invoiceRow(
                                context,
                                it,
                                i,
                                layout,
                              ),
                              final _CardGroupEntry it => _groupGridRow(
                                context,
                                e,
                                it,
                                i,
                                layout,
                              ),
                            }, height: layout.compact ? null : GridLayout.rowH),
                      );
                      final extraW = selecting ? _checkW : 0.0;
                      return Padding(
                        padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
                        child: GridPanel(
                          child: layout.compact
                              ? list
                              : Scrollbar(
                                  controller: _hScroll,
                                  child: SingleChildScrollView(
                                    controller: _hScroll,
                                    scrollDirection: Axis.horizontal,
                                    child: SizedBox(
                                      width: layout.totalWidth + extraW,
                                      child: Column(
                                        children: [
                                          Row(
                                            children: [
                                              if (selecting)
                                                _selectAllBox(items),
                                              SizedBox(
                                                width: layout.totalWidth,
                                                child: GridHeader(
                                                  kindLabel: widget.embedded
                                                      ? 'Origem'
                                                      : null,
                                                  layout: layout,
                                                  sort: sort,
                                                  ascending: ascending,
                                                  onSort: _onSort,
                                                  onResize: _onResize,
                                                  onResizeEnd: () =>
                                                      _saveColumns(
                                                        fc,
                                                        _columns(fc),
                                                      ),
                                                  onConfigure: () =>
                                                      _configureColumns(fc),
                                                ),
                                              ),
                                            ],
                                          ),
                                          Expanded(child: list),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  final _hScroll = ScrollController();

  /// Arrasto da borda: parte da largura exibida (que pode incluir a sobra
  /// de espaço) para a coluna acompanhar o mouse.
  void _onResize(GridColumn c, double delta) {
    final fc = context.read<FinanceController>();
    final shown = _lastLayout?.cells
        .where((x) => x.$1 == c)
        .map((x) => x.$2)
        .firstOrNull;
    final cfg = _columns(fc);
    final base = shown ?? cfg.columns.firstWhere((s) => s.column == c).width;
    setState(() => _draftColumns = cfg.withWidth(c, base + delta));
  }

  Future<void> _saveColumns(FinanceController fc, GridColumnsConfig cfg) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await fc.saveSettings(
        fc.data.settings.copyWith(txGridColumns: cfg.toJson()),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Não foi possível salvar as colunas: $e')),
      );
    }
    if (mounted) setState(() => _draftColumns = null);
  }

  Future<void> _configureColumns(FinanceController fc) async {
    final cfg = await showModalBottomSheet<GridColumnsConfig>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => GridColumnsSheet(initial: _columns(fc)),
    );
    if (cfg != null) await _saveColumns(fc, cfg);
  }

  void _onSort(GridColumn s) => setFilters(() {
    if (s == sort) {
      ascending = !ascending;
    } else {
      sort = s;
      // Datas e valores começam do maior; textos, de A a Z.
      ascending = s != GridColumn.date && s != GridColumn.amount;
    }
  });

  void _sortItems(List<_Entry> items, FinancialEngine e) {
    if (sort == GridColumn.date && !ascending) return; // ordem de _items
    int text(String Function(_Cols) f, _Entry a, _Entry b) =>
        f(_cols(e, a)).toLowerCase().compareTo(f(_cols(e, b)).toLowerCase());
    int cmp(_Entry a, _Entry b) => switch (sort) {
      GridColumn.date => a.date.compareTo(b.date),
      GridColumn.dueDate => (_due(e, a) ?? a.date).compareTo(
        _due(e, b) ?? b.date,
      ),
      GridColumn.category => text((c) => c.category, a, b),
      GridColumn.subcategory => text((c) => c.sub, a, b),
      GridColumn.description => text((c) => c.desc, a, b),
      GridColumn.notes => text((c) => c.notes, a, b),
      GridColumn.amount => _amount(a).cents.compareTo(_amount(b).cents),
      GridColumn.mine => _mine(e, a).cents.compareTo(_mine(e, b).cents),
      GridColumn.status => _statusRank(e, a).compareTo(_statusRank(e, b)),
      GridColumn.kind => _originOf(a).label.compareTo(_originOf(b).label),
      GridColumn.holder => _holderOf(e, a).compareTo(_holderOf(e, b)),
      GridColumn.split => 0,
    };
    items.sort((a, b) {
      final c = ascending ? cmp(a, b) : cmp(b, a);
      return c != 0 ? c : b.date.compareTo(a.date);
    });
  }

  /// Textos de categoria, subcategoria, descrição e observações da grade.
  static _Cols _cols(FinancialEngine e, _Entry it) {
    switch (it) {
      case _InvoiceEntry(:final invoice):
        return (
          category: 'Cartão',
          sub: invoice.card.name,
          desc: invoice.title,
          notes: '',
        );
      case _CardGroupEntry(:final cardName, :final title):
        return (category: 'Cartão', sub: cardName, desc: title, notes: '');
      case _TxEntry(:final tx):
        final notes = tx.notes.trim();
        if (tx.isTransfer) {
          return (
            category: 'Transferência',
            sub: e.locationLabel(tx),
            desc: tx.description,
            notes: notes,
          );
        }
        final cat = e.data.categoryById[tx.categoryId];
        final parent = e.data.categoryById[cat?.parentId];
        if (cat == null) {
          return (
            category: 'Sem categoria',
            sub: '',
            desc: tx.description,
            notes: notes,
          );
        }
        return parent == null
            ? (category: cat.name, sub: '', desc: tx.description, notes: notes)
            : (
                category: parent.name,
                sub: cat.name,
                desc: tx.description,
                notes: notes,
              );
    }
  }

  /// Vencimento exibido na grade: o da fatura para compras no cartão; o
  /// informado pelo usuário para os demais lançamentos.
  static DateTime? _due(FinancialEngine e, _Entry it) => switch (it) {
    _InvoiceEntry(:final invoice) => invoice.dueDate,
    _CardGroupEntry(:final dueDate) => dueDate,
    _TxEntry(:final tx) =>
      tx.cardId != null ? e.invoiceOf(tx)?.dueDate : tx.shownDueDate,
  };

  /// Parte do titular com sinal ([GridColumn.mine]).
  static Money _mine(FinancialEngine e, _Entry it) => switch (it) {
    _CardGroupEntry(:final myPart) => Money(myPart),
    _TxEntry(:final other?) => Money(other.values.myPart),
    _InvoiceEntry(:final invoice, :final slice) => -e.invoiceBudgetPart(
      invoice,
      slice,
    ),
    _TxEntry(:final tx, :final amount) =>
      tx.isTransfer
          ? Money.zero
          : tx.type == TransactionType.expense
          ? -e.budgetPart(tx, amount)
          : e.budgetPart(tx, amount),
  };

  /// Célula da parte do titular: igual ao valor cheio fica apagada.
  static Widget _mineCell(BuildContext context, Money mine, Money full) =>
      GridCell(
        right: true,
        child: MoneyText(
          mine,
          showPlus: mine.isPositive,
          color: mine.isPositive
              ? context.fin.positive
              : mine == full
              ? context.fin.subtle
              : null,
          style: context.text.bodyMedium?.copyWith(
            fontWeight: mine == full ? FontWeight.w400 : FontWeight.w700,
          ),
        ),
      );

  /// Valor com sinal: receitas positivas, despesas negativas.
  static Money _amount(_Entry it) => switch (it) {
    _InvoiceEntry(:final slice) => -slice.amount,
    _CardGroupEntry(:final items) => items.fold(
      Money.zero,
      (total, it) => total + _amount(it),
    ),
    _TxEntry(:final tx, :final amount) =>
      tx.type == TransactionType.expense ? -amount : amount,
  };

  static int _statusRank(FinancialEngine e, _Entry it) => switch (it) {
    _InvoiceEntry(:final slice) => slice.settled ? 3 : 1,
    _CardGroupEntry(:final items) => _groupLead(e, items).$2,
    _TxEntry(:final tx) => switch (tx.status) {
      TransactionStatus.completed => 3,
      TransactionStatus.cancelled => 4,
      TransactionStatus.planned => 2,
      TransactionStatus.pending => e.isOverdue(tx) ? 0 : 1,
    },
  };

  /// Compra que define o status do grupo (a mais urgente) e seu peso.
  static (FinTransaction, int) _groupLead(
    FinancialEngine e,
    List<_TxEntry> items,
  ) {
    var lead = items.first.tx;
    var rank = _statusRank(e, items.first);
    for (final it in items.skip(1)) {
      final r = _statusRank(e, it);
      if (r < rank) (lead, rank) = (it.tx, r);
    }
    return (lead, rank);
  }

  /// Rótulo e cor do status de um lançamento (grade e cartões).
  static (String, Color) _txStatus(
    BuildContext context,
    FinancialEngine e,
    FinTransaction tx,
  ) {
    final isIncome = tx.type == TransactionType.income;
    return switch (tx.status) {
      TransactionStatus.cancelled => ('Cancelada', context.fin.subtle),
      TransactionStatus.completed => (
        tx.isTransfer ? 'Concluída' : (isIncome ? 'Recebida' : 'Paga'),
        context.fin.positive,
      ),
      _ when e.isOverdue(tx) => ('Atrasada', context.fin.negative),
      TransactionStatus.planned => ('Prevista', context.colors.primary),
      TransactionStatus.pending => ('Pendente', context.fin.warning),
    };
  }

  /// Extrato agrupado por dia e cartões em uma grade responsiva.
  Widget _movementList(
    BuildContext context,
    FinancialEngine e,
    List<_Entry> items,
  ) {
    final cards = view == _TxView.cards;
    Widget entry(_Entry item) {
      final content = _movementRow(context, e, item, card: cards);
      return _selectable(
        item,
        cards
            ? Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: content,
              )
            : content,
      );
    }

    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = cards && bounds.maxWidth >= 860 ? 2 : 1;
        return ListView.builder(
          key: ValueKey('tx-${view.name}-list'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          itemCount: (items.length + columns - 1) ~/ columns,
          itemBuilder: (context, row) {
            final i = row * columns;
            final item = items[i];
            if (cards) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: columns == 1
                    ? entry(item)
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: entry(item)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: i + 1 < items.length
                                ? entry(items[i + 1])
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
              );
            }

            final day = Dates.dateOnly(item.date);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (i == 0 || day != Dates.dateOnly(items[i - 1].date))
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 4),
                    child: Text(
                      Dates.format(day),
                      style: context.text.labelMedium?.copyWith(
                        color: context.fin.subtle,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                entry(item),
                const Divider(height: 1),
              ],
            );
          },
        );
      },
    );
  }

  Widget _movementRow(
    BuildContext context,
    FinancialEngine e,
    _Entry item, {
    required bool card,
  }) {
    final (:category, :sub, :desc, notes: _) = _cols(e, item);
    final metadata = <String>[if (card) Dates.format(item.date), category];
    final Color iconColor;
    final IconData icon;
    final amount = _amount(item);
    final String status;
    final Color statusColor;
    final bool transfer;
    final bool needsAttention;
    final bool cancelled;
    final VoidCallback onOpen;
    switch (item) {
      case _TxEntry(:final tx):
        final cat = e.data.categoryById[tx.categoryId];
        transfer = tx.isTransfer;
        icon = transfer ? Icons.swap_horiz : categoryIcon(cat?.icon);
        iconColor = tx.isTransfer
            ? context.fin.subtle
            : Color(cat?.color ?? context.fin.subtle.toARGB32());
        (status, statusColor) = _txStatus(context, e, tx);
        needsAttention = _openStatuses.contains(tx.status);
        cancelled = tx.status == TransactionStatus.cancelled;
        if (sub.isNotEmpty) metadata.add(sub);
        if (card && !transfer) {
          metadata.add(e.locationLabel(tx));
          final dueDate = tx.shownDueDate;
          if (needsAttention && dueDate != null) {
            metadata.add('Vence ${Dates.format(dueDate)}');
          }
        }
        if (tx.isInstallment) metadata.add('Parcela ${tx.installmentLabel}');
        if (item.other case final other?) {
          metadata.insert(card ? 1 : 0, _originOf(item).label);
          if (other.values.outstanding > 0) {
            metadata.add(
              'A receber ${Money(other.values.outstanding).format()}',
            );
          }
          onOpen = () => _openOther(context, other);
        } else {
          onOpen = () => push(context, TransactionDetailsScreen(tx: tx));
        }
      case _InvoiceEntry(:final invoice, :final slice):
        transfer = false;
        icon = Icons.credit_card_outlined;
        iconColor = Color(invoice.card.color);
        status = invoiceSliceStatus(invoice, slice);
        statusColor = invoiceSliceColor(context, invoice, slice);
        needsAttention = !slice.settled && !invoice.isCredit;
        cancelled = false;
        final count = invoice.transactions.length;
        metadata.add('$count ${count == 1 ? 'lançamento' : 'lançamentos'}');
        if (card) {
          metadata.add(sub);
          if (!slice.settled) {
            metadata.add('Vence ${Dates.format(invoice.dueDate)}');
          }
        }
        onOpen = () => _openInvoice(invoice);
      case _CardGroupEntry group:
        transfer = false;
        icon = Icons.credit_card_outlined;
        iconColor = group.cardColor ?? context.fin.subtle;
        final (lead, _) = _groupLead(e, group.items);
        (status, statusColor) = _txStatus(context, e, lead);
        needsAttention = _openStatuses.contains(lead.status);
        cancelled = false;
        final count = group.items.length;
        metadata.insert(card ? 1 : 0, _originOf(item).label);
        metadata.add('$count compras');
        if (group.outstanding > 0) {
          metadata.add('A receber ${Money(group.outstanding).format()}');
        }
        onOpen = () => _openCardGroup(context, group);
    }
    return InkWell(
      key: ValueKey('tx-${view.name}-${_pickKey(item)}'),
      onTap: onOpen,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: card ? 12 : 4, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: iconColor.withValues(alpha: .12),
              ),
              child: Icon(icon, size: 19, color: iconColor),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      decoration: cancelled ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  Text(
                    metadata.join(' · '),
                    maxLines: card ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: MoneyText(
                        amount,
                        showPlus: !transfer,
                        color: transfer
                            ? context.fin.subtle
                            : amount.isNegative
                            ? context.fin.negative
                            : context.fin.positive,
                        style: context.text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          decoration: cancelled
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                    if (card || needsAttention || cancelled)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Pill(status, color: statusColor),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Detalhes do grupo do cartão: totais e cada compra, que abre os
  /// detalhes originais (despesa compartilhada ou outra despesa).
  Future<void> _openCardGroup(
    BuildContext context,
    _CardGroupEntry group,
  ) async {
    final e = context.read<FinanceController>().engine;
    final total = _amount(group);
    final picked = await showModalBottomSheet<_OtherDetail>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => DraggableScrollableSheet(
        key: const ValueKey('card-group-sheet'),
        expand: false,
        initialChildSize: .7,
        minChildSize: .4,
        maxChildSize: .95,
        builder: (sheet, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text(group.title, style: sheet.text.titleLarge),
            const SizedBox(height: 4),
            Text(
              [
                '${group.items.length} compras',
                if (group.dueDate case final due?) 'Vence ${Dates.format(due)}',
              ].join(' · '),
              style: sheet.text.bodySmall?.copyWith(color: sheet.fin.subtle),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text('Total: ${Money(total.cents.abs()).format()}'),
                Text('Minha parte: ${Money(group.myPart.abs()).format()}'),
                Text('A receber: ${Money(group.outstanding).format()}'),
              ],
            ),
            const Divider(height: 24),
            for (final it in [
              ...group.items,
            ]..sort((a, b) => b.date.compareTo(a.date)))
              ListTile(
                key: ValueKey('card-group-item-${it.tx.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(it.tx.description),
                subtitle: Text(
                  [
                    Dates.format(it.date),
                    _txStatus(sheet, e, it.tx).$1,
                    if (it.other!.values.outstanding > 0)
                      'A receber ${Money(it.other!.values.outstanding).format()}',
                  ].join(' · '),
                ),
                trailing: MoneyText(_amount(it)),
                onTap: () => Navigator.pop(sheet, it.other),
              ),
          ],
        ),
      ),
    );
    if (picked != null && context.mounted) _openOther(context, picked);
  }

  Widget _groupGridRow(
    BuildContext context,
    FinancialEngine e,
    _CardGroupEntry group,
    int index,
    GridLayout layout,
  ) {
    if (layout.compact) return _movementRow(context, e, group, card: false);
    final (lead, _) = _groupLead(e, group.items);
    final (status, statusColor) = _txStatus(context, e, lead);
    final count = group.items.length;
    Widget cell(GridColumn column) => switch (column) {
      GridColumn.kind => GridCell(child: EntryOriginLabel(_originOf(group))),
      GridColumn.amount => GridCell(
        right: true,
        child: MoneyText(_amount(group)),
      ),
      GridColumn.mine => GridCell(
        right: true,
        child: MoneyText(Money(group.myPart)),
      ),
      GridColumn.status => GridCell(
        child: NeonStatus(label: status, color: statusColor),
      ),
      GridColumn.description => GridCell(
        child: Row(
          children: [
            Flexible(
              child: Text(
                group.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$count compras',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ],
        ),
      ),
      _ => GridCell(
        child: Text(
          switch (column) {
            GridColumn.date => Dates.format(group.date),
            GridColumn.dueDate =>
              group.dueDate == null ? '—' : Dates.format(group.dueDate!),
            GridColumn.category => 'Cartão',
            GridColumn.subcategory => group.cardName,
            GridColumn.split when group.outstanding > 0 =>
              'A receber ${Money(group.outstanding).format()}',
            _ => '—',
          },
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    };
    return GridRowShell(
      key: ValueKey('tx-group-${group.key}'),
      accent: group.cardColor ?? context.fin.expense,
      zebra: index.isOdd,
      height: GridLayout.rowH,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (col, width) in layout.cells)
            SizedBox(width: width, child: cell(col)),
          SizedBox(
            width: GridLayout.actionW,
            child: IconButton(
              tooltip: 'Ver as compras',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => _openCardGroup(context, group),
            ),
          ),
        ],
      ),
    );
  }

  void _openOther(BuildContext context, _OtherDetail row) {
    if (row.sharedId case final id?) {
      push(context, SharedExpenseScreen(expenseId: id));
    } else {
      push(context, OtherEntryScreen(entryId: row.entry.id));
    }
  }

  Widget _otherOverview(BuildContext context, List<_OtherDetail> rows) {
    final expenses = rows.where((row) => !row.entry.isIncome);
    final gross = expenses.fold(0, (total, row) => total + row.entry.amount);
    final outstanding = rows.fold(
      0,
      (total, row) => total + row.values.outstanding,
    );
    final iOwe = expenses.fold(0, (total, row) => total + row.values.iOwe);
    final months = allPeriods
        ? ({for (final row in rows) row.entry.month}.toList()..sort())
        : [month];
    final extras = rows.isEmpty ? OtherExtras.none : rows.first.extras;
    final sharedExpenses = [
      for (final row in rows)
        if (extras.meta(row.entry) case final meta?) meta.expense,
    ];
    final groupBy = switch (summaryGroup) {
      'account' => const [OtherGroupBy.payWith],
      'group' => const [OtherGroupBy.group],
      'origin' => const [OtherGroupBy.source],
      _ => const <OtherGroupBy>[],
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Total de outras despesas: ${Money(gross).format()}',
                key: const ValueKey('movements-other-total'),
              ),
              Text(
                'A receber: ${Money(outstanding).format()}',
                key: const ValueKey('movements-outstanding'),
              ),
              if (iOwe > 0) Text('Eu devo: ${Money(iOwe).format()}'),
              TextButton.icon(
                key: const ValueKey('movements-summary'),
                icon: Icon(summaryOpen ? Icons.expand_less : Icons.expand_more),
                label: Text(
                  summaryOpen ? 'Ocultar resumo' : 'Ver resumo completo',
                ),
                onPressed: () => setState(() => summaryOpen = !summaryOpen),
              ),
            ],
          ),
          if (summaryOpen)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .33,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('Sem outras movimentações neste recorte.'),
                      )
                    else ...[
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final (key, label) in const [
                            ('person', 'Por pessoa'),
                            ('category', 'Categoria'),
                            ('account', 'Conta/cartão'),
                            ('group', 'Grupo'),
                            ('origin', 'Origem'),
                            ('entries', 'Lançamentos'),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: summaryGroup == key,
                              onSelected: (_) =>
                                  setState(() => summaryGroup = key),
                            ),
                        ],
                      ),
                      if (sharedExpenses.isNotEmpty)
                        SplitSummaries(
                          expenses: sharedExpenses,
                          title: 'Compartilhadas',
                          collapsible: true,
                          closed: _closedSummaryGroups,
                          onOpenChanged: (id, open) => setState(() {
                            if (open) {
                              _closedSummaryGroups.remove(id);
                            } else {
                              _closedSummaryGroups.add(id);
                            }
                          }),
                        ),
                      OtherSheet(
                        entries: [for (final row in rows) row.entry],
                        months: months,
                        byPerson: summaryGroup == 'person',
                        byCategory: summaryGroup == 'category',
                        groupBy: groupBy,
                        extras: extras,
                        onOpen: (entry) => _openOther(
                          context,
                          rows.firstWhere((row) => row.entry.id == entry.id),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _otherGridRow(
    BuildContext context,
    _TxEntry item,
    _OtherDetail other,
    int index,
    GridLayout layout,
  ) {
    if (layout.compact)
      return _movementRow(
        context,
        context.read<FinanceController>().engine,
        item,
        card: false,
      );
    final e = context.read<FinanceController>().engine;
    final tx = item.tx;
    final (category: category, :sub, :desc, :notes) = _cols(e, item);
    final (status, statusColor) = _txStatus(context, e, tx);
    Widget cell(GridColumn column) => switch (column) {
      GridColumn.kind => GridCell(child: EntryOriginLabel(_originOf(item))),
      GridColumn.amount => GridCell(
        right: true,
        child: MoneyText(_amount(item), showPlus: other.entry.isIncome),
      ),
      GridColumn.mine => GridCell(
        right: true,
        child: MoneyText(Money(other.values.myPart)),
      ),
      GridColumn.status => GridCell(
        child: NeonStatus(label: status, color: statusColor),
      ),
      _ => GridCell(
        child: Text(
          switch (column) {
            GridColumn.date => Dates.format(item.date),
            GridColumn.dueDate =>
              tx.dueDate == null ? '—' : Dates.format(tx.dueDate!),
            GridColumn.category => category,
            GridColumn.subcategory => sub.isEmpty ? '—' : sub,
            GridColumn.description => desc,
            GridColumn.notes => notes.isEmpty ? '—' : notes,
            GridColumn.split when other.values.outstanding > 0 =>
              'A receber ${Money(other.values.outstanding).format()}',
            _ => '—',
          },
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    };
    return GridRowShell(
      accent: other.entry.isIncome ? context.fin.positive : context.fin.expense,
      zebra: index.isOdd,
      height: GridLayout.rowH,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (col, width) in layout.cells)
            SizedBox(width: width, child: cell(col)),
          SizedBox(
            width: GridLayout.actionW,
            child: IconButton(
              tooltip: 'Abrir detalhes',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => _openOther(context, other),
            ),
          ),
        ],
      ),
    );
  }

  Widget _txRow(
    BuildContext context,
    FinanceController fc,
    _TxEntry it,
    int index,
    GridLayout layout,
  ) {
    if (it.other case final other?) {
      return _otherGridRow(context, it, other, index, layout);
    }
    final e = fc.engine;
    final tx = it.tx;
    final (category: catName, sub: subName, :desc, :notes) = _cols(e, it);
    final showSub = layout.shows(GridColumn.subcategory);
    final cat = e.data.categoryById[tx.categoryId];
    final catColor = tx.isTransfer
        ? context.fin.subtle
        : Color(cat?.color ?? context.fin.subtle.toARGB32());
    final isIncome = tx.type == TransactionType.income;
    final accent = tx.isTransfer
        ? context.fin.subtle
        : isIncome
        ? context.fin.positive
        : context.fin.expense;
    final cancelled = tx.status == TransactionStatus.cancelled;
    final completed = tx.status == TransactionStatus.completed;
    final overdue = e.isOverdue(tx);
    final (statusLabel, statusColor) = _txStatus(context, e, tx);
    // Status direto na grade, em lista suspensa. Compras no cartão seguem
    // o status da fatura.
    final canPick = tx.cardId == null;
    final status = Builder(
      builder: (cell) => NeonStatus(
        key: ValueKey('tx-status-${tx.id}-${tx.date.toIso8601String()}'),
        label: statusLabel,
        color: statusColor,
        done: completed,
        dropdown: true,
        tooltip: 'Alterar status',
        onTap: canPick ? () => _pickStatus(cell, fc, tx) : null,
      ),
    );
    final money = MoneyText(
      isIncome || tx.isTransfer ? it.amount : -it.amount,
      showPlus: isIncome,
      color: tx.isTransfer
          ? context.fin.subtle
          : isIncome
          ? context.fin.positive
          : null,
      style: context.text.bodyMedium?.copyWith(
        fontWeight: FontWeight.w700,
        decoration: cancelled ? TextDecoration.lineThrough : null,
      ),
    );
    final invoice = it.isCard ? e.invoiceOf(tx) : null;
    final invoiceLink = invoice == null
        ? null
        : InkWell(
            onTap: () => _openInvoice(invoice),
            borderRadius: BorderRadius.circular(4),
            child: Text(
              '${invoice.title} ›',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall?.copyWith(
                color: GridPalette.of(context).neon,
                fontWeight: FontWeight.w700,
              ),
            ),
          );
    final extras = [
      if (tx.isInstallment) tx.installmentLabel,
      if (invoice != null) 'compra ${Dates.formatShort(tx.date)}',
      if (tx.dueDate != null &&
          invoice == null &&
          Dates.dateOnly(tx.dueDate!) != Dates.dateOnly(tx.date) &&
          (layout.compact || !layout.shows(GridColumn.dueDate)))
        'vence ${Dates.formatShort(tx.dueDate!)}',
    ].join(' · ');
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final descStyle = context.text.bodyMedium?.copyWith(
      fontWeight: layout.compact ? FontWeight.w600 : null,
      decoration: cancelled ? TextDecoration.lineThrough : null,
    );
    void open() => push(context, TransactionDetailsScreen(tx: tx));
    Future<void> save(FinTransaction t) => saveTxInline(context, fc, t);
    final key = '${tx.id}-${tx.date.toIso8601String()}';

    if (layout.compact) {
      // No celular: data, descrição, categoria e valor também editam ali
      // mesmo; tocar no resto da linha abre os detalhes.
      final catLine = Row(
        children: [
          _Dot(catColor),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              [
                subName.isEmpty || !showSub ? catName : '$catName › $subName',
                if (extras.isNotEmpty) extras,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtle,
            ),
          ),
        ],
      );
      return GridRowShell(
        accent: accent,
        zebra: index.isOdd,
        dimmed: cancelled,
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
          child: Row(
            children: [
              InlinePickerCell(
                key: ValueKey('tx-edit-date-$key'),
                dense: true,
                tooltip: 'Alterar data',
                onPick: (_) => pickTxDate(context, fc, tx),
                display: _DateBadge(it.date),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InlineTextCell(
                      key: ValueKey('tx-edit-description-$key'),
                      dense: true,
                      value: tx.description,
                      hint: 'Descrição',
                      validate: (v) =>
                          v.isEmpty ? 'Informe uma descrição' : null,
                      onSubmit: (v) => save(tx.copyWith(description: v)),
                      display: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              desc,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: descStyle,
                            ),
                          ),
                          if (tx.isRecurring) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.autorenew,
                              size: 12,
                              color: context.fin.subtle,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    tx.isTransfer
                        ? catLine
                        : InlinePickerCell(
                            key: ValueKey('tx-edit-category-$key'),
                            dense: true,
                            tooltip: 'Alterar categoria',
                            onPick: (cell) =>
                                pickTxCategory(cell, fc, tx, onlyRoots: false),
                            display: catLine,
                          ),
                    ?invoiceLink,
                    if (notes.isNotEmpty && layout.shows(GridColumn.notes))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          children: [
                            Icon(
                              Icons.sticky_note_2_outlined,
                              size: 12,
                              color: context.fin.subtle,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                notes,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: subtle?.copyWith(
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    width: 112,
                    child: InlineTextCell(
                      key: ValueKey('tx-edit-amount-$key'),
                      dense: true,
                      right: true,
                      value: tx.amount.formatPlain(),
                      hint: '0,00',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validate: validateInlineAmount,
                      onSubmit: (v) =>
                          save(tx.copyWith(amount: Money.tryEval(v))),
                      display: money,
                    ),
                  ),
                  const SizedBox(height: 4),
                  status,
                ],
              ),
            ],
          ),
        ),
      );
    }

    // Edição direta na grade (como numa planilha). A compra no cartão
    // mostra a data da fatura, mas a edição altera a data da compra.
    final canCategorize = !tx.isTransfer;
    final catLabel = Row(
      children: [
        _Dot(catColor),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            showSub || subName.isEmpty ? catName : '$catName › $subName',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodyMedium,
          ),
        ),
      ],
    );
    final subLabel = Text(
      subName.isEmpty ? '—' : subName,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: subName.isEmpty ? subtle : context.text.bodyMedium,
    );

    Widget cell(GridColumn c) => switch (c) {
      GridColumn.date => InlinePickerCell(
        key: ValueKey('tx-edit-date-$key'),
        tooltip: invoice == null ? 'Alterar data' : 'Alterar data da compra',
        onPick: (_) => pickTxDate(context, fc, tx),
        display: Text(
          Dates.format(it.date),
          style: context.text.bodySmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      GridColumn.dueDate =>
        invoice != null
            ? GridCell(
                child: Tooltip(
                  message: 'Vencimento da fatura',
                  child: Text(
                    Dates.format(invoice.dueDate),
                    style: subtle?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              )
            : InlinePickerCell(
                key: ValueKey('tx-edit-due-$key'),
                tooltip: 'Alterar vencimento',
                onPick: (cell) => _pickDueDate(cell, fc, tx),
                display: Text(
                  tx.shownDueDate == null
                      ? '—'
                      : Dates.format(tx.shownDueDate!),
                  style: tx.shownDueDate == null
                      ? subtle
                      : context.text.bodySmall?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                          fontWeight: FontWeight.w600,
                          color: overdue ? context.fin.negative : null,
                        ),
                ),
              ),
      GridColumn.category =>
        canCategorize
            ? InlinePickerCell(
                key: ValueKey('tx-edit-category-$key'),
                tooltip: 'Alterar categoria',
                onPick: (cell) =>
                    pickTxCategory(cell, fc, tx, onlyRoots: showSub),
                display: catLabel,
              )
            : GridCell(child: catLabel),
      GridColumn.subcategory =>
        canCategorize && cat != null
            ? InlinePickerCell(
                key: ValueKey('tx-edit-subcategory-$key'),
                tooltip: 'Alterar subcategoria',
                onPick: (cell) => pickTxSubcategory(cell, fc, tx),
                display: subLabel,
              )
            : GridCell(child: subLabel),
      GridColumn.description => InlineTextCell(
        key: ValueKey('tx-edit-description-$key'),
        value: tx.description,
        hint: 'Descrição',
        validate: (v) => v.isEmpty ? 'Informe uma descrição' : null,
        onSubmit: (v) => save(tx.copyWith(description: v)),
        display: Row(
          children: [
            Flexible(
              child: Text(
                desc,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: descStyle,
              ),
            ),
            if (tx.isRecurring) ...[
              const SizedBox(width: 4),
              Icon(Icons.autorenew, size: 13, color: context.fin.subtle),
            ],
            if (extras.isNotEmpty) ...[
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  extras,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtle,
                ),
              ),
            ],
            if (invoiceLink != null) ...[
              const SizedBox(width: 8),
              Flexible(child: invoiceLink),
            ],
          ],
        ),
      ),
      GridColumn.notes => InlineTextCell(
        key: ValueKey('tx-edit-notes-$key'),
        value: tx.notes,
        hint: 'Observações',
        onSubmit: (v) => save(tx.copyWith(notes: v)),
        display: Text(
          notes.isEmpty ? '—' : notes,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: notes.isEmpty
              ? subtle
              : context.text.bodySmall?.copyWith(fontStyle: FontStyle.italic),
        ),
      ),
      GridColumn.amount => InlineTextCell(
        key: ValueKey('tx-edit-amount-$key'),
        value: tx.amount.formatPlain(),
        right: true,
        hint: '0,00',
        background: GridPalette.of(context).valueBg,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        validate: validateInlineAmount,
        onSubmit: (v) => save(tx.copyWith(amount: Money.tryEval(v))),
        display: Opacity(opacity: completed ? 1 : 0.8, child: money),
      ),
      GridColumn.mine =>
        tx.isTransfer
            ? GridCell(child: Text('—', style: subtle))
            : _mineCell(context, _mine(e, it), _amount(it)),
      GridColumn.status => GridCell(child: status),
      GridColumn.kind => GridCell(child: EntryOriginLabel(EntryOrigin.of(tx))),
      GridColumn.holder =>
        tx.isTransfer
            ? GridCell(child: Text('—', style: subtle))
            : InlinePickerCell(
                key: ValueKey('tx-edit-holder-$key'),
                tooltip: 'Alterar quem usou',
                onPick: (cell) => pickTxHolder(cell, fc, tx),
                display: Text(
                  fc.data.holderName(tx),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tx.holderId == null ? subtle : context.text.bodyMedium,
                ),
              ),
      GridColumn.split => InvoiceSplitCell(tx: tx, offerShare: false),
    };

    return GridRowShell(
      accent: accent,
      zebra: index.isOdd,
      dimmed: cancelled,
      height: GridLayout.rowH,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (c, w) in layout.cells) SizedBox(width: w, child: cell(c)),
          SizedBox(
            width: GridLayout.actionW,
            child: Center(
              child: IconButton(
                key: ValueKey('tx-open-$key'),
                tooltip: 'Abrir detalhes',
                visualDensity: VisualDensity.compact,
                iconSize: 20,
                color: GridPalette.of(context).neon,
                icon: const Icon(Icons.chevron_right),
                onPressed: open,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _invoiceRow(
    BuildContext context,
    _InvoiceEntry it,
    int index,
    GridLayout layout,
  ) {
    final inv = it.invoice;
    final slice = it.slice;
    final p = GridPalette.of(context);
    final n = inv.transactions.length;
    final partial = slice.amount != inv.total && !inv.isCredit;
    final info = [
      '$n ${n == 1 ? 'lançamento' : 'lançamentos'}',
      if (slice.settled)
        'paga ${Dates.formatShort(slice.date)}'
      else
        'vence ${Dates.formatShort(inv.dueDate)}',
      if (partial) 'parte de ${inv.total.format()}',
    ].join(' · ');
    final touch = isTouchPlatform;
    final selected = selectedInvoice == it.key;
    final status = NeonStatus(
      label: invoiceSliceStatus(inv, slice),
      color: invoiceSliceColor(context, inv, slice),
      done: slice.settled && inv.isSettled,
    );
    final money = MoneyText(
      -slice.amount,
      showPlus: slice.amount.isNegative,
      color: slice.amount.isNegative ? context.fin.positive : null,
      style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
    );
    final openBtn = IconButton(
      key: ValueKey('invoice-open-${inv.card.id}-${inv.key}'),
      tooltip: 'Abrir fatura',
      visualDensity: VisualDensity.compact,
      iconSize: 20,
      color: p.neon,
      icon: const Icon(Icons.chevron_right),
      onPressed: () => _openInvoice(inv),
    );
    final cardColor = Color(inv.card.color);
    final linkStyle = context.text.bodyMedium?.copyWith(
      color: p.neon,
      fontWeight: FontWeight.w600,
    );
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final title = Text(
      inv.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
    );

    if (layout.compact) {
      return GridRowShell(
        key: ValueKey('invoice-${inv.card.id}-${inv.key}'),
        accent: cardColor,
        zebra: index.isOdd,
        selected: selected,
        onTap: touch ? () => _openInvoice(inv) : () => _select(it),
        onDoubleTap: touch ? null : () => _openInvoice(inv),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 5, 0, 5),
          child: Row(
            children: [
              _DateBadge(it.date),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    title,
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(Icons.credit_card, size: 12, color: cardColor),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            info,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: subtle,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [money, const SizedBox(height: 4), status],
              ),
              openBtn,
            ],
          ),
        ),
      );
    }

    final showSub = layout.shows(GridColumn.subcategory);
    Widget cell(GridColumn c) => switch (c) {
      GridColumn.date => GridCell(
        child: Text(
          Dates.format(it.date),
          style: context.text.bodySmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      GridColumn.dueDate => GridCell(
        child: Text(
          Dates.format(inv.dueDate),
          style: context.text.bodySmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      GridColumn.category => GridCell(
        child: Row(
          children: [
            Icon(Icons.credit_card, size: 14, color: cardColor),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                showSub ? 'Cartão' : 'Cartão › ${inv.card.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: linkStyle,
              ),
            ),
          ],
        ),
      ),
      GridColumn.subcategory => GridCell(
        child: Text(
          inv.card.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodyMedium,
        ),
      ),
      GridColumn.description => GridCell(
        child: Row(
          children: [
            Flexible(flex: 3, child: title),
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Text(
                info,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subtle,
              ),
            ),
          ],
        ),
      ),
      GridColumn.notes => GridCell(child: Text('—', style: subtle)),
      GridColumn.amount => GridCell(
        right: true,
        background: p.valueBg,
        child: money,
      ),
      GridColumn.mine => _mineCell(
        context,
        _mine(context.read<FinanceController>().engine, it),
        _amount(it),
      ),
      GridColumn.status => GridCell(child: status),
      GridColumn.kind => const GridCell(
        child: EntryOriginLabel(EntryOrigin.invoice),
      ),
      GridColumn.holder ||
      GridColumn.split => GridCell(child: Text('—', style: subtle)),
    };

    return GridRowShell(
      key: ValueKey('invoice-${inv.card.id}-${inv.key}'),
      accent: cardColor,
      zebra: index.isOdd,
      selected: selected,
      height: GridLayout.rowH,
      onTap: touch ? () => _openInvoice(inv) : () => _select(it),
      onDoubleTap: touch ? null : () => _openInvoice(inv),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (c, w) in layout.cells) SizedBox(width: w, child: cell(c)),
          SizedBox(
            width: GridLayout.actionW,
            child: Center(child: openBtn),
          ),
        ],
      ),
    );
  }

  /// Vencimento do lançamento. Sem vencimento, abre direto o calendário;
  /// com vencimento, oferece alterar ou remover (despesas em conta sempre
  /// têm vencimento: só alterar).
  Future<void> _pickDueDate(
    BuildContext cell,
    FinanceController fc,
    FinTransaction tx,
  ) async {
    if (tx.dueDate != null && !tx.hasOwnDueDate) {
      final action = await showCellMenu(cell, const [
        CellMenuOption('change', 'Alterar vencimento'),
        CellMenuOption('clear', 'Remover vencimento'),
      ]);
      if (action == null || !cell.mounted) return;
      if (action == 'clear') {
        await saveTxInline(cell, fc, tx.copyWith(dueDate: null));
        return;
      }
    }
    final d = await showDatePicker(
      context: cell,
      initialDate: tx.shownDueDate ?? tx.date,
      firstDate: DateTime(2000),
      lastDate: DateTime(fc.today.year + 30),
      helpText: 'Data de vencimento',
      locale: const Locale('pt', 'BR'),
    );
    if (d == null || !cell.mounted) return;
    final due = Dates.dateOnly(d);
    final current = tx.shownDueDate;
    if (current != null && due == Dates.dateOnly(current)) return;
    // Despesa com vencimento na própria data não grava: acompanha a data.
    final keep = !tx.hasOwnDueDate || due != Dates.dateOnly(tx.date);
    await saveTxInline(cell, fc, tx.copyWith(dueDate: keep ? due : null));
  }

  void _select(_InvoiceEntry it) => setState(() => selectedInvoice = it.key);

  void _openInvoice(Invoice inv) {
    setState(() => selectedInvoice = '${inv.card.id}|${inv.key}');
    push(context, InvoiceDetailsScreen(cardId: inv.card.id, month: inv.month));
  }

  /// Lista de status do lançamento, aberta logo abaixo da célula.
  Future<void> _pickStatus(
    BuildContext cell,
    FinanceController fc,
    FinTransaction tx,
  ) async {
    final messenger = ScaffoldMessenger.of(cell);
    final choice = await showCellMenu<Object>(cell, [
      for (final s in TransactionStatus.values)
        CellMenuOption<Object>(
          s,
          statusOptionLabel(s, tx.type),
          color: statusOptionColor(cell, s),
          selected: s == tx.status,
        ),
      if (FinanceController.canSettle(tx))
        CellMenuOption<Object>(
          'settle',
          'Dar baixa… (data, valor, conta)',
          color: cell.fin.positive,
        ),
      if (FinanceController.canUnsettle(tx) && tx.settlement != null)
        CellMenuOption<Object>(
          'unsettle',
          'Estornar baixa',
          color: cell.fin.subtle,
        ),
    ]);
    if (choice == null || !cell.mounted) return;
    if (choice == 'settle') {
      await showSettleDialog(cell, fc, [tx]);
      return;
    }
    if (choice == 'unsettle') {
      await confirmUnsettle(cell, fc, [tx]);
      return;
    }
    final picked = choice as TransactionStatus;
    if (picked == tx.status) return;
    try {
      await fc.setStatusInline(tx, picked);
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Não foi possível alterar o status: $e')),
      );
    }
  }
}

/// Rótulo do status na lista suspensa ("Paga"/"Recebida" para concluída).
String statusOptionLabel(TransactionStatus s, TransactionType type) =>
    switch (s) {
      TransactionStatus.planned => 'Prevista',
      TransactionStatus.pending => 'Pendente',
      TransactionStatus.completed => switch (type) {
        TransactionType.income => 'Recebida',
        TransactionType.expense => 'Paga',
        TransactionType.transfer => 'Concluída',
      },
      TransactionStatus.cancelled => 'Cancelada',
    };

Color statusOptionColor(BuildContext context, TransactionStatus s) =>
    switch (s) {
      TransactionStatus.planned => context.colors.primary,
      TransactionStatus.pending => context.fin.warning,
      TransactionStatus.completed => context.fin.positive,
      TransactionStatus.cancelled => context.fin.subtle,
    };

typedef _Cols = ({String category, String sub, String desc, String notes});

/// Item da lista: lançamento (ou parte de uma compra no cartão) ou fatura.
sealed class _Entry {
  DateTime get date;
  DateTime get createdAt;
}

typedef _OtherDetail = ({
  OtherEntry entry,
  OtherRowValues values,
  String? sharedId,
  OtherExtras extras,
});

class _TxEntry extends _Entry {
  final FinTransaction tx;
  @override
  final DateTime date;

  /// Valor exibido (parte da compra quando a fatura foi paga em partes).
  final Money amount;

  /// Compra no cartão exibida individualmente (mostra a fatura).
  final bool isCard;
  final _OtherDetail? other;
  _TxEntry(this.tx, this.date, this.amount, {this.isCard = false, this.other});
  @override
  DateTime get createdAt => tx.createdAt;
}

class _InvoiceEntry extends _Entry {
  final Invoice invoice;
  final InvoiceSlice slice;
  _InvoiceEntry(this.invoice, this.slice);
  String get key => '${invoice.card.id}|${invoice.key}';
  @override
  DateTime get date => slice.date;
  @override
  DateTime get createdAt => invoice.dueDate;
}

/// Compras de outras despesas e compartilhadas feitas no mesmo cartão (e na
/// mesma fatura), reunidas em uma linha. Os detalhes listam cada compra.
class _CardGroupEntry extends _Entry {
  final String key;
  final String cardName;
  final Color? cardColor;
  final DateTime? dueDate;
  final List<_TxEntry> items;
  _CardGroupEntry({
    required this.key,
    required this.cardName,
    required this.cardColor,
    required this.dueDate,
    required this.items,
  });

  @override
  DateTime get date =>
      dueDate ??
      items.map((it) => it.date).reduce((a, b) => a.isAfter(b) ? a : b);
  @override
  DateTime get createdAt => date;

  String get title => '$cardName – ${YearMonth.of(dueDate ?? date).shortLabel}';

  int get outstanding =>
      items.fold(0, (total, it) => total + it.other!.values.outstanding);
  int get myPart =>
      items.fold(0, (total, it) => total + it.other!.values.myPart);
}

/// Barra inferior do modo de seleção: quantos títulos, total em aberto e
/// as ações em lote (dar baixa, estornar).
class _SelectionBar extends StatelessWidget {
  final List<_Entry> entries;
  final List<_Entry> selectable;
  final ValueChanged<List<_Entry>> onSelectAll;
  final VoidCallback onClear;
  final VoidCallback onClose;
  final ValueChanged<List<_Entry>> onSettle;
  final ValueChanged<List<_Entry>> onUnsettle;
  const _SelectionBar({
    required this.entries,
    required this.selectable,
    required this.onSelectAll,
    required this.onClear,
    required this.onClose,
    required this.onSettle,
    required this.onUnsettle,
  });

  static bool _open(_Entry it) => switch (it) {
    _TxEntry(:final tx) => FinanceController.canSettle(tx),
    _InvoiceEntry(:final invoice) =>
      !invoice.isSettled && invoice.remaining.isPositive,
    _CardGroupEntry() => false,
  };

  static Money _value(_Entry it) => switch (it) {
    _TxEntry(:final tx) => tx.amount,
    _InvoiceEntry(:final invoice) => invoice.remaining,
    _CardGroupEntry() => Money.zero,
  };

  @override
  Widget build(BuildContext context) {
    final open = entries.where(_open).toList();
    final done = [
      for (final it in entries)
        if (it case _TxEntry(:final tx) when FinanceController.canUnsettle(tx))
          it,
    ];
    var pay = Money.zero, receive = Money.zero;
    for (final it in open) {
      if (it case _TxEntry(:final tx) when tx.type == TransactionType.income) {
        receive += _value(it);
      } else {
        pay += _value(it);
      }
    }
    final openAll = selectable.where(_open).toList();
    final today = DateTime.now();
    final overdue = [
      for (final it in openAll)
        if (it case _TxEntry(:final tx)
            when Dates.dateOnly(tx.effectiveDueDate)
                .isBefore(Dates.dateOnly(today)))
          it,
    ];
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return Material(
      elevation: 8,
      color: context.colors.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: 'Sair da seleção',
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entries.isEmpty
                        ? 'Marque os títulos'
                        : '${entries.length} selecionado${entries.length == 1 ? '' : 's'}',
                    style: context.text.titleSmall,
                  ),
                  if (open.isNotEmpty)
                    Text(
                      [
                        if (pay.isPositive) 'a pagar ${pay.format()}',
                        if (receive.isPositive) 'a receber ${receive.format()}',
                      ].join(' · '),
                      style: subtle,
                    ),
                ],
              ),
              TextButton(
                key: const ValueKey('pick-open'),
                onPressed: openAll.isEmpty ? null : () => onSelectAll(openAll),
                child: Text('Em aberto (${openAll.length})'),
              ),
              if (overdue.isNotEmpty)
                TextButton(
                  key: const ValueKey('pick-overdue'),
                  onPressed: () => onSelectAll(overdue),
                  child: Text('Vencidos (${overdue.length})'),
                ),
              if (entries.isNotEmpty)
                TextButton(onPressed: onClear, child: const Text('Limpar')),
              if (done.isNotEmpty)
                OutlinedButton.icon(
                  key: const ValueKey('bulk-unsettle'),
                  icon: const Icon(Icons.undo),
                  label: Text('Estornar (${done.length})'),
                  onPressed: () => onUnsettle(done),
                ),
              FilledButton.icon(
                key: const ValueKey('bulk-settle'),
                icon: const Icon(Icons.check),
                label: Text(
                  open.isEmpty ? 'Dar baixa' : 'Dar baixa (${open.length})',
                ),
                onPressed: open.isEmpty ? null : () => onSettle(open),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Indicadores do período no padrão da Projeção.
class _MovementKpis extends StatelessWidget {
  final Money income;
  final Money incomeOpen;
  final Money expenses;
  final Money expensesOpen;
  final bool budget;
  const _MovementKpis({
    required this.income,
    required this.incomeOpen,
    required this.expenses,
    required this.expensesOpen,
    required this.budget,
  });

  @override
  Widget build(BuildContext context) {
    final net = income - expenses;
    final open = incomeOpen - expensesOpen;
    String openText(Money v, String done) =>
        v.isZero ? done : 'em aberto ${v.format()}';
    return KpiRow(
      tiles: [
        KpiTile(
          key: const ValueKey('tx-kpi-income'),
          label: budget ? 'Receitas do orçamento' : 'Receitas',
          value: income,
          detail: openText(incomeOpen, 'Tudo recebido'),
          detailColor: incomeOpen.isZero ? null : context.fin.warning,
          icon: Icons.south_west,
          color: context.fin.income,
        ),
        KpiTile(
          key: const ValueKey('tx-kpi-expenses'),
          label: budget ? 'Despesas do orçamento' : 'Despesas',
          value: expenses,
          detail: openText(expensesOpen, 'Tudo pago'),
          detailColor: expensesOpen.isZero ? null : context.fin.warning,
          icon: Icons.north_east,
          color: context.fin.expense,
        ),
        KpiTile(
          key: const ValueKey('tx-kpi-net'),
          label: 'Resultado',
          value: net,
          colorize: true,
          detail: net.isNegative
              ? 'Gastou mais do que entrou'
              : 'Sobrou no período',
          detailColor: net.isNegative ? context.fin.negative : null,
          icon: Icons.balance,
          color: net.isNegative ? context.fin.negative : context.colors.primary,
          highlight: net.isNegative,
        ),
        KpiTile(
          key: const ValueKey('tx-kpi-open'),
          label: 'Saldo em aberto',
          value: open,
          colorize: true,
          detail:
              'a pagar ${expensesOpen.format()} · a receber ${incomeOpen.format()}',
          icon: Icons.schedule,
          color: open.isNegative ? context.fin.warning : context.fin.positive,
        ),
      ],
    );
  }
}

/// Filtros rápidos ao lado do mês: movimento (um ou vários) e situação
/// (Pendentes ou Concluídas). Tocar de novo desmarca; nada marcado = tudo.
/// Usam o mesmo filtro do painel, então os dois ficam sempre iguais.
class _QuickFilters extends StatelessWidget {
  final TxListFilter filter;

  /// Recebe a mudança a aplicar sobre o filtro atual (toques seguidos somam).
  final ValueChanged<TxListFilter Function(TxListFilter)> onChanged;
  const _QuickFilters({required this.filter, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final fin = context.fin;
    final open = _isOpenFilter(filter.statuses);
    final done = _isDoneFilter(filter.statuses);

    Widget type(TransactionType t, String label, Color color) {
      final on = filter.types.contains(t);
      return _QuickSegment(
        key: ValueKey('tx-quick-${t.name}'),
        label: label,
        tooltip: on ? 'Desmarcar $label' : 'Mostrar $label',
        color: color,
        selected: on,
        onTap: () => onChanged(
          (f) => f.copyWith(
            types: on ? ({...f.types}..remove(t)) : {...f.types, t},
          ),
        ),
      );
    }

    return SingleChildScrollView(
      key: const ValueKey('tx-quick-filters'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _QuickGroup([
            type(TransactionType.income, 'Receitas', fin.income),
            type(TransactionType.expense, 'Despesas', fin.expense),
            type(
              TransactionType.transfer,
              'Transferências',
              context.colors.primary,
            ),
          ]),
          const SizedBox(width: 8),
          _QuickGroup([
            _QuickSegment(
              key: const ValueKey('tx-quick-open'),
              label: 'Pendentes',
              tooltip: open
                  ? 'Desmarcar Pendentes'
                  : 'Mostrar o que está em aberto (previstas e pendentes)',
              color: fin.warning,
              selected: open,
              onTap: () => onChanged(
                (f) => f.copyWith(statuses: open ? const {} : _openStatuses),
              ),
            ),
            _QuickSegment(
              key: const ValueKey('tx-quick-done'),
              label: 'Concluídas',
              tooltip: done
                  ? 'Desmarcar Concluídas'
                  : 'Mostrar o que já foi pago ou recebido',
              color: fin.positive,
              selected: done,
              onTap: () => onChanged(
                (f) => f.copyWith(
                  statuses: done
                      ? const {}
                      : const {TransactionStatus.completed},
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Moldura discreta, igual à do seletor de contas, com opções lado a lado.
class _QuickGroup extends StatelessWidget {
  final List<Widget> children;
  const _QuickGroup(this.children);

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).cardColor,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: context.fin.gridLine),
    ),
    child: Padding(
      padding: const EdgeInsets.all(2),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

class _QuickSegment extends StatelessWidget {
  final String label;
  final String tooltip;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  const _QuickSegment({
    super.key,
    required this.label,
    required this.tooltip,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.16) : null,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected
                  ? color.withValues(alpha: 0.7)
                  : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: context.text.labelLarge?.copyWith(
              color: selected ? null : context.fin.subtle,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Campos do painel de filtros da lista de transações.
List<Widget> txFilterFields(
  BuildContext context,
  FinanceController fc,
  TxListFilter f,
  ValueChanged<TxListFilter> set,
) {
  final d = fc.data;
  Widget group<T extends Enum>(
    String key,
    String label,
    List<T> values,
    String Function(T) name,
    Set<T> sel,
    TxListFilter Function(Set<T>) apply,
  ) => FilterChipGroup(
    keyName: 'tx-filter-$key',
    label: label,
    onClear: () => set(apply(const {})),
    options: [
      for (final v in values)
        (
          key: v.name,
          label: name(v),
          color: null,
          selected: sel.contains(v),
          onTap: () =>
              set(apply(sel.contains(v) ? ({...sel}..remove(v)) : {...sel, v})),
        ),
    ],
  );

  Widget select(
    String key,
    String label,
    Map<String, String> options,
    Set<String> sel,
    TxListFilter Function(Set<String>) apply, {
    String allLabel = 'Todos',
  }) => FilterSelect<String>(
    key: ValueKey('filter-$key'),
    keyName: 'tx-filter-$key',
    label: label,
    allLabel: allLabel,
    options: options,
    selected: sel,
    onChanged: (v) => set(apply(v)),
  );

  return [
    group(
      'types',
      'Movimento',
      TransactionType.values,
      (t) => t.label,
      f.types,
      (v) => f.copyWith(types: v),
    ),
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilterChipGroup(
          keyName: 'tx-filter-statuses',
          label: 'Situação',
          onClear: () => set(f.withoutStatuses()),
          options: [
            (
              key: 'open',
              label: 'Saldo em aberto',
              color: null,
              selected: _isOpenFilter(f.statuses),
              onTap: () => set(
                f.copyWith(
                  statuses: _isOpenFilter(f.statuses)
                      ? const {}
                      : _openStatuses,
                ),
              ),
            ),
            for (final status in TransactionStatus.values)
              (
                key: status.name,
                label: status.label,
                color: null,
                selected:
                    !_isOpenFilter(f.statuses) && f.statuses.contains(status),
                onTap: () {
                  final selected = _isOpenFilter(f.statuses)
                      ? <TransactionStatus>{}
                      : {...f.statuses};
                  if (!selected.add(status)) selected.remove(status);
                  set(f.copyWith(statuses: selected));
                },
              ),
          ],
        ),
        Text(
          'Em aberto inclui os status Prevista e Pendente.',
          style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
        ),
      ],
    ),
    select(
      'location',
      'Conta ou cartão',
      {
        for (final a in d.accounts)
          if (f.showInactive || a.active || f.locations.contains('a:${a.id}'))
            'a:${a.id}': a.name,
        for (final c in d.cards)
          if (f.showInactive || c.active || f.locations.contains('c:${c.id}'))
            'c:${c.id}': c.name,
      },
      f.locations,
      (v) => f.copyWith(locations: v),
    ),
    ShowInactiveField(
      keyName: 'tx-filter-inactive',
      value: f.showInactive,
      onChanged: (v) => set(
        f.copyWith(
          showInactive: v,
          // Ao ocultar, sai da seleção o que é inativo.
          locations: v
              ? f.locations
              : {
                  for (final l in f.locations)
                    if (!fc.isInactiveLocation(l)) l,
                },
        ),
      ),
    ),
    FilterCheckList(
      label: 'Categoria do lançamento',
      keyName: 'tx-filter-category',
      onClear: () => set(f.withoutCategory()),
      options: [
        for (final c in d.categories)
          (
            key: c.id,
            label: fc.engine.categoryLabel(c.id),
            color: Color(c.color),
            selected: f.categoryIds.contains(c.id),
            onTap: () {
              final selected = {...f.categoryIds};
              if (!selected.add(c.id)) selected.remove(c.id);
              set(f.copyWith(categoryIds: selected));
            },
          ),
      ],
    ),
    select(
      'project',
      'Projeto',
      {for (final p in d.projects) p.id: p.name},
      f.projectIds,
      (v) => f.copyWith(projectIds: v),
    ),
    if (fc.allTags.isNotEmpty)
      select(
        'tag',
        'Tag',
        {for (final t in fc.allTags) t: t},
        f.tags,
        (v) => f.copyWith(tags: v),
        allLabel: 'Todas',
      ),
    if (d.hasDependents)
      select(
        'holder',
        'Quem usou',
        {for (final n in holderNames(d)) n: n},
        f.holders,
        (v) => f.copyWith(holders: v),
      ),
  ];
}

/// Data compacta (dia/mês + dia da semana) das linhas no celular.
class _DateBadge extends StatelessWidget {
  final DateTime date;
  const _DateBadge(this.date);

  @override
  Widget build(BuildContext context) {
    const wd = ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'];
    final p = GridPalette.of(context);
    return Container(
      width: 44,
      padding: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: p.neon.withValues(alpha: 0.07),
        border: Border.all(color: p.neon.withValues(alpha: 0.25), width: 0.8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            Dates.formatShort(date),
            style: context.text.labelMedium?.copyWith(
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            wd[date.weekday - 1].toUpperCase(),
            style: context.text.labelSmall?.copyWith(
              color: p.neon,
              fontSize: 9,
              letterSpacing: 1,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Ponto luminoso com a cor da categoria.
class _Dot extends StatelessWidget {
  final Color color;
  const _Dot(this.color);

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
