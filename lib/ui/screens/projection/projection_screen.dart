import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/scenario.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/kpi_tiles.dart';
import '../../widgets/filters_panel.dart';
import '../../widgets/account_scope.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import '../../widgets/plan_upsell.dart';
import '../../widgets/remembered_filters.dart';
import '../../widgets/tx_grid.dart';
import '../transactions/transaction_form_screen.dart';
import '../simulations/other_receivables.dart';
import 'drilldown_screen.dart';
import 'month_adjust_screen.dart';
import 'month_closing_ui.dart';
import 'projection_filters_screen.dart';
import '../../app_shell.dart';

const _othersLabel = 'Outros a receber';

/// Projeção Financeira Mensal: matriz com meses nas colunas e indicadores
/// nas linhas, primeira coluna fixa e rolagem horizontal.
class ProjectionScreen extends StatefulWidget {
  const ProjectionScreen({super.key});

  /// Meses que o plano Grátis mostra, a partir do mês atual.
  static const freeMonths = 3;

  /// No plano Grátis, no máximo [freeMonths] meses e nada além do 3º mês a
  /// partir de agora (o passado continua disponível).
  static MonthRange limitRange(MonthRange r, {required bool gratis}) {
    if (!gratis) return r;
    final last = YearMonth.now().add(freeMonths - 1);
    final to = r.to.compareTo(last) > 0 ? last : r.to;
    var from = r.from.compareTo(to) > 0 ? to : r.from;
    final first = to.add(-(freeMonths - 1));
    if (from.compareTo(first) < 0) from = first;
    return from == r.from && to == r.to ? r : MonthRange(from, to);
  }

  @override
  State<ProjectionScreen> createState() => _ProjectionScreenState();
}

class _ProjectionScreenState extends State<ProjectionScreen>
    with RememberedFilters {
  MonthRange range = MonthRange.starting(YearMonth.now(), 6);
  int? preset = 6; // null = personalizado
  ProjectionFilter filter = ProjectionFilter.none;
  BalanceView view = BalanceView.all;

  /// Filtro efetivo (com a visão de saldo) do último quadro desenhado.
  ProjectionFilter _viewFilter = ProjectionFilter.none;
  Money? openingOverride;

  /// Indicadores (Receitas/Despesas) com o detalhamento recebido×pendente
  /// aberto na matriz.
  final Set<String> _expandedRows = {};

  /// Havia cenário aplicado no último quadro: enquanto houver, os totais
  /// exibidos incluem fluxos hipotéticos e o detalhamento fica oculto (não
  /// bateria com os números).
  bool _scenarioOn = false;
  final hScroll = ScrollController();

  static const _rowH = 40.0;
  static const _headerH = 42.0;
  static const _minCellW = 112.0;

  void _upsell() => showPlanUpsell(
    context,
    feature:
        'No plano Grátis a projeção mostra 3 meses a partir do mês atual. '
        'Assine para ver 12 meses à frente.',
  );

  @override
  String get filterKey => 'projection';

  @override
  Map<String, Object?> filtersToJson() => {
    'from': range.from.key,
    'to': range.to.key,
    'preset': preset,
    'accounts': FilterJson.ids(filter.accountIds),
    'cards': FilterJson.ids(filter.cardIds),
    'categories': FilterJson.ids(filter.categoryIds),
    'projects': FilterJson.ids(filter.projectIds),
    'types': FilterJson.enums(filter.types),
    'statuses': FilterJson.enums(filter.statuses),
    'sources': FilterJson.enums(filter.sources),
    'view': view.name,
  };

  @override
  void restoreFilters(Map<String, Object?> j, FinanceController fc) {
    final d = fc.data;
    final from = FilterJson.month(j['from']);
    final to = FilterJson.month(j['to']);
    if (from != null && to != null && from.compareTo(to) <= 0) {
      // Mantém o tamanho da janela escolhida, mas sempre reancora no mês
      // atual: a projeção abre no presente e segue para a frente.
      range = MonthRange.starting(YearMonth.now(), MonthRange(from, to).length);
      preset = j['preset'] as int?;
    }
    filter = ProjectionFilter(
      accountIds: FilterJson.idSet(j['accounts'], d.accounts.map((a) => a.id)),
      cardIds: FilterJson.idSet(j['cards'], d.cards.map((c) => c.id)),
      categoryIds: FilterJson.idSet(
        j['categories'],
        d.categories.map((c) => c.id),
      ),
      projectIds: FilterJson.idSet(j['projects'], d.projects.map((p) => p.id)),
      types: FilterJson.enumSet(TransactionType.values, j['types']),
      statuses: j['statuses'] is List
          ? FilterJson.enumSet(TransactionStatus.values, j['statuses'])
          : ProjectionFilter.defaultStatuses,
      sources: FilterJson.enumSet(EventSource.values, j['sources']),
    );
    view = FilterJson.enumOrNull(BalanceView.values, j['view']) ?? view;
  }

  @override
  void dispose() {
    hScroll.dispose();
    super.dispose();
  }

  void _setPreset(int months) {
    if (months > ProjectionScreen.freeMonths &&
        isGratisPlan(context, listen: false)) {
      return _upsell();
    }
    setFilters(() {
      preset = months;
      range = MonthRange.starting(YearMonth.now(), months);
    });
  }

  /// Volta a janela para o mês atual, mantendo o tamanho escolhido.
  void _goToCurrentMonth() => setFilters(() {
    range = MonthRange.starting(YearMonth.now(), preset ?? range.length);
  });

  /// Pílula de preset reaproveitada pela barra de período.
  Widget _periodChip(
    BuildContext context, {
    required Key key,
    required String text,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    final accent = context.fin.accent;
    return ChoiceChip(
      key: key,
      avatar: icon == null
          ? null
          : Icon(icon, size: 15, color: selected ? accent : context.fin.subtle),
      label: Text(text),
      selected: selected,
      showCheckmark: false,
      backgroundColor: Colors.transparent,
      selectedColor: accent.withValues(alpha: 0.16),
      side: BorderSide(
        color: selected ? accent : context.colors.outlineVariant,
      ),
      shape: const StadiumBorder(),
      labelStyle: context.text.labelLarge?.copyWith(
        color: selected ? accent : context.fin.subtle,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
      ),
      onSelected: (_) => onTap(),
    );
  }

  void _shift(int months) {
    final gratis = isGratisPlan(context, listen: false);
    final base = ProjectionScreen.limitRange(range, gratis: gratis);
    final next = MonthRange(base.from.add(months), base.to.add(months));
    if (gratis &&
        !identical(ProjectionScreen.limitRange(next, gratis: true), next)) {
      return _upsell();
    }
    setFilters(() => range = next);
  }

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

  Future<void> _editOpening(Money current) async {
    final ctrl = TextEditingController(text: current.formatPlain());
    final key = GlobalKey<FormState>();
    final r = await showDialog<Object>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Saldo inicial da projeção'),
        content: Form(
          key: key,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Por padrão usamos o saldo real das contas. Informe outro valor para simular cenários.',
              ),
              const SizedBox(height: 12),
              MoneyField(
                controller: ctrl,
                allowZero: true,
                allowNegative: true,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'reset'),
            child: const Text('Usar saldo real'),
          ),
          FilledButton(
            onPressed: () {
              if (key.currentState!.validate()) {
                Navigator.pop(ctx, Money.tryEval(ctrl.text));
              }
            },
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
    if (r == 'reset') setState(() => openingOverride = null);
    if (r is Money) setState(() => openingOverride = r);
  }

  /// Escolhe o mês e abre as ações de fechar / ajustar / reabrir.
  Future<void> _pickMonthToAdjust(
    List<YearMonth> months,
    MonthRange shown,
  ) async {
    final fc = context.read<FinanceController>();
    final now = YearMonth.now();
    final m = await showModalBottomSheet<YearMonth>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, 4),
                child: Text(
                  'Qual mês você quer fechar ou reabrir?',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  'Dica: na tabela, tocar no nome do mês abre a mesma opção.',
                ),
              ),
              for (final month in months)
                Builder(
                  builder: (_) {
                    final c = fc.closingOf(month);
                    return ListTile(
                      key: ValueKey('proj-adjust-pick-${month.key}'),
                      leading: Icon(
                        c == null
                            ? Icons.calendar_month_outlined
                            : c.isAdjusted
                            ? Icons.tune
                            : Icons.lock,
                      ),
                      title: Text(month.longLabel),
                      subtitle: Text(
                        c == null
                            ? (month == now ? 'Mês atual · aberto' : 'Aberto')
                            : c.isAdjusted
                            ? 'Ajustado manualmente'
                            : 'Fechado',
                      ),
                      onTap: () => Navigator.pop(ctx, month),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
    if (m != null && mounted) {
      await showMonthClosingActions(context, m, range: shown);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    // Conta escolhida no topo: projeta só ela e esconde Tudo/Titular/Casal.
    // Usa o motor completo com filtro de conta nativo (accountIds) em vez do
    // viewEngine, para que as transferências que entram/saem da conta entrem
    // no saldo projetado (o viewEngine desligaria esse tratamento).
    final scoped = fc.hasAccountScope;
    final e = fc.engine;
    final gratis = isGratisPlan(context);
    final shown = ProjectionScreen.limitRange(range, gratis: gratis);
    final shownPreset = identical(shown, range)
        ? preset
        : shown.length == ProjectionScreen.freeMonths
        ? ProjectionScreen.freeMonths
        : null;
    // Com conta do casal: saldo de tudo, só do titular ou só do casal. Some
    // quando uma conta específica está escolhida no topo.
    final couple = !scoped && fc.jointAccounts.isNotEmpty;
    final shownView = couple ? view : BalanceView.all;
    final viewFilter = scoped
        // Contas do escopo: filtra por elas e zera cartões (conta não tem
        // cartão). O motor então trata as transferências delas no acumulado.
        ? filter.copyWith(accountIds: fc.scopeAccountIds!, cardIds: const {})
        : shownView.applyTo(
            filter,
            personal: {
              for (final a in fc.data.accounts)
                if (!a.joint) a.id,
            },
            joint: {
              for (final a in fc.data.accounts)
                if (a.joint) a.id,
            },
            cards: {for (final c in fc.data.cards) c.id},
          );
    _viewFilter = viewFilter;
    final baseResult = e.projection(
      shown,
      filter: viewFilter,
      openingOverride: openingOverride,
    );
    // Cenário escolhido: soma os fluxos dele só na visão completa. Os fluxos
    // são globais da carteira (sem conta), então não se aplicam a uma conta
    // específica escopada no topo.
    final scenario = fc.selectedScenario;
    final scenarioOn =
        scenario != null &&
        filter.isEmpty &&
        shownView == BalanceView.all &&
        !scoped;
    final result = scenarioOn
        ? fc.scenarioEngine.apply(baseResult, scenario.pendingFlows)
        : baseResult;
    _scenarioOn = scenarioOn;
    final cols = result.columns;

    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Projeção financeira mensal'),
        actions: [
          IconButton(
            key: const ValueKey('proj-closings'),
            tooltip: 'Fechamentos e ajustes',
            icon: Badge(
              isLabelVisible: e.data.monthClosings.isNotEmpty,
              label: Text('${e.data.monthClosings.length}'),
              child: const Icon(Icons.lock_clock),
            ),
            onPressed: () => push(context, const MonthClosingsScreen()),
          ),
          FilterButton(
            keyPrefix: 'proj',
            active: filter.activeCount,
            onPressed: () async {
              final r = await showFilterPanel<ProjectionFilterResult>(
                context,
                ProjectionFiltersScreen(initial: filter, range: range),
              );
              if (r != null) {
                setFilters(() {
                  filter = r.filter;
                  if (r.range != range) {
                    range = r.range;
                    preset = [3, 6, 12, 24].contains(r.range.length)
                        ? r.range.length
                        : null;
                  }
                });
              }
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          if (fc.activeAccounts.length >= 2)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: const AccountScopeField(),
              ),
            ),
          if (couple)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SegmentedButton<BalanceView>(
                key: const ValueKey('proj-balance-view'),
                showSelectedIcon: false,
                segments: [
                  for (final v in BalanceView.values)
                    ButtonSegment(
                      value: v,
                      label: Text(v.label),
                      tooltip: switch (v) {
                        BalanceView.all => 'Todas as contas e cartões',
                        BalanceView.mine => 'Só as suas contas e os cartões, sem a conta do casal',
                        BalanceView.couple => 'Só a conta do casal',
                      },
                    ),
                ],
                selected: {shownView},
                onSelectionChanged: (s) => setFilters(() => view = s.first),
              ),
            ),
          // Período
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: LayoutBuilder(
              builder: (context, c) {
                final chips = <Widget>[
                  for (final m in const [1, 3, 6, 12, 24])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _periodChip(
                        context,
                        key: ValueKey('proj-period-$m'),
                        text: m == 1 ? 'Mês atual' : '$m meses',
                        selected: shownPreset == m,
                        onTap: () => _setPreset(m),
                      ),
                    ),
                  _periodChip(
                    context,
                    key: const ValueKey('proj-period-custom'),
                    icon: Icons.date_range,
                    text: 'Personalizado',
                    selected: shownPreset == null,
                    onTap: _customRange,
                  ),
                ];

                final pill = DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.fin.accent.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: context.colors.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        key: const ValueKey('proj-period-prev-year'),
                        tooltip: 'Voltar 1 ano',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(-12),
                        icon: const Icon(Icons.keyboard_double_arrow_left),
                      ),
                      IconButton(
                        key: const ValueKey('proj-period-prev'),
                        tooltip: 'Voltar 1 mês',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(-1),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: shown.from.compareTo(YearMonth.now()) == 0
                              ? null
                              : _goToCurrentMonth,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  shown.from.compareTo(shown.to) == 0
                                      ? shown.from.shortLabel
                                      : '${shown.from.shortLabel} – ${shown.to.shortLabel}',
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                if (shown.from.compareTo(YearMonth.now()) != 0)
                                  Text(
                                    'tocar p/ mês atual',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.labelSmall?.copyWith(
                                      color: context.fin.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('proj-period-next'),
                        tooltip: 'Avançar 1 mês',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(1),
                        icon: const Icon(Icons.chevron_right),
                      ),
                      IconButton(
                        key: const ValueKey('proj-period-next-year'),
                        tooltip: 'Avançar 1 ano',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(12),
                        icon: const Icon(Icons.keyboard_double_arrow_right),
                      ),
                    ],
                  ),
                );

                // Telas largas: pílula ao lado de "Personalizado", na mesma
                // linha; estreitas: empilha para não espremer os chips.
                if (c.maxWidth >= 960) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        ...chips,
                        const SizedBox(width: 2),
                        SizedBox(width: 360, child: pill),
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
                    const SizedBox(height: 8),
                    pill,
                  ],
                );
              },
            ),
          ),
          if (gratis)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: PlanBanner(
                'No plano Grátis a projeção mostra 3 meses. Assine para ver 12.',
              ),
            ),
          if (!scoped &&
              (fc.scenarios.any((x) => !x.archived) || scenario != null))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: ScenarioBar(
                base: baseResult,
                result: result,
                applies: filter.isEmpty,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: _ProjectionKpis(result: result),
          ),
          // Ajuste manual / fechamento do mês, à vista (também abre tocando no
          // nome do mês na tabela).
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _NewEntryButton(months: [for (final c in cols) c.month]),
                OutlinedButton.icon(
                  key: const ValueKey('proj-adjust-month'),
                  icon: const Icon(Icons.tune, size: 18),
                  label: const Text('Ajustar mês a mês'),
                  onPressed: () =>
                      push(context, MonthAdjustScreen(range: shown)),
                ),
                TextButton.icon(
                  key: const ValueKey('proj-close-month'),
                  icon: const Icon(Icons.lock_outline, size: 18),
                  label: const Text('Fechar ou reabrir mês'),
                  onPressed: () => _pickMonthToAdjust([
                    for (final c in cols) c.month,
                  ], shown),
                ),
                if (e.data.monthClosings.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.lock_clock, size: 18),
                    label: Text('Ver ajustes (${e.data.monthClosings.length})'),
                    onPressed: () => push(context, const MonthClosingsScreen()),
                  ),
              ],
            ),
          ),
          if (shown.from != YearMonth.now())
            Center(
              child: TextButton.icon(
                icon: const Icon(Icons.today, size: 16),
                label: const Text('Começar no mês atual'),
                onPressed: () => setFilters(
                  () => range = MonthRange.starting(
                    YearMonth.now(),
                    shown.length,
                  ),
                ),
              ),
            ),
          if (!filter.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _ActiveFilters(
                filter: filter,
                fc: fc,
                onClear: () => setFilters(() => filter = ProjectionFilter.none),
              ),
            ),
          // Saldo inicial
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: openingOverride != null
                              ? 'Saldo inicial (simulado): '
                              : result.openingIsAccountBalance
                              ? switch (shownView) {
                                  BalanceView.all => 'Saldo inicial (contas): ',
                                  BalanceView.mine =>
                                    'Saldo inicial (titular): ',
                                  BalanceView.couple =>
                                    'Saldo inicial (casal): ',
                                }
                              : 'Acumulado do recorte a partir de ',
                          style: TextStyle(color: context.fin.subtle),
                        ),
                        TextSpan(
                          text: result.openingBalance.format(),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _editOpening(result.openingBalance),
                  child: const Text('Alterar'),
                ),
              ],
            ),
          ),
          _matrix(context, result, cols),
          if (!filter.isEmpty &&
              cols.any((c) => e.data.closingByMonth.containsKey(c.month)))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'Com filtros, os meses fechados mostram o cálculo pelos '
                'lançamentos; o fechamento/ajuste vale para a visão sem filtros.',
                style: context.text.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'Toque no mês para fechar, ajustar ou reabrir o resultado. '
              'Toque em um valor para ver o detalhamento. Compras no cartão contam no mês em que a fatura é paga '
              '(no vencimento, enquanto não for paga); pagamentos de fatura e transferências não contam como despesa. '
              '"$_othersLabel" é a parte dos outros nas faturas que você pagou: toque no valor para dar baixa. '
              'Não entra em Receitas nem no Resultado.',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Grade no mesmo estilo da de Transações: painel com borda neon,
  /// cabeçalho escuro com sublinhado luminoso, linhas compactas com zebra e
  /// listra colorida por indicador. A coluna de indicadores fica fixa e os
  /// meses se esticam para ocupar a largura (rolando quando não cabem).
  Widget _matrix(
    BuildContext context,
    ProjectionResult result,
    List<ProjectionColumn> cols,
  ) {
    final p = GridPalette.of(context);
    final fin = context.fin;
    final e = context.read<FinanceController>().engine;
    // Parte dos outros nas faturas que eu paguei: à parte dos totais.
    final owed = e.othersReceivable(_viewFilter);
    final rows = <_MatrixRow>[
      _MatrixRow('Receitas', DrillRow.income, (c) => c.income, fin.income),
      if (cols.any((c) => owed.containsKey(c.month)))
        _MatrixRow(
          _othersLabel,
          null,
          (c) => owed[c.month] ?? Money.zero,
          fin.income,
        ),
      _MatrixRow('Despesas', DrillRow.expenses, (c) => c.expenses, fin.expense),
      // Ajuste manual dos meses fechados, à parte das receitas e despesas.
      if (cols.any((c) => !c.adjustment.isZero))
        _MatrixRow(
          'Ajuste manual',
          null,
          (c) => c.adjustment,
          p.neon2,
          signed: true,
        ),
      _MatrixRow(
        'Resultado',
        DrillRow.net,
        (c) => c.net,
        p.neon,
        strong: true,
        signed: true,
      ),
      if (result.showsTransfers)
        _MatrixRow(
          'Transferências',
          null,
          (c) => c.transfersNet,
          fin.subtle,
          signed: true,
        ),
      _MatrixRow(
        'Saldo acumulado',
        DrillRow.net,
        (c) => c.accumulated,
        p.neon2,
        strong: true,
        signed: true,
        highlight: true,
      ),
    ];

    // Detalhamento recebido×pendente por mês dos indicadores expandidos.
    // Só na visão sem cenário (os fluxos do cenário mudam os totais e o
    // split não bateria). Em mês fechado, conta tudo como já realizado.
    final canExpand = !_scenarioOn;
    final splits = <YearMonth, _Split>{};
    if (canExpand && _expandedRows.isNotEmpty) {
      for (final c in cols) {
        if (e.closingFor(_viewFilter, c.month) != null) {
          splits[c.month] = _Split(
            c.income,
            Money.zero,
            c.expenses,
            Money.zero,
          );
          continue;
        }
        var ri = Money.zero, pi = Money.zero, re = Money.zero, pe = Money.zero;
        for (final ev in e.monthEvents(_viewFilter, c.month)) {
          final done = ev.tx.status == TransactionStatus.completed;
          if (ev.isIncome) {
            if (done) {
              ri += ev.signed;
            } else {
              pi += ev.signed;
            }
          } else {
            final amt = -ev.signed;
            if (done) {
              re += amt;
            } else {
              pe += amt;
            }
          }
        }
        splits[c.month] = _Split(ri, pi, re, pe);
      }
    }

    // Lista plana das linhas exibidas: cada indicador e, quando expandido,
    // suas duas sub-linhas (recebido/pago e a receber/a pagar).
    final display = <_DisplayRow>[];
    for (final r in rows) {
      final canRowExpand =
          canExpand && (r.label == 'Receitas' || r.label == 'Despesas');
      final expanded = canRowExpand && _expandedRows.contains(r.label);
      display.add(
        _DisplayRow(
          label: r.label,
          value: r.value,
          accent: r.accent,
          drill: r.drill,
          strong: r.strong,
          signed: r.signed,
          highlight: r.highlight,
          expandable: canRowExpand,
          expanded: expanded,
        ),
      );
      if (expanded) {
        final isIncome = r.label == 'Receitas';
        display.add(
          _DisplayRow(
            label: isIncome ? 'Recebido' : 'Pago',
            value: (c) => isIncome
                ? splits[c.month]!.realizedIncome
                : splits[c.month]!.realizedExpense,
            accent: r.accent,
            sub: true,
            subIncome: isIncome,
          ),
        );
        display.add(
          _DisplayRow(
            label: isIncome ? 'A receber' : 'A pagar',
            value: (c) => isIncome
                ? splits[c.month]!.pendingIncome
                : splits[c.month]!.pendingExpense,
            accent: r.accent,
            sub: true,
            subIncome: isIncome,
            subPending: true,
            drill: isIncome ? DrillRow.income : DrillRow.expenses,
          ),
        );
      }
    }

    final headerStyle = context.text.labelSmall?.copyWith(
      color: p.headerText,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.2,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GridPanel(
        child: LayoutBuilder(
          builder: (context, box) {
            final labelW = box.maxWidth < 640 ? 144.0 : 168.0;
            final cellW = ((box.maxWidth - labelW) / cols.length)
                .clamp(_minCellW, double.infinity)
                .toDouble();

            Widget rowBg(int i, Widget child) => Container(
              height: _rowH,
              decoration: BoxDecoration(
                color: i.isOdd ? p.zebra : null,
                border: Border(bottom: BorderSide(color: p.line, width: 0.6)),
              ),
              child: child,
            );

            // Rótulo da coluna fixa para uma linha exibida (indicador ou
            // sub-linha de detalhamento).
            Widget labelCell(_DisplayRow r) {
              final stripe = Container(
                width: GridLayout.stripeW,
                decoration: BoxDecoration(
                  color: r.accent.withValues(alpha: r.sub ? 0.35 : 0.85),
                  boxShadow: r.sub
                      ? null
                      : [
                          BoxShadow(
                            color: r.accent.withValues(alpha: 0.55),
                            blurRadius: 6,
                          ),
                        ],
                ),
              );
              final text = Text(
                r.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: r.strong ? FontWeight.w700 : FontWeight.w500,
                  fontSize: r.sub ? 12 : null,
                ),
              );
              final Widget inner;
              if (r.expandable) {
                inner = InkWell(
                  key: ValueKey('proj-expand-${r.label}'),
                  onTap: () => setState(() {
                    if (!_expandedRows.remove(r.label)) {
                      _expandedRows.add(r.label);
                    }
                  }),
                  child: GridCell(
                    child: Row(
                      children: [
                        Expanded(child: text),
                        Icon(
                          r.expanded ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: p.headerText.withValues(alpha: 0.7),
                        ),
                      ],
                    ),
                  ),
                );
              } else if (r.sub) {
                inner = GridCell(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Row(
                      children: [
                        Icon(
                          Icons.subdirectory_arrow_right,
                          size: 14,
                          color: r.accent.withValues(alpha: 0.7),
                        ),
                        const SizedBox(width: 4),
                        Expanded(child: text),
                      ],
                    ),
                  ),
                );
              } else {
                inner = GridCell(child: text);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  stripe,
                  Expanded(child: inner),
                ],
              );
            }

            // Coluna fixa de indicadores, com a listra colorida de cada linha.
            final labels = Container(
              width: labelW,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: p.line)),
              ),
              child: Column(
                children: [
                  Container(
                    height: _headerH,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.only(left: 13),
                    child: Text('INDICADOR', style: headerStyle),
                  ),
                  for (final (i, r) in display.indexed) rowBg(i, labelCell(r)),
                ],
              ),
            );

            Widget monthHeader(ProjectionColumn c) {
              final closing = context
                  .read<FinanceController>()
                  .engine
                  .closingFor(filter, c.month);
              final status = closing != null
                  ? (closing.isAdjusted ? 'ajustado' : 'fechado')
                  : c.isCurrent
                  ? 'atual'
                  : c.isPast
                  ? 'realizado'
                  : null;
              return Material(
                color: c.isCurrent
                    ? p.neon.withValues(alpha: 0.10)
                    : Colors.transparent,
                child: InkWell(
                  key: ValueKey('proj-month-${c.month.key}'),
                  onTap: () => showMonthClosingActions(
                    context,
                    c.month,
                    range: MonthRange(cols.first.month, cols.last.month),
                  ),
                  child: Container(
                    width: cellW,
                    height: _headerH,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (closing != null)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Icon(
                                  closing.isAdjusted ? Icons.tune : Icons.lock,
                                  size: 12,
                                  color: p.neon2,
                                ),
                              ),
                            Text(
                              c.month.shortLabel.toUpperCase(),
                              style: headerStyle?.copyWith(
                                color: c.isCurrent ? p.neon : null,
                              ),
                            ),
                          ],
                        ),
                        if (status != null)
                          Text(
                            status,
                            style: context.text.labelSmall?.copyWith(
                              color: closing != null
                                  ? p.neon2
                                  : p.headerText.withValues(alpha: 0.6),
                              fontSize: 9,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            }

            final months = Scrollbar(
              controller: hScroll,
              thumbVisibility: cellW * cols.length > box.maxWidth - labelW,
              child: SingleChildScrollView(
                controller: hScroll,
                scrollDirection: Axis.horizontal,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [for (final c in cols) monthHeader(c)]),
                    for (final (i, r) in display.indexed)
                      rowBg(
                        i,
                        Row(
                          children: [
                            for (final c in cols)
                              _cell(context, p, c, r, r.value(c), cellW),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            );

            return Stack(
              children: [
                // Faixa escura do cabeçalho com a linha neon, atrás das duas
                // partes (fixa e rolável) para formar um cabeçalho contínuo.
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: _headerH,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: p.header),
                      ),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: 2,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                p.neon,
                                p.neon2,
                                p.neon.withValues(alpha: 0),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: p.neon.withValues(alpha: 0.6),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    labels,
                    Expanded(child: months),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _cell(
    BuildContext context,
    GridPalette p,
    ProjectionColumn c,
    _DisplayRow r,
    Money v,
    double width,
  ) {
    final negative = r.signed && v.isNegative;
    final Color? color;
    if (r.sub) {
      color = r.subIncome ? context.fin.income : context.fin.expense;
    } else if (negative) {
      color = context.fin.negative;
    } else if (r.label == 'Receitas') {
      color = context.fin.positive;
    } else if (r.label == 'Transferências' || r.label == _othersLabel) {
      color = context.fin.subtle;
    } else {
      color = null;
    }
    final bg = c.isCurrent
        ? p.neon.withValues(alpha: 0.06)
        : negative
        ? context.fin.negative.withValues(alpha: 0.08)
        : r.highlight
        ? p.valueBg
        : null;

    // A célula do total abre tudo do mês; a sub-linha "a receber/a pagar"
    // abre as pendências do mês; a sub-linha "recebido/pago" é informativa.
    VoidCallback? onTap;
    if (r.sub) {
      if (r.subPending && r.drill != null && !v.isZero) {
        onTap = () => push(
          context,
          DrilldownScreen(
            month: c.month,
            row: r.drill!,
            filter: _viewFilter.copyWith(
              statuses: const {
                TransactionStatus.planned,
                TransactionStatus.pending,
              },
            ),
          ),
        );
      }
    } else if (r.label == _othersLabel) {
      if (!v.isZero) {
        onTap = () => push(
          context,
          ReceivablesScreen.of(
            context.read<FinanceController>().invoiceReceivables.where(
              (x) => YearMonth.of(x.date) == c.month,
            ),
          ),
        );
      }
    } else if (r.drill != null) {
      onTap = () => push(
        context,
        DrilldownScreen(month: c.month, row: r.drill!, filter: _viewFilter),
      );
    }

    return SizedBox(
      width: width,
      child: Material(
        color: bg ?? Colors.transparent,
        child: InkWell(
          hoverColor: p.hover,
          splashColor: p.neon.withValues(alpha: 0.10),
          highlightColor: p.neon.withValues(alpha: 0.06),
          onTap: onTap,
          child: GridCell(
            right: true,
            child: Text(
              v.formatPlain(),
              maxLines: 1,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: r.strong ? FontWeight.w700 : FontWeight.w500,
                fontSize: r.sub ? 12 : null,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Escolha do cenário e o antes e depois do caixa.
class ScenarioBar extends StatelessWidget {
  final ProjectionResult base;
  final ProjectionResult result;

  /// O cenário só vale na visão completa (sem filtros).
  final bool applies;
  const ScenarioBar({
    super.key,
    required this.base,
    required this.result,
    required this.applies,
  });

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final s = fc.selectedScenario;
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final options = [
      for (final x in fc.scenarios)
        if (!x.archived || x.id == s?.id) x,
    ];
    final flows = s == null
        ? const <ScenarioFlow>[]
        : [
            for (final f in s.pendingFlows)
              if (fc.scenarioEngine.monthOf(f) <= base.columns.last.month) f,
          ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String?>(
              key: const ValueKey('proj-scenario'),
              initialValue: s?.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Cenário',
                prefixIcon: Icon(Icons.alt_route),
                border: InputBorder.none,
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Orçamento base'),
                ),
                for (final x in options)
                  DropdownMenuItem<String?>(value: x.id, child: Text(x.name)),
              ],
              onChanged: fc.selectScenario,
            ),
            if (s != null && !applies)
              Text(
                'Os cenários aparecem só na visão completa. Limpe os filtros '
                'para ver "${s.name}".',
                style: subtle,
              )
            else if (s != null) ...[
              for (final f in flows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${fc.scenarioEngine.monthOf(f).shortLabel} · '
                          '${f.description}'
                          '${f.isEstimate ? ' (estimado)' : ''}',
                          style: context.text.bodySmall,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      MoneyText(
                        f.amount,
                        colorize: true,
                        style: context.text.bodySmall,
                      ),
                    ],
                  ),
                ),
              if (flows.isEmpty)
                Text(
                  'Nenhum fluxo do cenário cai neste período.',
                  style: subtle,
                ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Acumulado em ${base.columns.last.month.shortLabel}',
                      style: context.text.bodySmall,
                    ),
                  ),
                  Text('base ', style: subtle),
                  MoneyText(
                    base.columns.last.accumulated,
                    key: const ValueKey('proj-scenario-base'),
                    colorize: true,
                    style: context.text.bodySmall,
                  ),
                  Text('  →  cenário ', style: subtle),
                  MoneyText(
                    result.columns.last.accumulated,
                    key: const ValueKey('proj-scenario-result'),
                    colorize: true,
                    style: context.text.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              Text(
                'Simulação: o orçamento base e os meses fechados não mudam.',
                style: subtle,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MatrixRow {
  final String label;
  final DrillRow? drill;
  final Money Function(ProjectionColumn) value;
  final Color accent;
  final bool strong;
  final bool signed;
  final bool highlight;
  const _MatrixRow(
    this.label,
    this.drill,
    this.value,
    this.accent, {
    this.strong = false,
    this.signed = false,
    this.highlight = false,
  });
}

/// Linha efetivamente desenhada na matriz: um indicador ou uma de suas
/// sub-linhas de detalhamento (recebido/pago, a receber/a pagar).
class _DisplayRow {
  final String label;
  final Money Function(ProjectionColumn) value;
  final Color accent;
  final DrillRow? drill;
  final bool strong;
  final bool signed;
  final bool highlight;

  /// Indicador que pode abrir/fechar o detalhamento (Receitas/Despesas).
  final bool expandable;
  final bool expanded;

  /// Sub-linha de detalhamento (indentada, mais fraca).
  final bool sub;

  /// Numa sub-linha: é de receita (true) ou despesa (false).
  final bool subIncome;

  /// Numa sub-linha: é a parte pendente (a receber / a pagar), que navega
  /// para as pendências do mês.
  final bool subPending;

  const _DisplayRow({
    required this.label,
    required this.value,
    required this.accent,
    this.drill,
    this.strong = false,
    this.signed = false,
    this.highlight = false,
    this.expandable = false,
    this.expanded = false,
    this.sub = false,
    this.subIncome = false,
    this.subPending = false,
  });
}

/// Separação de um mês entre o que já foi realizado (recebido/pago) e o que
/// está pendente (a receber / a pagar), por tipo.
class _Split {
  final Money realizedIncome;
  final Money pendingIncome;
  final Money realizedExpense;
  final Money pendingExpense;
  const _Split(
    this.realizedIncome,
    this.pendingIncome,
    this.realizedExpense,
    this.pendingExpense,
  );
}

/// Indicadores do período projetado, no mesmo formato dos KPIs da tela
/// inicial.
class _ProjectionKpis extends StatelessWidget {
  final ProjectionResult result;
  const _ProjectionKpis({required this.result});

  @override
  Widget build(BuildContext context) {
    final cols = result.columns;
    final n = cols.length;
    final net = result.totalNet;
    final adj = result.totalAdjustment;
    final negMonths = cols.where((c) => c.net.isNegative).length;
    final finalBalance = cols.last.accumulated;
    final lowest = cols
        .map((c) => c.accumulated)
        .reduce((a, b) => a < b ? a : b);
    Money avg(Money total) => Money(total.cents ~/ n);
    final tiles = [
      KpiTile(
        key: const ValueKey('proj-kpi-income'),
        label: 'Receitas do período',
        value: result.totalIncome,
        detail: 'média ${avg(result.totalIncome).format()}/mês',
        icon: Icons.south_west,
        color: context.fin.income,
      ),
      KpiTile(
        key: const ValueKey('proj-kpi-expenses'),
        label: 'Despesas do período',
        value: result.totalExpenses,
        detail: 'média ${avg(result.totalExpenses).format()}/mês',
        icon: Icons.north_east,
        color: context.fin.expense,
      ),
      KpiTile(
        key: const ValueKey('proj-kpi-net'),
        label: 'Resultado',
        value: net,
        colorize: true,
        detail:
            (negMonths == 0
                ? 'Nenhum mês negativo'
                : '$negMonths de $n ${n == 1 ? 'mês' : 'meses'} negativos') +
            (adj.isZero ? '' : ' · ajuste ${adj.format()}'),
        detailColor: negMonths == 0 ? null : context.fin.negative,
        icon: Icons.balance,
        color: net.isNegative ? context.fin.negative : context.colors.primary,
        highlight: net.isNegative,
      ),
      KpiTile(
        key: const ValueKey('proj-kpi-balance'),
        label: 'Saldo final',
        value: finalBalance,
        colorize: true,
        detail: 'menor saldo ${lowest.format()}',
        detailColor: lowest.isNegative ? context.fin.negative : null,
        icon: Icons.account_balance_wallet_outlined,
        color: finalBalance.isNegative
            ? context.fin.negative
            : context.fin.positive,
        highlight: finalBalance.isNegative,
      ),
    ];
    return KpiRow(tiles: tiles);
  }
}

class _ActiveFilters extends StatelessWidget {
  final ProjectionFilter filter;
  final FinanceController fc;
  final VoidCallback onClear;
  const _ActiveFilters({
    required this.filter,
    required this.fc,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final d = fc.data;
    final labels = [
      ...filter.accountIds.map((id) => d.accountById[id]?.name ?? id),
      ...filter.cardIds.map((id) => d.cardById[id]?.name ?? id),
      ...filter.categoryIds.map((id) => fc.engine.categoryLabel(id)),
      ...filter.projectIds.map((id) => d.projectById[id]?.name ?? id),
      ...filter.types.map((t) => t.label),
      ...filter.sources.map((s) => s.label),
      if (filter.hasCustomStatuses) ...filter.statuses.map((s) => s.label),
    ];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final l in labels)
          Chip(label: Text(l), visualDensity: VisualDensity.compact),
        ActionChip(
          avatar: const Icon(Icons.close, size: 16),
          label: const Text('Limpar'),
          onPressed: onClear,
        ),
      ],
    );
  }
}

class MonthRangeDialog extends StatefulWidget {
  final MonthRange initial;
  const MonthRangeDialog({super.key, required this.initial});
  @override
  State<MonthRangeDialog> createState() => _MonthRangeDialogState();
}

class _MonthRangeDialogState extends State<MonthRangeDialog> {
  late YearMonth from = widget.initial.from;
  late YearMonth to = widget.initial.to;

  @override
  Widget build(BuildContext context) {
    final base = YearMonth.now().add(-36);
    final options = [for (var i = 0; i < 36 + 61; i++) base.add(i)];
    DropdownButtonFormField<YearMonth> dd(
      String label,
      YearMonth v,
      ValueChanged<YearMonth> f,
    ) => DropdownButtonFormField<YearMonth>(
      initialValue: options.contains(v) ? v : null,
      decoration: InputDecoration(labelText: label),
      menuMaxHeight: 320,
      items: [
        for (final m in options)
          DropdownMenuItem(value: m, child: Text(m.longLabel)),
      ],
      onChanged: (x) => setState(() => f(x!)),
    );
    final valid = from <= to && from.monthsUntil(to) < 60;
    return AlertDialog(
      title: const Text('Período personalizado'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          dd('Mês inicial', from, (m) => from = m),
          const SizedBox(height: 12),
          dd('Mês final', to, (m) => to = m),
          if (!valid)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'O período deve ter de 1 a 60 meses.',
                style: TextStyle(color: context.colors.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(context, MonthRange(from, to))
              : null,
          child: const Text('Aplicar'),
        ),
      ],
    );
  }
}

/// "Lançar": abre o formulário de despesa ou receita sem sair da Projeção.
/// A data sugerida é hoje quando o mês atual está na tela; senão, o dia 1 do
/// primeiro mês mostrado. Ao salvar, a grade se atualiza sozinha.
class _NewEntryButton extends StatelessWidget {
  final List<YearMonth> months;
  const _NewEntryButton({required this.months});

  DateTime _date(DateTime today) {
    final now = YearMonth.of(today);
    if (months.isEmpty || months.contains(now)) return today;
    return months.first.firstDay;
  }

  void _open(BuildContext context, TransactionType type) {
    final today = context.read<FinanceController>().today;
    push(
      context,
      TransactionFormScreen(initialType: type, initialDate: _date(today)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          key: const ValueKey('proj-new-expense'),
          leadingIcon: Icon(Icons.south_east, color: context.fin.negative),
          onPressed: () => _open(context, TransactionType.expense),
          child: const Text('Despesa'),
        ),
        MenuItemButton(
          key: const ValueKey('proj-new-income'),
          leadingIcon: Icon(Icons.north_east, color: context.fin.positive),
          onPressed: () => _open(context, TransactionType.income),
          child: const Text('Receita'),
        ),
      ],
      builder: (context, ctrl, _) => FilledButton.icon(
        key: const ValueKey('proj-new-entry'),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Lançar'),
        onPressed: () => ctrl.isOpen ? ctrl.close() : ctrl.open(),
      ),
    );
  }
}
