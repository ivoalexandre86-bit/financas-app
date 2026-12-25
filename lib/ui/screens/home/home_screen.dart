import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../data/auth_service.dart';
import '../../../data/cloud/ai_api.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../state/auth_controller.dart';
import '../../../state/finance_controller.dart';
import '../../app_shell.dart';
import '../../appearance.dart';
import '../../home_layout.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/account_scope.dart';
import '../../widgets/common.dart';
import '../cards/invoice_details_screen.dart';
import '../cards/invoices_screen.dart';
import '../dashboards/dashboard_view.dart';
import '../budgets/budgets_screen.dart';
import '../dashboards/dashboards_screen.dart';
import '../goals/goals_screen.dart';
import '../installments/installments_screen.dart';
import '../accounts/accounts_screen.dart' show showAdjustBalancePicker;
import '../projection/drilldown_screen.dart';
import '../receipts/receipt_capture_screen.dart';
import '../projection/month_closing_ui.dart' show showMonthClosingActions;
import '../recurring/recurring_screen.dart';
import '../shared/shared_invites.dart';
import '../transactions/transaction_details_screen.dart';
import '../transactions/transaction_form_screen.dart';

/// Painel inicial: resumo do mês, indicadores e próximos vencimentos.
/// Todos os valores vêm do [FinancialEngine].
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  YearMonth month = YearMonth.now();

  /// Modo "Personalizar tela inicial": cada card ganha uma barra para mudar
  /// a ordem, a largura, a altura ou ocultá-lo.
  bool editing = false;

  /// Monta o card [p] da tela; nulo quando ele não se aplica (ex.: sem
  /// orçamentos, sem ajuste no mês).
  Widget? _card(
    BuildContext context,
    HomeCardPref p,
    FinanceController fc,
    MonthTotals totals,
    Money projected,
  ) {
    final e = fc.viewEngine;
    final h = p.height.pixels;
    final hasData = fc.data.accounts.isNotEmpty;
    switch (p.id) {
      case 'balance':
        return _BalanceHero(
          current: e.currentBalance,
          available: e.availableBalance,
          projected: projected,
          month: month,
          minHeight: h,
          onAdjust: hasData ? () => showAdjustBalancePicker(context) : null,
          onExplain: hasData && month == e.currentMonth
              ? () => showBalanceBridge(context, e)
              : null,
        );
      case 'pending':
        return _PendingKpis(engine: e, month: month, height: h);
      case 'income':
        return _StatTile(
          label: 'Receitas',
          value: totals.income,
          color: context.fin.income,
          icon: Icons.south_west,
          minHeight: h,
          onTap: () => push(
            context,
            DrilldownScreen(month: month, row: DrillRow.income),
          ),
        );
      case 'expenses':
        return _StatTile(
          label: 'Despesas',
          value: totals.expenses,
          color: context.fin.expense,
          icon: Icons.north_east,
          minHeight: h,
          onTap: () => push(
            context,
            DrilldownScreen(month: month, row: DrillRow.expenses),
          ),
        );
      case 'adjustment':
        if (totals.adjustment.isZero) return null;
        return _StatTile(
          key: const ValueKey('home-month-adjustment'),
          label: 'Ajuste manual (mês fechado)',
          value: totals.adjustment,
          colorize: true,
          icon: Icons.tune,
          minHeight: h,
          onTap: () => showMonthClosingActions(context, month),
        );
      case 'net':
        return _StatTile(
          label: 'Resultado do mês',
          value: totals.net,
          colorize: true,
          icon: Icons.balance,
          minHeight: h,
          onTap: () =>
              push(context, DrilldownScreen(month: month, row: DrillRow.net)),
        );
      case 'dashboard':
        if (fc.defaultDashboard == null) return null;
        return _DefaultDashboardSection(reference: month);
      case 'budgets':
        if (fc.budgets.isEmpty) return null;
        return _BudgetsCard(month: month, height: h);
      case 'goals':
        if (!fc.goals.any((g) => !g.archived)) return null;
        return _GoalsCard(height: h);
      case 'upcoming':
        return _UpcomingCard(engine: e, height: h);
      case 'cardBills':
        if (!e.data.cards.any((c) => c.active)) return null;
        return _CardBillsCard(engine: e, height: h);
      case 'commitments':
        return _CommitmentsCard(engine: e, month: month, height: h);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final user = context.watch<AuthController>().user;
    final e = fc.viewEngine;
    final totals = e.monthTotals(ProjectionFilter.none, month);
    final projected = e
        .projection(MonthRange(month, month))
        .columns
        .first
        .accumulated;
    final hasData = fc.data.accounts.isNotEmpty;
    final layout = HomeLayout.resolve(fc.data.settings.homeLayout);
    void save(HomeLayout l) => fc.saveHomeLayout(l.toJson());
    final phone = MediaQuery.sizeOf(context).width < 600;

    return Scaffold(
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Atalho: foto da nota, cupom ou áudio (lido pela IA).
          if (Provider.of<AiService?>(context, listen: false) != null) ...[
            FloatingActionButton.small(
              key: const ValueKey('fab-receipt'),
              heroTag: 'fab-receipt',
              tooltip: 'Lançar por foto ou áudio',
              onPressed: () {
                if (!AppShell.goTo(context, 'receipt-capture')) {
                  push(context, const ReceiptCaptureScreen());
                }
              },
              child: const Icon(Icons.document_scanner_outlined),
            ),
            const SizedBox(height: 12),
          ],
          // No celular, só o "+": o botão largo cobria metade dos cards.
          if (phone)
            FloatingActionButton(
              key: const ValueKey('fab-home'),
              heroTag: 'fab-home',
              tooltip: 'Nova transação',
              onPressed: () => push(context, const TransactionFormScreen()),
              child: const Icon(Icons.add),
            )
          else
            FloatingActionButton.extended(
              key: const ValueKey('fab-home'),
              heroTag: 'fab-home',
              onPressed: () => push(context, const TransactionFormScreen()),
              icon: const Icon(Icons.add),
              label: const Text('Nova transação'),
            ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: fc.load,
          child: ListView(
            // Espaço no fim para os botões flutuantes não cobrirem o último
            // card.
            padding: EdgeInsets.fromLTRB(
              phone ? 12 : 16,
              8,
              phone ? 12 : 16,
              150,
            ),
            children: [
              _Header(
                user: user,
                month: month,
                onMonth: (m) => setState(() => month = m),
                editing: editing,
                onToggleEdit: () => setState(() => editing = !editing),
              ),
              const SizedBox(height: 8),
              const SharedInvitesCard(padding: EdgeInsets.only(bottom: 12)),
              if (!hasData)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: SectionCard(
                    child: EmptyState(
                      icon: Icons.account_balance_wallet_outlined,
                      title: 'Comece cadastrando uma conta',
                      message: 'Seus saldos e projeções são calculados a partir das contas e lançamentos.',
                      actionLabel: 'Ir para Contas',
                      onAction: () => AppShell.goTo(context, 'wallet-manage'),
                    ),
                  ),
                ),
              if (editing)
                _EditBanner(
                  isDefault: layout.isDefault,
                  onReset: () => fc.saveHomeLayout(null),
                  onDone: () => setState(() => editing = false),
                ),
              LayoutBuilder(
                builder: (context, c) {
                  const gap = 8.0;
                  final slots = <Widget>[];
                  for (var i = 0; i < layout.cards.length; i++) {
                    final p = layout.cards[i];
                    final def = homeCardDef(p.id)!;
                    if (p.hidden && !editing) continue;
                    var child = _card(context, p, fc, totals, projected);
                    if (child == null && !editing) continue;
                    child ??= _UnavailableCard(def: def);
                    final span = HomeLayout.effectiveSpan(p.span, c.maxWidth);
                    final w = ((c.maxWidth + gap) * span / 12 - gap)
                        .floorToDouble();
                    slots.add(
                      SizedBox(
                        key: ValueKey('home-card-${p.id}'),
                        width: w,
                        child: editing
                            ? _EditFrame(
                                def: def,
                                pref: p,
                                onChanged: (np) =>
                                    save(layout.update(p.id, (_) => np)),
                                onUp: i == 0
                                    ? null
                                    : () => save(layout.move(p.id, -1)),
                                onDown: i == layout.cards.length - 1
                                    ? null
                                    : () => save(layout.move(p.id, 1)),
                                child: child,
                              )
                            : child,
                      ),
                    );
                  }
                  if (slots.isEmpty) {
                    return SectionCard(
                      child: EmptyState(
                        icon: Icons.visibility_off_outlined,
                        title: 'Todos os cards estão ocultos',
                        message: 'Personalize a tela inicial para mostrar de novo os cards que você quer ver.',
                        actionLabel: 'Personalizar tela inicial',
                        onAction: () => setState(() => editing = true),
                      ),
                    );
                  }
                  return Wrap(spacing: gap, runSpacing: 12, children: slots);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final AppUser? user;
  final YearMonth month;
  final ValueChanged<YearMonth> onMonth;
  final bool editing;
  final VoidCallback onToggleEdit;
  const _Header({
    required this.user,
    required this.month,
    required this.onMonth,
    required this.editing,
    required this.onToggleEdit,
  });

  @override
  Widget build(BuildContext context) {
    final first = (user?.name ?? '').split(' ').first;
    final menu = ShellMenuButton.maybe(context);
    final greeting = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          user?.isDemo == true ? 'Olá!' : 'Olá, $first',
          style: context.text.titleLarge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          'Resumo financeiro',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
        ),
      ],
    );
    final customize = IconButton(
      key: const ValueKey('home-customize'),
      tooltip: editing ? 'Concluir' : 'Personalizar tela inicial',
      isSelected: editing,
      onPressed: onToggleEdit,
      icon: const Icon(Icons.view_quilt_outlined),
      selectedIcon: const Icon(Icons.check),
    );
    final switcher = MonthSwitcher(month: month, onChanged: onMonth);
    final showScope =
        context.watch<FinanceController>().activeAccounts.length >= 2;
    // Mês com o seletor de conta ao lado (ou embaixo, no celular).
    Widget period({required bool stack}) {
      if (!showScope) return switcher;
      const scope = AccountScopeField();
      return stack
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [scope, const SizedBox(height: 6), switcher],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [scope, const SizedBox(width: 8), switcher],
            );
    }

    return LayoutBuilder(
      builder: (context, c) {
        // Celular: saudação numa linha e o mês embaixo, centralizado, para
        // nada ficar espremido (antes o texto quebrava letra por letra).
        if (c.maxWidth < 560) {
          return Column(
            children: [
              Row(
                children: [
                  ?menu,
                  if (menu != null) const SizedBox(width: 4),
                  Expanded(child: greeting),
                  customize,
                ],
              ),
              const SizedBox(height: 4),
              Center(child: period(stack: true)),
            ],
          );
        }
        return Row(
          children: [
            ?menu,
            if (menu != null) const SizedBox(width: 4),
            Expanded(child: greeting),
            period(stack: false),
            const SizedBox(width: 4),
            customize,
          ],
        );
      },
    );
  }
}

/// Painel padrão do usuário (personalizável) exibido na tela inicial.
/// Segue o mês selecionado no topo como mês de referência.
class _DefaultDashboardSection extends StatelessWidget {
  final YearMonth reference;
  const _DefaultDashboardSection({required this.reference});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final d = fc.defaultDashboard;
    if (d == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.space_dashboard_outlined,
                    color: context.colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(d.name, style: context.text.titleMedium),
                ],
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => push(
                      context,
                      DashboardsScreen(dashboardId: d.id, reference: reference),
                    ),
                    child: const Text('Meus painéis'),
                  ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('customize-dashboard'),
                    icon: const Icon(Icons.dashboard_customize_outlined),
                    label: const Text('Personalizar painel'),
                    onPressed: () =>
                        push(context, customizeDashboard(d, reference)),
                  ),
                ],
              ),
            ],
          ),
        ),
        DashboardGrid(dashboard: d, reference: reference),
      ],
    );
  }
}

class _BalanceHero extends StatelessWidget {
  final Money current;
  final Money available;
  final Money projected;
  final YearMonth month;
  final VoidCallback? onAdjust;

  /// Mostra a conta do saldo atual ao projetado (só no mês corrente).
  final VoidCallback? onExplain;
  final double? minHeight;
  const _BalanceHero({
    required this.current,
    required this.available,
    required this.projected,
    required this.month,
    this.onAdjust,
    this.onExplain,
    this.minHeight,
  });

  @override
  Widget build(BuildContext context) {
    final onHero = Colors.white;
    final muted = Colors.white.withValues(alpha: 0.75);
    // Cor principal escurecida até o texto branco ter contraste.
    final hero = readableOn(
      context.colors.primary,
      Colors.white,
      Colors.black,
      4.5,
    );
    return Container(
      padding: const EdgeInsets.all(20),
      constraints: BoxConstraints(minHeight: minHeight ?? 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: [Color.lerp(hero, Colors.black, 0.25)!, hero],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Saldo atual',
                  style: context.text.labelLarge?.copyWith(color: muted),
                ),
              ),
              if (onAdjust != null)
                TextButton.icon(
                  key: const ValueKey('home-adjust-balance'),
                  onPressed: onAdjust,
                  style: TextButton.styleFrom(
                    foregroundColor: onHero,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Ajustar saldo'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          MoneyText(
            current,
            style: context.text.headlineMedium?.copyWith(color: onHero),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _HeroValue(
                  label: 'Disponível',
                  tooltip: 'Saldo atual menos despesas e faturas em aberto até o fim deste mês',
                  value: available,
                ),
              ),
              Container(width: 1, height: 36, color: Colors.white24),
              const SizedBox(width: 16),
              Expanded(
                child: _HeroValue(
                  label: 'Projetado · fim de ${month.shortLabel}',
                  tooltip: 'Saldo acumulado da projeção, considerando lançamentos planejados, recorrências, parcelas e faturas',
                  value: projected,
                ),
              ),
            ],
          ),
          if (onExplain != null && current != projected) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              key: const ValueKey('home-balance-bridge'),
              onPressed: onExplain,
              style: TextButton.styleFrom(
                foregroundColor: onHero,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.help_outline, size: 16),
              label: const Text('Entenda a diferença'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Conta do saldo atual ao projetado, parcela por parcela.
Future<void> showBalanceBridge(BuildContext context, FinancialEngine engine) {
  final b = engine.balanceBridge;
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      Widget row(String label, Money v, {String? note, bool strong = false}) =>
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: strong
                            ? ctx.text.titleSmall
                            : ctx.text.bodyMedium,
                      ),
                      if (note != null) Text(note, style: ctx.text.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                MoneyText(
                  v,
                  showPlus: !strong,
                  style: strong ? ctx.text.titleSmall : ctx.text.bodyMedium,
                ),
              ],
            ),
          );
      return AlertDialog(
        title: const Text('Do saldo atual ao projetado'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                row(
                  'Saldo atual',
                  b.current,
                  note: 'O que já entrou e saiu das contas ativas.',
                  strong: true,
                ),
                if (!b.toReceive.isZero)
                  row('Receitas do mês a receber', b.toReceive),
                if (!b.toPay.isZero)
                  row('Despesas e faturas do mês a pagar', -b.toPay),
                if (!b.othersShare.isZero)
                  row(
                    'Parte dos outros nas despesas do mês',
                    b.othersShare,
                    note:
                        'Sai da sua conta, mas não é despesa sua. Quando '
                        'devolverem, dê baixa no valor a receber para o saldo '
                        'atual subir.',
                  ),
                if (!b.earlier.isZero)
                  row(
                    'Meses anteriores e ajustes',
                    b.earlier,
                    note:
                        'Valores em aberto ou não devolvidos de outros meses, '
                        'e fechamentos ou ajustes feitos na Projeção.',
                  ),
                const Divider(),
                row(
                  'Projetado · fim de ${engine.currentMonth.shortLabel}',
                  b.projected,
                  note: 'O mesmo saldo acumulado da Projeção.',
                  strong: true,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar'),
          ),
        ],
      );
    },
  );
}

class _HeroValue extends StatelessWidget {
  final String label;
  final String tooltip;
  final Money value;
  const _HeroValue({
    required this.label,
    required this.tooltip,
    required this.value,
  });
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.text.labelMedium?.copyWith(
            color: Colors.white.withValues(alpha: 0.75),
          ),
        ),
        const SizedBox(height: 2),
        MoneyText(
          value,
          style: context.text.titleMedium?.copyWith(
            color: value.isNegative ? const Color(0xFFFFB4A9) : Colors.white,
          ),
        ),
      ],
    ),
  );
}

/// Indicadores (KPIs) das pendências do mês selecionado.
class _PendingKpis extends StatelessWidget {
  final FinancialEngine engine;
  final YearMonth month;

  /// Altura mínima do bloco (escolhida pelo usuário); nulo = do conteúdo.
  final double? height;
  const _PendingKpis({required this.engine, required this.month, this.height});

  @override
  Widget build(BuildContext context) {
    final p = engine.monthPendings(month);
    const pendingFilter = ProjectionFilter(
      statuses: {TransactionStatus.planned, TransactionStatus.pending},
    );
    final tiles = [
      _KpiTile(
        key: const ValueKey('kpi-expenses'),
        label: 'Despesas a pagar',
        tally: p.expenses,
        icon: Icons.north_east,
        color: context.fin.expense,
        onTap: () => push(
          context,
          DrilldownScreen(
            month: month,
            row: DrillRow.expenses,
            filter: pendingFilter,
          ),
        ),
      ),
      _KpiTile(
        key: const ValueKey('kpi-incomes'),
        label: 'Receitas a receber',
        tally: p.incomes,
        icon: Icons.south_west,
        color: context.fin.income,
        onTap: () => push(
          context,
          DrilldownScreen(
            month: month,
            row: DrillRow.income,
            filter: pendingFilter,
          ),
        ),
      ),
      _KpiTile(
        key: const ValueKey('kpi-invoices'),
        label: 'Faturas a pagar',
        tally: p.invoices,
        icon: Icons.credit_card,
        color: context.colors.primary,
        onTap: () => push(context, const InvoicesScreen()),
      ),
      _KpiTile(
        key: const ValueKey('kpi-overdue'),
        label: 'Vencidas',
        tally: p.overdue,
        icon: Icons.warning_amber_rounded,
        color: p.overdue.count > 0 ? context.fin.negative : context.fin.subtle,
        highlight: p.overdue.count > 0,
        onTap: () => AppShell.goTo(context, 'transactions'),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            'Pendências de ${month.longLabel.toLowerCase()}',
            style: context.text.titleSmall,
          ),
        ),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 640 ? 4 : 2;
            const gap = 8.0;
            final w = (c.maxWidth - gap * (cols - 1)) / cols;
            final rows = (tiles.length / cols).ceil();
            // Título ~30 px; o resto é dividido entre as linhas de KPIs.
            final tileMin = height == null
                ? 0.0
                : ((height! - 30 - gap * (rows - 1)) / rows).clamp(0.0, 1e4);
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final t in tiles)
                  SizedBox(
                    width: w,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: tileMin),
                      child: t,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _KpiTile extends StatelessWidget {
  final String label;
  final PendingTally tally;
  final IconData icon;
  final Color color;
  final bool highlight;
  final VoidCallback onTap;
  const _KpiTile({
    super.key,
    required this.label,
    required this.tally,
    required this.icon,
    required this.color,
    required this.onTap,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    final n = tally.count;
    return Card(
      color: highlight ? color.withValues(alpha: 0.08) : null,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: highlight
              ? color.withValues(alpha: 0.5)
              : context.colors.outlineVariant,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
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
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelMedium?.copyWith(
                        color: context.fin.subtle,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: MoneyText(
                  tally.total,
                  style: context.text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                n == 0 ? 'Nada pendente' : '$n ${n == 1 ? 'item' : 'itens'}',
                style: context.text.bodySmall?.copyWith(
                  color: n == 0 ? context.fin.subtle : color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final Money value;
  final Color? color;
  final bool colorize;
  final IconData icon;
  final VoidCallback? onTap;
  final double? minHeight;
  const _StatTile({
    super.key,
    required this.label,
    required this.value,
    this.color,
    this.colorize = false,
    required this.icon,
    this.onTap,
    this.minHeight,
  });

  @override
  Widget build(BuildContext context) {
    final accent =
        color ??
        (value.isNegative ? context.fin.negative : context.fin.positive);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: minHeight ?? 0),
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: context.text.labelMedium?.copyWith(
                        color: context.fin.subtle,
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: MoneyText(
                        value,
                        colorize: colorize,
                        style: context.text.titleMedium,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: context.fin.subtle),
            ],
          ),
        ),
      ),
    );
  }
}

/// Orçamentos do mês mais apertados (só aparece quando há orçamentos).
class _BudgetsCard extends StatelessWidget {
  final YearMonth month;
  final double? height;
  const _BudgetsCard({required this.month, this.height});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    if (fc.budgets.isEmpty) return const SizedBox.shrink();
    final all = fc.budgetEngine.statuses(fc.budgets, month);
    final warn = all.where((s) => s.isOver || s.isAlert).length;
    return SectionCard(
      height: height,
      title: warn == 0
          ? 'Orçamentos do mês'
          : 'Orçamentos do mês · $warn no limite',
      trailing: TextButton(
        onPressed: () => AppShell.goTo(context, 'budgets'),
        child: const Text('Ver todos'),
      ),
      child: Column(
        children: [
          for (final s in all.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: BudgetTile(
                status: s,
                dense: true,
                onTap: () => AppShell.goTo(context, 'budgets'),
              ),
            ),
        ],
      ),
    );
  }
}

/// Metas de economia ativas (só aparece quando há metas).
class _GoalsCard extends StatelessWidget {
  final double? height;
  const _GoalsCard({this.height});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final goals = fc.goals.where((g) => !g.archived).toList();
    if (goals.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      height: height,
      title: 'Metas de economia',
      trailing: TextButton(
        onPressed: () => AppShell.goTo(context, 'goals'),
        child: const Text('Ver todas'),
      ),
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
      child: Column(
        children: [
          for (final g in goals.take(3))
            () {
              final st = fc.budgetEngine.goal(g);
              return ListTile(
                dense: true,
                onTap: () => push(context, GoalDetailsScreen(goalId: g.id)),
                leading: SizedBox(
                  width: 36,
                  height: 36,
                  child: CircularProgressIndicator(
                    value: st.progress,
                    color: Color(g.color),
                    backgroundColor: context.fin.gridLine,
                  ),
                ),
                title: Text(g.name),
                subtitle: Text(
                  '${st.saved.format()} de ${g.target.format()}'
                  '${st.monthlyNeeded == null ? '' : ' · ${st.monthlyNeeded!.format()}/mês'}',
                ),
                trailing: Text('${(st.progress * 100).round()}%'),
              );
            }(),
        ],
      ),
    );
  }
}

class _UpcomingCard extends StatelessWidget {
  final FinancialEngine engine;
  final double? height;
  const _UpcomingCard({required this.engine, this.height});

  @override
  Widget build(BuildContext context) {
    final items = engine.upcoming(days: 30, limit: 8);
    return SectionCard(
      height: height,
      title: 'Próximos vencimentos',
      trailing: TextButton(
        onPressed: () => AppShell.goTo(context, 'transactions'),
        child: const Text('Ver todos'),
      ),
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
      child: items.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Nenhum vencimento nos próximos 30 dias.'),
            )
          : Column(
              children: [
                for (final it in items)
                  ListTile(
                    dense: true,
                    onTap: () {
                      if (it.invoice != null) {
                        push(
                          context,
                          InvoiceDetailsScreen(
                            cardId: it.invoice!.card.id,
                            month: it.invoice!.month,
                          ),
                        );
                      } else if (it.tx != null) {
                        push(context, TransactionDetailsScreen(tx: it.tx!));
                      }
                    },
                    leading: _DateBadge(date: it.date, overdue: it.overdue),
                    title: Text(
                      it.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${it.where} · ${it.overdue ? 'Atrasado' : it.statusLabel}',
                      style: TextStyle(
                        color: it.overdue ? context.fin.negative : null,
                      ),
                    ),
                    trailing: MoneyText(
                      it.isIncome ? it.amount : -it.amount,
                      showPlus: it.isIncome,
                      color: it.isIncome ? context.fin.positive : null,
                      style: context.text.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _DateBadge extends StatelessWidget {
  final DateTime date;
  final bool overdue;
  const _DateBadge({required this.date, required this.overdue});
  @override
  Widget build(BuildContext context) {
    final c = overdue ? context.fin.negative : context.colors.primary;
    return Container(
      width: 44,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${date.day}'.padLeft(2, '0'),
            style: context.text.titleSmall?.copyWith(
              color: c,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
          Text(
            YearMonth.of(date).shortLabel.split('/').first,
            style: context.text.labelSmall?.copyWith(color: c, height: 1.1),
          ),
        ],
      ),
    );
  }
}

class _CardBillsCard extends StatelessWidget {
  final FinancialEngine engine;
  final double? height;
  const _CardBillsCard({required this.engine, this.height});

  @override
  Widget build(BuildContext context) {
    final cards = engine.data.cards.where((c) => c.active).toList();
    if (cards.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      height: height,
      title: 'Faturas de cartão',
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
      child: Column(
        children: [
          for (final card in cards)
            () {
              // Próxima fatura a vencer com saldo (ou a fatura aberta).
              final invs = engine.invoicesForCard(card);
              final next = invs
                  .where(
                    (i) =>
                        !i.dueDate.isBefore(engine.today) ||
                        !i.remaining.isZero,
                  )
                  .where((i) => !i.isSettled)
                  .toList();
              final inv = next.isNotEmpty ? next.first : invs.last;
              return ListTile(
                onTap: () => push(
                  context,
                  InvoiceDetailsScreen(cardId: card.id, month: inv.month),
                ),
                leading: Icon(Icons.credit_card, color: Color(card.color)),
                title: Text(card.name),
                subtitle: Text(
                  '${inv.status.label} · vence ${Dates.format(inv.dueDate)}',
                ),
                trailing: MoneyText(
                  inv.remaining,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }
}

class _CommitmentsCard extends StatelessWidget {
  final FinancialEngine engine;
  final YearMonth month;
  final double? height;
  const _CommitmentsCard({
    required this.engine,
    required this.month,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final recurring = engine.recurringExpensesIn(month);
    final activeRules = engine.data.recurringRules
        .where(
          (r) =>
              r.type == TransactionType.expense &&
              !r.isPaused &&
              !r.isEndedBy(engine.today),
        )
        .length;
    final inst = engine.futureInstallments();
    final planned = engine.monthEvents(
      const ProjectionFilter(
        types: {TransactionType.expense},
        statuses: {TransactionStatus.planned, TransactionStatus.pending},
      ),
      month,
    );
    return SectionCard(
      height: height,
      title: 'Compromissos',
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.autorenew),
            title: const Text('Despesas recorrentes no mês'),
            subtitle: Text('$activeRules regras ativas'),
            trailing: MoneyText(
              recurring,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () => push(context, const RecurringScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.view_week_outlined),
            title: const Text('Parcelas futuras'),
            subtitle: Text('${inst.count} parcelas a vencer'),
            trailing: MoneyText(
              inst.total,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () => push(context, const InstallmentsScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.event_note_outlined),
            title: const Text('Ainda a pagar no mês'),
            subtitle: Text(
              '${planned.length} lançamentos planejados/pendentes',
            ),
            trailing: MoneyText(
              planned.map((e) => -e.signed).sum(),
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () => push(
              context,
              DrilldownScreen(
                month: month,
                row: DrillRow.expenses,
                filter: const ProjectionFilter(
                  statuses: {
                    TransactionStatus.planned,
                    TransactionStatus.pending,
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Aviso no topo enquanto o usuário personaliza a tela inicial.
class _EditBanner extends StatelessWidget {
  final bool isDefault;
  final VoidCallback onReset;
  final VoidCallback onDone;
  const _EditBanner({
    required this.isDefault,
    required this.onReset,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: context.colors.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Personalizando a tela inicial',
                      style: context.text.titleSmall?.copyWith(
                        color: context.colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Em cada card: setas mudam a ordem, Largura e Altura '
                      'mudam o tamanho e o olho oculta ou mostra. '
                      'Fica salvo só para o seu usuário.',
                      style: context.text.bodySmall?.copyWith(
                        color: context.colors.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    key: const ValueKey('home-layout-reset'),
                    onPressed: isDefault ? null : onReset,
                    child: const Text('Restaurar padrão'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.icon(
                    key: const ValueKey('home-layout-done'),
                    onPressed: onDone,
                    icon: const Icon(Icons.check),
                    label: const Text('Concluir'),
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

/// Card em modo de edição: barra com ordem, largura, altura e ocultar.
class _EditFrame extends StatelessWidget {
  final HomeCardDef def;
  final HomeCardPref pref;
  final ValueChanged<HomeCardPref> onChanged;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final Widget child;
  const _EditFrame({
    required this.def,
    required this.pref,
    required this.onChanged,
    required this.onUp,
    required this.onDown,
    required this.child,
  });

  static const _shortWidth = {
    3: '1/4',
    4: '1/3',
    6: '1/2',
    8: '2/3',
    9: '3/4',
    12: 'Inteira',
  };

  @override
  Widget build(BuildContext context) {
    final primary = context.colors.primary;
    final small = context.text.labelMedium;
    Widget chip(IconData icon, String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        border: Border.all(color: context.colors.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 4),
          Text(text, style: small),
          const Icon(Icons.arrow_drop_down, size: 16),
        ],
      ),
    );
    const dense = VisualDensity.compact;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: pref.hidden
              ? context.colors.outlineVariant
              : primary.withValues(alpha: 0.6),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 0, 4),
            child: Row(
              children: [
                Icon(def.icon, size: 16, color: primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    pref.hidden ? '${def.label} (oculto)' : def.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelLarge,
                  ),
                ),
                IconButton(
                  key: ValueKey('home-card-visibility-${def.id}'),
                  visualDensity: dense,
                  tooltip: pref.hidden ? 'Mostrar' : 'Ocultar',
                  icon: Icon(
                    pref.hidden
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  onPressed: () =>
                      onChanged(pref.copyWith(hidden: !pref.hidden)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  key: ValueKey('home-card-up-${def.id}'),
                  visualDensity: dense,
                  tooltip: 'Mover para antes',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: onUp,
                ),
                IconButton(
                  key: ValueKey('home-card-down-${def.id}'),
                  visualDensity: dense,
                  tooltip: 'Mover para depois',
                  icon: const Icon(Icons.arrow_downward),
                  onPressed: onDown,
                ),
                PopupMenuButton<int>(
                  key: ValueKey('home-card-width-${def.id}'),
                  tooltip: 'Largura',
                  initialValue: pref.span,
                  onSelected: (v) => onChanged(pref.copyWith(span: v)),
                  itemBuilder: (_) => [
                    for (final w in homeCardWidths.entries)
                      CheckedPopupMenuItem(
                        value: w.key,
                        checked: w.key == pref.span,
                        child: Text(w.value),
                      ),
                  ],
                  child: chip(
                    Icons.swap_horiz,
                    'Largura ${_shortWidth[pref.span] ?? '${pref.span}/12'}',
                  ),
                ),
                if (def.canResizeHeight)
                  PopupMenuButton<HomeCardHeight>(
                    key: ValueKey('home-card-height-${def.id}'),
                    tooltip: 'Altura',
                    initialValue: pref.height,
                    onSelected: (v) => onChanged(pref.copyWith(height: v)),
                    itemBuilder: (_) => [
                      for (final h in HomeCardHeight.values)
                        CheckedPopupMenuItem(
                          value: h,
                          checked: h == pref.height,
                          child: Text(h.label),
                        ),
                    ],
                    child: chip(Icons.height, 'Altura ${pref.height.label}'),
                  ),
              ],
            ),
          ),
          Opacity(
            opacity: pref.hidden ? 0.35 : 1,
            child: IgnorePointer(child: child),
          ),
        ],
      ),
    );
  }
}

/// Card que hoje não tem o que mostrar (ex.: sem orçamentos), exibido só ao
/// personalizar, para o usuário poder posicioná-lo.
class _UnavailableCard extends StatelessWidget {
  final HomeCardDef def;
  const _UnavailableCard({required this.def});

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(def.icon, color: context.fin.subtle),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Aparece quando houver dados.',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
