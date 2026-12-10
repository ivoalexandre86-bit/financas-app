import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../data/auth_service.dart';
import '../../../data/cloud/account_api.dart';
import '../../../domain/engine/other_entries_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/other_entry.dart';
import '../../../domain/models/shared.dart' show ShareGroup;
import '../../../state/auth_controller.dart';
import '../../../state/finance_controller.dart';
import '../../../domain/engine/projection_filter.dart' show MonthRange;
import '../account/account_members_screen.dart';
import '../projection/projection_screen.dart' show MonthRangeDialog;
import '../shared/group_screen.dart' show createGroupFlow;
import '../shared/shared_expense_screen.dart';
import '../shared/shared_screen.dart'
    show
        SharedGroupsScreen,
        SharedSummaryScreen,
        newSharedExpense,
        pickTransactionToShare;
import '../shared/shared_invites.dart';
import '../shared/shared_budget_dialog.dart';
import '../shared/split_inline.dart' show SplitSummaries;
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/filters_panel.dart';
import '../../widgets/header_actions.dart';
import '../../widgets/form_fields.dart';
import '../../widgets/remembered_filters.dart';
import '../../widgets/sort_grid.dart';
import 'sim_common.dart';
import 'other_grid.dart';
import 'other_receivables.dart';
import 'other_shared.dart';
import 'other_sheet.dart';

Color payStatusColor(BuildContext context, PayStatus? s) => switch (s) {
  PayStatus.paid => context.fin.positive,
  PayStatus.partial => Colors.amber.shade800,
  PayStatus.pending => context.fin.negative,
  null => context.fin.subtle,
};

Widget payStatusPill(BuildContext context, PayStatus? s, {String? label}) =>
    Pill(label ?? s?.label ?? 'Sem divisão', color: payStatusColor(context, s));

String _typeNoun(TransactionType t) =>
    t == TransactionType.income ? 'receita' : 'despesa';

/// Lista de "Outras despesas" ou "Outras receitas", com resumo e filtros.
class OtherEntriesView extends StatefulWidget {
  final TransactionType type;
  final YearMonth? initialMonth;
  const OtherEntriesView({super.key, required this.type, this.initialMonth});

  /// Pedido de abrir já filtrado (ex.: o antigo botão "Compartilhadas").
  static final requestedSource = ValueNotifier<OtherSource?>(null);

  @override
  State<OtherEntriesView> createState() => _OtherEntriesViewState();
}

class _OtherEntriesViewState extends State<OtherEntriesView>
    with RememberedFilters {
  /// 'all', 'y:2026' ou 'm:2026-10'. Padrão: mês atual.
  late String period = 'm:${(widget.initialMonth ?? YearMonth.now()).key}';
  Set<String> personIds = {};
  Set<PayStatus> statuses = {};
  String query = '';

  /// null = todos; true = só vinculados; false = só não vinculados.
  bool? linked;
  bool showDeleted = false;

  /// Planilha (meses em colunas) em vez da lista agrupada por mês.
  bool sheet = false;
  bool sheetByPerson = false;
  bool sheetByCategory = false;

  /// Outras despesas e/ou compartilhadas (vazio = as duas).
  Set<OtherSource> sources = {};

  /// Grupos das despesas compartilhadas (vazio = todos).
  Set<String> groupIds = {};

  /// Níveis de agrupamento da grade, na ordem escolhida (vazio = lista).
  /// Padrão: Tipo › Cartão/conta (outras despesas do titular e, separadas,
  /// as compartilhadas por cartão ou conta).
  List<OtherGroupBy> groupBy = [];

  /// Ainda sem escolha do usuário: com compartilhadas, vale [defaultGroupBy]
  /// em "Por lançamento" (as outras despesas pelo valor do titular, sem
  /// abrir por pessoa).
  bool groupByDefault = true;
  static const defaultGroupBy = [OtherGroupBy.source, OtherGroupBy.payWith];

  /// [groupByDefault] valendo nesta montagem da tela (só com compartilhadas).
  bool _defaultOn = false;

  /// Período da visão mês a mês, como na Projeção: 3/6/12/24 meses a partir
  /// do mês inicial, ou personalizado (preset nulo).
  int? sheetPreset = 12;
  MonthRange sheetRange = MonthRange.starting(YearMonth.now(), 12);

  /// Painéis recolhíveis: resumo completo (lembrado) e "Como funciona?".
  bool summaryOpen = false;
  bool helpOpen = false;

  /// Quadros das compartilhadas que o usuário fechou (abertos por padrão,
  /// com os % editáveis à vista).
  Set<String> splitClosed = {};

  final searchCtrl = TextEditingController();

  @override
  String get filterKey => 'other-${widget.type.name}';

  @override
  Map<String, Object?> filtersToJson() => {
    'period': period,
    'person': FilterJson.ids(personIds),
    'status': FilterJson.enums(statuses),
    'linked': linked,
    'deleted': showDeleted,
    'sheet': sheet,
    'byPerson': sheetByPerson,
    'byCategory': sheetByCategory,
    'sources': FilterJson.enums(sources),
    'groups': FilterJson.ids(groupIds),
    if (!groupByDefault) 'groupBy': [for (final g in groupBy) g.name],
    'sheetPreset': sheetPreset,
    'sheetFrom': sheetRange.from.key,
    'sheetTo': sheetRange.to.key,
    'summaryOpen': summaryOpen,
    'splitClosed': FilterJson.ids(splitClosed),
  };

  @override
  void restoreFilters(Map<String, Object?> j, FinanceController fc) {
    // Quem abriu a tela já num mês (drill-down) vê esse mês.
    final p = j['period'];
    if (widget.initialMonth == null &&
        p is String &&
        (p == 'all' || p.startsWith('y:') || p.startsWith('m:'))) {
      if (p.startsWith('m:')) YearMonth.parse(p.substring(2)); // valida
      period = p;
    }
    // Pessoas de "Outras despesas" ou participantes das compartilhadas.
    personIds = FilterJson.idsOrOne(j['person'])
        .where((id) => id.startsWith('sh~') || fc.personById(id) != null)
        .toSet();
    statuses = FilterJson.enumsOrOne(PayStatus.values, j['status']);
    linked = j['linked'] as bool?;
    showDeleted = j['deleted'] as bool? ?? false;
    sheet = j['sheet'] as bool? ?? false;
    sheetByPerson = j['byPerson'] as bool? ?? false;
    sheetByCategory = j['byCategory'] as bool? ?? false;
    sources = FilterJson.enumsOrOne(OtherSource.values, j['sources']);
    groupIds = FilterJson.idsOrOne(j['groups'], null);
    final gb = j['groupBy'];
    groupByDefault = gb is! List;
    groupBy = [
      if (gb is List)
        for (final n in gb) ?FilterJson.enumOrNull(OtherGroupBy.values, n),
    ].toSet().toList();
    final from = j['sheetFrom'], to = j['sheetTo'];
    if (from is String && to is String) {
      try {
        final r = MonthRange(YearMonth.parse(from), YearMonth.parse(to));
        if (r.from <= r.to) sheetRange = r;
      } on FormatException {
        // mantém o padrão
      }
    }
    summaryOpen = j['summaryOpen'] as bool? ?? false;
    splitClosed = FilterJson.idsOrOne(j['splitClosed'], null);
    sheetPreset = (j['sheetPreset'] as num?)?.toInt();
    if (!j.containsKey('sheetPreset')) sheetPreset = 12;
  }

  @override
  void initState() {
    super.initState();
    _takeRequest();
    OtherEntriesView.requestedSource.addListener(_takeRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || isIncome) return;
      final sc = sharedControllerOf(context, listen: false);
      if (sc != null) sc.refresh();
    });
  }

  void _takeRequest() {
    final r = OtherEntriesView.requestedSource.value;
    if (r == null || isIncome) return;
    OtherEntriesView.requestedSource.value = null;
    if (mounted) setFilters(() => sources = {r});
  }

  void _setSheetPreset(int months) => setFilters(() {
    sheetPreset = months;
    sheetRange = MonthRange.starting(sheetRange.from, months);
  });

  void _shiftSheet(int months) => setFilters(
    () => sheetRange = MonthRange(
      sheetRange.from.add(months),
      sheetRange.to.add(months),
    ),
  );

  /// Volta para o período que começa no mês atual (mesmo tamanho).
  void _sheetToday() => setFilters(
    () => sheetRange = MonthRange.starting(
      YearMonth.now(),
      sheetRange.months.length,
    ),
  );

  /// Mês ou ano anterior/seguinte na visão em grade.
  void _shiftPeriod(int step) {
    if (period.startsWith('m:')) {
      final m = YearMonth.parse(period.substring(2)).add(step);
      setFilters(() => period = 'm:${m.key}');
    } else if (period.startsWith('y:')) {
      final y = int.parse(period.substring(2)) + step;
      setFilters(() => period = 'y:$y');
    }
  }

  Future<void> _customSheetRange() async {
    final r = await showDialog<MonthRange>(
      context: context,
      builder: (_) => MonthRangeDialog(initial: sheetRange),
    );
    if (r != null) {
      setFilters(() {
        sheetRange = r;
        sheetPreset = null;
      });
    }
  }

  @override
  void dispose() {
    OtherEntriesView.requestedSource.removeListener(_takeRequest);
    searchCtrl.dispose();
    super.dispose();
  }

  int get _activeFilters => [
    query.trim().isNotEmpty,
    // Na visão mês a mês vale o período da barra, não o filtro de mês.
    !sheet && period != 'all',
    personIds.isNotEmpty,
    statuses.isNotEmpty,
    linked != null,
    showDeleted,
    sources.isNotEmpty,
    groupIds.isNotEmpty,
  ].where((b) => b).length;

  void _clearFilters() => setFilters(() {
    searchCtrl.clear();
    query = '';
    period = 'all';
    personIds = {};
    statuses = {};
    linked = null;
    showDeleted = false;
    sources = {};
    groupIds = {};
  });

  bool get isIncome => widget.type == TransactionType.income;

  bool _inPeriod(OtherEntry e) {
    if (sheet) {
      return e.month >= sheetRange.from && e.month <= sheetRange.to;
    }
    if (period == 'all') return true;
    if (period.startsWith('y:')) {
      return '${e.month.year}' == period.substring(2);
    }
    return e.month == YearMonth.parse(period.substring(2));
  }

  /// Colunas da visão mês a mês: todos os meses do período, mesmo vazios.
  List<YearMonth> _sheetMonths() => sheetRange.months;

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    // Compartilhadas (grupos na nuvem) entram junto com as outras despesas.
    final sc = isIncome ? null : sharedControllerOf(context);
    final withShared = sc != null && sc.loaded;
    final (sharedEntries, extras) = withShared
        ? OtherExtras.fromShared(sc.state)
        : (const <OtherEntry>[], OtherExtras.none);
    final me = {...fc.meIds, ...extras.meIds};
    bool wants(OtherSource s) =>
        sc == null || sources.isEmpty || sources.contains(s);
    final ofType = [
      if (wants(OtherSource.other))
        ...fc.otherEntries.where((e) => e.type == widget.type),
      if (wants(OtherSource.shared)) ...sharedEntries,
    ];
    // Cadastros vinculados ao mesmo usuário são a mesma pessoa no filtro.
    final who = PersonUnifier.of(fc.people, extras);
    final wanted = {for (final id in personIds) who.keyOf(id)};
    final values = <String, OtherRowValues>{};
    OtherRowValues valuesOf(OtherEntry e) =>
        values[e.id] ??= OtherRowValues.of(e, me, extras);
    final q = query.trim().toLowerCase();
    final list =
        ofType.where((e) {
          if (e.isDeleted != showDeleted) return false;
          if (!_inPeriod(e)) return false;
          final meta = extras.meta(e);
          if (personIds.isNotEmpty) {
            final hit = e.allocations.any(
              (a) => wanted.contains(who.keyOf(a.personId)),
            );
            if (!hit) return false;
          }
          if (groupIds.isNotEmpty &&
              meta != null &&
              !groupIds.contains(meta.expense.groupId)) {
            return false;
          }
          if (statuses.isNotEmpty && !statuses.contains(valuesOf(e).status)) {
            return false;
          }
          if (linked != null && e.linked != linked) return false;
          return q.isEmpty ||
              e.description.toLowerCase().contains(q) ||
              e.notes.toLowerCase().contains(q) ||
              (meta?.groupName.toLowerCase().contains(q) ?? false);
        }).toList()..sort((a, b) {
          final c = a.month.compareTo(b.month);
          return c != 0 ? c : a.description.compareTo(b.description);
        });
    final sum = _Totals([
      for (final e in list.where((e) => !e.isDeleted)) (e, valuesOf(e)),
    ]);
    final onlyShared =
        sc != null &&
        sources.length == 1 &&
        sources.first == OtherSource.shared;
    final months = {for (final e in ofType) e.month}.toList()
      ..sort((a, b) => b.compareTo(a));
    final years = {for (final m in months) m.year}.toList()..sort();
    final periodOptions = {
      'all': 'Todos os meses',
      for (final y in years.reversed) 'y:$y': 'Ano $y',
      for (final m in months) 'm:${m.key}': m.shortLabel,
    };
    if (!periodOptions.containsKey(period)) {
      periodOptions[period] = period.startsWith('m:')
          ? YearMonth.parse(period.substring(2)).shortLabel
          : 'Ano ${period.substring(2)}';
    }
    final selMonth = period.startsWith('m:')
        ? YearMonth.parse(period.substring(2))
        : null;
    // Uma opção por pessoa real (vinculados ao mesmo usuário juntos).
    final personOptions = <String, String>{};
    final seenPeople = <String>{};
    for (final id in [...fc.people.map((p) => p.id), ...extras.names.keys]) {
      final k = who.keyOf(id);
      if (seenPeople.add(k)) {
        personOptions[id] = who.labelOf(k) ?? extras.name(id) ?? '?';
      }
    }
    final account = fc.otherAccount;
    final groups = withShared ? sc.state.groups : const <ShareGroup>[];
    final invites = withShared ? sc.state.invites.length : 0;

    // Níveis do "Agrupar por" que valem aqui (Tipo e Grupo só com
    // compartilhadas).
    _defaultOn = groupByDefault && sc != null;
    final groupLevels = _defaultOn
        ? defaultGroupBy
        : [
            for (final g in groupBy)
              if (sc != null ||
                  (g != OtherGroupBy.source && g != OtherGroupBy.group))
                g,
          ];

    void open(OtherEntry e) {
      final meta = extras.meta(e);
      if (meta != null) {
        push(context, SharedExpenseScreen(expenseId: meta.expense.id));
      } else {
        push(context, OtherEntryScreen(entryId: e.id));
      }
    }

    final filterButton = FilterButton(
      keyPrefix: 'oe',
      active: _activeFilters,
      panel: FilterPanel(
        keyPrefix: 'oe',
        active: _activeFilters,
        onClear: _clearFilters,
        fields: (context) => [
          FilterSearchField(
            keyName: 'oe-search',
            controller: searchCtrl,
            onChanged: (v) => setFiltersUnsaved(() => query = v),
          ),
          if (sc != null)
            FilterSelect<OtherSource>(
              keyName: 'oe-source-filter',
              label: 'Tipo',
              allLabel: 'Todas',
              selected: sources,
              options: {for (final s in OtherSource.values) s: s.label},
              onChanged: (v) => setFilters(() => sources = v),
            ),
          if (sheet)
            Text(
              'Na visão mês a mês o período é escolhido nos botões acima '
              'da grade (3, 6, 12, 24 meses ou personalizado).',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            )
          else
            FilterSelect<String>(
              keyName: 'oe-period',
              label: 'Mês/ano',
              multiple: false,
              allLabel: null,
              selected: {period},
              active: period != 'all',
              onClear: () => setFilters(() => period = 'all'),
              options: periodOptions,
              onChanged: (v) =>
                  setFilters(() => period = v.firstOrNull ?? 'all'),
            ),
          FilterSelect<String>(
            keyName: 'oe-person',
            label: 'Pessoa',
            allLabel: 'Todas',
            selected: personIds,
            options: personOptions,
            onChanged: (v) => setFilters(() => personIds = v),
          ),
          if (groups.length > 1)
            FilterSelect<String>(
              keyName: 'oe-group',
              label: 'Grupo (compartilhadas)',
              allLabel: 'Todos',
              selected: groupIds,
              options: {for (final g in groups) g.id: g.name},
              onChanged: (v) => setFilters(() => groupIds = v),
            ),
          FilterSelect<PayStatus>(
            keyName: 'oe-status',
            label: isIncome ? 'Recebimento' : 'Pagamento',
            selected: statuses,
            options: {for (final s in PayStatus.values) s: s.label},
            onChanged: (v) => setFilters(() => statuses = v),
          ),
          FilterSelect<bool>(
            keyName: 'oe-linked',
            label: 'Orçamento',
            multiple: false,
            selected: {?linked},
            options: const {true: 'Vinculados', false: 'Não vinculados'},
            onChanged: (v) => setFilters(() => linked = v.firstOrNull),
          ),
          FilterChip(
            label: const Text('Excluídos'),
            selected: showDeleted,
            onSelected: (v) => setFilters(() => showDeleted = v),
          ),
        ],
      ),
    );
    final phone = isPhone(context);
    final title = sheet
        ? '${sheetRange.from.shortLabel} – ${sheetRange.to.shortLabel}'
        : periodOptions[period] ?? '';
    void toggleHelp([bool? v]) => setState(() => helpOpen = v ?? !helpOpen);

    // Ação principal: criar. Só compartilhadas → nova compartilhada.
    final newLabel = 'Nova ${_typeNoun(widget.type)}';
    void newOther() => editOtherEntry(
      context,
      type: widget.type,
      month: selMonth ?? YearMonth.now(),
    );
    final (String, String, IconData, VoidCallback)? primary = onlyShared
        ? sc.managedGroups.isNotEmpty
              ? (
                  'oe-shared-new',
                  'Nova compartilhada',
                  Icons.group_add_outlined,
                  () => newSharedExpense(context),
                )
              : withShared && groups.isEmpty
              ? (
                  'oe-shared-create-group',
                  'Criar grupo',
                  Icons.group_add_outlined,
                  () => createGroupFlow(context),
                )
              : null
        : wants(OtherSource.other)
        ? ('oe-new-${widget.type.name}', newLabel, Icons.add, newOther)
        : null;
    final Widget? primaryButton = primary == null
        ? null
        : phone
        ? IconButton.filled(
            key: ValueKey(primary.$1),
            tooltip: primary.$2,
            onPressed: primary.$4,
            icon: Icon(primary.$3),
          )
        : FilledButton.icon(
            key: ValueKey(primary.$1),
            onPressed: primary.$4,
            icon: Icon(primary.$3),
            label: Text(primary.$2),
          );

    // Ações secundárias num menu só (⋯).
    final menuItems = <Widget>[
      if (wants(OtherSource.other)) ...[
        if (primary?.$1 != 'oe-new-${widget.type.name}')
          _menuItem('oe-menu-new', newLabel, Icons.add, newOther),
        _menuItem(
          'oe-people',
          'Pessoas (${fc.people.length})',
          Icons.group_outlined,
          () => editPersons(context),
        ),
      ],
      if (sc != null && wants(OtherSource.shared)) ...[
        if (sc.managedGroups.isNotEmpty) ...[
          if (primary?.$1 != 'oe-shared-new')
            _menuItem(
              'oe-shared-new',
              'Nova compartilhada',
              Icons.group_add_outlined,
              () => newSharedExpense(context),
            ),
          _menuItem(
            'oe-shared-existing',
            'Compartilhar lançada',
            Icons.call_split,
            () => pickTransactionToShare(context),
          ),
        ] else if (withShared &&
            groups.isEmpty &&
            primary?.$1 != 'oe-shared-create-group')
          _menuItem(
            'oe-shared-create-group',
            'Criar grupo para compartilhar',
            Icons.group_add_outlined,
            () => createGroupFlow(context),
          ),
        _menuItem(
          'oe-shared-groups',
          'Grupos (${groups.length})',
          Icons.groups_outlined,
          () => push(context, const SharedGroupsScreen()),
          badge: invites,
        ),
        _menuItem(
          'oe-menu-summary',
          'Resumo das compartilhadas',
          Icons.insights_outlined,
          () => push(context, const SharedSummaryScreen()),
        ),
        _menuItem(
          'oe-menu-shared-account',
          'Compartilhadas no orçamento…',
          Icons.account_balance_outlined,
          () => editSharedBudget(context),
        ),
        if (phone)
          _menuItem(
            'oe-menu-refresh',
            'Atualizar compartilhadas',
            Icons.refresh,
            sc.refresh,
          ),
      ],
      const Divider(height: 1),
      _menuItem(
        'oe-menu-help',
        'Como funciona?',
        Icons.help_outline,
        () => toggleHelp(true),
      ),
    ];
    final moreButton = MenuAnchor(
      menuChildren: menuItems,
      builder: (context, ctl, _) => IconButton(
        key: const ValueKey('oe-more'),
        tooltip: 'Mais ações',
        onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
        icon: Badge(
          isLabelVisible: invites > 0,
          label: Text('$invites'),
          child: const Icon(Icons.more_horiz),
        ),
      ),
    );

    // Dentro de Movimentações os botões vão para a barra de título.
    final actions = <Widget>[
      if (sc != null && !phone)
        if (sc.loading)
          const Padding(
            padding: EdgeInsets.all(14),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else
          IconButton(
            key: const ValueKey('oe-shared-refresh'),
            tooltip: 'Atualizar compartilhadas',
            icon: const Icon(Icons.refresh),
            onPressed: sc.refresh,
          ),
      filterButton,
      moreButton,
      if (primaryButton != null) ...[const SizedBox(width: 4), primaryButton],
    ];
    final inHeader = HeaderActionsScope.publish(context, actions);

    // Contexto que define os valores exibidos (conta e "minha parte").
    final contextChips = <Widget>[
      if (wants(OtherSource.other))
        PopupMenuButton<String>(
          key: const ValueKey('oe-account'),
          tooltip: 'Conta usada no orçamento',
          onSelected: (id) => runAction(context, () => fc.setOtherAccount(id)),
          itemBuilder: (_) => [
            for (final a in fc.activeAccounts)
              CheckedPopupMenuItem(
                value: a.id,
                checked: a.id == account?.id,
                child: Text(a.name),
              ),
          ],
          child: Chip(
            avatar: const Icon(Icons.account_balance_outlined, size: 16),
            label: Text('Conta: ${account?.name ?? 'nenhuma'}'),
          ),
        ),
      if (sc != null && wants(OtherSource.shared))
        ActionChip(
          key: const ValueKey('oe-shared-account'),
          tooltip: 'Conta e valor das compartilhadas no orçamento',
          onPressed: () => editSharedBudget(context),
          avatar: const Icon(Icons.groups_outlined, size: 16),
          label: Text(sharedBudgetLabel(fc)),
        ),
    ];

    final helpToggle = Semantics(
      expanded: helpOpen,
      child: TextButton.icon(
        key: const ValueKey('oe-help-toggle'),
        onPressed: toggleHelp,
        icon: const Icon(Icons.help_outline, size: 18),
        label: Text(helpOpen ? 'Fechar ajuda' : 'Como funciona?'),
      ),
    );

    return ListView(
      key: const PageStorageKey('oe-list'),
      padding: EdgeInsets.fromLTRB(16, phone ? 8 : 12, 16, 96),
      children: [
        if (!inHeader)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: actions,
            ),
          ),
        // Uma grade só (outras despesas e compartilhadas juntas): o "Tipo"
        // fica no filtro e como nível de agrupamento; ao lado, o contexto.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            _groupByButton(sc != null),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [...contextChips, if (!phone) helpToggle],
            ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          child: helpOpen
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _HowItWorks(
                    isIncome: isIncome,
                    withShared: sc != null,
                    onClose: () => toggleHelp(false),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        if (sc != null && wants(OtherSource.shared))
          const SharedInvitesCard(padding: EdgeInsets.only(top: 12)),
        if (account == null && wants(OtherSource.other))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Cadastre uma conta para que os lançamentos entrem no orçamento.',
              style: TextStyle(color: context.fin.negative),
            ),
          ),
        if (sc != null && !withShared && wants(OtherSource.shared))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: sc.error != null
                ? Text(
                    'Não foi possível carregar as compartilhadas: ${sc.error}',
                    style: TextStyle(color: context.fin.negative),
                  )
                : const LinearProgressIndicator(),
          ),
        const SizedBox(height: 12),
        _summary(
          context,
          sum,
          onlyShared,
          sc != null && wants(OtherSource.shared),
        ),
        const SizedBox(height: 12),
        _controls(context, title, periodOptions),
        if (selMonth != null && !sheet && wants(OtherSource.other)) ...[
          const SizedBox(height: 12),
          _MonthLine(type: widget.type, month: selMonth),
        ],
        const SizedBox(height: 12),
        if (withShared && !isIncome)
          Builder(
            builder: (context) {
              final shared = [
                for (final e in list)
                  if (extras.meta(e) case final m? when !e.isDeleted) m.expense,
              ];
              if (shared.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SplitSummaries(
                  expenses: shared,
                  title: 'Compartilhadas · $title'.trim(),
                  collapsible: true,
                  closed: splitClosed,
                  onOpenChanged: (id, open) => setFilters(
                    () => splitClosed = open
                        ? ({...splitClosed}..remove(id))
                        : {...splitClosed, id},
                  ),
                ),
              );
            },
          ),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: EmptyState(
              icon: isIncome
                  ? Icons.savings_outlined
                  : Icons.receipt_long_outlined,
              title: ofType.isEmpty
                  ? onlyShared
                        ? 'Nenhuma despesa compartilhada ainda'
                        : 'Nenhuma ${_typeNoun(widget.type)} ainda'
                  : 'Nada com esses filtros',
            ),
          )
        else if (sheet)
          OtherSheet(
            entries: list,
            months: _sheetMonths(),
            byPerson: sheetByPerson && !_defaultOn,
            byCategory: sheetByCategory && !isIncome && !_defaultOn,
            extras: extras,
            groupBy: groupLevels,
            onOpen: open,
          )
        else
          OtherGrid(
            entries: list,
            isIncome: isIncome,
            extras: extras,
            showSource: sc != null,
            groupBy: groupLevels,
            onOpen: open,
          ),
      ],
    );
  }

  /// "Agrupar por": níveis da tabela dinâmica, na ordem em que foram
  /// marcados. Tipo e Grupo só fazem sentido com compartilhadas.
  Widget _groupByButton(bool withShared) {
    final options = [
      for (final g in OtherGroupBy.values)
        if (withShared ||
            (g != OtherGroupBy.source && g != OtherGroupBy.group))
          g,
    ];
    final current = _defaultOn
        ? [...defaultGroupBy]
        : groupBy.where(options.contains).toList();
    void toggle(OtherGroupBy g) => setFilters(() {
      groupByDefault = false;
      groupBy = current.contains(g)
          ? (current..remove(g))
          : [...current, g];
    });
    return MenuAnchor(
      menuChildren: [
        for (final g in options)
          CheckboxMenuButton(
            key: ValueKey('oe-group-by-${g.name}'),
            value: current.contains(g),
            closeOnActivate: false,
            onChanged: (_) => toggle(g),
            child: Text(
              current.contains(g)
                  ? '${current.indexOf(g) + 1}. ${g.label}'
                  : g.label,
            ),
          ),
        if (current.isNotEmpty) ...[
          const Divider(height: 1),
          MenuItemButton(
            key: const ValueKey('oe-group-by-clear'),
            leadingIcon: const Icon(Icons.clear, size: 18),
            onPressed: () => setFilters(() {
              groupByDefault = false;
              groupBy = [];
            }),
            child: const Text('Sem agrupamento'),
          ),
        ],
      ],
      builder: (context, ctl, _) => ActionChip(
        key: const ValueKey('oe-group-by'),
        tooltip: 'Agrupar a grade em níveis, com subtotais',
        avatar: const Icon(Icons.account_tree_outlined, size: 16),
        label: Text(
          current.isEmpty
              ? 'Agrupar por…'
              : 'Agrupar: ${current.map((g) => g.label).join(' › ')}',
        ),
        onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
      ),
    );
  }

  Widget _menuItem(
    String key,
    String label,
    IconData icon,
    VoidCallback onPressed, {
    int badge = 0,
  }) => MenuItemButton(
    key: ValueKey(key),
    leadingIcon: Badge(
      isLabelVisible: badge > 0,
      label: Text('$badge'),
      child: Icon(icon, size: 20),
    ),
    onPressed: onPressed,
    child: Text(label),
  );

  /// Faixa compacta com os totais principais; "Ver resumo completo" abre o
  /// restante (atribuído, recebido, situação e o resumo das compartilhadas).
  Widget _summary(
    BuildContext context,
    _Totals sum,
    bool onlyShared,
    bool sharedActions,
  ) {
    final neg = context.fin.negative, pos = context.fin.positive;
    final main = <Widget>[
      if (isIncome) ...[
        _figure(
          context,
          null,
          'Previsto',
          sum.total,
          Icons.event_note_outlined,
        ),
        _figure(
          context,
          null,
          'A receber',
          sum.outstanding,
          Icons.schedule,
          neg,
        ),
      ] else if (onlyShared) ...[
        _figure(
          context,
          'oe-kpi-group-total',
          'Total do grupo',
          sum.total,
          Icons.groups_outlined,
        ),
        _figure(
          context,
          'oe-kpi-to-receive',
          'A receber',
          sum.outstanding,
          Icons.call_received,
          pos,
        ),
        _figure(
          context,
          'oe-kpi-i-owe',
          'Eu devo',
          sum.iOwe,
          Icons.call_made,
          neg,
        ),
      ] else ...[
        _figure(
          context,
          'oe-kpi-total',
          'Total de despesas',
          sum.total,
          Icons.receipt_long_outlined,
        ),
        _figure(
          context,
          'oe-kpi-outstanding',
          'A receber',
          sum.outstanding,
          Icons.schedule,
          neg,
        ),
        if (sum.iOwe > 0)
          _figure(
            context,
            'oe-kpi-i-owe',
            'Eu devo',
            sum.iOwe,
            Icons.call_made,
            neg,
          ),
      ],
    ];
    final toggle = Semantics(
      expanded: summaryOpen,
      child: TextButton.icon(
        key: const ValueKey('oe-summary-toggle'),
        onPressed: () => setFilters(() => summaryOpen = !summaryOpen),
        iconAlignment: IconAlignment.end,
        icon: Icon(summaryOpen ? Icons.expand_less : Icons.expand_more),
        label: Text(
          summaryOpen ? 'Ocultar resumo completo' : 'Ver resumo completo',
        ),
      ),
    );
    final rest = KpiWrap(
      width: 190,
      children: (kpiW) => [
        if (isIncome)
          SimKpi(
            width: kpiW,
            label: 'Recebido',
            value: fmtCents(sum.received),
            icon: Icons.check_circle_outline,
            color: pos,
          )
        else if (onlyShared)
          SimKpi(
            key: const ValueKey('oe-kpi-my-part'),
            width: kpiW,
            label: 'Minha parte',
            value: fmtCents(sum.myPart),
            icon: Icons.person_outline,
          )
        else ...[
          SimKpi(
            key: const ValueKey('oe-kpi-assigned'),
            width: kpiW,
            label: 'Atribuído a outras pessoas',
            value: fmtCents(sum.assigned),
            icon: Icons.group_outlined,
          ),
          SimKpi(
            key: const ValueKey('oe-kpi-received'),
            width: kpiW,
            label: 'Recebido',
            value: fmtCents(sum.received),
            icon: Icons.check_circle_outline,
            color: pos,
          ),
        ],
        _counts(context, sum, kpiW),
      ],
    );
    return Card(
      key: const ValueKey('oe-summary'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 6,
              children: [
                Wrap(spacing: 28, runSpacing: 8, children: main),
                toggle,
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: !summaryOpen
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      key: const ValueKey('oe-summary-full'),
                      padding: const EdgeInsets.fromLTRB(0, 10, 6, 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          rest,
                          if (sharedActions || !isIncome) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (!isIncome)
                                  FilledButton.tonalIcon(
                                    key: const ValueKey('oe-receivables'),
                                    onPressed: () => push(
                                      context,
                                      const ReceivablesScreen(),
                                    ),
                                    icon: const Icon(Icons.done_all),
                                    label: const Text('Dar baixa no a receber'),
                                  ),
                                if (sharedActions)
                                  OutlinedButton.icon(
                                    key: const ValueKey('oe-shared-summary'),
                                    onPressed: () => push(
                                      context,
                                      const SharedSummaryScreen(),
                                    ),
                                    icon: const Icon(Icons.insights_outlined),
                                    label: const Text(
                                      'Resumo das compartilhadas',
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _figure(
    BuildContext context,
    String? key,
    String label,
    int cents,
    IconData icon, [
    Color? color,
  ]) => Column(
    key: key == null ? null : ValueKey(key),
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color ?? context.fin.subtle),
          const SizedBox(width: 5),
          Text(
            label,
            style: context.text.labelMedium?.copyWith(
              color: context.fin.subtle,
            ),
          ),
        ],
      ),
      const SizedBox(height: 2),
      Text(
        fmtCents(cents),
        style: context.text.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );

  /// Barra única: modo de visualização, agrupamento e período.
  Widget _controls(
    BuildContext context,
    String rangeLabel,
    Map<String, String> periodOptions,
  ) {
    final group = _defaultOn
        ? 'entry'
        : sheetByCategory && !isIncome
        ? 'category'
        : sheetByPerson
        ? 'person'
        : 'entry';
    const groupLabels = {
      'entry': 'Por lançamento',
      'person': 'Por pessoa',
      'category': 'Por categoria',
    };
    final hint = group == 'category'
        ? 'Toque numa categoria para ver os lançamentos dela.'
        : group == 'person'
        ? 'Toque numa pessoa para abrir cartões, contas e lançamentos dela. '
              'Botão direito (ou toque longo) numa linha mostra mais ações.'
        : 'Toque num lançamento para abrir os valores por pessoa; toque num '
              'valor para abrir o mês.';
    final left = <Widget>[
      _Pick(
        keyName: 'oe-view',
        tooltip: 'Modo de visualização',
        icon: sheet ? Icons.bar_chart : Icons.grid_on_outlined,
        label: Text(sheet ? 'Mês a mês' : 'Grade'),
        items: [
          _PickItem(
            'oe-view-grid',
            'Grade',
            () => setFilters(() => sheet = false),
            checked: !sheet,
            icon: Icons.grid_on_outlined,
          ),
          _PickItem(
            'oe-view-sheet',
            'Mês a mês',
            () => setFilters(() => sheet = true),
            checked: sheet,
            icon: Icons.calendar_view_month_outlined,
          ),
        ],
      ),
      if (sheet)
        _Pick(
          keyName: 'oe-sheet-group',
          tooltip: 'Agrupar linhas',
          icon: group == 'category'
              ? Icons.category_outlined
              : group == 'person'
              ? Icons.person_outline
              : Icons.list_alt,
          label: Text(groupLabels[group]!),
          items: [
            for (final g in groupLabels.keys)
              if (g != 'category' || !isIncome)
                _PickItem(
                  'oe-sheet-group-$g',
                  groupLabels[g]!,
                  () => setFilters(() {
                    // Pessoa/categoria saem do agrupamento padrão.
                    if (_defaultOn && g != 'entry') {
                      groupByDefault = false;
                      groupBy = [];
                    }
                    sheetByPerson = g == 'person';
                    sheetByCategory = g == 'category';
                  }),
                  checked: g == group,
                ),
          ],
        ),
      Tooltip(
        key: const ValueKey('oe-view-hint'),
        message: sheet
            ? hint
            : 'Toque numa linha para abrir a despesa; use a seta da linha '
                  'para ver os valores por pessoa.',
        triggerMode: TooltipTriggerMode.tap,
        showDuration: const Duration(seconds: 6),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
            Icons.info_outline,
            size: 18,
            color: context.fin.subtle,
            semanticLabel: 'Dica',
          ),
        ),
      ),
    ];
    final canShift = period != 'all';
    final right = sheet
        ? <Widget>[
            IconButton(
              key: const ValueKey('oe-sheet-prev'),
              tooltip: 'Voltar 1 mês',
              onPressed: () => _shiftSheet(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            _Pick(
              keyName: 'oe-sheet-period',
              tooltip: 'Período',
              icon: Icons.date_range,
              label: Text(rangeLabel, key: const ValueKey('oe-sheet-range')),
              items: [
                for (final m in [3, 6, 12, 24])
                  _PickItem(
                    'oe-sheet-preset-$m',
                    '$m meses',
                    () => _setSheetPreset(m),
                    checked: sheetPreset == m,
                  ),
                _PickItem(
                  'oe-sheet-custom',
                  'Personalizado…',
                  _customSheetRange,
                  checked: sheetPreset == null,
                ),
                null,
                _PickItem(
                  'oe-sheet-today',
                  'Começar no mês atual',
                  _sheetToday,
                  icon: Icons.today_outlined,
                ),
                _PickItem(
                  'oe-sheet-prev-year',
                  'Voltar 1 ano',
                  () => _shiftSheet(-12),
                  icon: Icons.keyboard_double_arrow_left,
                ),
                _PickItem(
                  'oe-sheet-next-year',
                  'Avançar 1 ano',
                  () => _shiftSheet(12),
                  icon: Icons.keyboard_double_arrow_right,
                ),
              ],
            ),
            IconButton(
              key: const ValueKey('oe-sheet-next'),
              tooltip: 'Avançar 1 mês',
              onPressed: () => _shiftSheet(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ]
        : <Widget>[
            IconButton(
              key: const ValueKey('oe-period-prev'),
              tooltip: period.startsWith('y:')
                  ? 'Ano anterior'
                  : 'Mês anterior',
              onPressed: canShift ? () => _shiftPeriod(-1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            _Pick(
              keyName: 'oe-period-pick',
              tooltip: 'Período',
              icon: Icons.date_range,
              label: Text(
                periodOptions[period] ?? '',
                key: const ValueKey('oe-period-label'),
              ),
              items: [
                _PickItem(
                  'oe-period-current',
                  'Mês atual',
                  () => setFilters(() => period = 'm:${YearMonth.now().key}'),
                  icon: Icons.today_outlined,
                ),
                null,
                for (final e in periodOptions.entries)
                  _PickItem(
                    'oe-period-${e.key}',
                    e.value,
                    () => setFilters(() => period = e.key),
                    checked: e.key == period,
                  ),
              ],
            ),
            IconButton(
              key: const ValueKey('oe-period-next'),
              tooltip: period.startsWith('y:') ? 'Próximo ano' : 'Próximo mês',
              onPressed: canShift ? () => _shiftPeriod(1) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ];
    return Wrap(
      key: const ValueKey('oe-controls'),
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: left,
        ),
        Row(mainAxisSize: MainAxisSize.min, children: right),
      ],
    );
  }

  Widget _counts(BuildContext context, _Totals s, double width) => SizedBox(
    width: width,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Situação',
              style: context.text.labelMedium?.copyWith(
                color: context.fin.subtle,
              ),
            ),
            const SizedBox(height: 6),
            Text('${s.pending} pendentes'),
            Text('${s.partial} parciais'),
            Text('${s.paid} pagos'),
          ],
        ),
      ),
    ),
  );
}

/// Uma opção de [_Pick] (nulo no menu = divisor).
class _PickItem {
  final String key;
  final String label;
  final VoidCallback onPressed;
  final bool checked;
  final IconData? icon;
  const _PickItem(
    this.key,
    this.label,
    this.onPressed, {
    this.checked = false,
    this.icon,
  });
}

/// Botão que mostra a escolha atual e abre as opções (toque ou teclado).
class _Pick extends StatelessWidget {
  final String keyName;
  final String tooltip;
  final IconData icon;
  final Widget label;
  final List<_PickItem?> items;
  const _Pick({
    required this.keyName,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.items,
  });

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final it in items)
        if (it == null)
          const Divider(height: 1)
        else
          MenuItemButton(
            key: ValueKey(it.key),
            leadingIcon: Icon(
              it.checked ? Icons.check : it.icon,
              size: 18,
              color: it.checked ? context.colors.primary : null,
            ),
            onPressed: it.onPressed,
            child: Text(
              it.label,
              style: it.checked
                  ? TextStyle(
                      fontWeight: FontWeight.w700,
                      color: context.colors.primary,
                    )
                  : null,
            ),
          ),
    ],
    builder: (context, ctl, _) => Semantics(
      expanded: ctl.isOpen,
      child: Tooltip(
        message: tooltip,
        child: OutlinedButton(
          key: ValueKey(keyName),
          onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            visualDensity: VisualDensity.compact,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18),
              const SizedBox(width: 8),
              label,
              const SizedBox(width: 4),
              Icon(
                ctl.isOpen ? Icons.expand_less : Icons.expand_more,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Explicação geral de como as outras despesas entram no orçamento.
class _HowItWorks extends StatelessWidget {
  final bool isIncome;
  final bool withShared;
  final VoidCallback onClose;
  const _HowItWorks({
    required this.isIncome,
    required this.withShared,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final style = context.text.bodyMedium;
    final points = isIncome
        ? const [
            'Receitas avulsas (aluguel recebido, ajuda de alguém...).',
            'As vinculadas entram no orçamento como uma linha "Outras '
                'receitas" por mês, na conta escolhida em "Conta".',
          ]
        : [
            'Despesas que você paga e divide com outras pessoas.',
            'As vinculadas entram no orçamento como uma linha "Outras '
                'despesas" por mês (como a fatura do cartão), na conta '
                'escolhida em "Conta".',
            'Cada reembolso recebido vira uma receita na data do pagamento. '
                'O que não for dividido fica com você.',
            if (withShared)
              'As compartilhadas são as despesas dos seus grupos: cada pessoa '
                  'vê a própria parte no orçamento. "Compartilhadas: conta · '
                  'total/minha parte" define como elas entram no seu.',
            'Os quadros "Compartilhadas" mostram a divisão do grupo no '
                'período: abra um para ver e ajustar o % de cada pessoa.',
          ];
    return Card(
      key: const ValueKey('oe-help'),
      margin: EdgeInsets.zero,
      color: context.colors.primaryContainer.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.help_outline,
                  size: 18,
                  color: context.colors.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('Como funciona?', style: context.text.titleSmall),
                ),
                IconButton(
                  key: const ValueKey('oe-help-close'),
                  tooltip: 'Fechar ajuda',
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            for (final p in points)
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: style),
                    Expanded(child: Text(p, style: style)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Totais das linhas exibidas (outras despesas e compartilhadas).
class _Totals {
  int total = 0, assigned = 0, received = 0, outstanding = 0;
  int iOwe = 0, myPart = 0;
  int pending = 0, partial = 0, paid = 0;

  _Totals(Iterable<(OtherEntry, OtherRowValues)> rows) {
    for (final (e, v) in rows) {
      total += e.amount;
      if (e.isIncome) {
        received += e.received;
        outstanding += e.amount - e.received;
      } else {
        assigned += v.assigned;
        received += v.received;
        outstanding += v.outstanding;
        iOwe += v.iOwe;
        myPart += v.myPart;
      }
      switch (v.status) {
        case PayStatus.pending:
          pending++;
        case PayStatus.partial:
          partial++;
        case PayStatus.paid:
          paid++;
        case null:
      }
    }
  }
}

/// Como o mês aparece no orçamento: a linha consolidada.
class _MonthLine extends StatelessWidget {
  final TransactionType type;
  final YearMonth month;
  const _MonthLine({required this.type, required this.month});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final tx = fc.data.transactions
        .where((t) => OtherSync.isMonthLine(t.id, type, month))
        .firstOrNull;
    final n = fc.otherEntries
        .where(
          (e) => e.type == type && e.month == month && e.linked && !e.isDeleted,
        )
        .length;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.link),
        title: Text(
          tx == null
              ? 'Nada deste mês no orçamento'
              : 'No orçamento: "${tx.description}" em ${Dates.format(tx.date)}',
        ),
        subtitle: Text(
          tx == null
              ? 'Nenhum lançamento vinculado em ${month.shortLabel}.'
              : '$n ${n == 1 ? 'lançamento consolidado' : 'lançamentos consolidados'}'
                    ' · ${tx.status == TransactionStatus.completed ? 'pago' : 'pendente'}',
        ),
        trailing: tx == null
            ? null
            : Text(fmtCents(tx.amount.cents), style: context.text.titleMedium),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Cadastro de pessoas

Future<void> editPersons(BuildContext context, {AccountApi? api}) async {
  final fc = context.read<FinanceController>();
  final me = Provider.of<AuthController?>(context, listen: false)?.user;
  final r = await showDialog<List<Person>>(
    context: context,
    builder: (_) => PersonsDialog(
      people: fc.people,
      api: api ?? accountApiOf(context),
      me: me,
    ),
  );
  if (r == null || !context.mounted) return;
  final used = {
    for (final e in fc.otherEntries)
      for (final a in e.allocations) a.personId,
    for (final e in fc.otherEntries)
      for (final p in e.payments) p.personId,
  };
  final ids = r.map((p) => p.id).toSet();
  final removedUsed = fc.people
      .where((p) => !ids.contains(p.id) && used.contains(p.id))
      .map((p) => p.name)
      .toList();
  if (removedUsed.isNotEmpty) {
    showMessage(
      context,
      '${removedUsed.join(', ')} tem lançamentos e não pode ser removido.',
      error: true,
    );
    return;
  }
  await runAction(context, () => fc.savePeople(r));
}

/// Cadastro das pessoas das Outras despesas. Cada pessoa pode ser só um
/// nome ou ficar vinculada a um usuário do sistema (alguém com login no app,
/// como o dono da conta e as pessoas da conta).
class PersonsDialog extends StatefulWidget {
  final List<Person> people;

  /// Nulo sem a conta na nuvem: aí só dá para cadastrar nomes.
  final AccountApi? api;
  final AppUser? me;
  const PersonsDialog({super.key, required this.people, this.api, this.me});

  @override
  State<PersonsDialog> createState() => _PersonsDialogState();
}

class _PersonsDialogState extends State<PersonsDialog> {
  late final rows = [
    for (final p in widget.people)
      (p, TextEditingController(text: p.name), FocusNode()),
  ];
  late final isMe = {
    for (final p in widget.people)
      if (p.isMe) p.id,
  };

  /// Vínculo de cada linha com um usuário do sistema (id da pessoa → usuário).
  late final links = <String, KnownPerson>{
    for (final p in widget.people)
      if (p.userId != null) p.id: KnownPerson(p.userId!, p.name, p.email ?? ''),
  };

  Future<List<KnownPerson>>? _users;

  @override
  void initState() {
    super.initState();
    if (rows.isEmpty) _add();
  }

  void _add({KnownPerson? user}) {
    final f = FocusNode();
    final p = Person(
      id: newId('pp_'),
      name: '',
      color: simColors[rows.length % simColors.length],
    );
    rows.add((
      p,
      TextEditingController(text: user == null ? '' : _nameOf(user)),
      f,
    ));
    if (user != null) {
      links[p.id] = user;
      if (user.userId == widget.me?.id) {
        isMe
          ..clear()
          ..add(p.id);
      }
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => f.requestFocus());
    }
  }

  static String _nameOf(KnownPerson u) => u.name.isEmpty ? u.email : u.name;

  /// Escolhe um usuário do sistema que ainda não está vinculado.
  Future<KnownPerson?> _pickUser({String? exceptRow}) {
    final api = widget.api!;
    _users ??= systemUsers(api, widget.me);
    final users = _users!;
    return showDialog<KnownPerson>(
      context: context,
      builder: (_) => KnownPeopleDialog(
        load: () => users,
        title: 'Usuário do sistema',
        emptyText:
            'Nenhum usuário encontrado. Aparecem aqui você, as pessoas da '
            'conta e quem já divide despesas com você.',
        exclude: {
          for (final e in links.entries)
            if (e.key != exceptRow) e.value.userId,
        },
      ),
    );
  }

  Future<void> _addUser() async {
    final u = await _pickUser();
    if (u == null || !mounted) return;
    setState(() => _add(user: u));
  }

  Future<void> _link(Person p, TextEditingController name) async {
    final u = await _pickUser(exceptRow: p.id);
    if (u == null || !mounted) return;
    setState(() {
      links[p.id] = u;
      if (name.text.trim().isEmpty) name.text = _nameOf(u);
      if (u.userId == widget.me?.id) {
        isMe
          ..clear()
          ..add(p.id);
      }
    });
  }

  @override
  void dispose() {
    for (final r in rows) {
      r.$2.dispose();
      r.$3.dispose();
    }
    super.dispose();
  }

  /// Linha de uma pessoa: avatar, nome, "Sou eu", vínculo e remover. A
  /// vinculada fica destacada e mostra o usuário (nome e e-mail) embaixo.
  Widget _personRow(
    BuildContext context,
    int i,
    (Person, TextEditingController, FocusNode) r,
  ) {
    final cs = Theme.of(context).colorScheme;
    final link = links[r.$1.id];
    final canLink = widget.api != null;
    final initial = r.$2.text.trim().isEmpty
        ? '?'
        : r.$2.text.trim().characters.first.toUpperCase();
    return Container(
      key: ValueKey('oe-person-row-$i'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
      decoration: BoxDecoration(
        color: link == null
            ? null
            : cs.primaryContainer.withValues(alpha: 0.35),
        border: Border.all(
          color: link == null ? cs.outlineVariant : cs.primary,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Badge(
                isLabelVisible: link != null,
                backgroundColor: cs.primary,
                offset: const Offset(4, 18),
                label: const Icon(Icons.link, size: 10, color: Colors.white),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: Color(r.$1.color),
                  child: Text(
                    initial,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: ValueKey('oe-person-name-$i'),
                  controller: r.$2,
                  focusNode: r.$3,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Nome',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              FilterChip(
                label: const Text('Sou eu'),
                selected: isMe.contains(r.$1.id),
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() {
                  isMe.clear();
                  if (v) isMe.add(r.$1.id);
                }),
              ),
              if (canLink || link != null)
                link == null
                    ? IconButton(
                        key: ValueKey('oe-person-link-$i'),
                        tooltip: 'Vincular a usuário do sistema',
                        icon: const Icon(Icons.link),
                        onPressed: () => _link(r.$1, r.$2),
                      )
                    : IconButton(
                        key: ValueKey('oe-person-unlink-$i'),
                        tooltip: 'Desvincular de ${link.email}',
                        icon: const Icon(Icons.link_off),
                        onPressed: () => setState(() => links.remove(r.$1.id)),
                      ),
              IconButton(
                tooltip: 'Remover',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setState(() {
                  links.remove(r.$1.id);
                  rows.removeAt(i);
                }),
              ),
            ],
          ),
          if (link != null)
            Padding(
              padding: const EdgeInsets.only(left: 42, top: 6),
              child: Row(
                key: ValueKey('oe-person-user-$i'),
                children: [
                  Icon(Icons.verified_user, size: 16, color: cs.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(text: 'Usuário do sistema: '),
                          TextSpan(
                            text: link.email,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      style: context.text.bodySmall?.copyWith(
                        color: cs.onPrimaryContainer,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canLink = widget.api != null;
    return AlertDialog(
      title: const Text('Pessoas'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Quem divide as despesas com você. Marque "Sou eu" na sua '
                'própria linha: a sua parte não é cobrada.'
                '${canLink ? ' Use o ícone de vínculo para ligar a pessoa a '
                          'um usuário do sistema (alguém com login no app).' : ''}',
                style: context.text.bodySmall,
              ),
              const SizedBox(height: 8),
              if (links.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '${links.length} de ${rows.length} vinculada(s) a '
                    'usuários do sistema',
                    key: const ValueKey('oe-person-linked-count'),
                    style: context.text.labelMedium,
                  ),
                ),
              for (final (i, r) in rows.indexed) _personRow(context, i, r),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    key: const ValueKey('oe-person-add'),
                    onPressed: () => setState(_add),
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('Adicionar pessoa'),
                  ),
                  if (canLink)
                    TextButton.icon(
                      key: const ValueKey('oe-person-add-user'),
                      onPressed: _addUser,
                      icon: const Icon(Icons.manage_accounts_outlined),
                      label: const Text('Adicionar usuário do sistema'),
                    ),
                ],
              ),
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
          key: const ValueKey('oe-people-save'),
          onPressed: () => Navigator.pop(context, [
            for (final r in rows)
              if (r.$2.text.trim().isNotEmpty)
                r.$1
                    .copyWith(
                      name: r.$2.text.trim(),
                      isMe: isMe.contains(r.$1.id),
                    )
                    .linkedTo(
                      links[r.$1.id]?.userId,
                      email: links[r.$1.id]?.email,
                    ),
          ]),
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Formulário do lançamento

Future<OtherEntry?> editOtherEntry(
  BuildContext context, {
  OtherEntry? entry,
  TransactionType type = TransactionType.expense,
  YearMonth? month,
}) async {
  final fc = context.read<FinanceController>();
  final r = await showDialog<OtherFormResult>(
    context: context,
    builder: (_) => ChangeNotifierProvider.value(
      value: fc,
      child: OtherEntryForm(
        entry:
            entry ??
            OtherEntry(
              id: newId('oe_'),
              type: type,
              description: '',
              amount: 0,
              month: month ?? YearMonth.now(),
            ),
        isNew: entry == null,
      ),
    ),
  );
  if (r == null || !context.mounted) return null;
  final draft = r.entry;
  var following = false;
  if (entry != null &&
      entry.inSeries &&
      fc.otherEntries.any(
        (x) =>
            x.seriesId == entry.seriesId &&
            x.seriesIndex > entry.seriesIndex &&
            !x.isDeleted,
      )) {
    final scope = await askSeriesScope(context, action: 'Salvar');
    if (scope == null || !context.mounted) return null;
    following = scope;
  }
  OtherEntry? saved;
  await runAction(
    context,
    () async {
      if (r.kind != null) {
        saved = (await fc.createOtherSeries(
          draft,
          kind: r.kind!,
          count: r.count,
          intervalMonths: r.interval,
        )).first;
      } else {
        saved = await fc.saveOtherEntry(draft, following: following);
      }
    },
    success: r.kind != null
        ? '${r.count} lançamentos ${entry == null ? 'criados' : 'na série'}'
        : entry != null
        ? 'Lançamento salvo'
        : 'Lançamento criado',
  );
  return saved;
}

/// Pergunta se a ação vale só para este lançamento ou também para os
/// próximos da série. `true` = este e os próximos.
Future<bool?> askSeriesScope(BuildContext context, {required String action}) =>
    showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Este lançamento faz parte de uma série'),
        children: [
          SimpleDialogOption(
            key: const ValueKey('oe-scope-one'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('$action só este'),
          ),
          SimpleDialogOption(
            key: const ValueKey('oe-scope-following'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('$action este e os próximos'),
          ),
        ],
      ),
    );

/// Resultado do formulário: o lançamento e, ao criar, a repetição.
class OtherFormResult {
  final OtherEntry entry;
  final OtherSeriesKind? kind;
  final int count;
  final int interval;
  const OtherFormResult(
    this.entry, {
    this.kind,
    this.count = 1,
    this.interval = 1,
  });
}

/// Frequências da recorrência, em meses (0 = personalizada).
const _frequencies = <(String, int)>[
  ('Mensal', 1),
  ('Bimestral', 2),
  ('Trimestral', 3),
  ('Semestral', 6),
  ('Anual', 12),
  ('Personalizada', 0),
];

class _AllocRow {
  String? personId;
  AllocMode mode;
  final TextEditingController ctl;

  /// Percentual exato de "Dividir igualmente" (ex.: 33,333...), usado
  /// enquanto o texto mostrado não for alterado.
  double? exact;
  _AllocRow(this.personId, this.mode, String text, {this.exact})
    : ctl = TextEditingController(text: text);
}

class OtherEntryForm extends StatefulWidget {
  final OtherEntry entry;
  final bool isNew;
  const OtherEntryForm({super.key, required this.entry, required this.isNew});

  @override
  State<OtherEntryForm> createState() => _OtherEntryFormState();
}

class _OtherEntryFormState extends State<OtherEntryForm> {
  late final e = widget.entry;
  late TransactionType type = e.type;
  late final desc = TextEditingController(text: e.description);
  late final amount = TextEditingController(
    text: e.amount > 0 ? Money(e.amount).formatPlain() : '',
  );
  late final notes = TextEditingController(text: e.notes);
  late YearMonth month = e.month;
  late DateTime? due = e.dueDate;
  late bool linked = e.linked;
  late bool mineOnly = e.linkMineOnly;

  /// Conta/cartão e categoria no orçamento (padrão = vazio/nulo).
  late Funding pay = Funding(accountId: e.accountId, cardId: e.cardId);
  late String? categoryId = e.categoryId;
  late bool settled = e.settled;

  /// Repetição ao criar: nulo = lançamento único.
  OtherSeriesKind? repeat;
  int freq = 1;
  final countCtl = TextEditingController(text: '12');
  final installCtl = TextEditingController(text: '2');
  final everyCtl = TextEditingController(text: '1');
  late final rows = [
    for (final a in e.allocations)
      _AllocRow(
        a.personId,
        a.mode,
        a.mode == AllocMode.percent
            ? _pct(a.value.toDouble())
            : Money(a.value.round()).formatPlain(),
        exact: a.mode == AllocMode.percent ? a.value.toDouble() : null,
      ),
  ];
  String? error;

  static String _pct(double v) => v == v.roundToDouble()
      ? v.toStringAsFixed(0)
      : v.toStringAsFixed(2).replaceAll('.', ',');

  @override
  void dispose() {
    for (final c in [
      desc,
      amount,
      notes,
      countCtl,
      installCtl,
      everyCtl,
      ...rows.map((r) => r.ctl),
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  int get _amount => Money.tryEval(amount.text)?.cents ?? 0;

  num? _value(_AllocRow r) => r.mode == AllocMode.percent
      ? (r.exact != null && r.ctl.text == _pct(r.exact!)
            ? r.exact
            : double.tryParse(r.ctl.text.trim().replaceAll(',', '.')))
      : Money.tryEval(r.ctl.text)?.cents;

  List<Allocation> get _allocs => [
    for (final r in rows)
      if (r.personId != null) Allocation(r.personId!, r.mode, _value(r) ?? 0),
  ];

  OtherEntry get _draft => e.copyWith(
    type: type,
    description: desc.text.trim(),
    amount: _amount,
    month: month,
    dueDate: due,
    notes: notes.text.trim(),
    linked: linked,
    linkMineOnly: mineOnly && type == TransactionType.expense,
    settled: settled,
    allocations: _allocs,
    accountId: pay.accountId,
    // Receita não entra em cartão.
    cardId: type == TransactionType.expense ? pay.cardId : null,
    categoryId: categoryId,
  );

  void _equal(FinanceController fc) {
    setState(() {
      if (rows.every((r) => r.personId == null)) {
        rows
          ..clear()
          ..addAll([
            for (final p in fc.people) _AllocRow(p.id, AllocMode.percent, ''),
          ]);
      }
      final n = rows.where((r) => r.personId != null).length;
      if (n == 0) return;
      // Percentual exato (100/n): os centavos são repartidos sem sobra.
      final each = 100 / n;
      for (final r in rows) {
        if (r.personId == null) continue;
        r.mode = AllocMode.percent;
        r.exact = each;
        r.ctl.text = _pct(each);
      }
    });
  }

  /// "Pago com" (conta padrão, outra conta ou cartão) e a categoria da
  /// linha no orçamento.
  Widget _budgetLine(FinanceController fc, bool income) {
    final kind = income ? CategoryKind.income : CategoryKind.expense;
    final cats = fc.data.categories.where((c) => c.kind == kind).toList()
      ..sort((a, b) => _catLabel(fc, a).compareTo(_catLabel(fc, b)));
    final current = income && pay.cardId != null ? const Funding() : pay;
    final cat = cats.any((c) => c.id == categoryId) ? categoryId : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FundingDropdown(
            key: ValueKey('oe-pay-${type.name}'),
            fc: fc,
            value: current,
            allowCards: !income,
            label: income ? 'Recebido em' : 'Pago com',
            defaultLabel:
                'Conta padrão de Outras despesas'
                '${fc.otherAccount == null ? '' : ' (${fc.otherAccount!.name})'}',
            onChanged: (v) => setState(() => pay = v ?? const Funding()),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey('oe-category-${type.name}'),
            initialValue: cat ?? '',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Categoria no orçamento',
            ),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(
                  income
                      ? 'Outras receitas (padrão)'
                      : 'Outras despesas (padrão)',
                ),
              ),
              for (final c in cats)
                DropdownMenuItem(
                  value: c.id,
                  child: Text(
                    _catLabel(fc, c),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) =>
                setState(() => categoryId = v == null || v.isEmpty ? null : v),
          ),
        ],
      ),
    );
  }

  static String _catLabel(FinanceController fc, FinCategory c) =>
      c.parentId == null
      ? c.name
      : '${fc.data.categoryById[c.parentId]?.name ?? ''} › ${c.name}';

  void _submit() {
    final d = _draft;
    String? err;
    if (d.description.isEmpty) {
      err = 'Informe uma descrição';
    } else if (d.amount <= 0) {
      err = 'Informe o valor total';
    } else if (rows.any((r) => r.personId != null && _value(r) == null)) {
      err = 'Confira os valores da divisão';
    } else if (rows.any((r) => r.personId == null)) {
      err = 'Escolha a pessoa em cada linha da divisão';
    } else if ({for (final r in rows) r.personId}.length != rows.length) {
      err = 'A mesma pessoa aparece duas vezes';
    } else if (_pctTotal(d) > 100.0001) {
      err = 'A soma dos percentuais passa de 100%';
    } else if (d.allocated > d.amount) {
      err = 'A divisão passa do valor total';
    }
    if (err != null) {
      setState(() => error = err);
      return;
    }
    if (repeat != null) {
      final n = _count;
      if (n < 2 || n > 360) {
        setState(() => error = 'Informe de 2 a 360 lançamentos');
        return;
      }
      if (repeat == OtherSeriesKind.recurring && _interval < 1) {
        setState(() => error = 'Informe a cada quantos meses repete');
        return;
      }
    }
    Navigator.pop(
      context,
      OtherFormResult(d, kind: repeat, count: _count, interval: _interval),
    );
  }

  int get _count =>
      int.tryParse(
        (repeat == OtherSeriesKind.installment ? installCtl : countCtl).text,
      ) ??
      0;

  int get _interval => freq > 0 ? freq : (int.tryParse(everyCtl.text) ?? 0);

  Widget _repeatFields(BuildContext context, OtherEntry d) {
    final n = _count;
    String preview = '';
    if (repeat == OtherSeriesKind.installment && n >= 2 && d.amount > 0) {
      final parts = Money(d.amount).split(n);
      preview =
          '$n× de ${parts.first.format()}'
          '${parts.toSet().length > 1 ? ' (ajuste de centavos)' : ''} · '
          '${month.shortLabel} a ${month.add(n - 1).shortLabel}';
    } else if (repeat == OtherSeriesKind.recurring &&
        n >= 2 &&
        _interval >= 1) {
      preview =
          '$n lançamentos de ${fmtCents(d.amount)} · ${month.shortLabel} a '
          '${month.add((n - 1) * _interval).shortLabel}';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.isNew ? 'Repetição' : 'Repetir nos próximos meses',
          style: context.text.titleSmall,
        ),
        const SizedBox(height: 8),
        SegmentedButton<OtherSeriesKind?>(
          key: const ValueKey('oe-repeat'),
          segments: [
            const ButtonSegment(value: null, label: Text('Única')),
            const ButtonSegment(
              value: OtherSeriesKind.recurring,
              label: Text('Recorrente'),
            ),
            if (type == TransactionType.expense)
              const ButtonSegment(
                value: OtherSeriesKind.installment,
                label: Text('Parcelada'),
              ),
          ],
          selected: {repeat},
          onSelectionChanged: (v) => setState(() => repeat = v.first),
        ),
        if (repeat == OtherSeriesKind.recurring) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: freq,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Frequência'),
                  items: [
                    for (final f in _frequencies)
                      DropdownMenuItem(value: f.$2, child: Text(f.$1)),
                  ],
                  onChanged: (v) => setState(() => freq = v ?? 1),
                ),
              ),
              if (freq == 0) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: IntField(
                    controller: everyCtl,
                    label: 'A cada (meses)',
                    min: 1,
                    max: 120,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
              const SizedBox(width: 12),
              Expanded(
                child: IntField(
                  key: const ValueKey('oe-repeat-count'),
                  controller: countCtl,
                  label: 'Quantidade',
                  min: 2,
                  max: 360,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
        ],
        if (repeat == OtherSeriesKind.installment) ...[
          const SizedBox(height: 12),
          IntField(
            key: const ValueKey('oe-installments'),
            controller: installCtl,
            label: 'Número de parcelas',
            min: 2,
            max: 360,
            onChanged: (_) => setState(() {}),
          ),
        ],
        if (preview.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Text(
              preview,
              key: const ValueKey('oe-repeat-preview'),
              style: context.text.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  num _pctTotal(OtherEntry d) => d.allocations
      .where((a) => a.mode == AllocMode.percent)
      .fold<num>(0, (s, a) => s + a.value);

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final d = _draft;
    final now = YearMonth.now();
    final monthOpts = {
      for (var i = -24; i <= 24; i++) now.add(i),
      month,
    }.toList()..sort();
    final pct = _pctTotal(d);
    final hasPct = d.allocations.any((a) => a.mode == AllocMode.percent);
    final income = type == TransactionType.income;
    return AlertDialog(
      title: Text(
        widget.isNew ? 'Nova ${_typeNoun(type)}' : 'Editar ${_typeNoun(type)}',
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<TransactionType>(
                segments: const [
                  ButtonSegment(
                    value: TransactionType.expense,
                    label: Text('Outra despesa'),
                  ),
                  ButtonSegment(
                    value: TransactionType.income,
                    label: Text('Outra receita'),
                  ),
                ],
                selected: {type},
                onSelectionChanged: (s) => setState(() {
                  if (type != s.first) categoryId = null;
                  type = s.first;
                  if (type == TransactionType.income &&
                      repeat == OtherSeriesKind.installment) {
                    repeat = null;
                  }
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('oe-desc'),
                controller: desc,
                autofocus: widget.isNew,
                decoration: const InputDecoration(labelText: 'Descrição'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: MoneyField(
                      key: const ValueKey('oe-amount'),
                      controller: amount,
                      label: repeat == OtherSeriesKind.installment
                          ? 'Valor total (a dividir)'
                          : e.seriesKind == OtherSeriesKind.installment
                          ? 'Valor da parcela'
                          : 'Valor',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: MonthDropdown(
                      label: 'Mês de referência',
                      value: month,
                      options: monthOpts,
                      onChanged: (m) => setState(() => month = m),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DateField(
                label: income ? 'Data prevista' : 'Vencimento',
                value: due,
                clearable: true,
                onChanged: (v) => setState(() => due = v),
              ),
              const SizedBox(height: 12),
              if (!e.inSeries)
                _repeatFields(context, d)
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${e.seriesKind!.label}: ${e.seriesLabel}. Ao salvar, você '
                    'escolhe se a mudança vale também para os próximos.',
                    style: context.text.bodySmall,
                  ),
                ),
              SwitchListTile(
                key: const ValueKey('oe-linked'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Vincular ao orçamento'),
                subtitle: Text(
                  !income && pay.cardId != null
                      ? 'Entra na fatura do cartão '
                            '${fc.data.cardById[pay.cardId]?.name ?? ''} '
                            '(conta no mês em que a fatura é paga)'
                      : 'Soma na linha "${OtherSync.typeLabel(type)}" de '
                            '${month.shortLabel}',
                ),
                value: linked,
                onChanged: (v) => setState(() => linked = v),
              ),
              if (linked) _budgetLine(fc, income),
              if (linked && !income)
                Builder(
                  builder: (context) {
                    final mine = _draft.mineOf(fc.meIds);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SegmentedButton<bool>(
                            key: const ValueKey('oe-link-mine'),
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(
                                value: false,
                                label: Text(
                                  'Total (${Money(_amount).format()})',
                                ),
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text(
                                  'Só a minha parte (${Money(mine).format()})',
                                ),
                              ),
                            ],
                            selected: {mineOnly},
                            onSelectionChanged: (v) =>
                                setState(() => mineOnly = v.first),
                          ),
                          if (mineOnly)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                mine == 0
                                    ? 'Inclua você (eu) na divisão para ter '
                                          'uma parte no orçamento.'
                                    : 'Só a sua parte entra no orçamento; os '
                                          'reembolsos dos outros não viram '
                                          'receita.',
                                style: context.text.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(income ? 'Já recebi tudo' : 'Já paguei esta conta'),
                value: settled,
                onChanged: (v) => setState(() => settled = v),
              ),
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      income ? 'Quem paga' : 'Divisão entre pessoas',
                      style: context.text.titleSmall,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('oe-equal'),
                    onPressed: fc.people.isEmpty ? null : () => _equal(fc),
                    child: const Text('Dividir igualmente'),
                  ),
                ],
              ),
              if (fc.people.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('Cadastre as pessoas para dividir.'),
                      ),
                      TextButton(
                        onPressed: () => editPersons(context),
                        child: const Text('Cadastrar pessoas'),
                      ),
                    ],
                  ),
                ),
              for (final (i, r) in rows.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('oe-alloc-person-$i'),
                          initialValue: r.personId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Pessoa',
                            isDense: true,
                          ),
                          items: [
                            for (final p in fc.people)
                              DropdownMenuItem(
                                value: p.id,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        p.isMe ? '${p.name} (eu)' : p.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (p.isUser) ...[
                                      const SizedBox(width: 4),
                                      Tooltip(
                                        message:
                                            'Usuário do sistema: '
                                            '${p.email ?? ''}',
                                        child: const Icon(
                                          Icons.verified_user_outlined,
                                          size: 16,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                          onChanged: (v) => setState(() => r.personId = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SegmentedButton<AllocMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: AllocMode.percent,
                            label: Text('%'),
                          ),
                          ButtonSegment(
                            value: AllocMode.fixed,
                            label: Text('R\$'),
                          ),
                        ],
                        selected: {r.mode},
                        onSelectionChanged: (s) => setState(() {
                          r.mode = s.first;
                          r.ctl.clear();
                        }),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          key: ValueKey('oe-alloc-value-$i'),
                          controller: r.ctl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: r.mode == AllocMode.percent
                                ? '%'
                                : 'Valor',
                            helperText: r.personId == null
                                ? null
                                : fmtCents(d.owedByPerson()[r.personId] ?? 0),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Remover',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => rows.removeAt(i)),
                      ),
                    ],
                  ),
                ),
              if (fc.people.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('oe-alloc-add'),
                    onPressed: () => setState(
                      () => rows.add(
                        _AllocRow(
                          fc.people
                              .where(
                                (p) => !rows.any((r) => r.personId == p.id),
                              )
                              .firstOrNull
                              ?.id,
                          AllocMode.percent,
                          '',
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Adicionar pessoa'),
                  ),
                ),
              if (rows.isNotEmpty) _allocFooter(context, d, pct, hasPct),
              const SizedBox(height: 8),
              TextField(
                controller: notes,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Observações'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error!,
                    key: const ValueKey('oe-form-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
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
          key: const ValueKey('oe-save'),
          onPressed: _submit,
          child: const Text('Salvar'),
        ),
      ],
    );
  }

  Widget _allocFooter(
    BuildContext context,
    OtherEntry d,
    num pct,
    bool hasPct,
  ) {
    final un = d.unallocated;
    final over = un < 0 || pct > 100.0001;
    final ok = un == 0 && !over;
    final color = over
        ? context.fin.negative
        : ok
        ? context.fin.positive
        : Colors.amber.shade800;
    final text = over
        ? 'A divisão passa do total (${hasPct ? '${_pct(pct.toDouble())}%' : fmtCents(d.allocated)})'
        : ok
        ? 'Tudo distribuído${hasPct ? ' (${_pct(pct.toDouble())}%)' : ''}'
        : 'Falta distribuir ${fmtCents(un)}'
              '${hasPct ? ' · ${_pct(pct.toDouble())}% informados' : ''}';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle : Icons.info_outline,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              key: const ValueKey('oe-alloc-footer'),
              style: TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Detalhe do lançamento

class OtherEntryScreen extends StatelessWidget {
  final String entryId;
  const OtherEntryScreen({super.key, required this.entryId});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final e = fc.otherEntryById(entryId);
    if (e == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(
          icon: Icons.search_off,
          title: 'Lançamento não encontrado',
        ),
      );
    }
    final me = fc.meIds;
    final meId = me.firstOrNull ?? '';
    final shares = e.sharesWithOwner(meId);
    final monthTx = fc.data.transactions
        .where((t) => t.id == OtherSync.lineIdOf(e))
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(e.description),
        actions: [
          if (!e.isDeleted)
            IconButton(
              key: const ValueKey('oe-edit'),
              tooltip: 'Editar',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => editOtherEntry(context, entry: e),
            ),
          if (e.isDeleted)
            TextButton.icon(
              onPressed: () => runAction(
                context,
                () => fc.restoreOtherEntry(e),
                success: 'Lançamento restaurado',
              ),
              icon: const Icon(Icons.restore),
              label: const Text('Restaurar'),
            )
          else
            IconButton(
              key: const ValueKey('oe-delete'),
              tooltip: 'Excluir',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(context, e),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (e.isDeleted)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(
                  'Excluído em ${Dates.format(e.deletedAt!)}. Não entra mais '
                  'no orçamento; pagamentos e histórico foram mantidos.',
                ),
              ),
            ),
          SectionCard(
            title: e.isIncome ? 'Outra receita' : 'Outra despesa',
            child: Column(
              children: [
                InfoRow.text('Valor total', fmtCents(e.amount)),
                InfoRow.text('Mês de referência', e.month.longLabel),
                InfoRow.text(
                  e.isIncome ? 'Data prevista' : 'Vencimento',
                  e.dueDate == null ? '—' : Dates.format(e.dueDate!),
                ),
                InfoRow(
                  e.isIncome ? 'Recebimento' : 'Reembolsos',
                  payStatusPill(context, e.status(me)),
                ),
                if (!e.isIncome)
                  InfoRow.text(
                    'A conta',
                    e.settled ? 'Paga por mim' : 'Ainda não paga',
                  ),
                if (e.isIncome)
                  InfoRow.text(
                    'Recebido',
                    '${fmtCents(e.received)} de ${fmtCents(e.amount)}',
                  ),
                if (e.unallocated != 0 && e.allocations.isNotEmpty)
                  InfoRow.text(
                    'Sem divisão',
                    e.isIncome || e.unallocated < 0
                        ? fmtCents(e.unallocated)
                        : '${fmtCents(e.unallocated)} · fica com '
                              '${fc.personById(meId)?.name ?? 'você'} '
                              '(responsável)',
                  ),
                if (e.notes.isNotEmpty) InfoRow.text('Observações', e.notes),
              ],
            ),
          ),
          SectionCard(
            title: 'Orçamento',
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(e.linked ? Icons.link : Icons.link_off),
                  title: Text(
                    e.linked
                        ? 'Faz parte da linha "${OtherSync.typeLabel(e.type)}" de '
                              '${e.month.shortLabel}'
                        : 'Não vinculado ao orçamento',
                  ),
                  subtitle: monthTx == null || !e.linked
                      ? null
                      : Text(
                          'Total da linha: ${fmtCents(monthTx.amount.cents)} em '
                          '${Dates.format(monthTx.date)}',
                        ),
                  trailing: e.isDeleted
                      ? null
                      : Switch(
                          key: const ValueKey('oe-link-switch'),
                          value: e.linked,
                          onChanged: (v) => runAction(
                            context,
                            () => fc.saveOtherEntry(e.copyWith(linked: v)),
                          ),
                        ),
                ),
                if (e.linked) ...[
                  InfoRow.text(
                    e.isIncome ? 'Recebido em' : 'Pago com',
                    e.cardId != null
                        ? 'Cartão ${fc.data.cardById[e.cardId]?.name ?? ''}'
                        : e.accountId != null
                        ? fc.data.accountById[e.accountId]?.name ?? 'Conta'
                        : 'Conta padrão'
                              '${fc.otherAccount == null ? '' : ' (${fc.otherAccount!.name})'}',
                  ),
                  InfoRow.text(
                    'Categoria',
                    fc.data.categoryById[e.categoryId]?.name ??
                        (e.isIncome ? 'Outras receitas' : 'Outras despesas'),
                  ),
                  if (!e.isDeleted)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        key: const ValueKey('oe-edit-pay'),
                        onPressed: () => editOtherEntry(context, entry: e),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Trocar conta/cartão ou categoria'),
                      ),
                    ),
                ],
              ],
            ),
          ),
          SectionCard(
            title: e.isIncome ? 'Quem paga' : 'Partes por pessoa',
            child: shares.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Sem divisão. Use "Editar" para informar o % ou o valor '
                      'de cada pessoa.',
                      style: TextStyle(color: context.fin.subtle),
                    ),
                  )
                : Column(
                    children: [
                      for (final s in shares)
                        _ShareTile(
                          entry: e,
                          share: s,
                          isMe: s.personId == meId || me.contains(s.personId),
                        ),
                    ],
                  ),
          ),
          SectionCard(
            title: 'Pagamentos',
            child: e.payments.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Nenhum pagamento registrado.',
                      style: TextStyle(color: context.fin.subtle),
                    ),
                  )
                : Column(
                    children: [
                      for (final p in [
                        ...e.payments,
                      ]..sort((a, b) => b.date.compareTo(a.date)))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${fc.personById(p.personId)?.name ?? '?'} · '
                            '${fmtCents(p.amount)}',
                          ),
                          subtitle: Text(
                            [
                              Dates.format(p.date),
                              p.method,
                              if (p.note.isNotEmpty) p.note,
                              if (!e.isIncome &&
                                  e.linked &&
                                  !me.contains(p.personId) &&
                                  fc.otherAccount != null)
                                'receita gerada no orçamento',
                            ].join(' · '),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Editar pagamento',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => editOtherPayment(
                                  context,
                                  e,
                                  personId: p.personId,
                                  payment: p,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Excluir pagamento',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  final ok = await confirmDialog(
                                    context,
                                    title: 'Excluir pagamento?',
                                    message:
                                        'A receita de reembolso ligada a ele '
                                        'também sai do orçamento.',
                                    confirm: 'Excluir',
                                    destructive: true,
                                  );
                                  if (!ok || !context.mounted) return;
                                  await runAction(
                                    context,
                                    () => fc.deleteOtherPayment(e, p),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          SectionCard(
            title: 'Histórico',
            child: Column(
              children: [
                for (final h in e.history.reversed)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.history, size: 18),
                    title: Text(h.text),
                    subtitle: Text(
                      '${Dates.format(h.at)} '
                      '${h.at.hour.toString().padLeft(2, '0')}:'
                      '${h.at.minute.toString().padLeft(2, '0')}',
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, OtherEntry e) async {
    final fc = context.read<FinanceController>();
    final ok = await confirmDialog(
      context,
      title: 'Excluir "${e.description}"?',
      message: e.payments.isEmpty
          ? 'Ele sai da linha do orçamento do mês. Você pode restaurá-lo '
                'depois em "Excluídos".'
          : 'Este lançamento tem ${e.payments.length} '
                '${e.payments.length == 1 ? 'pagamento registrado' : 'pagamentos registrados'}. '
                'Ele sai da linha do orçamento do mês, mas os pagamentos, as '
                'receitas de reembolso e o histórico são mantidos. Você pode '
                'restaurá-lo depois em "Excluídos".',
      confirm: 'Excluir',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    var following = false;
    if (e.inSeries &&
        fc.otherEntries.any(
          (x) =>
              x.seriesId == e.seriesId &&
              x.seriesIndex > e.seriesIndex &&
              !x.isDeleted,
        )) {
      final scope = await askSeriesScope(context, action: 'Excluir');
      if (scope == null || !context.mounted) return;
      following = scope;
    }
    await runAction(
      context,
      () => fc.deleteOtherEntry(e, following: following),
      success: 'Lançamento excluído',
    );
  }
}

class _ShareTile extends StatelessWidget {
  final OtherEntry entry;
  final PersonShare share;
  final bool isMe;
  const _ShareTile({
    required this.entry,
    required this.share,
    required this.isMe,
  });

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final p = fc.personById(share.personId);
    final s = share;
    final noCharge = isMe && !entry.isIncome;
    return ListTile(
      key: ValueKey('oe-share-${s.personId}'),
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 14,
        backgroundColor: Color(p?.color ?? 0xFF9E9E9E),
        child: Text(
          (p?.name.isNotEmpty ?? false)
              ? p!.name[0].toUpperCase()
              : (isMe ? 'E' : '?'),
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ),
      title: Text(
        '${p?.name ?? (isMe ? 'Você' : '?')}${isMe && p != null ? ' (eu)' : ''}'
        '${s.percent == null ? '' : ' · ${_OtherEntryFormState._pct(s.percent!)}%'}',
      ),
      subtitle: Text(
        noCharge
            ? 'Parte: ${fmtCents(s.owed)} · sua parte (inclui o que não foi '
                  'dividido), não é cobrada'
            : 'Deve ${fmtCents(s.owed)} · pagou ${fmtCents(s.paid)} · '
                  'saldo ${fmtCents(s.balance)}',
      ),
      trailing: noCharge
          ? null
          : Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                payStatusPill(context, s.status),
                if (!entry.isDeleted)
                  IconButton(
                    key: ValueKey('oe-pay-${s.personId}'),
                    tooltip: 'Registrar pagamento',
                    icon: const Icon(Icons.add_card),
                    onPressed: () =>
                        editOtherPayment(context, entry, personId: s.personId),
                  ),
              ],
            ),
    );
  }
}

// -----------------------------------------------------------------------------
// Pagamento

Future<void> editOtherPayment(
  BuildContext context,
  OtherEntry e, {
  required String personId,
  OtherPayment? payment,
}) async {
  final fc = context.read<FinanceController>();
  final share = e.shares().where((s) => s.personId == personId).firstOrNull;
  final suggested = payment?.amount ?? (share?.balance ?? 0);
  final r = await showDialog<OtherPayment>(
    context: context,
    builder: (_) => _PaymentDialog(
      payment:
          payment ??
          OtherPayment(
            id: newId('pay_'),
            personId: personId,
            amount: suggested > 0 ? suggested : 0,
            date: Dates.today(),
          ),
      personName: fc.personById(personId)?.name ?? '?',
      balance: share?.balance,
    ),
  );
  if (r == null || !context.mounted) return;
  await runAction(
    context,
    () => fc.saveOtherPayment(e, r),
    success: 'Pagamento salvo',
  );
}

class _PaymentDialog extends StatefulWidget {
  final OtherPayment payment;
  final String personName;
  final int? balance;
  const _PaymentDialog({
    required this.payment,
    required this.personName,
    this.balance,
  });

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final p = widget.payment;
  late final amount = TextEditingController(
    text: p.amount > 0 ? Money(p.amount).formatPlain() : '',
  );
  late final note = TextEditingController(text: p.note);
  late DateTime date = p.date;
  late String method = paymentMethods.contains(p.method)
      ? p.method
      : paymentMethods.last;
  String? error;

  @override
  void dispose() {
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Pagamento de ${widget.personName}'),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.balance != null)
            Text(
              'Saldo em aberto: ${fmtCents(widget.balance!)}. Pode registrar '
              'um valor parcial.',
              style: context.text.bodySmall,
            ),
          const SizedBox(height: 8),
          MoneyField(
            key: const ValueKey('oe-pay-amount'),
            controller: amount,
            label: 'Valor pago',
          ),
          const SizedBox(height: 12),
          DateField(
            label: 'Data do pagamento',
            value: date,
            onChanged: (v) => setState(() => date = v ?? date),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: method,
            decoration: const InputDecoration(labelText: 'Forma de pagamento'),
            items: [
              for (final m in paymentMethods)
                DropdownMenuItem(value: m, child: Text(m)),
            ],
            onChanged: (v) => setState(() => method = v ?? method),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: note,
            decoration: const InputDecoration(labelText: 'Observação'),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        key: const ValueKey('oe-pay-save'),
        onPressed: () {
          final v = Money.tryEval(amount.text)?.cents ?? 0;
          if (v <= 0) {
            setState(() => error = 'Informe o valor pago');
            return;
          }
          Navigator.pop(
            context,
            p.copyWith(
              amount: v,
              date: date,
              method: method,
              note: note.text.trim(),
            ),
          );
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}
