import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../core/dates.dart';
import '../core/ids.dart';
import '../core/money.dart';
import '../data/cloud/cloud_finance_repository.dart';
import '../data/cloud/global_category_api.dart';
import '../data/default_categories.dart';
import '../data/default_dashboards.dart' as seed;
import '../data/finance_repository.dart';
import '../data/growth.dart';
import '../data/open_finance.dart';
import '../data/sample_data.dart';
import '../domain/engine/billing_cycle.dart';
import '../domain/engine/budget_engine.dart';
import '../domain/engine/dashboard_engine.dart';
import '../domain/engine/debt_engine.dart';
import '../domain/engine/debt_sync.dart';
import '../domain/engine/financial_engine.dart';
import '../domain/engine/installments.dart';
import '../domain/engine/month_end_planner.dart';
import '../domain/engine/networth_engine.dart';
import '../domain/engine/other_entries_engine.dart';
import '../domain/engine/recurrence.dart';
import '../domain/engine/scenario_engine.dart';
import '../domain/engine/shared_engine.dart';
import '../domain/engine/simulation_engine.dart';
import '../domain/import/expense_import.dart';
import '../domain/models/asset.dart';
import '../domain/models/calc_notes.dart';
import '../domain/models/dashboard.dart';
import '../domain/models/debt.dart';
import '../domain/models/entities.dart';
import '../domain/models/establishment.dart';
import '../domain/models/fgts.dart';
import '../domain/models/month_closing.dart';
import '../domain/models/other_entry.dart';
import '../domain/models/planning.dart';
import '../domain/models/scenario.dart';
import '../domain/models/shared.dart';
import '../domain/models/simulation.dart';
import '../domain/open_finance/bank_sync.dart';
import 'joint_accounts.dart';

/// Escopo de alteração de uma regra recorrente.
enum RuleEditScope {
  /// Somente ocorrências futuras (a partir de hoje). Ocorrências já
  /// lançadas/planejadas permanecem como estão.
  futureOnly,

  /// Ocorrências futuras **e** ocorrências planejadas/pendentes já
  /// registradas desta regra.
  futureAndPlanned,
}

/// Modo do seletor de contas do topo, que filtra as telas de leitura.
enum AccountScopeMode {
  /// Todas as contas (sem filtro).
  total,

  /// Só as contas compartilhadas do casal ([Account.joint]).
  joint,

  /// Um conjunto de contas escolhidas.
  multiple,
}

/// Fonte única de estado financeiro do usuário logado.
///
/// Todas as mutações passam por aqui: gravamos no repositório e
/// recarregamos a foto ([FinanceData]); o [FinancialEngine] é recriado e
/// todas as telas recalculam automaticamente (projeção, saldos, faturas…).
class FinanceController extends ChangeNotifier {
  final FinanceRepository repo;
  final bool isDemo;
  final OpenFinanceProvider openFinance;

  /// Sincroniza o Open Finance sozinho ao abrir e periodicamente.
  final bool autoSyncOnLoad;

  /// Categorias de todos os usuários: só para o administrador com a conta na
  /// nuvem (nulo para os demais, que apenas as usam).
  final GlobalCategoryApi? globalCategories;

  FinanceController(
    this.repo, {
    this.isDemo = false,
    OpenFinanceProvider? openFinance,
    this.autoSyncOnLoad = true,
    this.globalCategories,
  }) : openFinance = openFinance ?? SandboxOpenFinanceProvider();

  FinanceData data = FinanceData();
  FinancialEngine engine = FinancialEngine(FinanceData());

  /// Seletor de contas do topo (ao lado do mês) que filtra as telas de
  /// leitura: Total (todas), Casal (contas compartilhadas) ou Múltiplas
  /// (contas escolhidas). Persistido como um filtro de grade
  /// ('account-scope').
  AccountScopeMode _scopeMode = AccountScopeMode.total;
  Set<String> _scopeAccounts = {};
  bool _scopeLoaded = false;
  FinanceData? _scopedData;
  FinancialEngine? _scopedEngine;

  List<OpenFinanceConnection> connections = [];
  List<ExternalTransaction> externalTransactions = [];

  /// Painéis personalizados, ordenados.
  List<Dashboard> dashboards = [];

  /// Simulações de orçamento (cenários), mais recentes primeiro.
  List<Simulation> simulations = [];

  /// "Outras despesas/receitas" (inclui as excluídas, para auditoria).
  List<OtherEntry> otherEntries = [];

  /// Pessoas que dividem despesas.
  List<Person> people = [];

  /// Orçamentos mensais por categoria.
  List<Budget> budgets = [];

  /// Metas de economia.
  List<SavingsGoal> goals = [];

  /// Regras de categorização automática por descrição.
  List<CategoryRule> categoryRules = [];

  /// Cadastro de estabelecimentos (lojas lidas das notas, com categoria).
  List<Establishment> establishments = [];

  /// Bens e dívidas registrados para o patrimônio líquido.
  List<Asset> assets = [];

  /// Cenários de planejamento (FGTS, dívidas, fechamento do mês). Só mudam
  /// a Projeção quando escolhidos; o orçamento base fica intacto.
  List<PlanScenario> scenarios = [];

  /// Cenário escolhido na Projeção (`null` = orçamento base).
  String? selectedScenarioId;

  PlanScenario? get selectedScenario =>
      scenarios.where((s) => s.id == selectedScenarioId).firstOrNull;

  /// Saldo do FGTS (o primeiro registrado), se houver.
  Asset? get fgts => assets.where((a) => a.isFgts).firstOrNull;

  ScenarioEngine get scenarioEngine => ScenarioEngine(engine);

  /// Empréstimos e financiamentos (Dívidas e contratos).
  List<DebtContract> debts = [];

  /// Simulações de dívidas salvas, mais recentes primeiro.
  List<DebtScenario> debtScenarios = [];

  /// Patrimônio líquido, sempre sobre o [engine] atual.
  NetWorthEngine get netWorthEngine => NetWorthEngine(engine, debts: debts);

  /// Cálculos de orçamentos e metas, sempre sobre o [engine] atual.
  BudgetEngine get budgetEngine => _budgetEngine?.engine == engine
      ? _budgetEngine!
      : (_budgetEngine = BudgetEngine(engine));
  BudgetEngine? _budgetEngine;

  /// Motor dos gráficos, sempre derivado do [engine] atual — qualquer
  /// mudança nas transações recalcula todos os painéis.
  DashboardEngine get dashboardEngine => _dashEngine?.engine == engine
      ? _dashEngine!
      : (_dashEngine = DashboardEngine(engine));
  DashboardEngine? _dashEngine;

  bool loading = true;
  String? error;

  /// A cópia local já foi conferida com a nuvem nesta sessão (ou não há
  /// nuvem). Só então mudanças inferidas do orçamento (ex.: lançamento
  /// excluído) são propagadas para as despesas compartilhadas.
  bool cloudSynced = false;

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      var d = await repo.load();
      if (d.categories.isEmpty) {
        // Primeiro acesso: categorias padrão (+ dados de exemplo na demo).
        final ops = isDemo
            ? buildSampleData()
            : [
                for (final c in defaultCategories())
                  WriteOp.put(Coll.categories, c.id, c.toJson()),
              ];
        await repo.write(ops);
        if (isDemo) {
          await repo.saveSettings(const AppSettings(isSampleData: true));
        }
        d = await repo.load();
      }
      final fixes = institutionFixes(d);
      if (fixes.isNotEmpty) {
        await repo.write(fixes);
        d = await repo.load();
      }
      _set(d);
      connections = await repo.loadConnections();
      externalTransactions = await repo.loadExternalTransactions();
      dashboards = await repo.loadDashboards();
      if (dashboards.isEmpty) {
        final d = seed.defaultDashboard();
        await repo.write([WriteOp.put(Coll.dashboards, d.id, d.toJson())]);
        dashboards = [d];
      }
      _sortDashboards();
      simulations = await repo.loadSimulations();
      _sortSimulations();
      otherEntries = await repo.loadOtherEntries();
      people = await repo.loadPeople();
      await _loadPlanning();
    } catch (e) {
      error = 'Falha ao carregar dados: $e';
    }
    final cloud = repo is CloudFinanceRepository
        ? repo as CloudFinanceRepository
        : null;
    final sync = cloud?.backgroundSync;
    cloudSynced = cloud == null || (sync == null && cloud.online);
    loading = false;
    notifyListeners();
    if (cloudSynced) await _realignOther();
    if (sync != null) {
      try {
        await sync;
        cloudSynced = cloud!.online;
        if (!_disposed) await _reloadAfterSync(cloud);
        if (cloudSynced && !_disposed) await _realignOther();
      } catch (_) {
        // Falha na nuvem: segue com a cópia local.
      }
    }
    if (!_disposed) {
      await _dropDemoConnections();
      _startAutoSync();
    }
  }

  /// Com o provedor real, as conexões de demonstração (dados simulados de
  /// quando o app ainda não estava na nuvem) só atrapalham: saem sozinhas,
  /// junto com as transações simuladas ainda não importadas. O que já foi
  /// importado como lançamento continua.
  Future<void> _dropDemoConnections() async {
    if (openFinance.isSandbox) return;
    final demo = [
      for (final c in connections)
        if (c.providerId != openFinance.id && c.providerAccountId == null) c,
    ];
    if (demo.isEmpty) return;
    final ids = {for (final c in demo) c.id};
    try {
      await repo.write([
        for (final c in demo) WriteOp.delete(Coll.openFinanceConnections, c.id),
        for (final e in externalTransactions)
          if (ids.contains(e.connectionId))
            WriteOp.delete(Coll.externalTransactions, e.id),
      ]);
      connections = await repo.loadConnections();
      externalTransactions = await repo.loadExternalTransactions();
      notifyListeners();
    } catch (_) {
      // Sem conexão: tenta de novo na próxima abertura.
    }
  }

  /// Corrige no orçamento as linhas geradas por "Outras despesas" que não
  /// batem com as regras atuais (ex.: reembolso de despesa não vinculada).
  /// Só com os dados em dia, para um aparelho desatualizado não apagar nada.
  Future<void> _realignOther() async {
    final account = otherAccount;
    if (account == null || error != null) return;
    try {
      final (puts, deletes) = OtherSync.diff(
        existing: data.transactions,
        desired: OtherSync.desired(
          entries: otherEntries,
          people: {for (final p in people) p.id: p},
          accountId: account.id,
        ),
      );
      if (puts.isEmpty && deletes.isEmpty) return;
      await _commit([
        if (puts.isNotEmpty)
          for (final c in OtherSync.missingCategories(data.categories))
            WriteOp.put(Coll.categories, c.id, c.toJson()),
        ...puts.map(_putTx),
        ...deletes.map((id) => WriteOp.delete(Coll.transactions, id)),
      ]);
    } catch (_) {
      // Sem conexão: tenta de novo na próxima abertura.
    }
  }

  Future<void> _loadPlanning() async {
    budgets = [
      for (final j in await repo.loadRaw(Coll.budgets)) Budget.fromJson(j),
    ];
    goals = [
      for (final j in await repo.loadRaw(Coll.goals)) SavingsGoal.fromJson(j),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    categoryRules =
        [
          for (final j in await repo.loadRaw(Coll.categoryRules))
            CategoryRule.fromJson(j),
        ]..sort(
          (a, b) => a.pattern.toLowerCase().compareTo(b.pattern.toLowerCase()),
        );
    assets = [
      for (final j in await repo.loadRaw(Coll.assets)) Asset.fromJson(j),
    ]..sort(_byAssetName);
    establishments = [
      for (final j in await repo.loadRaw(Coll.establishments))
        Establishment.fromJson(j),
    ]..sort(_byEstablishmentName);
    scenarios = [
      for (final j in await repo.loadRaw(Coll.scenarios))
        PlanScenario.fromJson(j),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (selectedScenario == null) selectedScenarioId = null;
    debts = [
      for (final j in await repo.loadRaw(Coll.debts)) DebtContract.fromJson(j),
    ]..sort(_byDebtName);
    debtScenarios = [
      for (final j in await repo.loadRaw(Coll.debtScenarios))
        DebtScenario.fromJson(j),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  static int _byDebtName(DebtContract a, DebtContract b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  static int _byAssetName(Asset a, Asset b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// Depois de sincronizar: só relê e recalcula tudo quando a nuvem trouxe
  /// algo diferente (ou virou o dia). Sem mudança, as telas ficam como estão.
  Future<void> _reloadAfterSync(
    CloudFinanceRepository cloud, {
    bool notify = true,
  }) async {
    if (cloud.lastRefreshChanged || engine.today != Dates.today()) {
      return _reloadAll();
    }
    if (notify) notifyListeners();
  }

  /// Relê tudo da cópia local (depois de uma sincronização com a nuvem).
  Future<void> _reloadAll() async {
    _set(await repo.load());
    dashboards = await repo.loadDashboards();
    _sortDashboards();
    simulations = await repo.loadSimulations();
    _sortSimulations();
    otherEntries = await repo.loadOtherEntries();
    people = await repo.loadPeople();
    await _loadPlanning();
    connections = await repo.loadConnections();
    externalTransactions = await repo.loadExternalTransactions();
    notifyListeners();
  }

  /// Dados guardados na nuvem (conta sincronizada entre aparelhos)?
  bool get isCloud => repo is CloudFinanceRepository;

  /// Conta na nuvem ainda sem dados próprios (só o que o app cria no 1º
  /// acesso): bom momento para trazer os dados de um aparelho.
  bool get cloudLooksNew =>
      repo is CloudFinanceRepository &&
      (repo as CloudFinanceRepository).remoteWasEmpty &&
      data.transactions.isEmpty;

  /// Leva para a nuvem todos os dados de uma conta deste aparelho,
  /// substituindo os da conta na nuvem. Retorna quantos registros subiram.
  Future<int> importFromDevice(String localUserId) async {
    final cloud = repo;
    if (cloud is! CloudFinanceRepository) {
      throw StateError('Disponível apenas com a conta na nuvem');
    }
    final source = LocalFinanceRepository(localUserId);
    try {
      final docs = await source.dumpDocs();
      if (docs.isEmpty) {
        throw ArgumentError('Não há dados desta conta neste aparelho');
      }
      final n = await cloud.importAll(docs);
      await load();
      return n;
    } finally {
      await source.close();
    }
  }

  /// Baixa de novo os dados da nuvem (ex.: lançados em outro aparelho).
  /// Baixa de novo os dados da nuvem. Retorna se conseguiu falar com ela.
  Future<bool> refreshFromCloud() async {
    final cloud = repo;
    if (cloud is! CloudFinanceRepository) return false;
    await cloud.refresh();
    final wasSynced = cloudSynced;
    if (cloud.online) cloudSynced = true;
    await _reloadAfterSync(cloud, notify: cloudSynced != wasSynced);
    return cloud.online;
  }

  void _set(FinanceData d) {
    // A conta do casal (servidor) entra em memória a cada carga.
    final withJoint = JointOverlay.apply(d, _lastShared);
    data = withJoint;
    _budgetShares = _sharesFor(withJoint, _lastShared);
    engine = FinancialEngine(
      withJoint,
      budgetShares: _budgetShares,
      sharedCardIds: _sharedCardIdsOf(withJoint),
    );
    _scopedData = null;
    _scopedEngine = null;
    // Carrega o escopo salvo na 1ª carga; depois, reconcilia se uma conta
    // sumiu (ou o casal deixou de ter contas).
    if (!_scopeLoaded) {
      _scopeLoaded = true;
      _loadScope(withJoint);
    } else {
      _reconcileScope(withJoint);
    }
  }

  /// Lê o escopo salvo. Aceita o formato antigo (`{'id': '<conta>'}`) e o
  /// novo (`{'mode': 'total'|'joint'|'multiple', 'ids': [...]}`).
  void _loadScope(FinanceData d) {
    final saved = gridFilter('account-scope');
    if (saved == null) return;
    final legacy = saved['id'];
    if (legacy is String && d.accountById.containsKey(legacy)) {
      _scopeMode = AccountScopeMode.multiple;
      _scopeAccounts = {legacy};
      return;
    }
    switch (saved['mode']) {
      case 'joint':
        _scopeMode = AccountScopeMode.joint;
      case 'multiple':
        final ids = saved['ids'];
        _scopeAccounts = {
          if (ids is List)
            for (final x in ids)
              if (x is String && d.accountById.containsKey(x)) x,
        };
        _scopeMode = AccountScopeMode.multiple;
    }
    _reconcileScope(d);
  }

  /// Descarta contas que sumiram e volta para Total quando o modo ficou sem
  /// contas (múltiplas vazio, ou casal sem contas compartilhadas).
  void _reconcileScope(FinanceData d) {
    _scopeAccounts.removeWhere((id) => !d.accountById.containsKey(id));
    if (_scopeMode == AccountScopeMode.multiple && _scopeAccounts.isEmpty) {
      _scopeMode = AccountScopeMode.total;
    }
    if (_scopeMode == AccountScopeMode.joint &&
        !d.accounts.any((a) => a.joint)) {
      _scopeMode = AccountScopeMode.total;
    }
  }

  /// Grava na conta do casal (servidor). Definido pelo [SharedController].
  JointWriter? jointWriter;

  String _jointSig = '';

  static String _jointSignature(SharedState s) => [
    s.userId,
    for (final a in s.accounts)
      [
        a.id,
        a.name,
        a.initialBalance,
        a.color,
        a.archived,
        for (final e in a.entries)
          '${e.id},${e.authorId},${e.income},${e.amount},${e.date},'
              '${e.dueDate},${e.completed},${e.description},${e.category},'
              '${e.sourceKey}',
      ].join('|'),
  ].join('#');

  /// Cartões vinculados a algum grupo compartilhado.
  static Set<String> _sharedCardIdsOf(FinanceData d) => {
    ...d.settings.sharedGroupCards.values,
    for (final l in d.settings.sharedGroupMoreCards.values) ...l,
  };

  /// Partes do orçamento (ver [FinancialEngine.budgetShares]). Em "Só a
  /// minha parte" valem para todas as compartilhadas que eu paguei; em
  /// "Total", só para as compras dos cartões do grupo, que ficam sempre à
  /// parte do orçamento do titular.
  static Map<String, (int, int)> _sharesFor(FinanceData d, SharedState? s) {
    if (s == null) return const {};
    final parts = _partsFor(d, s);
    // O que os outros me devem na fatura já paga não é receita minha.
    final owed = {
      for (final t in d.transactions)
        if (t.id.startsWith(FinancialEngine.othersReceivablePrefix))
          FinancialEngine.txKey(t.id): (0, t.amount.cents),
    };
    return owed.isEmpty ? parts : {...parts, ...owed};
  }

  static Map<String, (int, int)> _partsFor(FinanceData d, SharedState s) {
    if (d.settings.sharedBudgetMode == SharedBudgetMode.mine) {
      return SharedBudgetSync.budgetShares(state: s, rules: d.recurringRules);
    }
    final onCard = _onSharedCard(d);
    if (onCard == null) return const {};
    return SharedBudgetSync.budgetShares(
      state: s,
      rules: d.recurringRules,
      where: onCard,
    );
  }

  /// A despesa compartilhada saiu de uma compra num cartão do grupo. Nulo
  /// quando não há cartão de grupo.
  static bool Function(SharedExpense e)? _onSharedCard(FinanceData d) {
    final cards = _sharedCardIdsOf(d);
    if (cards.isEmpty) return null;
    final txCard = {for (final t in d.transactions) t.id: t.cardId};
    final occ = RegExp(r'^r:(.+):(\d{4}-\d{2}-\d{2})$');
    return (e) {
      final key = e.sourceKey;
      if (key == null) return false;
      final m = occ.firstMatch(key);
      if (m != null) return cards.contains(d.ruleById[m[1]]?.cardId);
      return cards.contains(txCard[key]);
    };
  }

  /// Ver [FinancialEngine.budgetShares]: preenchido por [applyShared]
  /// quando as compartilhadas entram só pela minha parte.
  Map<String, (int, int)> _budgetShares = const {};

  Future<void> _commit(List<WriteOp> ops) async {
    final before = assets;
    ops = [...ops, ..._syncAssetMoves(ops)];
    try {
      if (!_touchesJoint(ops)) {
        await repo.write(ops);
        _set(await repo.load());
        notifyListeners();
        return;
      }
      await _commitJoint(ops);
    } catch (_) {
      assets = before;
      rethrow;
    }
  }

  /// Lançamentos de aporte alterados ou excluídos em [ops]: ajusta o valor do
  /// investimento e devolve o que gravar.
  List<WriteOp> _syncAssetMoves(List<WriteOp> ops) {
    final changed = <String, Asset>{};
    for (final op in ops) {
      if (op.coll != Coll.transactions) continue;
      final a = assets
          .where((a) => a.moves.any((m) => m.txId == op.id))
          .firstOrNull;
      if (a == null) continue;
      final cur = changed[a.id] ?? a;
      final j = op.json;
      final Asset next;
      if (j == null) {
        next = cur.withoutMove(op.id);
      } else {
        final t = FinTransaction.fromJson(j);
        final counts =
            t.type == TransactionType.expense &&
            t.status == TransactionStatus.completed;
        next = cur.withMove(
          AssetMove(
            txId: t.id,
            date: Dates.dateOnly(t.date),
            amount: counts ? t.amount : Money.zero,
          ),
        );
      }
      if (!identical(next, cur)) changed[a.id] = next;
    }
    if (changed.isEmpty) return const [];
    assets = [for (final a in assets) changed[a.id] ?? a];
    return [
      for (final a in changed.values)
        WriteOp.put(Coll.assets, a.id, a.toJson()),
    ];
  }

  // ---------------------------------------------------------------------------
  // Conta do casal (servidor)

  /// A escrita mexe na conta do casal (lançamento dela, lançamento indo para
  /// ela, transferência ou pagamento de fatura por ela, ou a própria conta).
  bool _touchesJoint(List<WriteOp> ops) {
    Map<String, FinTransaction>? txById;
    for (final op in ops) {
      switch (op.coll) {
        case Coll.accounts:
          if (JointOverlay.isAccount(op.id)) return true;
        case Coll.transactions:
          if (JointOverlay.isTx(op.id)) return true;
          final j = op.json;
          if (j != null &&
              (JointOverlay.isAccount(j['accountId'] as String?) ||
                  JointOverlay.isAccount(
                    j['destinationAccountId'] as String?,
                  ))) {
            return true;
          }
          txById ??= {for (final t in data.transactions) t.id: t};
          final old = txById[op.id];
          if (old != null &&
              (JointOverlay.isAccount(old.accountId) ||
                  JointOverlay.isAccount(old.destinationAccountId))) {
            return true;
          }
        case Coll.recurringTransactions || Coll.installmentGroups:
          final j = op.json;
          if (j != null &&
              (JointOverlay.isAccount(j['accountId'] as String?) ||
                  JointOverlay.isAccount(
                    j['destinationAccountId'] as String?,
                  ))) {
            return true;
          }
        case Coll.invoicePayments:
          final j = op.json;
          if (j != null && JointOverlay.isAccount(j['accountId'] as String?)) {
            return true;
          }
          final old = data.invoicePayments.where((p) => p.id == op.id);
          if (old.any((p) => JointOverlay.isAccount(p.accountId))) return true;
        default:
          break;
      }
    }
    return false;
  }

  JointWriter _joint() {
    final w = jointWriter;
    if (w == null) {
      throw ArgumentError(
        'A conta do casal precisa da conta na nuvem e de internet',
      );
    }
    return w;
  }

  /// Grava [ops] mandando ao servidor o que é da conta do casal: os
  /// lançamentos dela vão só para lá; transferências e pagamentos de fatura
  /// ficam no meu banco e ganham um lançamento espelho lá (o parceiro vê o
  /// dinheiro entrar ou sair).
  Future<void> _commitJoint(List<WriteOp> ops) async {
    final w = _joint();
    final shared = _lastShared;
    final txById = {for (final t in data.transactions) t.id: t};
    final payById = {for (final p in data.invoicePayments) p.id: p};
    final local = <WriteOp>[];
    final before = <Future<void> Function()>[];
    final after = <Future<void> Function()>[];

    const seriesMsg =
        'Recorrências e parcelamentos ainda não podem usar a conta do casal: '
        'lance cada vez à parte';
    for (final op in ops) {
      switch (op.coll) {
        case Coll.recurringTransactions || Coll.installmentGroups
            when op.json != null:
          throw ArgumentError(seriesMsg);
        case Coll.accounts when JointOverlay.isAccount(op.id):
          final j = op.json;
          if (j == null) {
            throw ArgumentError(
              'A conta do casal não é excluída aqui: arquive a conta ou '
              'saia dela nos detalhes da conta',
            );
          }
          final a = Account.fromJson(j);
          final cur = shared?.jointAccount(JointOverlay.serverAccountId(op.id));
          before.add(
            () => w.updateJointAccount(
              JointOverlay.serverAccountId(op.id),
              name: a.name,
              initialBalance: a.initialBalance.cents,
              color: a.color,
              archived: cur == null || cur.isOwner ? !a.active : null,
            ),
          );
        case Coll.transactions:
          final old = txById[op.id];
          final j = op.json;
          if (j == null) {
            if (JointOverlay.isTx(op.id)) {
              before.add(() => w.deleteJointEntry(JointOverlay.entryId(op.id)));
            } else {
              // Apaga o espelho antes: se falhar, a transferência continua.
              if (old != null) before.add(() => _syncTransferMirror(null, old));
              local.add(op);
            }
            continue;
          }
          final t = FinTransaction.fromJson(j);
          final toJoint = !t.isTransfer && JointOverlay.isAccount(t.accountId);
          if (toJoint &&
              (t.recurringId != null || t.installmentGroupId != null)) {
            throw ArgumentError(seriesMsg);
          }
          final cancelled = t.status == TransactionStatus.cancelled;
          if (t.isTransfer &&
              JointOverlay.isAccount(t.accountId) &&
              JointOverlay.isAccount(t.destinationAccountId)) {
            throw ArgumentError(
              'Transferência entre duas contas do casal ainda não é possível',
            );
          }
          if (JointOverlay.isTx(t.id)) {
            final entry = JointOverlay.entryId(t.id);
            if (t.isTransfer) {
              throw ArgumentError(
                'Para transferir, lance a transferência a partir da sua conta',
              );
            }
            if (toJoint && cancelled) {
              // Cancelado na conta do casal: sai de lá.
              before.add(() => w.deleteJointEntry(entry));
            } else if (toJoint && t.accountId == old?.accountId) {
              final body = JointOverlay.body(t, data);
              // Categoria que não mudou não é reenviada (a do parceiro pode
              // não existir no meu orçamento).
              if (t.categoryId == old?.categoryId) body.remove('category');
              before.add(() => w.updateJointEntry(entry, body));
            } else if (toJoint) {
              before.add(() async {
                await w.addJointEntry(
                  JointOverlay.serverAccountId(t.accountId!),
                  JointOverlay.body(
                    t,
                    data,
                    sourceKey: JointOverlay.newKey(t.id),
                  ),
                );
                await w.deleteJointEntry(entry);
              });
            } else {
              // Saiu da conta do casal: volta a ser um lançamento meu.
              final mine = t.copyWith(id: newId('tx_'));
              local.add(_putTx(mine));
              before.add(() => w.deleteJointEntry(entry));
            }
          } else if (toJoint && cancelled) {
            if (old != null) local.add(WriteOp.delete(Coll.transactions, t.id));
          } else if (toJoint) {
            // Cada lançamento sai do meu banco logo que entra no servidor
            // (numa falha no meio de um lote, nada conta em dobro).
            before.add(
              () => w
                  .addJointEntry(
                    JointOverlay.serverAccountId(t.accountId!),
                    JointOverlay.body(
                      t,
                      data,
                      sourceKey: JointOverlay.newKey(t.id),
                    ),
                  )
                  .then((_) async {
                    if (old != null) {
                      await repo.write([
                        WriteOp.delete(Coll.transactions, t.id),
                      ]);
                    }
                  }),
            );
          } else {
            local.add(op);
            after.add(() => _syncTransferMirror(t, old));
          }
        case Coll.invoicePayments:
          final j = op.json;
          final p = j == null ? null : InvoicePayment.fromJson(j);
          final old = payById[op.id];
          if (p == null) {
            // Apaga o espelho antes: se falhar, o pagamento continua.
            before.add(() => _syncInvoicePaymentMirror(op.id, old, false));
            local.add(op);
          } else {
            local.add(op);
            after.add(() => _syncInvoicePaymentMirror(op.id, p, true));
          }
        default:
          local.add(op);
      }
    }
    for (final f in before) {
      await f();
    }
    if (local.isNotEmpty) await repo.write(local);
    Object? mirrorError;
    for (final f in after) {
      try {
        await f();
      } catch (e) {
        mirrorError ??= e;
      }
    }
    try {
      await w.refreshJoint();
    } finally {
      _set(await repo.load());
      notifyListeners();
    }
    if (mirrorError != null) {
      throw ArgumentError(
        'Gravado no seu orçamento, mas a conta do casal não foi atualizada: '
        '$mirrorError. Salve de novo para tentar outra vez.',
      );
    }
  }

  /// Transferência de/para a conta do casal: mantém no servidor o
  /// lançamento espelho (entrada na conta do casal se ela é o destino,
  /// saída se é a origem).
  Future<void> _syncTransferMirror(
    FinTransaction? t,
    FinTransaction? old,
  ) async {
    final w = _joint();
    final id = t?.id ?? old!.id;
    final key = JointOverlay.transferKey(id);
    final cur = JointOverlay.bySource(_lastShared, key);
    String? target;
    bool income = false;
    if (t != null && t.isTransfer && t.status != TransactionStatus.cancelled) {
      if (JointOverlay.isAccount(t.destinationAccountId)) {
        target = JointOverlay.serverAccountId(t.destinationAccountId!);
        income = true;
      } else if (JointOverlay.isAccount(t.accountId)) {
        target = JointOverlay.serverAccountId(t.accountId!);
      }
    }
    if (target == null) {
      if (cur != null) await w.deleteJointEntry(cur.entry.id);
      return;
    }
    final body = JointOverlay.body(t!, data, sourceKey: key, income: income);
    if (cur != null && cur.accountId == target) {
      await w.updateJointEntry(cur.entry.id, {...body}..remove('sourceKey'));
    } else {
      if (cur != null) await w.deleteJointEntry(cur.entry.id);
      await w.addJointEntry(target, body);
    }
  }

  /// Pagamento de fatura pela conta do casal: saída espelho no servidor.
  Future<void> _syncInvoicePaymentMirror(
    String payId,
    InvoicePayment? p,
    bool exists,
  ) async {
    final w = _joint();
    final key = JointOverlay.invoicePaymentKey(payId);
    final cur = JointOverlay.bySource(_lastShared, key);
    final target = exists && p != null && JointOverlay.isAccount(p.accountId)
        ? JointOverlay.serverAccountId(p.accountId!)
        : null;
    if (target == null) {
      if (cur != null) await w.deleteJointEntry(cur.entry.id);
      return;
    }
    final card = data.cardById[p!.cardId]?.name ?? 'cartão';
    final body = <String, Object?>{
      'type': 'expense',
      'amount': p.amount.cents,
      'date': JointOverlay.ymd(p.date),
      'status': 'completed',
      'description': 'Pagamento da fatura $card',
      'sourceKey': key,
    };
    if (cur != null && cur.accountId == target) {
      await w.updateJointEntry(cur.entry.id, {...body}..remove('sourceKey'));
    } else {
      if (cur != null) await w.deleteJointEntry(cur.entry.id);
      await w.addJointEntry(target, body);
    }
  }

  WriteOp _putTx(FinTransaction t) =>
      WriteOp.put(Coll.transactions, t.id, t.toJson());

  // ---------------------------------------------------------------------------
  // Validação

  /// Valida regras de integridade de uma transação. Retorna mensagem de erro
  /// ou `null`.
  String? validateTransaction(FinTransaction t) {
    if (t.amount.cents <= 0) return 'O valor deve ser maior que zero';
    if (t.description.trim().isEmpty) return 'Informe uma descrição';
    if (t.isTransfer) {
      if (t.accountId == null || t.destinationAccountId == null) {
        return 'Selecione as contas de origem e destino';
      }
      if (t.accountId == t.destinationAccountId) {
        return 'Origem e destino devem ser contas diferentes';
      }
      if (t.cardId != null) return 'Transferências não usam cartão';
    } else {
      if ((t.accountId == null) == (t.cardId == null)) {
        return 'Selecione uma conta ou um cartão';
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Transações

  /// Cria ou atualiza. Ocorrências virtuais são materializadas (ganham ID
  /// próprio e mantêm o vínculo regra + data de ocorrência).
  Future<void> saveTransaction(FinTransaction t) async {
    final err = validateTransaction(t);
    if (err != null) throw ArgumentError(err);
    final tx = t.isVirtual ? t.copyWith(id: newId('tx_'), isVirtual: false) : t;
    await _commit([_putTx(tx)]);
  }

  Future<void> setStatus(FinTransaction t, TransactionStatus status) =>
      saveTransaction(t.copyWith(status: status));

  /// Alterna o status direto da lista (Concluída ⇄ Pendente).
  Future<void> toggleCompleted(FinTransaction t, bool completed) async {
    final status = completed
        ? TransactionStatus.completed
        : TransactionStatus.pending;
    if (t.status == status) return;
    await saveInline(t.copyWith(status: status));
  }

  /// Muda o status direto na grade (lista suspensa), de forma otimista.
  Future<void> setStatusInline(
    FinTransaction t,
    TransactionStatus status,
  ) async {
    if (t.status == status) return;
    await saveInline(t.copyWith(status: status));
  }

  /// Grava uma edição feita direto na grade (status, valor, descrição…).
  ///
  /// A mudança é aplicada de forma otimista na memória — telas, indicadores
  /// e painéis recalculam no mesmo quadro — e em seguida gravada no banco.
  /// Se a gravação falhar, os dados são recarregados do banco (desfaz).
  /// Ocorrências virtuais de recorrência são materializadas: a edição vale
  /// só para aquela ocorrência, como no formulário.
  Future<void> saveInline(FinTransaction t) async {
    final err = validateTransaction(t);
    if (err != null) throw ArgumentError(err);
    final tx = t.isVirtual ? t.copyWith(id: newId('tx_'), isVirtual: false) : t;
    if (_touchesJoint([_putTx(tx)])) {
      // Conta do casal: grava no servidor (sem a gravação otimista local).
      await _commit([_putTx(tx)]);
      return;
    }
    _set(
      data.copyWith(
        transactions: [
          for (final x in data.transactions)
            if (x.id != tx.id) x,
          tx,
        ],
      ),
    );
    final assetsBefore = assets;
    final moved = _syncAssetMoves([_putTx(tx)]);
    notifyListeners();
    try {
      await repo.write([_putTx(tx), ...moved]);
    } catch (_) {
      assets = assetsBefore;
      rethrow;
    } finally {
      _set(await repo.load());
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Baixa de títulos (contas a pagar e a receber)

  /// Pode receber baixa: despesa ou receita em conta (não cartão, que é
  /// pago pela fatura), ainda em aberto e que não seja linha derivada de
  /// Outras despesas/Compartilhadas (essas têm a própria quitação).
  static bool canSettle(FinTransaction t) =>
      !t.isTransfer &&
      t.cardId == null &&
      t.status != TransactionStatus.completed &&
      t.status != TransactionStatus.cancelled &&
      !t.id.startsWith('oe_') &&
      !t.id.startsWith('sh_');

  /// Pode ter a baixa estornada (voltar a ficar em aberto).
  static bool canUnsettle(FinTransaction t) =>
      !t.isTransfer &&
      t.cardId == null &&
      t.status == TransactionStatus.completed &&
      !t.id.startsWith('oe_') &&
      !t.id.startsWith('sh_');

  /// Dá baixa em um título: fica concluído (pago/recebido), com a data do
  /// pagamento como data do lançamento (regime de caixa), a conta de onde
  /// saiu/entrou o dinheiro e o valor efetivamente pago.
  ///
  /// [amount] maior que o valor do título = juros/multa; menor = desconto,
  /// ou, com [partial], baixa parcial: o saldo continua em aberto num novo
  /// lançamento com o mesmo vencimento.
  Future<void> settle(
    FinTransaction t, {
    required DateTime date,
    String? accountId,
    Money? amount,
    bool partial = false,
  }) => settleMany(
    [t],
    date: date,
    accountId: accountId,
    amounts: amount == null ? null : {t.id: amount},
    partial: partial,
  );

  /// Baixa em lote. [amounts] (por id) ajusta o valor pago de cada título;
  /// sem ele, cada um é pago pelo valor cheio. [accountId] nulo mantém a
  /// conta de cada lançamento. Títulos que não podem receber baixa são
  /// ignorados. Retorna quantos receberam baixa.
  Future<int> settleMany(
    List<FinTransaction> txs, {
    required DateTime date,
    String? accountId,
    Map<String, Money>? amounts,
    bool partial = false,
  }) async {
    final paidAt = Dates.dateOnly(date);
    final ops = <WriteOp>[];
    var n = 0;
    for (final t in txs) {
      if (!canSettle(t)) continue;
      final paid = amounts?[t.id] ?? t.amount;
      if (!paid.isPositive) throw ArgumentError('Valor pago inválido');
      final split = partial && paid < t.amount;
      final remainderId = split ? newId('tx_') : null;
      final diff = paid - t.amount;
      final s = Settlement(
        paidAt: paidAt,
        prevDate: t.date,
        prevDueDate: t.dueDate,
        prevAmount: t.amount,
        prevAccountId: t.accountId,
        prevStatus: t.status,
        interest: diff.isPositive ? diff : Money.zero,
        discount: !split && diff.cents < 0 ? -diff : Money.zero,
        remainderTxId: remainderId,
      );
      final settled = t.copyWith(
        id: t.isVirtual ? newId('tx_') : null,
        isVirtual: false,
        status: TransactionStatus.completed,
        date: paidAt,
        // O vencimento original continua registrado.
        dueDate: t.dueDate ?? Dates.dateOnly(t.date),
        amount: paid,
        accountId: accountId ?? t.accountId,
        settlement: s,
      );
      final err = validateTransaction(settled);
      if (err != null) throw ArgumentError(err);
      ops.add(_putTx(settled));
      if (remainderId != null) {
        ops.add(
          _putTx(
            FinTransaction(
              id: remainderId,
              type: t.type,
              amount: t.amount - paid,
              description: '${t.description} (saldo)',
              categoryId: t.categoryId,
              date: t.date,
              dueDate: t.dueDate ?? Dates.dateOnly(t.date),
              accountId: t.accountId,
              projectId: t.projectId,
              holderId: t.holderId,
              notes: t.notes,
              status: TransactionStatus.pending,
              boletoCode: t.boletoCode,
              pixCode: t.pixCode,
              tags: t.tags,
            ),
          ),
        );
      }
      n++;
    }
    if (ops.isNotEmpty) await _commit(ops);
    return n;
  }

  /// Estorna a baixa: o título volta a ficar em aberto com a data, o
  /// vencimento, o valor e a conta de antes. Na baixa parcial, o saldo em
  /// aberto criado é removido (se ainda não foi pago). Lançamentos
  /// concluídos sem baixa registrada apenas voltam a pendente.
  Future<int> unsettleMany(List<FinTransaction> txs) async {
    final ops = <WriteOp>[];
    var n = 0;
    for (final t in txs) {
      if (!canUnsettle(t)) continue;
      final s = t.settlement;
      if (s == null) {
        ops.add(
          _putTx(
            t.copyWith(
              id: t.isVirtual ? newId('tx_') : null,
              isVirtual: false,
              status: TransactionStatus.pending,
            ),
          ),
        );
        n++;
        continue;
      }
      var amount = s.prevAmount;
      if (s.remainderTxId case final rid?) {
        final rest = data.transactions.where((x) => x.id == rid).firstOrNull;
        if (rest != null && rest.status != TransactionStatus.completed) {
          ops.add(WriteOp.delete(Coll.transactions, rid));
        } else if (rest != null) {
          // O saldo já foi pago à parte: estorna só esta parte.
          amount = t.amount;
        }
      }
      ops.add(
        _putTx(
          t.copyWith(
            status: s.prevStatus == TransactionStatus.completed
                ? TransactionStatus.pending
                : s.prevStatus,
            date: s.prevDate,
            dueDate: s.prevDueDate,
            amount: amount,
            accountId: s.prevAccountId ?? t.accountId,
            settlement: null,
          ),
        ),
      );
      n++;
    }
    if (ops.isNotEmpty) await _commit(ops);
    return n;
  }

  /// Exclui um lançamento. Para ocorrência virtual de recorrência, grava uma
  /// ocorrência cancelada (para que a regra não volte a gerá-la).
  Future<void> deleteTransaction(FinTransaction t) async {
    if (t.isVirtual) {
      await _commit([
        _putTx(
          t.copyWith(
            id: newId('tx_'),
            isVirtual: false,
            status: TransactionStatus.cancelled,
          ),
        ),
      ]);
      return;
    }
    final ops = <WriteOp>[WriteOp.delete(Coll.transactions, t.id)];
    // Remove o vínculo com transação externa conciliada, se houver.
    for (final e in externalTransactions) {
      if (e.matchedTransactionId == t.id) {
        final u = e.copyWith(
          status: ExternalTxStatus.pending,
          matchedTransactionId: null,
        );
        ops.add(WriteOp.put(Coll.externalTransactions, u.id, u.toJson()));
      }
    }
    await _commit(ops);
    externalTransactions = await repo.loadExternalTransactions();
  }

  // ---------------------------------------------------------------------------
  // Importação de planilha

  /// Grava, em um único lote, as despesas selecionadas de uma importação
  /// (categorias novas, compras parceladas e lançamentos).
  Future<ExpenseImportBatch> importExpenses(ExpenseImportPlan plan) async {
    final batch = plan.build(
      today: engine.today,
      existingCategories: data.categories,
    );
    if (batch.rowCount == 0) {
      throw ArgumentError('Nenhuma despesa selecionada para importar');
    }
    for (final t in batch.transactions) {
      final err = validateTransaction(t);
      if (err != null) throw ArgumentError(err);
    }
    await _commit([
      for (final c in batch.categories)
        WriteOp.put(Coll.categories, c.id, c.toJson()),
      for (final g in batch.groups)
        WriteOp.put(Coll.installmentGroups, g.id, g.toJson()),
      ...batch.transactions.map(_putTx),
    ]);
    return batch;
  }

  /// Grava as Outras despesas de uma importação (e cadastra as pessoas
  /// novas citadas nas colunas de percentual).
  Future<ExpenseImportBatch> importOtherEntries(ExpenseImportPlan plan) async {
    final batch = plan.buildOther(existingPeople: people);
    if (batch.rowCount == 0) {
      throw ArgumentError('Nenhuma despesa selecionada para importar');
    }
    for (final e in batch.otherEntries) {
      final err = _otherError(e);
      if (err.isNotEmpty) throw ArgumentError('${e.description}: $err');
    }
    if (batch.people.isNotEmpty) {
      await savePeople([...people, ...batch.people]);
    }
    await _commitOther(batch.otherEntries);
    return batch;
  }

  /// Desfaz uma importação: exclui os lançamentos e as compras parceladas
  /// que ela criou.
  Future<void> deleteImportedBatch(ImportedBatch b) => _commit([
    for (final id in b.installmentGroupIds)
      WriteOp.delete(Coll.installmentGroups, id),
    for (final id in b.installmentGroupIds)
      for (final t in installmentsOf(id))
        WriteOp.delete(Coll.transactions, t.id),
    for (final t in b.transactions)
      if (t.installmentGroupId == null ||
          !b.installmentGroupIds.contains(t.installmentGroupId))
        WriteOp.delete(Coll.transactions, t.id),
  ]);

  // ---------------------------------------------------------------------------
  // Parcelamentos

  Future<InstallmentGroup> createInstallmentPurchase(
    InstallmentGroup g, {
    TransactionStatus firstStatus = TransactionStatus.completed,
  }) async {
    if (g.count < 2) throw ArgumentError('Informe ao menos 2 parcelas');
    if (g.totalAmount.cents < g.count) {
      throw ArgumentError('Valor insuficiente para o número de parcelas');
    }
    if ((g.accountId == null) == (g.cardId == null)) {
      throw ArgumentError('Selecione uma conta ou um cartão');
    }
    final parts = Installments.build(g, firstStatus: firstStatus);
    await _commit([
      WriteOp.put(Coll.installmentGroups, g.id, g.toJson()),
      ...parts.map(_putTx),
    ]);
    return g;
  }

  List<FinTransaction> installmentsOf(String groupId) =>
      data.transactions.where((t) => t.installmentGroupId == groupId).toList()
        ..sort(
          (a, b) =>
              (a.installmentNumber ?? 0).compareTo(b.installmentNumber ?? 0),
        );

  /// Parcela "futura" = ainda não faturada (cartão) ou não vencida/paga
  /// (conta). Parcelas passadas nunca são alteradas.
  bool isFutureInstallment(FinTransaction t) {
    if (t.status == TransactionStatus.cancelled ||
        t.status == TransactionStatus.completed && t.cardId == null) {
      return false;
    }
    final card = data.cardById[t.cardId];
    if (card != null) {
      return BillingCycle.invoiceForTransaction(card, t) >
          BillingCycle.currentInvoice(card, engine.today);
    }
    return t.date.isAfter(engine.today) ||
        t.status != TransactionStatus.completed;
  }

  /// Cancela as parcelas futuras (ex.: quitação antecipada ou devolução),
  /// preservando o histórico.
  Future<int> cancelFutureInstallments(String groupId) async {
    final ops = <WriteOp>[];
    for (final t in installmentsOf(groupId)) {
      if (isFutureInstallment(t)) {
        ops.add(_putTx(t.copyWith(status: TransactionStatus.cancelled)));
      }
    }
    await _commit(ops);
    return ops.length;
  }

  /// Altera o valor das parcelas futuras (ex.: renegociação).
  Future<int> updateFutureInstallmentAmount(
    String groupId,
    Money newAmount,
  ) async {
    final ops = <WriteOp>[];
    for (final t in installmentsOf(groupId)) {
      if (isFutureInstallment(t)) {
        ops.add(_putTx(t.copyWith(amount: newAmount)));
      }
    }
    await _commit(ops);
    return ops.length;
  }

  /// Transforma um lançamento à vista já salvo em compra parcelada: o
  /// lançamento vira a 1ª parcela do grupo [g] (mesmo ID e status) e as
  /// demais são criadas (no cartão, cada parcela cai na fatura
  /// correspondente).
  Future<InstallmentGroup> convertToInstallments(
    FinTransaction t,
    InstallmentGroup g,
  ) async {
    if (t.isVirtual || t.isInstallment || t.isTransfer) {
      throw ArgumentError('Este lançamento não pode ser parcelado');
    }
    _checkGroup(g);
    final built = Installments.build(
      g,
      firstStatus: t.status,
      today: engine.today,
    );
    // A 1ª parcela fica com o ID do lançamento original: vínculos com ele
    // (conciliação bancária, despesa compartilhada) continuam valendo.
    final parts = [built.first.copyWith(id: t.id), ...built.skip(1)];
    await _commit([
      WriteOp.put(Coll.installmentGroups, g.id, g.toJson()),
      ...parts.map(_putTx),
    ]);
    if (g.cardId != null) await _syncCardInvoices(g.cardId!, parts);
    return g;
  }

  /// Altera uma compra parcelada inteira: valor total, número de parcelas,
  /// data, descrição, categoria... As parcelas são recalculadas mantendo o
  /// ID e o status das que já existiam (mesmo número); as que sobram são
  /// excluídas. Com [InstallmentGroup.count] = 1 a compra volta a ser um
  /// lançamento à vista.
  Future<void> updateInstallmentGroup(InstallmentGroup updated) async {
    final old = data.groupById[updated.id];
    if (old == null) throw ArgumentError('Parcelamento não encontrado');
    final current = installmentsOf(old.id);
    final byNumber = {for (final t in current) t.installmentNumber: t};
    final ops = <WriteOp>[];
    final List<FinTransaction> next;
    if (updated.count == 1) {
      if ((updated.accountId == null) == (updated.cardId == null)) {
        throw ArgumentError('Selecione uma conta ou um cartão');
      }
      final first = byNumber[1];
      final single = FinTransaction(
        id: first?.id ?? newId('tx_'),
        type: updated.type,
        amount: updated.totalAmount,
        description: updated.description,
        categoryId: updated.categoryId,
        date: updated.purchaseDate,
        accountId: updated.accountId,
        cardId: updated.cardId,
        projectId: updated.projectId,
        holderId: updated.holderId,
        notes: updated.notes,
        status: first?.status ?? TransactionStatus.pending,
        externalId: first?.externalId,
        dueDate: updated.cardId == null && updated.dueOffsetDays != 0
            ? Dates.addDays(updated.purchaseDate, updated.dueOffsetDays)
            : null,
        createdAt: first?.createdAt,
      );
      next = [single];
      ops.add(WriteOp.delete(Coll.installmentGroups, old.id));
    } else {
      _checkGroup(updated);
      final built = Installments.build(
        updated,
        firstStatus: byNumber[1]?.status ?? TransactionStatus.pending,
        today: engine.today,
      );
      next = [
        for (final p in built)
          if (byNumber[p.installmentNumber] case final prev?)
            p.copyWith(
              id: prev.id,
              status: prev.status,
              externalId: prev.externalId,
            )
          else
            p,
      ];
      ops.add(
        WriteOp.put(Coll.installmentGroups, updated.id, updated.toJson()),
      );
    }
    final keep = {for (final t in next) t.id};
    for (final t in current) {
      if (!keep.contains(t.id)) {
        ops.add(WriteOp.delete(Coll.transactions, t.id));
      }
    }
    ops.addAll(next.map(_putTx));
    await _commit(ops);
    for (final cardId in {old.cardId, updated.cardId}) {
      if (cardId != null) {
        await _syncCardInvoices(cardId, [...current, ...next]);
      }
    }
  }

  void _checkGroup(InstallmentGroup g) {
    if (g.count < 2) throw ArgumentError('Informe ao menos 2 parcelas');
    if (g.totalAmount.cents < g.count) {
      throw ArgumentError('Valor insuficiente para o número de parcelas');
    }
    if (g.description.trim().isEmpty) {
      throw ArgumentError('Informe uma descrição');
    }
    if ((g.accountId == null) == (g.cardId == null)) {
      throw ArgumentError('Selecione uma conta ou um cartão');
    }
  }

  /// Reaplica o status das faturas tocadas por [txs] (o status das compras
  /// acompanha a fatura).
  Future<void> _syncCardInvoices(
    String cardId,
    Iterable<FinTransaction> txs,
  ) async {
    final card = data.cardById[cardId];
    if (card == null) return;
    final months = {
      for (final t in txs)
        if (t.cardId == cardId) BillingCycle.invoiceForTransaction(card, t),
    };
    for (final m in months) {
      await _syncInvoiceItems(cardId, m);
    }
  }

  /// Exclui a compra parcelada inteira (todas as parcelas).
  Future<void> deleteInstallmentGroup(String groupId) => _commit([
    WriteOp.delete(Coll.installmentGroups, groupId),
    for (final t in installmentsOf(groupId))
      WriteOp.delete(Coll.transactions, t.id),
  ]);

  // ---------------------------------------------------------------------------
  // Recorrências

  Future<void> createRule(RecurringRule r) async {
    await _commit([WriteOp.put(Coll.recurringTransactions, r.id, r.toJson())]);
    if (!isDemo) Growth.track('first_budget', {'from': 'recurring'});
  }

  /// Torna recorrente um lançamento já salvo (ex.: assinatura lançada na
  /// fatura): cria a regra a partir da data dele e vincula o lançamento como
  /// a 1ª ocorrência, para que ela não seja gerada em duplicidade.
  Future<void> convertToRecurring(FinTransaction t, RecurringRule rule) async {
    if (t.isVirtual || t.isRecurring || t.isInstallment || t.isTransfer) {
      throw ArgumentError('Este lançamento não pode virar recorrência');
    }
    final err = validateTransaction(t);
    if (err != null) throw ArgumentError(err);
    final r = rule.copyWith(startDate: t.date);
    await _commit([
      WriteOp.put(Coll.recurringTransactions, r.id, r.toJson()),
      _putTx(t.copyWith(recurringId: r.id, occurrenceDate: t.date)),
    ]);
  }

  /// Versão em vigor da série de [r]: a mais recente que não foi substituída
  /// por outra (segue `previousRuleId` para a frente). Com versões em
  /// paralelo, fica a que começou por último.
  RecurringRule currentRuleVersion(RecurringRule r) {
    final rules = data.recurringRules;
    var cur = data.ruleById[r.id] ?? r;
    final seen = <String>{cur.id};
    while (true) {
      final next = rules.where((x) => x.previousRuleId == cur.id).toList()
        ..sort((a, b) {
          final c = b.startDate.compareTo(a.startDate);
          return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
        });
      if (next.isEmpty || !seen.add(next.first.id)) return cur;
      cur = next.first;
    }
  }

  /// Atualiza uma regra respeitando o histórico:
  /// * Se a regra ainda não começou, é alterada diretamente.
  /// * Caso contrário, a regra atual é encerrada ontem e uma nova regra
  ///   (versão) passa a valer a partir de hoje, de modo que ocorrências
  ///   passadas continuem com os valores antigos.
  /// * Com [RuleEditScope.futureAndPlanned], ocorrências já registradas e
  ///   ainda não concluídas também recebem os novos dados.
  Future<void> updateRule(
    RecurringRule old,
    RecurringRule updated,
    RuleEditScope scope,
  ) async {
    final today = engine.today;
    final ops = <WriteOp>[];
    // Editar uma versão antiga (já substituída por outra) vale para a versão
    // atual da série. Sem isso, cada edição a partir da versão antiga criava
    // mais uma versão em paralelo e reabria a antiga: lançamentos em dobro.
    final current = currentRuleVersion(old);
    if (current.id != old.id) {
      updated = updated.copyWith(
        id: current.id,
        startDate: current.startDate,
        previousRuleId: current.previousRuleId,
        endDate: updated.endDate == old.endDate
            ? current.endDate
            : updated.endDate,
        dayOfMonth: current.dayOfMonth,
      );
      old = current;
    }
    RecurringRule target;
    final oldEnd = old.endDate;
    final alreadyEnded =
        oldEnd != null &&
        oldEnd.isBefore(today.subtract(const Duration(days: 1)));
    if (!old.startDate.isBefore(today) || alreadyEnded) {
      // Ainda não começou, ou já terminou: muda a própria versão (sem reabrir
      // uma série encerrada).
      target = updated.copyWith(id: old.id);
      ops.add(
        WriteOp.put(Coll.recurringTransactions, target.id, target.toJson()),
      );
    } else {
      final ended = old.copyWith(
        endDate: today.subtract(const Duration(days: 1)),
      );
      // A versão nova mantém o dia das ocorrências (sem isso, editar no
      // dia 4 uma conta do dia 3 empurrava as próximas para o dia 4).
      final (months, _) = Recurrence.step(updated);
      final keepDay =
          months > 0 &&
          updated.dayOfMonth == null &&
          Dates.dateOnly(updated.startDate) == Dates.dateOnly(old.startDate);
      target = updated.copyWith(
        id: newId('rec_'),
        startDate: updated.startDate.isBefore(today)
            ? today
            : updated.startDate,
        previousRuleId: old.id,
        dayOfMonth: keepDay
            ? Recurrence.firstOccurrence(old).day
            : updated.dayOfMonth,
      );
      ops
        ..add(WriteOp.put(Coll.recurringTransactions, ended.id, ended.toJson()))
        ..add(
          WriteOp.put(Coll.recurringTransactions, target.id, target.toJson()),
        );
      // Ocorrências futuras já materializadas passam para a nova versão.
      for (final t in data.transactions) {
        if (t.recurringId != old.id || t.occurrenceDate == null) continue;
        if (t.occurrenceDate!.isBefore(today)) continue;
        ops.add(_putTx(t.copyWith(recurringId: target.id)));
      }
    }
    if (scope == RuleEditScope.futureAndPlanned) {
      for (final t in data.transactions) {
        if (t.recurringId != old.id) continue;
        if (t.status != TransactionStatus.planned &&
            t.status != TransactionStatus.pending) {
          continue;
        }
        final isFuture =
            t.occurrenceDate != null && !t.occurrenceDate!.isBefore(today);
        ops.add(
          _putTx(
            t.copyWith(
              amount: target.amount,
              description: target.description,
              categoryId: target.categoryId,
              accountId: target.accountId,
              cardId: target.cardId,
              projectId: target.projectId,
              recurringId: isFuture ? target.id : old.id,
            ),
          ),
        );
      }
    }
    // Mantém a última escrita por ID (evita gravar duas versões).
    final dedup = <String, WriteOp>{};
    for (final op in ops) {
      dedup['${op.coll.name}/${op.id}'] = op;
    }
    await _commit(dedup.values.toList());
  }

  /// Edita uma recorrência inteira ou "esta e as próximas" a partir da
  /// ocorrência de [from] (inclusive), em todas as versões da regra:
  /// * versões que começam em [from] ou depois recebem os novos dados;
  /// * a versão em vigor em [from] termina na véspera e uma nova versão
  ///   (mesmo dia do mês) começa em [from];
  /// * ocorrências já registradas (não concluídas) a partir de [from]
  ///   também mudam. Com [from] nulo vale para todas, inclusive a 1ª.
  /// Ocorrências concluídas (pagas) ficam como estão.
  Future<void> updateRuleSeries(
    RecurringRule rule, {
    DateTime? from,
    Money? amount,
    String? description,
    Object? categoryId = _keep,
    PayMethod? pay,
  }) async {
    if (amount != null && !amount.isPositive) {
      throw ArgumentError('Informe um valor maior que zero');
    }
    if (description != null && description.trim().isEmpty) {
      throw ArgumentError('Informe a descrição');
    }
    final desc = description?.trim();
    final changeCat = !identical(categoryId, _keep);
    RecurringRule apply(RecurringRule r) {
      final x = r.copyWith(
        amount: amount,
        description: desc,
        categoryId: changeCat ? categoryId : r.categoryId,
      );
      if (pay == null || pay.sameAs(r.accountId, r.cardId)) return x;
      return x.copyWith(
        accountId: pay.accountId,
        cardId: pay.cardId,
        holderId: null,
        dueOffsetDays: pay.cardId != null ? 0 : null,
      );
    }

    final rules = data.recurringRules;
    final family = OwnerReconcile.lineage(rule.id, rules);
    final versions = rules.where((r) => family.contains(r.id)).toList()
      ..sort((a, b) => a.startDate.compareTo(b.startDate));
    final ops = <WriteOp>[];
    final moved = <String, String>{}; // versão antiga → nova (a partir de from)
    final start = from == null ? null : Dates.dateOnly(from);
    for (final v in versions) {
      final vEnd = v.endDate;
      if (start == null || !v.startDate.isBefore(start)) {
        ops.add(
          WriteOp.put(Coll.recurringTransactions, v.id, apply(v).toJson()),
        );
        continue;
      }
      if (vEnd != null && vEnd.isBefore(start)) continue; // só passado
      // Em vigor em [from]: divide.
      final (months, _) = Recurrence.step(v);
      final ended = v.copyWith(
        endDate: start.subtract(const Duration(days: 1)),
      );
      final next = apply(v).copyWith(
        id: newId('rec_'),
        startDate: start,
        endDate: vEnd,
        previousRuleId: v.id,
        dayOfMonth: months > 0
            ? v.dayOfMonth ?? Recurrence.firstOccurrence(v).day
            : v.dayOfMonth,
      );
      moved[v.id] = next.id;
      ops
        ..add(WriteOp.put(Coll.recurringTransactions, ended.id, ended.toJson()))
        ..add(WriteOp.put(Coll.recurringTransactions, next.id, next.toJson()));
    }
    for (final t in data.transactions) {
      if (t.recurringId == null || !family.contains(t.recurringId)) continue;
      final occ = t.occurrenceDate ?? t.date;
      if (start != null && occ.isBefore(start)) continue;
      if (t.status == TransactionStatus.completed ||
          t.status == TransactionStatus.cancelled) {
        // Fica como está, mas passa para a versão nova (não gera de novo).
        if (moved.containsKey(t.recurringId)) {
          ops.add(_putTx(t.copyWith(recurringId: moved[t.recurringId])));
        }
        continue;
      }
      final edited = t.copyWith(
        amount: amount,
        description: desc,
        categoryId: changeCat ? categoryId : t.categoryId,
        recurringId: moved[t.recurringId] ?? t.recurringId,
      );
      ops.add(_putTx(pay == null ? edited : withPayMethod(edited, pay)));
    }
    final dedup = <String, WriteOp>{};
    for (final op in ops) {
      dedup['${op.coll.name}/${op.id}'] = op;
    }
    if (dedup.isNotEmpty) await _commit(dedup.values.toList());
  }

  Future<void> pauseRule(RecurringRule r) {
    if (r.isPaused) return Future.value();
    final p = r.copyWith(pauses: [...r.pauses, PausePeriod(engine.today)]);
    return _commit([WriteOp.put(Coll.recurringTransactions, p.id, p.toJson())]);
  }

  Future<void> resumeRule(RecurringRule r) {
    final pauses = [
      for (final p in r.pauses)
        p.to == null ? PausePeriod(p.from, engine.today) : p,
    ];
    final u = r.copyWith(pauses: pauses);
    return _commit([WriteOp.put(Coll.recurringTransactions, u.id, u.toJson())]);
  }

  /// Exclui a regra. Lançamentos **concluídos** são preservados (histórico);
  /// ocorrências planejadas/pendentes registradas são removidas.
  Future<void> deleteRule(RecurringRule r) => _commit([
    WriteOp.delete(Coll.recurringTransactions, r.id),
    for (final t in data.transactions)
      if (t.recurringId == r.id && t.status != TransactionStatus.completed)
        WriteOp.delete(Coll.transactions, t.id),
  ]);

  // ---------------------------------------------------------------------------
  // Faturas

  Future<void> payInvoice(
    Invoice inv,
    Money amount, {
    required DateTime date,
    required String accountId,
  }) async {
    if (amount.cents <= 0) throw ArgumentError('Valor inválido');
    final p = InvoicePayment(
      id: newId('pay_'),
      cardId: inv.card.id,
      invoiceKey: inv.key,
      amount: amount,
      date: date,
      accountId: accountId,
    );
    await _commit([WriteOp.put(Coll.invoicePayments, p.id, p.toJson())]);
    await _syncInvoiceItems(inv.card.id, inv.month);
    await _refreshReceivables();
  }

  Future<void> deleteInvoicePayment(InvoicePayment p) async {
    await _commit([WriteOp.delete(Coll.invoicePayments, p.id)]);
    await _syncInvoiceItems(p.cardId, YearMonth.parse(p.invoiceKey));
    await _refreshReceivables();
  }

  /// O status das compras acompanha a fatura: quitada, todas ficam
  /// concluídas; reaberta (pagamento desfeito), as concluídas voltam a
  /// pendente. As compras não são pagas uma a uma.
  Future<void> _syncInvoiceItems(String cardId, YearMonth month) async {
    final card = data.cardById[cardId];
    if (card == null) return;
    final inv = engine.invoice(card, month);
    final settled = inv.total.isPositive && inv.paid >= inv.total;
    final ops = <WriteOp>[];
    for (final t in inv.transactions) {
      if (settled && t.status != TransactionStatus.completed) {
        ops.add(
          _putTx(
            t.isVirtual
                ? t.copyWith(
                    id: newId('tx_'),
                    isVirtual: false,
                    status: TransactionStatus.completed,
                  )
                : t.copyWith(status: TransactionStatus.completed),
          ),
        );
      } else if (!settled &&
          !t.isVirtual &&
          t.status == TransactionStatus.completed) {
        ops.add(_putTx(t.copyWith(status: TransactionStatus.pending)));
      }
    }
    if (ops.isNotEmpty) await _commit(ops);
  }

  // ---------------------------------------------------------------------------
  // Cadastros

  /// Padroniza instituições digitadas livremente ("Itaú", "Nu Pagamentos")
  /// com o banco da lista (código COMPE + nome oficial). Só toca registros
  /// ainda sem código e que correspondem com segurança a um banco.
  static List<WriteOp> institutionFixes(FinanceData d) => [
    for (final a in d.accounts)
      if (a.institutionCode.isEmpty)
        if (matchBank(a.institution) case final b?)
          WriteOp.put(
            Coll.accounts,
            a.id,
            a.copyWith(institution: b.name, institutionCode: b.code).toJson(),
          ),
    for (final c in d.cards)
      if (c.bankCode.isEmpty)
        if (matchBank(c.bank) case final b?)
          WriteOp.put(
            Coll.cards,
            c.id,
            c.copyWith(bank: b.name, bankCode: b.code).toJson(),
          ),
  ];

  Future<void> saveAccount(Account a) =>
      _commit([WriteOp.put(Coll.accounts, a.id, a.toJson())]);

  bool accountInUse(String id) =>
      data.transactions.any(
        (t) => t.accountId == id || t.destinationAccountId == id,
      ) ||
      data.recurringRules.any((r) => r.accountId == id) ||
      data.invoicePayments.any((p) => p.accountId == id) ||
      data.projects.any((p) => p.reserves.any((r) => r.accountId == id));

  /// Contas com histórico não podem ser excluídas (apenas desativadas), para
  /// preservar a integridade dos saldos.
  Future<void> deleteAccount(Account a) {
    if (accountInUse(a.id)) {
      throw StateError(
        'A conta possui lançamentos. Desative-a em vez de excluir.',
      );
    }
    return _commit([WriteOp.delete(Coll.accounts, a.id)]);
  }

  Future<void> saveCard(CreditCard c) {
    if (c.closingDay < 1 ||
        c.closingDay > 31 ||
        c.dueDay < 1 ||
        c.dueDay > 31) {
      throw ArgumentError(
        'Dias de fechamento/vencimento devem estar entre 1 e 31',
      );
    }
    return _commit([WriteOp.put(Coll.cards, c.id, c.toJson())]);
  }

  bool cardInUse(String id) =>
      data.transactions.any((t) => t.cardId == id) ||
      data.recurringRules.any((r) => r.cardId == id);

  Future<void> deleteCard(CreditCard c) async {
    if (cardInUse(c.id)) {
      throw StateError(
        'O cartão possui lançamentos. Desative-o em vez de excluir.',
      );
    }
    // Sai também dos grupos de despesas compartilhadas em que era o cartão.
    for (final g in sharedGroupsOfCard(c.id)) {
      await linkSharedGroupCard(g, c.id, false);
    }
    return _commit([WriteOp.delete(Coll.cards, c.id)]);
  }

  /// Com [FinCategory.global], vale para todos os usuários (administrador).
  Future<void> saveCategory(FinCategory c) async {
    final wasGlobal = data.categoryById[c.id]?.global ?? false;
    if (c.global) {
      final parent = data.categoryById[c.parentId];
      if (parent != null && !canHoldGlobal(parent)) {
        throw ArgumentError(
          'A categoria principal também precisa estar disponível para todos',
        );
      }
      await _globalApi.publish(c);
    } else if (wasGlobal) {
      await _globalApi.unpublish(c.id);
    }
    await _commit([WriteOp.put(Coll.categories, c.id, c.toJson())]);
  }

  /// Todos os usuários têm esta categoria: é padrão ou foi liberada para
  /// todos. Só ela pode ter subcategoria para todos.
  static bool canHoldGlobal(FinCategory c) =>
      c.global || isDefaultCategory(c.id);

  /// O usuário pode alterar ou excluir a categoria?
  bool canEditCategory(FinCategory c) => !c.global || globalCategories != null;

  GlobalCategoryApi get _globalApi =>
      globalCategories ??
      (throw StateError(
        'Esta categoria é de todos os usuários: só o administrador altera',
      ));

  /// Exclui a categoria; subcategorias e lançamentos passam para a categoria
  /// pai (ou ficam sem categoria).
  Future<void> deleteCategory(FinCategory c) async {
    if (c.global) await _globalApi.unpublish(c.id);
    final gone = budgets.where((b) => b.categoryId == c.id).toList();
    if (gone.isNotEmpty) {
      budgets.removeWhere((b) => b.categoryId == c.id);
      await repo.write([
        for (final b in gone) WriteOp.delete(Coll.budgets, b.id),
      ]);
    }
    await _deleteCategory(c);
  }

  Future<void> _deleteCategory(FinCategory c) => _commit([
    WriteOp.delete(Coll.categories, c.id),
    for (final sub in data.categories.where((x) => x.parentId == c.id))
      WriteOp.put(
        Coll.categories,
        sub.id,
        sub.copyWith(parentId: c.parentId).toJson(),
      ),
    for (final t in data.transactions.where((t) => t.categoryId == c.id))
      _putTx(t.copyWith(categoryId: c.parentId)),
    for (final r in data.recurringRules.where((r) => r.categoryId == c.id))
      WriteOp.put(
        Coll.recurringTransactions,
        r.id,
        r.copyWith(categoryId: c.parentId).toJson(),
      ),
  ]);

  Future<void> saveProject(Project p) =>
      _commit([WriteOp.put(Coll.projects, p.id, p.toJson())]);

  /// Contas que podem receber lançamentos de projeto. A do casal fica de
  /// fora: o servidor dela não guarda o vínculo com o projeto.
  List<Account> get projectAccounts =>
      activeAccounts.where((a) => !JointOverlay.isAccount(a.id)).toList();

  Project _project(String id) =>
      data.projectById[id] ?? (throw StateError('Projeto não encontrado'));

  /// Tira o dinheiro da conta para o projeto: despesa ([t] do tipo despesa)
  /// ou transferência para outra conta minha. [fromReserve] é a parte paga
  /// com o que já estava reservado na mesma conta.
  Future<void> investInProject(
    String projectId,
    FinTransaction t, {
    Money fromReserve = Money.zero,
  }) async {
    final p = _project(projectId);
    final tx = t.copyWith(projectId: projectId);
    final err = validateTransaction(tx);
    if (err != null) throw ArgumentError(err);
    if (JointOverlay.isAccount(tx.accountId) ||
        JointOverlay.isAccount(tx.destinationAccountId)) {
      throw ArgumentError(
        'A conta do casal ainda não guarda o projeto do lançamento',
      );
    }
    if (fromReserve.isPositive) {
      if (tx.type != TransactionType.expense) {
        throw ArgumentError('Só um gasto pode usar a reserva');
      }
      if (fromReserve > tx.amount ||
          fromReserve > availableReserve(p, tx.accountId)) {
        throw ArgumentError('O valor passa do que está reservado nesta conta');
      }
    }
    await _commit([
      _putTx(tx),
      if (fromReserve.isPositive)
        _putReserve(
          p,
          ProjectReserve(
            id: newId('pr_'),
            date: tx.date,
            amount: -fromReserve,
            accountId: tx.accountId!,
            txId: tx.id,
          ),
        ),
    ]);
  }

  /// Reserva do projeto na conta que ainda dá para usar ou liberar.
  Money availableReserve(Project p, String? accountId) =>
      engine.projectReserves(p, includePlanned: true)[accountId] ?? Money.zero;

  /// Separa [amount] para o projeto sem tirar da conta; negativo libera.
  Future<void> reserveForProject(
    String projectId, {
    required Money amount,
    required String accountId,
    required DateTime date,
    String note = '',
  }) async {
    final p = _project(projectId);
    if (amount.isZero) throw ArgumentError('O valor deve ser maior que zero');
    if (date.isAfter(today)) {
      throw ArgumentError('A reserva não pode ter data futura');
    }
    if (amount.isNegative && -amount > availableReserve(p, accountId)) {
      throw ArgumentError('O valor passa do que está reservado nesta conta');
    }
    await _commit([
      _putReserve(
        p,
        ProjectReserve(
          id: newId('pr_'),
          date: date,
          amount: amount,
          accountId: accountId,
          note: note,
        ),
      ),
    ]);
  }

  WriteOp _putReserve(Project p, ProjectReserve r) => WriteOp.put(
    Coll.projects,
    p.id,
    p.copyWith(reserves: [...p.reserves, r]).toJson(),
  );

  /// Exclui um movimento da reserva (corrige um registro errado).
  Future<void> deleteProjectReserve(String projectId, String reserveId) {
    final p = _project(projectId);
    return saveProject(
      p.copyWith(reserves: p.reserves.where((r) => r.id != reserveId).toList()),
    );
  }

  /// Exclui o projeto e desvincula os lançamentos (que são preservados).
  Future<void> deleteProject(Project p) => _commit([
    WriteOp.delete(Coll.projects, p.id),
    for (final t in data.transactions.where((t) => t.projectId == p.id))
      _putTx(t.copyWith(projectId: null)),
    for (final r in data.recurringRules.where((r) => r.projectId == p.id))
      WriteOp.put(
        Coll.recurringTransactions,
        r.id,
        r.copyWith(projectId: null).toJson(),
      ),
  ]);

  /// Últimos filtros salvos da grade [key] (nulo = nunca alterados).
  Map<String, Object?>? gridFilter(String key) {
    final v = data.settings.gridFilters?[key];
    return v is Map ? Map<String, Object?>.from(v) : null;
  }

  /// Guarda os filtros da grade [key] nas preferências (sincronizadas com a
  /// nuvem). Não recarrega os dados nem notifica: só a própria tela muda.
  Future<void> saveGridFilter(String key, Map<String, Object?> filters) {
    final s = data.settings.copyWith(
      gridFilters: {...?data.settings.gridFilters, key: filters},
    );
    data = data.copyWith(settings: s);
    return repo.saveSettings(s);
  }

  /// Salva a organização do menu lateral (nula = padrão). Atualiza o menu na
  /// hora, sem recarregar os dados.
  Future<void> saveMenuLayout(List<Object?>? layout) {
    final s = data.settings.copyWith(
      menuLayout: layout,
      resetMenuLayout: layout == null,
    );
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Guarda na conta que [userId] já viu a apresentação do app, para ela não
  /// voltar em outro aparelho ou navegador.
  Future<void> markWelcomeSeen(String userId) async {
    if (data.settings.welcomeSeenBy.contains(userId)) return;
    final s = data.settings.copyWith(
      welcomeSeenBy: [...data.settings.welcomeSeenBy, userId],
    );
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Marca ou desmarca uma tela como favorita (id de destino do menu).
  /// Favoritos aparecem no topo do menu. Atualiza na hora.
  Future<void> toggleFavorite(String id) {
    final current = data.settings.favorites;
    final next = current.contains(id)
        ? [
            for (final f in current)
              if (f != id) f,
          ]
        : [...current, id];
    final s = data.settings.copyWith(favorites: next);
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Salva a categoria "Atalhos" do menu (nulo = padrão), na hora.
  Future<void> saveShortcuts(List<String>? ids) {
    final s = data.settings.copyWith(
      shortcuts: ids,
      resetShortcuts: ids == null,
    );
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Salva os cards da tela Início (nulo = padrão), na hora.
  Future<void> saveHomeLayout(List<Object?>? layout) {
    final s = data.settings.copyWith(
      homeLayout: layout,
      resetHomeLayout: layout == null,
    );
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Anotações da calculadora deste usuário.
  List<CalcNote> get calculatorNotes =>
      CalcNote.listFrom(data.settings.calculatorNotes);

  /// Últimas contas da calculadora (mais recente primeiro).
  List<CalcHistoryEntry> get calculatorHistory =>
      CalcHistoryEntry.listFrom(data.settings.calculatorHistory);

  Future<void> saveCalculatorNotes(List<CalcNote> notes) {
    final s = data.settings.copyWith(
      calculatorNotes: [for (final n in notes) n.toJson()],
    );
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  Future<void> saveCalculatorHistory(List<CalcHistoryEntry> history) {
    final s = data.settings.copyWith(
      calculatorHistory: [
        for (final h in history.take(CalcHistoryEntry.max)) h.toJson(),
      ],
    );
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Ids dos cartões do grupo compartilhado [groupId]: o principal
  /// ([AppSettings.sharedGroupCards]) e os outros, nesta ordem.
  List<String> sharedGroupCardIds(String? groupId) {
    final st = data.settings;
    return [
      ?st.sharedGroupCards[groupId],
      for (final id in st.sharedGroupMoreCards[groupId] ?? const <String>[])
        if (id != st.sharedGroupCards[groupId]) id,
    ];
  }

  /// Cartões ativos vinculados ao grupo [groupId] (o principal primeiro).
  List<CreditCard> sharedGroupCardList(String? groupId) => [
    for (final id in sharedGroupCardIds(groupId))
      if (data.cardById[id] case final c? when c.active) c,
  ];

  /// Cartões vinculados ao grupo [groupId] para sincronizar o vínculo com o
  /// servidor: inclui cartões inativos (desativar um cartão não deve sumir ele
  /// para os outros participantes do grupo), desde que ainda existam no
  /// orçamento. Use [sharedGroupCardList] para o que só vale com cartão ativo
  /// (importação automática de compras novas).
  List<CreditCard> sharedGroupLinkedCards(String? groupId) => [
    for (final id in sharedGroupCardIds(groupId))
      if (data.cardById[id] case final c?) c,
  ];

  /// Grupos em que o cartão [cardId] está vinculado.
  Set<String> sharedGroupsOfCard(String? cardId) {
    final st = data.settings;
    return {
      if (cardId != null) ...[
        for (final e in st.sharedGroupCards.entries)
          if (e.value == cardId) e.key,
        for (final e in st.sharedGroupMoreCards.entries)
          if (e.value.contains(cardId)) e.key,
      ],
    };
  }

  /// Desde quando (1º dia do mês do vínculo) as compras do cartão [cardId]
  /// entram sozinhas no grupo [groupId]. Nulo = mês atual.
  DateTime? sharedGroupCardSinceOf(String groupId, String cardId) {
    final st = data.settings;
    final iso =
        st.sharedGroupCardSince['$groupId|$cardId'] ??
        (st.sharedGroupCards[groupId] == cardId
            ? st.sharedGroupCardSince[groupId]
            : null);
    return iso == null ? null : Dates.fromIso(iso);
  }

  /// Grava a lista de cartões do grupo: o 1º vira o principal. Cartão que
  /// entra começa a contar a partir deste mês; o que sai perde a data.
  Future<void> _saveGroupCards(String groupId, List<String> ids) {
    final st = data.settings;
    final before = sharedGroupCardIds(groupId);
    final cards = Map.of(st.sharedGroupCards);
    final more = Map.of(st.sharedGroupMoreCards);
    final since = Map.of(st.sharedGroupCardSince);
    final month = Dates.toIso(YearMonth.of(engine.today).firstDay);
    for (final id in before) {
      if (!ids.contains(id)) since.remove('$groupId|$id');
    }
    for (final id in ids) {
      if (!before.contains(id)) {
        since['$groupId|$id'] = month;
      } else {
        since['$groupId|$id'] ??=
            since[groupId] ?? month; // vínculo antigo: só a data do grupo
      }
    }
    if (ids.isEmpty) {
      cards.remove(groupId);
      more.remove(groupId);
      since.remove(groupId);
    } else {
      cards[groupId] = ids.first;
      // Versões antigas do app leem só a data do grupo (do principal).
      since[groupId] = since['$groupId|${ids.first}']!;
      if (ids.length > 1) {
        more[groupId] = ids.sublist(1);
      } else {
        more.remove(groupId);
      }
    }
    final s = st.copyWith(
      sharedGroupCards: cards,
      sharedGroupMoreCards: more,
      sharedGroupCardSince: since,
    );
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Depois que o grupo [from] foi juntado no [to]: passa para o [to] os
  /// cartões do grupo (com a data de início de cada um) e as categorias do
  /// grupo usadas no WhatsApp dos cartões ([cats]: categoria antiga → nova).
  /// Retorna se mudou algo.
  Future<bool> remapSharedGroup(
    String from,
    String to,
    Map<String, String> cats,
  ) async {
    final st = data.settings;
    var changed = false;
    final fromIds = sharedGroupCardIds(from);
    if (fromIds.isNotEmpty ||
        st.sharedGroupCardSince.keys.any(
          (k) => k == from || k.startsWith('$from|'),
        )) {
      final ids = [
        ...sharedGroupCardIds(to),
        for (final id in fromIds)
          if (!sharedGroupCardIds(to).contains(id)) id,
      ];
      final cards = Map.of(st.sharedGroupCards)..remove(from);
      final more = Map.of(st.sharedGroupMoreCards)..remove(from);
      final since = Map.of(st.sharedGroupCardSince);
      for (final id in fromIds) {
        final d =
            since['$from|$id'] ??
            (st.sharedGroupCards[from] == id ? since[from] : null);
        if (d != null) since['$to|$id'] ??= d;
      }
      since.removeWhere((k, _) => k == from || k.startsWith('$from|'));
      if (ids.isNotEmpty) {
        cards[to] = ids.first;
        since[to] ??= since['$to|${ids.first}'] ?? since[to] ?? '';
        if (since[to] == '') since.remove(to);
        if (ids.length > 1) {
          more[to] = ids.sublist(1);
        } else {
          more.remove(to);
        }
      }
      final s = st.copyWith(
        sharedGroupCards: cards,
        sharedGroupMoreCards: more,
        sharedGroupCardSince: since,
      );
      data = data.copyWith(settings: s);
      await repo.saveSettings(s);
      changed = true;
    }
    final ops = <WriteOp>[];
    for (final c in data.cards) {
      if (!c.whatsappCategories.any((w) => w.groupId == from)) continue;
      final next = [
        for (final w in c.whatsappCategories)
          w.groupId == from
              ? CardWhatsCategory(
                  categoryId: w.categoryId,
                  groupId: to,
                  shareCategoryId: cats[w.shareCategoryId] ?? w.shareCategoryId,
                  percentages: w.percentages,
                )
              : w,
      ];
      ops.add(
        WriteOp.put(
          Coll.cards,
          c.id,
          c.copyWith(whatsappCategories: next).toJson(),
        ),
      );
    }
    if (ops.isNotEmpty) {
      await _commit(ops);
      changed = true;
    } else if (changed) {
      notifyListeners();
    }
    return changed;
  }

  /// Ainda há referências ao grupo [from] (juntado em outro)?
  bool refersToSharedGroup(String from) =>
      sharedGroupCardIds(from).isNotEmpty ||
      data.settings.sharedGroupCardSince.keys.any(
        (k) => k == from || k.startsWith('$from|'),
      ) ||
      data.cards.any((c) => c.whatsappCategories.any((w) => w.groupId == from));

  /// Deixa só o cartão [cardId] no grupo [groupId] (nulo = nenhum cartão).
  Future<void> saveSharedGroupCard(String groupId, String? cardId) =>
      _saveGroupCards(groupId, [?cardId]);

  /// Põe ([on]) ou tira o cartão [cardId] do grupo [groupId], mantendo os
  /// outros cartões do grupo.
  Future<void> linkSharedGroupCard(String groupId, String cardId, bool on) {
    final ids = sharedGroupCardIds(groupId);
    if (on == ids.contains(cardId)) return Future.value();
    return _saveGroupCards(
      groupId,
      on ? [...ids, cardId] : ids.where((id) => id != cardId).toList(),
    );
  }

  /// Marca compras/recorrências que não devem voltar ao grupo sozinhas.
  Future<void> addSharedAutoSkip(Iterable<String> keys) {
    final cur = data.settings.sharedAutoSkip;
    final add = keys.where((k) => !cur.contains(k)).toList();
    if (add.isEmpty) return Future.value();
    final s = data.settings.copyWith(sharedAutoSkip: [...cur, ...add]);
    data = data.copyWith(settings: s);
    return repo.saveSettings(s);
  }

  /// Cartão principal (ativo) do grupo compartilhado [groupId], se houver.
  CreditCard? sharedGroupCard(String? groupId) =>
      sharedGroupCardList(groupId).firstOrNull;

  /// [t] pago por outra conta ou cartão. No cartão a compra entra na fatura
  /// (sem vencimento próprio, pendente até a fatura ser paga); na conta,
  /// mantém o vencimento (ou a data). Sem mudança, devolve [t].
  FinTransaction withPayMethod(FinTransaction t, PayMethod pay) {
    if (pay.sameAs(t.accountId, t.cardId)) return t;
    if (pay.cardId != null) {
      if (data.cardById[pay.cardId] == null) {
        throw ArgumentError('Cartão não encontrado');
      }
      return t.copyWith(
        accountId: null,
        cardId: pay.cardId,
        holderId: null,
        dueDate: null,
        boletoCode: null,
        pixCode: null,
        status: t.status == TransactionStatus.cancelled
            ? t.status
            : TransactionStatus.pending,
      );
    }
    if (data.accountById[pay.accountId] == null) {
      throw ArgumentError('Conta não encontrada');
    }
    return t.copyWith(
      accountId: pay.accountId,
      cardId: null,
      holderId: null,
      // Saindo do cartão, vence na data da compra (dá para mudar depois).
      dueDate: t.cardId != null ? t.date : t.dueDate,
    );
  }

  /// Passa uma despesa para o cartão [cardId]: ela sai da conta e entra na
  /// fatura do cartão (no mês em que a fatura é paga). Compra parcelada
  /// muda inteira; recorrência muda daqui em diante (e as já lançadas que
  /// ainda não foram pagas). Nada é duplicado: é o mesmo lançamento.
  Future<void> moveExpenseToCard({
    FinTransaction? tx,
    RecurringRule? rule,
    required String cardId,
  }) async {
    if (data.cardById[cardId] == null) {
      throw ArgumentError('Cartão não encontrado');
    }
    if (rule != null) {
      if (rule.cardId == cardId) return;
      await updateRule(
        rule,
        rule.copyWith(
          accountId: null,
          cardId: cardId,
          holderId: null,
          dueOffsetDays: 0,
        ),
        RuleEditScope.futureAndPlanned,
      );
      return;
    }
    final t = tx;
    if (t == null || t.cardId == cardId) return;
    final group = data.groupById[t.installmentGroupId];
    if (group != null) {
      await updateInstallmentGroup(
        InstallmentGroup.fromJson({
          ...group.toJson(),
          'accountId': null,
          'cardId': cardId,
          'holderId': null,
          'dueOffsetDays': 0,
        }),
      );
      return;
    }
    await saveTransaction(
      t.copyWith(
        accountId: null,
        cardId: cardId,
        holderId: null,
        dueDate: null,
        boletoCode: null,
        pixCode: null,
        // No cartão, a compra fica paga quando a fatura é paga.
        status: t.status == TransactionStatus.cancelled
            ? t.status
            : TransactionStatus.pending,
      ),
    );
  }

  /// Mostra ou oculta os valores em todas as telas, na hora.
  Future<void> setHideValues(bool hide) {
    final s = data.settings.copyWith(hideValues: hide);
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  /// Troca o modelo dos filtros das grades, na hora.
  Future<void> setFilterStyle(FilterStyle style) {
    final s = data.settings.copyWith(filterStyle: style);
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  bool get hasPin => data.settings.pinLock != null;

  static String _pinHash(String salt, String pin) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  /// Define o PIN de bloqueio (4 a 8 dígitos) ou remove com `null`.
  Future<void> setPin(String? pin) {
    if (pin != null && !RegExp(r'^\d{4,8}$').hasMatch(pin)) {
      throw ArgumentError('O PIN deve ter de 4 a 8 números.');
    }
    final rnd = Random.secure();
    final salt = pin == null
        ? ''
        : List.generate(8, (_) => rnd.nextInt(256).toRadixString(16)).join();
    final s = pin == null
        ? data.settings.copyWith(clearPin: true)
        : data.settings.copyWith(pinLock: '$salt:${_pinHash(salt, pin)}');
    data = data.copyWith(settings: s);
    notifyListeners();
    return repo.saveSettings(s);
  }

  bool checkPin(String pin) {
    final lock = data.settings.pinLock;
    if (lock == null) return true;
    final i = lock.indexOf(':');
    if (i < 0) return false;
    return _pinHash(lock.substring(0, i), pin) == lock.substring(i + 1);
  }

  Future<void> saveSettings(AppSettings s) async {
    await repo.saveSettings(s);
    _set(await repo.load());
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Orçamentos e metas

  Budget? budgetFor(String categoryId) =>
      budgets.where((b) => b.categoryId == categoryId).firstOrNull;

  /// Cria ou altera um orçamento. Cada categoria tem no máximo um.
  Future<void> saveBudget(Budget b) async {
    if (!b.amount.isPositive) {
      throw ArgumentError('Informe um limite maior que zero');
    }
    if (data.categoryById[b.categoryId] == null) {
      throw ArgumentError('Escolha uma categoria');
    }
    final other = budgetFor(b.categoryId);
    if (other != null && other.id != b.id) {
      throw ArgumentError('Esta categoria já tem orçamento');
    }
    budgets = [...budgets.where((x) => x.id != b.id), b];
    notifyListeners();
    await repo.write([WriteOp.put(Coll.budgets, b.id, b.toJson())]);
    if (!isDemo) Growth.track('first_budget', {'from': 'budget'});
  }

  Future<void> deleteBudget(Budget b) async {
    budgets = budgets.where((x) => x.id != b.id).toList();
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.budgets, b.id)]);
  }

  Future<void> saveGoal(SavingsGoal g) async {
    if (g.name.trim().isEmpty) throw ArgumentError('Informe um nome');
    if (!g.target.isPositive) throw ArgumentError('Informe o valor da meta');
    final i = goals.indexWhere((x) => x.id == g.id);
    goals = [...goals];
    if (i < 0) {
      goals.add(g);
    } else {
      goals[i] = g;
    }
    notifyListeners();
    await repo.write([WriteOp.put(Coll.goals, g.id, g.toJson())]);
  }

  Future<void> deleteGoal(SavingsGoal g) async {
    goals = goals.where((x) => x.id != g.id).toList();
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.goals, g.id)]);
  }

  /// Registra um aporte (valor positivo) ou retirada (negativo) na meta.
  Future<void> addGoalContribution(SavingsGoal g, GoalContribution c) {
    if (c.amount.isZero) throw ArgumentError('Informe um valor');
    return saveGoal(
      g.copyWith(
        contributions: [...g.contributions, c]
          ..sort((a, b) => a.date.compareTo(b.date)),
      ),
    );
  }

  Future<void> deleteGoalContribution(SavingsGoal g, GoalContribution c) =>
      saveGoal(
        g.copyWith(
          contributions: g.contributions.where((x) => x.id != c.id).toList(),
        ),
      );

  // ---------------------------------------------------------------------------
  // Patrimônio (bens e dívidas)

  /// Cria ou altera um bem/dívida. Um valor novo entra no histórico.
  Future<void> saveAsset(Asset a) async {
    if (a.name.trim().isEmpty) throw ArgumentError('Informe um nome');
    if (a.value.isNegative) throw ArgumentError('Valor negativo');
    final old = assets.where((x) => x.id == a.id).firstOrNull;
    if (old == null || old.value != a.value || a.history.isEmpty) {
      a = a.withValue(a.value, today);
    }
    assets = [...assets.where((x) => x.id != a.id), a]..sort(_byAssetName);
    notifyListeners();
    await repo.write([WriteOp.put(Coll.assets, a.id, a.toJson())]);
  }

  Future<void> deleteAsset(Asset a) async {
    assets = assets.where((x) => x.id != a.id).toList();
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.assets, a.id)]);
  }

  /// Atualiza o valor de um bem/dívida em [date] (hoje, se omitida),
  /// guardando o valor anterior no histórico.
  Future<void> updateAssetValue(Asset a, Money value, {DateTime? date}) async {
    if (value.isNegative) throw ArgumentError('Valor negativo');
    final next = a.withValue(value, date ?? today);
    assets = [...assets.where((x) => x.id != a.id), next]..sort(_byAssetName);
    notifyListeners();
    await repo.write([WriteOp.put(Coll.assets, next.id, next.toJson())]);
  }

  /// Contas ativas do tipo Investimentos: o saldo delas é patrimônio.
  List<Account> get investmentAccounts =>
      activeAccounts.where((a) => a.type == AccountType.investment).toList();

  /// Contas de onde um investimento pode sair. A do casal fica de fora: o
  /// servidor dela não guarda o vínculo com o investimento.
  List<Account> get investmentSources => projectAccounts;

  /// Lança um investimento de [amount] em [target] (novo ou já cadastrado).
  /// Com [accountId], o dinheiro sai da conta como despesa em Investimentos;
  /// sem, só o valor do investimento aumenta (dinheiro que já estava lá).
  Future<void> addInvestment(
    Asset target, {
    required Money amount,
    required DateTime date,
    String? accountId,
  }) async {
    if (target.name.trim().isEmpty) throw ArgumentError('Informe um nome');
    _checkInvestment(amount, date);
    final current = assets.where((a) => a.id == target.id).firstOrNull;
    // Bem antigo sem histórico: guarda o valor de antes do aporte.
    final base = current == null
        ? target.copyWith(value: Money.zero, history: const [])
        : current.history.isEmpty
        ? current.withValue(current.value, date)
        : current;
    final ops = <WriteOp>[];
    final Asset next;
    if (accountId == null) {
      next = base.shifted(amount, date);
    } else {
      if (JointOverlay.isAccount(accountId)) {
        throw ArgumentError(
          'A conta do casal ainda não guarda o investimento do lançamento',
        );
      }
      final category = _investmentCategory();
      final tx = FinTransaction(
        id: newId('tx_'),
        type: TransactionType.expense,
        amount: amount,
        description: 'Investimento · ${base.name}',
        categoryId: category.id,
        date: date,
        accountId: accountId,
      );
      final err = validateTransaction(tx);
      if (err != null) throw ArgumentError(err);
      if (!data.categories.any((c) => c.id == category.id)) {
        ops.add(WriteOp.put(Coll.categories, category.id, category.toJson()));
      }
      ops.add(_putTx(tx));
      next = base.withMove(
        AssetMove(txId: tx.id, date: Dates.dateOnly(date), amount: amount),
      );
    }
    ops.add(WriteOp.put(Coll.assets, next.id, next.toJson()));
    final before = assets;
    assets = [...assets.where((x) => x.id != next.id), next]
      ..sort(_byAssetName);
    try {
      await _commit(ops);
    } catch (_) {
      assets = before;
      rethrow;
    }
  }

  /// Investimento numa conta do tipo Investimentos: é uma transferência entre
  /// contas, não uma despesa.
  Future<void> transferToInvestment(
    Account target, {
    required Money amount,
    required DateTime date,
    required String accountId,
  }) async {
    _checkInvestment(amount, date);
    await saveTransaction(
      FinTransaction(
        id: newId('tx_'),
        type: TransactionType.transfer,
        amount: amount,
        description: 'Investimento · ${target.name}',
        date: date,
        accountId: accountId,
        destinationAccountId: target.id,
      ),
    );
  }

  void _checkInvestment(Money amount, DateTime date) {
    if (!amount.isPositive) {
      throw ArgumentError('O valor deve ser maior que zero');
    }
    if (date.isAfter(today)) {
      throw ArgumentError('A data do investimento não pode ser futura');
    }
  }

  /// Categoria de despesa "Investimentos" (a do usuário, se já existir).
  FinCategory _investmentCategory() =>
      data.categories
          .where(
            (c) =>
                c.kind == CategoryKind.expense &&
                c.name.trim().toLowerCase().startsWith('investimento'),
          )
          .firstOrNull ??
      FinCategory(
        id: 'cat_investing',
        name: 'Investimentos',
        kind: CategoryKind.expense,
        icon: 'investment',
        color: 0xFF7C3AED,
      );

  // ---------------------------------------------------------------------------
  // Cenários de planejamento

  /// Cria ou altera um cenário.
  Future<void> saveScenario(PlanScenario s) async {
    if (s.name.trim().isEmpty) throw ArgumentError('Informe um nome');
    scenarios = [...scenarios.where((x) => x.id != s.id), s]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    notifyListeners();
    await repo.write([WriteOp.put(Coll.scenarios, s.id, s.toJson())]);
  }

  Future<void> deleteScenario(PlanScenario s) async {
    scenarios = scenarios.where((x) => x.id != s.id).toList();
    if (selectedScenarioId == s.id) selectedScenarioId = null;
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.scenarios, s.id)]);
  }

  /// Escolhe o cenário mostrado na Projeção (`null` = orçamento base).
  void selectScenario(String? id) {
    selectedScenarioId = scenarios.any((s) => s.id == id) ? id : null;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // FGTS

  /// Registra o saque [flow] do cenário [s] como recebido: lança a receita
  /// (concluída) na conta [accountId], baixa o saldo do FGTS e marca o fluxo
  /// como realizado, para que a Projeção não conte o valor duas vezes.
  Future<void> receiveFgtsWithdrawal(
    PlanScenario s,
    ScenarioFlow flow, {
    required String accountId,
    required Money amount,
    required DateTime date,
    String? categoryId,
  }) async {
    if (amount.cents <= 0) throw ArgumentError('Informe o valor recebido');
    final asset = assets.where((a) => a.id == flow.refId).firstOrNull;
    if (asset == null) throw ArgumentError('FGTS não encontrado');
    final tx = FinTransaction(
      id: newId('tx_'),
      type: TransactionType.income,
      amount: amount,
      description: 'Saque do FGTS · ${FgtsPurpose.parse(flow.purpose).label}',
      categoryId: categoryId,
      date: date,
      accountId: accountId,
      tags: const ['FGTS'],
    );
    final err = validateTransaction(tx);
    if (err != null) throw ArgumentError(err);
    final left = asset.value - amount;
    final nextAsset = asset
        .withValue(left.isNegative ? Money.zero : left, date)
        .copyWith(
          fgts: (asset.fgts ?? FgtsDetails()).copyWith(balanceDate: date),
        );
    final nextScenario = s.withFlow(
      flow.copyWith(
        amount: amount,
        date: date,
        amountConfirmed: true,
        dateConfirmed: true,
        realized: true,
        transactionId: tx.id,
      ),
    );
    assets = [...assets.where((x) => x.id != asset.id), nextAsset]
      ..sort(_byAssetName);
    scenarios = [...scenarios.where((x) => x.id != s.id), nextScenario]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    await _commit([
      _putTx(tx),
      WriteOp.put(Coll.assets, nextAsset.id, nextAsset.toJson()),
      WriteOp.put(Coll.scenarios, nextScenario.id, nextScenario.toJson()),
    ]);
  }

  // ---------------------------------------------------------------------------
  // Dívidas e contratos

  /// Reserva mínima em caixa (Preferências).
  Money get minimumReserve => data.settings.minimumReserve;

  Future<void> setMinimumReserve(Money v) =>
      saveSettings(data.settings.copyWith(minimumReserve: v));

  List<DebtContract> get activeDebts =>
      debts.where((d) => !d.archived).toList();

  DebtContract? debtById(String id) =>
      debts.where((d) => d.id == id).firstOrNull;

  Future<void> saveDebt(DebtContract d) async {
    if (d.name.trim().isEmpty) throw ArgumentError('Informe um nome');
    if (d.outstanding?.isNegative ?? false) {
      throw ArgumentError('Saldo devedor negativo');
    }
    if ((d.monthlyRate ?? 0) < 0) throw ArgumentError('Taxa negativa');
    if (d.installments == DebtInstallments.generated && d.accountId == null) {
      throw ArgumentError('Escolha a conta que paga as parcelas');
    }
    if (d.installments == DebtInstallments.linked &&
        d.linkedRuleId == null &&
        d.linkedGroupId == null) {
      throw ArgumentError('Escolha o lançamento que representa as parcelas');
    }
    await _commitDebts([d]);
  }

  /// Grava contratos e realinha as parcelas geradas na Projeção.
  Future<void> _commitDebts(
    List<DebtContract> changed, {
    Set<String> removed = const {},
    List<WriteOp> extra = const [],
  }) async {
    final byId = {for (final d in debts) d.id: d};
    for (final d in changed) {
      byId[d.id] = d;
    }
    removed.forEach(byId.remove);
    debts = byId.values.toList()..sort(_byDebtName);
    final (puts, deletes) = DebtSync.diff(
      existing: data.transactions,
      debts: [...changed],
      asOf: today,
      removedDebtIds: removed,
    );
    await _commit([
      for (final d in changed) WriteOp.put(Coll.debts, d.id, d.toJson()),
      for (final id in removed) WriteOp.delete(Coll.debts, id),
      ...extra,
      ...puts.map(_putTx),
      ...deletes.map((id) => WriteOp.delete(Coll.transactions, id)),
    ]);
  }

  /// Exclui o contrato e as parcelas planejadas geradas por ele (as pagas
  /// ficam no histórico).
  Future<void> deleteDebt(DebtContract d) => _commitDebts(
    const [],
    removed: {d.id},
    extra: [
      for (final t in data.transactions)
        if (DebtSync.debtIdOf(t.id, [d]) != null &&
            t.id.contains('_pre_') &&
            t.status != TransactionStatus.completed)
          WriteOp.delete(Coll.transactions, t.id),
    ],
  );

  /// Pagamentos registrados que pertencem ao contrato.
  List<FinTransaction> debtPayments(DebtContract d) =>
      DebtSync.payments(d, data.transactions);

  /// Lançamentos de despesa que podem ser vinculados ao contrato à mão.
  List<FinTransaction> linkableDebtPayments(DebtContract d) =>
      data.transactions
          .where(
            (t) =>
                t.type == TransactionType.expense &&
                t.status == TransactionStatus.completed &&
                !DebtSync.isDerived(t.id),
          )
          .toList()
        ..sort((a, b) => b.date.compareTo(a.date));

  /// Atualiza saldo, parcelas restantes e próximo vencimento a partir das
  /// parcelas pagas desde o último cadastro. Devolve quantas avançou.
  Future<int> advanceDebtByPayments(DebtContract d) async {
    final k = DebtSync.paidSinceNextDue(d, debtPayments(d), today);
    if (k == 0) return 0;
    await _commitDebts([DebtSync.advance(d, k, today)]);
    return k;
  }

  /// Leva uma opção simulada para o planejamento, depois da confirmação do
  /// usuário: lança a saída de caixa planejada na data do cálculo, atualiza
  /// o contrato com o cronograma novo e passa a gerar as parcelas a partir
  /// dele (encerrando, a partir da próxima parcela, o compromisso que as
  /// representava). Meses já fechados não mudam e nada é pago de verdade.
  Future<DebtScenario> applyDebtPlan(
    PrepayResult r, {
    required String accountId,
    String? categoryId,
    DebtScenario? scenario,
  }) async {
    final d = debtById(r.debt.id) ?? r.debt;
    final now = today;
    final sc =
        (scenario ??
                DebtScenario(
                  id: newId('dsc_'),
                  name: '${r.option.label} – ${d.name}',
                  kind: ScenarioKind.prepayment,
                  calculatedAt: r.calculatedAt,
                  inputs: {
                    'debtId': d.id,
                    'option': r.option.name,
                    'amount': r.outflow.cents,
                  },
                  summary: [r.toSummary()],
                ))
            .copyWith(appliedAt: DateTime.now());
    final cut = r.before.rows.isEmpty ? now : r.before.rows.first.dueDate;
    final ops = <WriteOp>[
      WriteOp.put(Coll.debtScenarios, sc.id, sc.toJson()),
      if (r.outflow.isPositive)
        _putTx(
          FinTransaction(
            id: DebtSync.prepaymentId(d.id, sc.id),
            type: TransactionType.expense,
            amount: r.outflow,
            description: '${d.name} – ${r.option.label.toLowerCase()}',
            categoryId: categoryId ?? d.categoryId,
            date: Dates.dateOnly(r.calculatedAt).isBefore(now)
                ? now
                : Dates.dateOnly(r.calculatedAt),
            dueDate: now,
            accountId: accountId,
            notes:
                '${r.source.label}. Planejamento: confirme o valor com o '
                'credor antes de pagar.',
            status: TransactionStatus.planned,
          ),
        ),
    ];
    // Encerra o compromisso vinculado a partir da próxima parcela.
    if (d.installments == DebtInstallments.linked) {
      final rule = data.ruleById[d.linkedRuleId];
      if (rule != null) {
        final end = Dates.addDays(cut, -1);
        ops.add(
          WriteOp.put(
            Coll.recurringTransactions,
            rule.id,
            rule
                .copyWith(
                  endDate: end.isBefore(rule.startDate) ? rule.startDate : end,
                )
                .toJson(),
          ),
        );
        for (final t in data.transactions) {
          if (t.recurringId == rule.id &&
              !t.date.isBefore(cut) &&
              t.status != TransactionStatus.completed) {
            ops.add(_putTx(t.copyWith(status: TransactionStatus.cancelled)));
          }
        }
      }
      if (d.linkedGroupId != null) {
        for (final t in installmentsOf(d.linkedGroupId!)) {
          if (!t.date.isBefore(cut) &&
              t.status != TransactionStatus.completed &&
              t.status != TransactionStatus.cancelled) {
            ops.add(_putTx(t.copyWith(status: TransactionStatus.cancelled)));
          }
        }
      }
    }
    final after = r.after;
    final payoff = after.isEmpty;
    final updated = d.copyWith(
      outstanding: payoff
          ? Money.zero
          : after.interestKnown
          ? after.principal
          : d.outstanding,
      balanceDate: now,
      remainingMonths: payoff ? 0 : after.months,
      nextDueDate: payoff ? d.nextDueDate : after.rows.first.dueDate,
      currentPayment: payoff ? Money.zero : after.rows.first.payment,
      installments: DebtInstallments.generated,
      accountId: d.accountId ?? accountId,
      categoryId: d.categoryId ?? categoryId,
      archived: payoff ? true : null,
      notes: [
        if (d.notes.isNotEmpty) d.notes,
        'Plano de ${Dates.format(now)}: ${r.option.label.toLowerCase()} '
            '(${r.outflow.formatVisible()}).',
      ].join('\n'),
    );
    debtScenarios = [sc, ...debtScenarios.where((x) => x.id != sc.id)];
    // Quitado (arquivado), o contrato deixa de gerar parcelas: as planejadas
    // restantes saem da Projeção; as pagas ficam.
    await _commitDebts([updated], extra: ops);
    return sc;
  }

  Future<void> saveDebtScenario(DebtScenario s) async {
    debtScenarios = [s, ...debtScenarios.where((x) => x.id != s.id)]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    notifyListeners();
    await repo.write([WriteOp.put(Coll.debtScenarios, s.id, s.toJson())]);
  }

  Future<void> deleteDebtScenario(DebtScenario s) async {
    debtScenarios = debtScenarios.where((x) => x.id != s.id).toList();
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.debtScenarios, s.id)]);
  }

  // ---------------------------------------------------------------------------
  // Fechamento e ajuste manual do resultado do mês

  /// Meses fechados/ajustados, do mais recente para o mais antigo.
  List<MonthClosing> get monthClosings =>
      [...data.monthClosings]..sort((a, b) => b.month.compareTo(a.month));

  MonthClosing? closingOf(YearMonth month) => data.closingByMonth[month];

  /// Fecha o mês com os valores calculados agora: lançamentos feitos ou
  /// alterados depois não mudam mais o resultado do mês.
  Future<MonthClosing> closeMonth(YearMonth month, {String? note}) {
    final t = engine.computedMonthTotals(ProjectionFilter.none, month);
    return adjustMonthResult(
      month,
      income: t.income,
      expenses: t.expenses,
      note: note,
    );
  }

  /// Fecha o mês com receitas e despesas informadas pelo usuário (ajuste
  /// manual). A diferença para o cálculo fica registrada no fechamento.
  Future<MonthClosing> adjustMonthResult(
    YearMonth month, {
    required Money income,
    required Money expenses,
    String? note,
  }) async {
    if (income.isNegative || expenses.isNegative) {
      throw ArgumentError('Informe valores positivos');
    }
    final t = engine.computedMonthTotals(ProjectionFilter.none, month);
    final old = closingOf(month);
    final c = MonthClosing(
      month: month,
      income: income,
      expenses: expenses,
      computedIncome: t.income,
      computedExpenses: t.expenses,
      note: note?.trim().isEmpty ?? true ? null : note!.trim(),
      decision: old?.decision,
      createdAt: old?.createdAt,
    );
    await _commit([WriteOp.put(Coll.monthClosings, c.id, c.toJson())]);
    return c;
  }

  /// Grava, de uma vez, o ajuste do resultado de vários meses (grade
  /// "Ajustar mês a mês"). Para cada mês, [adjustments] traz quanto somar ao
  /// resultado calculado agora (positivo = mais receita, negativo = mais
  /// despesa). Zero reabre o mês (volta ao cálculo automático).
  Future<void> saveMonthAdjustments(Map<YearMonth, Money> adjustments) async {
    final ops = <WriteOp>[];
    for (final MapEntry(key: month, value: delta) in adjustments.entries) {
      final old = closingOf(month);
      if (delta.isZero) {
        if (old != null) ops.add(WriteOp.delete(Coll.monthClosings, month.key));
        continue;
      }
      final t = engine.computedMonthTotals(ProjectionFilter.none, month);
      final c = MonthClosing(
        month: month,
        income: delta.isNegative ? t.income : t.income + delta,
        expenses: delta.isNegative ? t.expenses - delta : t.expenses,
        computedIncome: t.income,
        computedExpenses: t.expenses,
        note: old?.note,
        decision: old?.decision,
        createdAt: old?.createdAt,
      );
      ops.add(WriteOp.put(Coll.monthClosings, c.id, c.toJson()));
    }
    if (ops.isNotEmpty) await _commit(ops);
  }

  /// Reabre o mês: desfaz o fechamento/ajuste e volta ao cálculo automático.
  Future<void> reopenMonth(YearMonth month) => reopenMonths([month]);

  /// Reverte vários fechamentos/ajustes de uma vez (todos, se omitido).
  Future<int> reopenMonths([Iterable<YearMonth>? months]) async {
    final keys = (months ?? data.closingByMonth.keys)
        .where(data.closingByMonth.containsKey)
        .map((m) => m.key)
        .toSet();
    if (keys.isEmpty) return 0;
    await _commit([
      for (final k in keys) WriteOp.delete(Coll.monthClosings, k),
    ]);
    return keys.length;
  }

  // ---------------------------------------------------------------------------
  // "O que fazer agora?" (passo final do fechamento)

  /// Analisa o fim de [month] com a reserva mínima, as metas e as dívidas
  /// cadastradas (Dívidas e contratos) do usuário.
  MonthEndAnalysis monthEndAnalysis(
    YearMonth month, {
    List<DebtContract>? debts,
    List<RenegotiationOffer> offers = const [],
    Money? amount,
    int cutPercent = 10,
  }) => MonthEndPlanner(engine).analyze(
    month,
    minimumReserve: minimumReserve,
    goals: goals,
    debts: debts ?? activeDebts,
    offers: offers,
    amount: amount,
    cutPercent: cutPercent,
  );

  /// Salva a opção como cenário (Projeção › Cenário), sem mudar o
  /// orçamento base: cada mudança mensal vira um fluxo estimado.
  Future<PlanScenario> saveMonthEndScenario(
    MonthEndAnalysis a,
    MonthEndOption o,
  ) async {
    if (o.deltas.isEmpty) {
      throw ArgumentError('Esta opção não muda o caixa dos próximos meses');
    }
    final first = MonthEndPlanner(engine).firstOpenDate();
    final flows = [
      for (final MapEntry(key: m, value: v) in o.deltas.entries)
        if (!v.isZero)
          ScenarioFlow(
            id: newId('sf_'),
            date: m == YearMonth.of(first) ? first : m.firstDay,
            amount: v,
            description: o.title,
            source: ScenarioSource.monthEnd,
            refId: a.closedMonth.key,
            purpose: o.kind.label,
            notes: o.assumptions.join(' '),
          ),
    ]..sort((x, y) => x.date.compareTo(y.date));
    final sc = PlanScenario(
      id: newId('sc_'),
      name: '${o.title} (fechamento de ${a.closedMonth.shortLabel})',
      kind: ScenarioSource.monthEnd,
      flows: flows,
      notes: o.why,
    );
    await saveScenario(sc);
    return sc;
  }

  /// Data em que as saídas planejadas caem (hoje ou o 1º mês aberto).
  DateTime monthEndPlanDate() => MonthEndPlanner(engine).firstOpenDate();

  /// Aplica a opção escolhida **só no planejamento futuro** e registra a
  /// decisão no fechamento de [a.closedMonth]. Nunca grava nada em mês
  /// fechado: saídas planejadas caem hoje ou no primeiro mês aberto. Não faz
  /// pagamentos nem altera contratos.
  Future<MonthEndDecision> applyMonthEndOption(
    MonthEndAnalysis a,
    MonthEndOption o, {
    String? accountId,
  }) async {
    final closing = closingOf(a.closedMonth);
    if (closing == null) {
      throw ArgumentError('Feche ${a.closedMonth.longLabel} antes de planejar');
    }
    if (!o.isComplete) {
      throw ArgumentError('Faltam dados: ${o.missingFields.join(', ')}');
    }
    final planner = MonthEndPlanner(engine);
    final date = planner.firstOpenDate();
    final note = 'Planejado no fechamento de ${a.closedMonth.longLabel}';
    final changes = <String>[];
    switch (o.kind) {
      case MonthEndOptionKind.reserve || MonthEndOptionKind.goal:
        if (!o.upfront.isPositive)
          throw ArgumentError('Sem valor para guardar');
        var g = goals.where((x) => x.id == o.targetId).firstOrNull;
        if (g == null) {
          g = SavingsGoal(
            id: newId('goal_'),
            name: 'Reserva de emergência',
            target: minimumReserve > o.upfront ? minimumReserve : o.upfront,
          );
          changes.add('Meta “${g.name}” criada');
        }
        await addGoalContribution(
          g,
          GoalContribution(
            id: newId('gc_'),
            date: date,
            amount: o.upfront,
            note: note,
          ),
        );
        changes.add(
          'Aporte de ${o.upfront.formatVisible()} em “${g.name}” em ${Dates.format(date)}',
        );
      case MonthEndOptionKind.debtPrepay:
        final acc = accountId ?? otherAccount?.id;
        if (acc == null) throw ArgumentError('Cadastre uma conta');
        final name = o.debtEstimate?.debt.name ?? o.title;
        await saveTransaction(
          FinTransaction(
            id: newId('tx_'),
            type: TransactionType.expense,
            amount: o.upfront,
            description: 'Amortização extra – $name',
            date: date,
            accountId: acc,
            status: TransactionStatus.pending,
            notes:
                '$note. Só planejamento: o app não faz o pagamento nem altera '
                'o contrato.',
          ),
        );
        changes.add(
          'Saída prevista de ${o.upfront.formatVisible()} em ${Dates.format(date)} (amortização de $name)',
        );
      case MonthEndOptionKind.postpone:
        for (var i = 0; i < o.postponed.length; i++) {
          final t = o.postponed[i];
          final to = o.postponedTo[i];
          if (planner.isClosed(YearMonth.of(t.date)) ||
              planner.isClosed(YearMonth.of(to))) {
            throw ArgumentError(
              'Não é possível mudar lançamentos de mês fechado',
            );
          }
          await saveTransaction(
            t.copyWith(date: to, dueDate: t.dueDate == null ? null : to),
          );
          changes.add(
            '“${t.description}” passou de ${Dates.format(t.date)} para ${Dates.format(to)}',
          );
        }
      case MonthEndOptionKind.keepCash ||
          MonthEndOptionKind.cutDiscretionary ||
          MonthEndOptionKind.renegotiate:
        changes.add('Só registro: nenhum lançamento foi alterado');
    }
    final d = MonthEndDecision(
      kind: o.kind.name,
      title: o.title,
      amount: o.upfront,
      scenario: a.scenario.name,
      changes: changes,
    );
    final c = closingOf(a.closedMonth)!;
    await _commit([
      WriteOp.put(
        Coll.monthClosings,
        c.id,
        MonthClosing(
          month: c.month,
          income: c.income,
          expenses: c.expenses,
          computedIncome: c.computedIncome,
          computedExpenses: c.computedExpenses,
          note: c.note,
          decision: d,
          createdAt: c.createdAt,
          updatedAt: c.updatedAt,
        ).toJson(),
      ),
    ]);
    return d;
  }

  // ---------------------------------------------------------------------------
  // Regras de categorização e tags

  /// Categoria sugerida pelas regras para a descrição (nula = nenhuma).
  String? ruleCategoryFor(String description, CategoryKind kind) =>
      CategoryRule.categoryFor(
        categoryRules,
        description,
        allowed: (id) => data.categoryById[id]?.kind == kind,
      ) ??
      // Sem regra: o cadastro de estabelecimentos (nome ou apelido igual).
      (kind == CategoryKind.expense
          ? establishmentCategoryFor(description)
          : null);

  Future<void> saveCategoryRule(CategoryRule r) async {
    if (CategoryRule.normalize(r.pattern).length < 2) {
      throw ArgumentError('Informe pelo menos 2 letras do texto');
    }
    if (data.categoryById[r.categoryId] == null) {
      throw ArgumentError('Escolha uma categoria');
    }
    final dup = categoryRules.any(
      (x) =>
          x.id != r.id &&
          CategoryRule.normalize(x.pattern) ==
              CategoryRule.normalize(r.pattern),
    );
    if (dup) throw ArgumentError('Já existe uma regra com este texto');
    categoryRules = [...categoryRules.where((x) => x.id != r.id), r]
      ..sort(
        (a, b) => a.pattern.toLowerCase().compareTo(b.pattern.toLowerCase()),
      );
    notifyListeners();
    await repo.write([WriteOp.put(Coll.categoryRules, r.id, r.toJson())]);
  }

  Future<void> deleteCategoryRule(CategoryRule r) async {
    categoryRules = categoryRules.where((x) => x.id != r.id).toList();
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.categoryRules, r.id)]);
  }

  /// Lançamentos gravados cuja descrição casa com a regra e estão em outra
  /// categoria (só receitas/despesas do tipo da categoria da regra).
  List<FinTransaction> ruleCandidates(CategoryRule r) {
    final kind = data.categoryById[r.categoryId]?.kind;
    if (kind == null) return const [];
    final type = kind == CategoryKind.income
        ? TransactionType.income
        : TransactionType.expense;
    return [
      for (final t in data.transactions)
        if (t.type == type &&
            t.categoryId != r.categoryId &&
            r.matches(t.description))
          t,
    ];
  }

  /// Aplica a regra aos lançamentos já gravados. Retorna quantos mudaram.
  Future<int> applyCategoryRule(CategoryRule r) async {
    final list = ruleCandidates(r);
    if (list.isEmpty) return 0;
    await _commit([
      for (final t in list) _putTx(t.copyWith(categoryId: r.categoryId)),
    ]);
    return list.length;
  }

  /// Todas as tags usadas, da mais usada para a menos usada.
  List<String> get allTags {
    final count = <String, int>{};
    for (final t in data.transactions) {
      for (final tag in t.tags) {
        count[tag] = (count[tag] ?? 0) + 1;
      }
    }
    return count.keys.toList()..sort((a, b) {
      final c = count[b]!.compareTo(count[a]!);
      return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
    });
  }

  // ---------------------------------------------------------------------------
  // Cadastro de estabelecimentos

  static int _byEstablishmentName(Establishment a, Establishment b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  Map<String, Establishment> get establishmentById => {
    for (final e in establishments) e.id: e,
  };

  /// Estabelecimento do cadastro para o CNPJ e/ou nome lidos.
  EstablishmentMatch? matchEstablishment({String? cnpj, String? name}) =>
      Establishment.match(establishments, cnpj: cnpj, name: name);

  /// Categoria do cadastro para a descrição (nome ou apelido igual), do
  /// tipo certo. Usada também ao digitar a descrição no formulário.
  String? establishmentCategoryFor(String description) {
    final m = matchEstablishment(name: description);
    final id = m?.establishment.categoryId;
    return id != null && data.categoryById[id]?.kind == CategoryKind.expense
        ? id
        : null;
  }

  Future<void> saveEstablishment(Establishment e) async {
    if (e.name.trim().length < 2) {
      throw ArgumentError('Informe o nome do estabelecimento');
    }
    if (e.cnpj != null && Cnpj.valid(e.cnpj) == null) {
      throw ArgumentError('CNPJ inválido');
    }
    final dup = establishments.any(
      (x) => x.id != e.id && e.cnpj != null && x.cnpj == e.cnpj,
    );
    if (dup) throw ArgumentError('Já existe um estabelecimento com este CNPJ');
    establishments = [...establishments.where((x) => x.id != e.id), e]
      ..sort(_byEstablishmentName);
    notifyListeners();
    await repo.write([WriteOp.put(Coll.establishments, e.id, e.toJson())]);
  }

  /// Exclui do cadastro; os lançamentos continuam, sem o vínculo.
  Future<void> deleteEstablishment(Establishment e) async {
    establishments = establishments.where((x) => x.id != e.id).toList();
    final linked = [
      for (final t in data.transactions)
        if (t.establishmentId == e.id) t.copyWith(establishmentId: null),
    ];
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.establishments, e.id)]);
    if (linked.isNotEmpty) await _commit([for (final t in linked) _putTx(t)]);
  }

  /// Junta [from] em [into]: nomes viram apelidos, lançamentos passam para
  /// [into] e [from] sai do cadastro.
  Future<void> mergeEstablishments(
    Establishment from,
    Establishment into,
  ) async {
    final merged = into.copyWith(
      aliases: {
        ...into.aliases,
        from.name,
        ...from.aliases,
      }.where((a) => a != into.name).toList(),
      cnpj: into.cnpj ?? from.cnpj,
      categoryId: into.categoryId ?? from.categoryId,
    );
    establishments = [
      for (final x in establishments)
        if (x.id == into.id) merged else if (x.id != from.id) x,
    ];
    final moved = [
      for (final t in data.transactions)
        if (t.establishmentId == from.id) t.copyWith(establishmentId: into.id),
    ];
    notifyListeners();
    await repo.write([
      WriteOp.delete(Coll.establishments, from.id),
      WriteOp.put(Coll.establishments, merged.id, merged.toJson()),
    ]);
    if (moved.isNotEmpty) await _commit([for (final t in moved) _putTx(t)]);
  }

  /// Aprende com um lançamento confirmado: loja nova entra no cadastro com
  /// a categoria escolhida; loja conhecida guarda o nome novo como apelido,
  /// o CNPJ que faltava e a categoria, se o usuário trocou. Retorna o
  /// estabelecimento (nulo se não há o que guardar).
  Future<Establishment?> learnEstablishment({
    String? name,
    String? cnpj,
    String? categoryId,
    String? establishmentId,
  }) async {
    final c = Cnpj.valid(cnpj);
    final n = Establishment.titleCase(name ?? '');
    final known =
        establishmentById[establishmentId] ??
        matchEstablishment(cnpj: c, name: n)?.establishment;
    if (known == null) {
      if (categoryId == null) return null;
      if (c == null && Establishment.normalizeName(n).length < 3) return null;
      final e = Establishment(
        id: newId('est_'),
        name: n.isEmpty ? Cnpj.format(c) : n,
        cnpj: c,
        categoryId: categoryId,
      );
      await saveEstablishment(e);
      return e;
    }
    final nn = Establishment.normalizeName(n);
    final newAlias =
        nn.length >= 3 &&
        Establishment.normalizeName(known.name) != nn &&
        !known.aliases.any((a) => Establishment.normalizeName(a) == nn);
    final sameCompany =
        c != null &&
        known.cnpj != null &&
        c.substring(0, 8) == known.cnpj!.substring(0, 8);
    final fillCnpj = known.cnpj == null && c != null;
    final newCategory = categoryId != null && categoryId != known.categoryId;
    if (!newAlias && !fillCnpj && !newCategory) return known;
    // Outra filial: só o apelido e a categoria; o CNPJ fica o da 1ª loja.
    final updated = known.copyWith(
      aliases: newAlias ? [...known.aliases, n] : null,
      cnpj: fillCnpj && (sameCompany || known.cnpj == null) ? c : known.cnpj,
      categoryId: newCategory ? categoryId : known.categoryId,
    );
    await saveEstablishment(updated);
    return updated;
  }

  /// Lançamentos ligados ao estabelecimento, do mais recente ao mais antigo.
  List<FinTransaction> establishmentTransactions(String id) => [
    for (final t in data.transactions)
      if (t.establishmentId == id) t,
  ]..sort((a, b) => b.date.compareTo(a.date));

  /// Lançamentos do estabelecimento (ou com o nome dele, sem vínculo) que
  /// estão em outra categoria.
  List<FinTransaction> establishmentCandidates(Establishment e) {
    if (e.categoryId == null) return const [];
    final names = {
      Establishment.normalizeName(e.name),
      for (final a in e.aliases) Establishment.normalizeName(a),
    }..removeWhere((x) => x.length < 3);
    return [
      for (final t in data.transactions)
        if (t.type == TransactionType.expense &&
            t.categoryId != e.categoryId &&
            (t.establishmentId == e.id ||
                (t.establishmentId == null &&
                    names.contains(
                      Establishment.normalizeName(t.description),
                    ))))
          t,
    ];
  }

  /// Passa a categoria do estabelecimento para os lançamentos dele (e liga
  /// os que têm o mesmo nome). Retorna quantos mudaram.
  Future<int> applyEstablishmentCategory(Establishment e) async {
    final list = establishmentCandidates(e);
    if (list.isEmpty) return 0;
    await _commit([
      for (final t in list)
        _putTx(t.copyWith(categoryId: e.categoryId, establishmentId: e.id)),
    ]);
    return list.length;
  }

  /// Lançamentos que podem ser a mesma compra: mesma nota (chave de acesso)
  /// ou mesmo valor em até [days] dias (despesas, sem ocorrências virtuais).
  List<FinTransaction> possibleDuplicates({
    required Money amount,
    required DateTime date,
    String? receiptKey,
    int days = 3,
  }) => [
    for (final t in data.transactions)
      if (!t.isVirtual &&
          t.type == TransactionType.expense &&
          ((receiptKey != null && t.receiptKey == receiptKey) ||
              (t.amount == amount &&
                  t.date.difference(date).inDays.abs() <= days)))
        t,
  ];

  // ---------------------------------------------------------------------------
  // Painéis personalizados

  void _sortDashboards() => dashboards.sort((a, b) {
    final c = a.order.compareTo(b.order);
    return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
  });

  Dashboard? dashboardById(String? id) =>
      dashboards.where((d) => d.id == id).firstOrNull;

  /// Painel padrão (exibido na tela inicial).
  Dashboard? get defaultDashboard =>
      dashboards.where((d) => d.isDefault).firstOrNull ??
      dashboards.firstOrNull;

  /// Aplica a mudança na memória (UI responde na hora) e grava em seguida.
  Future<void> _writeDashboards(
    List<Dashboard> changed, {
    String? deleted,
  }) async {
    final byId = {for (final d in dashboards) d.id: d};
    for (final d in changed) {
      byId[d.id] = d;
    }
    if (deleted != null) byId.remove(deleted);
    dashboards = byId.values.toList();
    _sortDashboards();
    notifyListeners();
    await repo.write([
      for (final d in changed) WriteOp.put(Coll.dashboards, d.id, d.toJson()),
      if (deleted != null) WriteOp.delete(Coll.dashboards, deleted),
    ]);
  }

  Future<void> saveDashboard(Dashboard d) {
    if (d.name.trim().isEmpty) throw ArgumentError('Informe um nome');
    return _writeDashboards([d]);
  }

  Future<Dashboard> createDashboard(String name) async {
    final d = seed.emptyDashboard(
      name.trim().isEmpty ? 'Novo painel' : name.trim(),
      order: dashboards.length,
    );
    await _writeDashboards([d]);
    return d;
  }

  Future<Dashboard> duplicateDashboard(Dashboard d) async {
    final copy = Dashboard(
      id: newId('dash_'),
      name: '${d.name} (cópia)',
      order: dashboards.length,
      filter: d.filter,
      charts: [for (final c in d.charts) c.copyWith(id: newId('ch_'))],
    );
    await _writeDashboards([copy]);
    return copy;
  }

  Future<void> renameDashboard(Dashboard d, String name) =>
      saveDashboard(d.copyWith(name: name.trim()));

  Future<void> setDefaultDashboard(Dashboard d) => _writeDashboards([
    for (final x in dashboards)
      if (x.id == d.id && !x.isDefault)
        x.copyWith(isDefault: true)
      else if (x.id != d.id && x.isDefault)
        x.copyWith(isDefault: false),
  ]);

  /// Exclui o painel. O último painel não pode ser excluído; se o padrão for
  /// excluído, o primeiro restante passa a ser o padrão.
  Future<void> deleteDashboard(Dashboard d) async {
    if (dashboards.length <= 1) {
      throw StateError('Mantenha ao menos um painel.');
    }
    final rest = dashboards.where((x) => x.id != d.id).toList();
    final promote = d.isDefault && !rest.any((x) => x.isDefault)
        ? [rest.first.copyWith(isDefault: true)]
        : <Dashboard>[];
    await _writeDashboards(promote, deleted: d.id);
  }

  // ---------------------------------------------------------------------------
  // Simulações de orçamento (sandbox: nunca alteram os lançamentos oficiais)

  void _sortSimulations() =>
      simulations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  Simulation? simulationById(String id) =>
      simulations.where((s) => s.id == id).firstOrNull;

  Future<void> saveSimulation(Simulation s, {bool touch = true}) async {
    if (s.name.trim().isEmpty) throw ArgumentError('Informe um nome');
    if (s.to < s.from) throw ArgumentError('Período inválido');
    final saved = touch ? s.copyWith(updatedAt: DateTime.now()) : s;
    simulations = [
      for (final x in simulations)
        if (x.id != saved.id) x,
      saved,
    ];
    _sortSimulations();
    notifyListeners();
    await repo.write([WriteOp.put(Coll.simulations, saved.id, saved.toJson())]);
  }

  /// Cria uma simulação a partir do orçamento oficial do período, ou de
  /// outra simulação ([base]).
  Future<Simulation> createSimulation({
    required String name,
    String description = '',
    required YearMonth from,
    required YearMonth to,
    int color = 0xFF1565C0,
    Simulation? base,
  }) async {
    if (to < from) throw ArgumentError('Período inválido');
    final List<SimItem> items;
    final int opening;
    if (base == null) {
      final snap = SimulationEngine.snapshot(engine, from, to);
      items = snap.items;
      opening = snap.opening;
    } else {
      items = base.items;
      opening = from == base.from
          ? base.opening
          : SimTotals.of(
              base.items,
              YearMonth.range(base.from, from.previous).toList(),
              base.opening,
            ).finalBalance;
    }
    final s = Simulation(
      id: newId('sim_'),
      name: name.trim(),
      description: description.trim(),
      color: color,
      baseName: base?.name ?? 'Orçamento atual',
      baseSimulationId: base?.id,
      from: from,
      to: to,
      opening: opening,
      baseItems: items,
      items: items,
      people: base?.people ?? const [],
    );
    await saveSimulation(s, touch: false);
    if (!isDemo) Growth.track('first_simulation');
    return s;
  }

  Future<Simulation> duplicateSimulation(Simulation s, String name) async {
    final copy = s.duplicate(name.trim());
    await saveSimulation(copy, touch: false);
    return copy;
  }

  Future<void> deleteSimulation(Simulation s) async {
    simulations = simulations.where((x) => x.id != s.id).toList();
    notifyListeners();
    await repo.write([WriteOp.delete(Coll.simulations, s.id)]);
  }

  /// Plano de alterações para aplicar a simulação ao orçamento oficial.
  SimApplyPlan simulationPlan(Simulation s) => SimApplyPlan.build(
    engine,
    s,
    fallbackAccountId: _localAccounts.firstOrNull?.id,
  );

  /// Aplica a simulação ao orçamento oficial (único ponto em que uma
  /// simulação altera lançamentos). Exige confirmação na interface.
  Future<SimApplyPlan> applySimulation(Simulation s) async {
    final plan = simulationPlan(s);
    if (plan.isEmpty) throw StateError('Nada a aplicar');
    for (final t in plan.puts) {
      final err = validateTransaction(t);
      if (err != null) throw ArgumentError('${t.description}: $err');
    }
    final deleted = plan.deletes.toSet();
    await _commit([
      ...plan.puts.map(_putTx),
      for (final id in deleted) WriteOp.delete(Coll.transactions, id),
      for (final r in plan.rules)
        WriteOp.put(Coll.recurringTransactions, r.id, r.toJson()),
      for (final e in externalTransactions)
        if (deleted.contains(e.matchedTransactionId))
          WriteOp.put(
            Coll.externalTransactions,
            e.id,
            e
                .copyWith(
                  status: ExternalTxStatus.pending,
                  matchedTransactionId: null,
                )
                .toJson(),
          ),
    ]);
    externalTransactions = await repo.loadExternalTransactions();
    await saveSimulation(s.copyWith(appliedAt: DateTime.now()));
    return plan;
  }

  // ---------------------------------------------------------------------------
  // Outras despesas / outras receitas

  Set<String> get meIds => {
    for (final p in people)
      if (p.isMe) p.id,
  };

  Person? personById(String id) => people.where((p) => p.id == id).firstOrNull;

  OtherEntry? otherEntryById(String id) =>
      otherEntries.where((e) => e.id == id).firstOrNull;

  /// Conta das linhas consolidadas e dos reembolsos.
  Account? get otherAccount =>
      _localAccounts
          .where((a) => a.id == data.settings.otherAccountId)
          .firstOrNull ??
      _localAccounts.firstOrNull;

  /// Contas ativas guardadas no meu banco (sem as do casal no servidor, onde
  /// as linhas derivadas de Outras despesas e Compartilhadas não vão).
  Iterable<Account> get _localAccounts =>
      activeAccounts.where((a) => !JointOverlay.isAccount(a.id));

  /// Grava lançamentos e, na mesma operação, alinha o orçamento: uma linha
  /// por mês e tipo + uma receita por pagamento de reembolso.
  Future<void> _commitOther(
    List<OtherEntry> changed, {
    List<WriteOp> extra = const [],
  }) async {
    final byId = {for (final e in otherEntries) e.id: e};
    for (final e in changed) {
      byId[e.id] = e;
    }
    final all = byId.values.toList();
    final ops = <WriteOp>[
      for (final e in changed) WriteOp.put(Coll.otherEntries, e.id, e.toJson()),
      ...extra,
    ];
    final account = otherAccount;
    if (account != null) {
      for (final c in OtherSync.missingCategories(data.categories)) {
        ops.add(WriteOp.put(Coll.categories, c.id, c.toJson()));
      }
      final (puts, deletes) = OtherSync.diff(
        existing: data.transactions,
        desired: OtherSync.desired(
          entries: all,
          people: {for (final p in people) p.id: p},
          accountId: account.id,
        ),
      );
      ops.addAll(puts.map(_putTx));
      ops.addAll(deletes.map((id) => WriteOp.delete(Coll.transactions, id)));
    }
    otherEntries = all;
    await _commit(ops);
  }

  // ---------------------------------------------------------------------------
  // Despesas compartilhadas

  /// Alinha o orçamento com as despesas compartilhadas: minha parte nas
  /// despesas pagas por outros e os reembolsos das que eu paguei (ids fixos
  /// `sh_…`, nunca duplica). Retorna se algo mudou.
  Future<bool> applyShared(SharedState state) async {
    _lastShared = state;
    final sig = _jointSignature(state);
    if (sig != _jointSig) {
      _jointSig = sig;
      _set(JointOverlay.strip(data));
      notifyListeners();
    }
    final account = sharedAccount;
    if (account == null || state.userId.isEmpty) {
      return reconcileGroupCards(state);
    }
    final mode = sharedBudgetMode;
    final shares = _sharesFor(data, state);
    var changed = false;
    if (!_sameShares(shares, _budgetShares)) {
      _budgetShares = shares;
      engine = FinancialEngine(
        data,
        budgetShares: shares,
        sharedCardIds: _sharedCardIdsOf(data),
      );
      _scopedData = null;
      _scopedEngine = null;
      changed = true;
      notifyListeners();
    }
    final ops = <WriteOp>[];
    final (puts, deletes) = SharedBudgetSync.diff(
      existing: data.transactions,
      desired: [
        ...SharedBudgetSync.desired(
          state: state,
          categories: data.categories,
          accountId: account.id,
          mode: mode,
          partOnly: _onSharedCard(data),
        ),
        ...SharedBudgetSync.receivableLines(invoiceReceivables, account.id),
      ],
      mode: mode,
    );
    if (puts.isEmpty && deletes.isEmpty) {
      return await reconcileGroupCards(state) || changed;
    }
    for (final c in SharedBudgetSync.missingCategories(data.categories)) {
      ops.add(WriteOp.put(Coll.categories, c.id, c.toJson()));
    }
    ops.addAll(puts.map(_putTx));
    ops.addAll(deletes.map((id) => WriteOp.delete(Coll.transactions, id)));
    await _commit(ops);
    await reconcileGroupCards(state);
    return true;
  }

  /// O que cada pessoa ainda me deve nas faturas que eu já paguei, quando
  /// a despesa conta só pela minha parte.
  List<InvoiceReceivable> get invoiceReceivables => _invoiceReceivables();

  /// Como [invoiceReceivables], com o que já foi todo pago (zero em aberto).
  List<InvoiceReceivable> get invoiceReceivablesWithPaid =>
      _invoiceReceivables(settled: true);

  List<InvoiceReceivable> _invoiceReceivables({bool settled = false}) {
    final s = _lastShared;
    if (s == null) return const [];
    final onCard = _onSharedCard(data);
    if (sharedBudgetMode != SharedBudgetMode.mine && onCard == null) {
      return const [];
    }
    return SharedBudgetSync.invoiceReceivables(
      state: s,
      engine: engine,
      where: sharedBudgetMode == SharedBudgetMode.mine ? null : onCard,
      settled: settled,
    );
  }

  /// Pagar ou reabrir uma fatura cria ou tira o "a receber" dos outros.
  Future<void> _refreshReceivables() async {
    final s = _lastShared;
    if (s != null) await applyShared(s);
  }

  /// Liga (ou desliga) os itens do banco do cartão do grupo às compras que
  /// os dependentes lançaram no grupo ([GroupCardReconcile]). Chamado
  /// também antes de enviar as compras do cartão ao grupo. Retorna se algo
  /// mudou.
  Future<bool> reconcileGroupCards(SharedState? s) async {
    if (s == null || s.userId.isEmpty) return false;
    final r = GroupCardReconcile.plan(
      connections: connections,
      // Compras minhas já no grupo: nunca são de um dependente.
      protectedTxIds: {
        for (final e in s.allExpenses)
          if (e.ownerId == s.userId && !e.isDeleted) ?e.sourceKey,
      },
      externals: externalTransactions,
      transactions: data.transactions,
      purchasesFor: (c) => groupPurchasesFor(c, s),
      categoryFor: (d, income) => ruleCategoryFor(
        d,
        income ? CategoryKind.income : CategoryKind.expense,
      ),
    );
    if (r.isEmpty) return false;
    await _commit([
      ...r.transactions.map(_putTx),
      for (final id in r.deletedTransactionIds)
        WriteOp.delete(Coll.transactions, id),
      for (final e in r.externals)
        WriteOp.put(Coll.externalTransactions, e.id, e.toJson()),
    ]);
    externalTransactions = await repo.loadExternalTransactions();
    notifyListeners();
    return true;
  }

  SharedState? _lastShared;

  /// Últimas despesas compartilhadas recebidas (nulo antes de chegarem).
  SharedState? get sharedState => _lastShared;

  static bool _sameShares(
    Map<String, (int, int)> a,
    Map<String, (int, int)> b,
  ) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  /// Conta das linhas das despesas compartilhadas (minha parte, a receber,
  /// reembolsos): a escolhida ou, sem escolha, a de "Outras despesas".
  Account? get sharedAccount =>
      _localAccounts
          .where((a) => a.id == data.settings.sharedAccountId)
          .firstOrNull ??
      otherAccount;

  SharedBudgetMode get sharedBudgetMode => data.settings.sharedBudgetMode;

  /// Muda a conta e o que entra no orçamento das despesas compartilhadas e
  /// realinha os lançamentos na hora.
  Future<void> setSharedBudget({
    required String accountId,
    required SharedBudgetMode mode,
  }) async {
    await repo.saveSettings(
      data.settings.copyWith(
        sharedAccountId: accountId,
        sharedBudgetMode: mode,
      ),
    );
    _set(await repo.load());
    final s = _lastShared;
    if (s != null) await applyShared(s);
    notifyListeners();
  }

  String _otherError(OtherEntry e) {
    if (e.description.trim().isEmpty) return 'Informe uma descrição';
    if (e.amount <= 0) return 'O valor deve ser maior que zero';
    for (final a in e.allocations) {
      if (a.value < 0) return 'Valores de divisão não podem ser negativos';
    }
    final pct = e.allocations
        .where((a) => a.mode == AllocMode.percent)
        .fold<num>(0, (s, a) => s + a.value);
    if (pct > 100.0001) return 'A soma dos percentuais passa de 100%';
    if (e.allocated > e.amount) return 'A divisão passa do valor total';
    return '';
  }

  /// Cria ou altera um lançamento, registrando o que mudou no histórico.
  /// Com [following], as mudanças valem também para os próximos lançamentos
  /// da mesma série (recorrência ou parcelamento).
  Future<OtherEntry> saveOtherEntry(
    OtherEntry e, {
    bool following = false,
  }) async {
    final err = _otherError(e);
    if (err.isNotEmpty) throw ArgumentError(err);
    final old = otherEntryById(e.id);
    final text = old == null ? 'Criado' : _otherChanges(old, e);
    var saved = e.copyWith(updatedAt: DateTime.now());
    if (text.isNotEmpty) saved = saved.withHistory(text);
    final changed = [saved];
    if (following && old != null && e.inSeries) {
      for (final x in _seriesAfter(e)) {
        final due = e.dueDate == null
            ? null
            : Dates.clampedDate(x.month.year, x.month.month, e.dueDate!.day);
        final next = x.copyWith(
          type: e.type,
          description: e.description,
          amount: e.amount,
          notes: e.notes,
          linked: e.linked,
          linkMineOnly: e.linkMineOnly,
          allocations: e.allocations,
          dueDate: due,
          accountId: e.accountId,
          cardId: e.cardId,
          categoryId: e.categoryId,
        );
        final t = _otherChanges(x, next);
        if (t.isEmpty) continue;
        changed.add(
          next.copyWith(updatedAt: DateTime.now()).withHistory('$t (série)'),
        );
      }
    }
    await _commitOther(changed);
    return saved;
  }

  /// Próximos lançamentos (não excluídos) da série de [e].
  List<OtherEntry> _seriesAfter(OtherEntry e) => [
    for (final x in otherEntries)
      if (x.seriesId == e.seriesId &&
          x.seriesIndex > e.seriesIndex &&
          !x.isDeleted)
        x,
  ];

  /// Cria uma série: recorrência (o mesmo valor a cada [intervalMonths]
  /// meses) ou parcelamento (o total de [first] dividido em [count]
  /// parcelas mensais, sem perder centavos; valores fixos por pessoa também
  /// são divididos).
  Future<List<OtherEntry>> createOtherSeries(
    OtherEntry first, {
    required OtherSeriesKind kind,
    required int count,
    int intervalMonths = 1,
  }) async {
    final err = _otherError(first);
    if (err.isNotEmpty) throw ArgumentError(err);
    if (count < 2 || count > 360) {
      throw ArgumentError('Informe de 2 a 360 lançamentos');
    }
    final installment = kind == OtherSeriesKind.installment;
    final step = installment ? 1 : intervalMonths.clamp(1, 120);
    final amounts = installment
        ? Money(first.amount).split(count).map((m) => m.cents).toList()
        : List.filled(count, first.amount);
    final fixedSplit = {
      for (final a in first.allocations)
        if (installment && a.mode == AllocMode.fixed)
          a.personId: Money(a.value.round()).split(count),
    };
    final seriesId = newId('ser_');
    final out = <OtherEntry>[];
    // Lançamento já existente que vira o 1º da série: mantém id, pagamentos
    // e histórico.
    final existing = otherEntryById(first.id);
    if (existing != null && existing.inSeries) {
      throw ArgumentError('Este lançamento já faz parte de uma série');
    }
    for (var i = 0; i < count; i++) {
      final m = first.month.add(i * step);
      final d = first.dueDate;
      if (i == 0 && existing != null) {
        final changes = _otherChanges(existing, first);
        out.add(
          first
              .copyWith(
                amount: amounts[0],
                allocations: [
                  for (final a in first.allocations)
                    fixedSplit.containsKey(a.personId)
                        ? Allocation(
                            a.personId,
                            a.mode,
                            fixedSplit[a.personId]![0].cents,
                          )
                        : a,
                ],
                seriesId: seriesId,
                seriesKind: kind,
                seriesIndex: 1,
                seriesCount: count,
                updatedAt: DateTime.now(),
              )
              .withHistory(
                [
                  if (changes.isNotEmpty) changes,
                  'Virou ${kind.label.toLowerCase()} (1 de $count)',
                ].join('. '),
              ),
        );
        continue;
      }
      out.add(
        OtherEntry(
          id: newId('oe_'),
          type: first.type,
          description: first.description,
          amount: amounts[i],
          month: m,
          dueDate: d == null ? null : Dates.clampedDate(m.year, m.month, d.day),
          notes: first.notes,
          linked: first.linked,
          settled: i == 0 && first.settled,
          allocations: [
            for (final a in first.allocations)
              fixedSplit.containsKey(a.personId)
                  ? Allocation(
                      a.personId,
                      a.mode,
                      fixedSplit[a.personId]![i].cents,
                    )
                  : a,
          ],
          seriesId: seriesId,
          seriesKind: kind,
          seriesIndex: i + 1,
          seriesCount: count,
          history: [
            HistoryEntry(
              DateTime.now(),
              'Criado (${kind.label.toLowerCase()}, ${i + 1} de $count)',
            ),
          ],
        ),
      );
    }
    await _commitOther(out);
    return out;
  }

  String _otherChanges(OtherEntry a, OtherEntry b) {
    final c = <String>[];
    if (a.description != b.description) {
      c.add('descrição "${a.description}" → "${b.description}"');
    }
    if (a.amount != b.amount) {
      c.add(
        'valor ${Money(a.amount).formatVisible()} → ${Money(b.amount).formatVisible()}',
      );
    }
    if (a.month != b.month) c.add('mês ${a.month.key} → ${b.month.key}');
    if (a.dueDate != b.dueDate) c.add('vencimento alterado');
    if (a.notes != b.notes) c.add('observações alteradas');
    if (a.cardId != b.cardId || a.accountId != b.accountId) {
      c.add('cartão/conta alterado');
    }
    if (a.categoryId != b.categoryId) c.add('categoria alterada');
    if (a.linkMineOnly != b.linkMineOnly) {
      c.add(
        b.linkMineOnly
            ? 'vinculado só pela minha parte'
            : 'vinculado pelo total',
      );
    }
    if (a.linked != b.linked) {
      c.add(b.linked ? 'vinculado ao orçamento' : 'desvinculado do orçamento');
    }
    if (a.settled != b.settled) {
      c.add(
        b.isIncome
            ? (b.settled ? 'marcado como recebido' : 'recebimento desfeito')
            : (b.settled ? 'marcado como pago' : 'pagamento desfeito'),
      );
    }
    String alloc(OtherEntry e) => [
      for (final x in e.allocations) '${x.personId}:${x.mode.name}:${x.value}',
    ].join(',');
    if (alloc(a) != alloc(b)) c.add('divisão entre pessoas alterada');
    return c.isEmpty ? '' : 'Alterado: ${c.join('; ')}';
  }

  /// Exclusão lógica: some do orçamento, mas mantém pagamentos e histórico.
  Future<void> deleteOtherEntry(OtherEntry e, {bool following = false}) =>
      _commitOther([
        for (final x in [e, if (following && e.inSeries) ..._seriesAfter(e)])
          x
              .copyWith(deletedAt: DateTime.now(), updatedAt: DateTime.now())
              .withHistory(x.id == e.id ? 'Excluído' : 'Excluído (série)'),
      ]);

  /// Grava vários lançamentos já alterados (ex.: troca de cartão/conta ou
  /// de categoria pelo "Mês a mês"), numa gravação só, com [note] no
  /// histórico de cada um.
  Future<void> updateOtherEntries(List<OtherEntry> list, String note) {
    final now = DateTime.now();
    final out = [
      for (final x in list) x.copyWith(updatedAt: now).withHistory(note),
    ];
    return out.isEmpty ? Future.value() : _commitOther(out);
  }

  /// Exclui vários lançamentos de uma vez (ex.: a linha inteira do "Mês a
  /// mês"), numa gravação só.
  Future<void> deleteOtherEntries(Iterable<OtherEntry> list) {
    final now = DateTime.now();
    final seen = <String>{};
    final out = [
      for (final x in list)
        if (!x.isDeleted && seen.add(x.id))
          x
              .copyWith(deletedAt: now, updatedAt: now)
              .withHistory(x.inSeries ? 'Excluído (série)' : 'Excluído'),
    ];
    return out.isEmpty ? Future.value() : _commitOther(out);
  }

  Future<void> restoreOtherEntry(OtherEntry e) => _commitOther([
    e
        .copyWith(deletedAt: null, updatedAt: DateTime.now())
        .withHistory('Restaurado'),
  ]);

  /// Inclui ou altera um pagamento (parcial ou total) de uma pessoa.
  Future<void> saveOtherPayment(OtherEntry e, OtherPayment p) async {
    if (p.amount <= 0) throw ArgumentError('O valor deve ser maior que zero');
    final exists = e.payments.any((x) => x.id == p.id);
    final name = personById(p.personId)?.name ?? 'pessoa';
    final text =
        '${exists ? 'Pagamento alterado' : 'Pagamento registrado'}: $name '
        '${Money(p.amount).formatVisible()} em ${Dates.format(p.date)} '
        '(${p.method})';
    await _commitOther([
      e
          .copyWith(
            payments: exists
                ? [for (final x in e.payments) x.id == p.id ? p : x]
                : [...e.payments, p],
            updatedAt: DateTime.now(),
          )
          .withHistory(text),
    ]);
  }

  Future<void> deleteOtherPayment(OtherEntry e, OtherPayment p) async {
    final name = personById(p.personId)?.name ?? 'pessoa';
    await _commitOther([
      e
          .copyWith(
            payments: e.payments.where((x) => x.id != p.id).toList(),
            updatedAt: DateTime.now(),
          )
          .withHistory(
            'Pagamento excluído: $name ${Money(p.amount).formatVisible()} em '
            '${Dates.format(p.date)}',
          ),
    ]);
  }

  /// Substitui o cadastro de pessoas. Nomes nos reembolsos são atualizados.
  Future<void> savePeople(List<Person> list) async {
    final ids = list.map((p) => p.id).toSet();
    final extra = <WriteOp>[
      for (final p in list) WriteOp.put(Coll.people, p.id, p.toJson()),
      for (final p in people)
        if (!ids.contains(p.id)) WriteOp.delete(Coll.people, p.id),
    ];
    people = List.of(list);
    await _commitOther(const [], extra: extra);
  }

  /// Muda a conta das linhas consolidadas e reembolsos.
  Future<void> setOtherAccount(String accountId) async {
    await repo.saveSettings(data.settings.copyWith(otherAccountId: accountId));
    _set(await repo.load());
    await _commitOther(const []);
    final shared = _lastShared;
    if (shared != null && data.settings.sharedAccountId == null) {
      await applyShared(shared);
    }
  }

  // ---------------------------------------------------------------------------
  // Open Finance

  Future<void> connectInstitution(OFInstitution inst) async {
    final consent = await openFinance.requestConsent(inst);
    final c = OpenFinanceConnection(
      id: newId('ofc_'),
      providerId: openFinance.id,
      institutionName: inst.name,
      consentStatus: consent.status,
      consentExpiresAt: consent.expiresAt,
    );
    await repo.write([
      WriteOp.put(Coll.openFinanceConnections, c.id, c.toJson()),
    ]);
    connections = await repo.loadConnections();
    notifyListeners();
  }

  /// Conecta pelo ID da conexão no provedor (ex.: Meu Pluggy): cada conta
  /// encontrada vira uma conexão do app. Devolve quantas contas são novas.
  Future<int> connectItem(String itemId) async {
    final item = await openFinance.linkItem(itemId);
    final known = connections
        .map((c) => c.providerAccountId)
        .whereType<String>()
        .toSet();
    final ops = <WriteOp>[
      for (final a in item.accounts)
        if (!known.contains(a.id))
          () {
            final c = OpenFinanceConnection(
              id: newId('ofc_'),
              providerId: openFinance.id,
              institutionName: a.label,
              consentStatus: ConsentStatus.active,
              consentExpiresAt: item.consentExpiresAt,
              providerItemId: item.id,
              providerAccountId: a.id,
            );
            return WriteOp.put(Coll.openFinanceConnections, c.id, c.toJson());
          }(),
    ];
    if (ops.isNotEmpty) {
      await repo.write(ops);
      connections = await repo.loadConnections();
      notifyListeners();
    }
    return ops.length;
  }

  Future<void> linkConnection(
    OpenFinanceConnection c, {
    String? accountId,
    String? cardId,
  }) async {
    final u = c.copyWith(linkedAccountId: accountId, linkedCardId: cardId);
    await repo.write([
      WriteOp.put(Coll.openFinanceConnections, u.id, u.toJson()),
    ]);
    connections = await repo.loadConnections();
    notifyListeners();
    // Recém-vinculada: já traz os lançamentos, sem esperar o próximo ciclo.
    if (!openFinance.isSandbox &&
        autoSyncOnLoad &&
        (accountId != null || cardId != null)) {
      unawaited(autoSync());
    }
  }

  // Sincronização automática ------------------------------------------------

  /// Situação de cada conexão no provedor (pelo ID do item).
  Map<String, OFItemStatus> itemStatuses = {};

  /// O servidor recebe os avisos do provedor e atualiza sozinho.
  bool autoSyncEnabled = false;

  /// Última vez que a sincronização automática rodou neste aparelho.
  DateTime? lastAutoSyncAt;
  bool autoSyncing = false;
  Timer? _autoSyncTimer;

  static const autoSyncInterval = Duration(minutes: 15);

  void _startAutoSync() {
    if (openFinance.isSandbox || !autoSyncOnLoad) return;
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer.periodic(autoSyncInterval, (_) => autoSync());
    unawaited(autoSync());
  }

  OFItemStatus? itemStatusOf(OpenFinanceConnection c) =>
      c.providerItemId == null ? null : itemStatuses[c.providerItemId];

  /// Traz o que o banco mandou desde a última leitura, para todas as contas
  /// conectadas, sem o usuário precisar tocar em nada. Falhas ficam
  /// registradas na conexão; nada é lançado duas vezes.
  Future<void> autoSync() async {
    if (autoSyncing || _disposed) return;
    final active = [
      for (final c in connections)
        if (c.consentStatus == ConsentStatus.active &&
            c.providerAccountId != null)
          c,
    ];
    if (active.isEmpty) return;
    autoSyncing = true;
    notifyListeners();
    try {
      try {
        autoSyncEnabled = await openFinance.autoSyncs();
        itemStatuses = {
          for (final s in await openFinance.itemStatuses()) s.id: s,
        };
      } catch (_) {
        // Sem conexão com o servidor: tenta de novo no próximo ciclo.
        return;
      }
      for (final c in active) {
        final fresh = connections.where((x) => x.id == c.id).firstOrNull;
        if (fresh == null || fresh.consentStatus != ConsentStatus.active) {
          continue;
        }
        try {
          await syncConnection(fresh);
        } catch (_) {
          // Registrado em lastError; as demais contas seguem.
        }
      }
      lastAutoSyncAt = DateTime.now();
    } finally {
      autoSyncing = false;
      notifyListeners();
    }
  }

  /// "Sincronizar agora": pede ao banco uma atualização e traz o que já
  /// chegou. Contas da mesma conexão são sincronizadas juntas.
  Future<BankSyncResult> syncNow(OpenFinanceConnection c) async {
    final item = c.providerItemId;
    if (item != null) {
      final st = await openFinance.syncNow(item);
      if (st != null) {
        itemStatuses = {...itemStatuses, item: st};
      }
    }
    BankSyncResult? total;
    for (final x in _sameItem(c).toList()) {
      final fresh = connections.where((y) => y.id == x.id).firstOrNull ?? x;
      if (fresh.consentStatus != ConsentStatus.active) continue;
      final r = await syncConnection(fresh);
      total = total == null ? r : _sum(total, r);
    }
    return total ??
        const BankSyncResult(
          externals: [],
          transactions: [],
          deletedTransactionIds: [],
          added: 0,
          matched: 0,
          imported: 0,
          scheduled: 0,
          confirmed: 0,
          removed: 0,
        );
  }

  static BankSyncResult _sum(BankSyncResult a, BankSyncResult b) =>
      BankSyncResult(
        externals: [...a.externals, ...b.externals],
        transactions: [...a.transactions, ...b.transactions],
        deletedTransactionIds: [
          ...a.deletedTransactionIds,
          ...b.deletedTransactionIds,
        ],
        added: a.added + b.added,
        matched: a.matched + b.matched,
        imported: a.imported + b.imported,
        scheduled: a.scheduled + b.scheduled,
        confirmed: a.confirmed + b.confirmed,
        removed: a.removed + b.removed,
      );

  /// Abre a renovação do consentimento: devolve o token da janela do
  /// provedor para a conexão [c].
  Future<String> renewConsentToken(OpenFinanceConnection c) {
    final item = c.providerItemId;
    if (item == null) throw StateError('Conexão sem item no provedor');
    return openFinance.renewToken(item);
  }

  /// Depois de renovar no banco: reativa as contas da conexão e sincroniza.
  Future<void> afterConsentRenewed(OpenFinanceConnection c) async {
    final ops = [
      for (final x in _sameItem(c))
        () {
          final u = x.copyWith(
            consentStatus: ConsentStatus.active,
            lastError: null,
          );
          return WriteOp.put(Coll.openFinanceConnections, u.id, u.toJson());
        }(),
    ];
    await repo.write(ops);
    connections = await repo.loadConnections();
    notifyListeners();
    await syncNow(connections.firstWhere((x) => x.id == c.id));
  }

  Future<void> setAutoImport(OpenFinanceConnection c, bool value) async {
    final u = c.copyWith(autoImport: value);
    await repo.write([
      WriteOp.put(Coll.openFinanceConnections, u.id, u.toJson()),
    ]);
    connections = await repo.loadConnections();
    notifyListeners();
  }

  /// Sincroniza a conexão: lê o que mudou no banco desde a última leitura
  /// e concilia ([BankSync]): itens já recebidos só se atualizam (previsto
  /// → confirmado), novos procuram par entre os lançamentos, agendados sem
  /// par entram na projeção como previstos. Repetir não duplica nada.
  Future<BankSyncResult> syncConnection(OpenFinanceConnection c) async {
    // Uma de cada vez por conta (automática e manual não se atropelam).
    final prev = _syncing[c.id];
    if (prev != null) {
      try {
        await prev;
      } catch (_) {}
      c = connections.where((x) => x.id == c.id).firstOrNull ?? c;
    }
    final job = _syncOnce(c);
    _syncing[c.id] = job;
    try {
      return await job;
    } finally {
      if (identical(_syncing[c.id], job)) _syncing.remove(c.id);
    }
  }

  final _syncing = <String, Future<BankSyncResult>>{};

  /// Compras que outros participantes (ex.: dependentes do cartão) já
  /// lançaram nos grupos em que o cartão de [c] é cartão do grupo. O banco
  /// do titular traz todas as compras do cartão; estas não entram de novo.
  List<GroupPurchase> groupPurchasesFor(
    OpenFinanceConnection c,
    SharedState? s,
  ) {
    final card = c.linkedCardId;
    if (card == null || s == null || s.userId.isEmpty) return const [];
    final chosen = data.settings.dependentShareCards[card];
    final extras = dependentShareCardIds(card, s);
    if (extras.isEmpty) return const [];
    return [
      for (final g in s.groups)
        if (sharedGroupCardIds(g.id).contains(card))
          for (final e in g.expenses)
            if (!e.isDeleted &&
                e.ownerId != s.userId &&
                (e.groupCardId == null
                    // Compra antiga, sem o cartão anotado: só quando não
                    // houve escolha (todos os cartões dos outros contam).
                    ? chosen == null && e.notes == 'Cartão do grupo'
                    : extras.contains(e.groupCardId)))
              GroupPurchase(
                expenseId: e.id,
                budgetTxId: 'sh_pr_${e.id}',
                groupName: g.name,
                total: Money(e.total),
                date: e.date,
                description: e.description,
              ),
    ];
  }

  /// Cartões do grupo de outros participantes nos grupos do meu cartão
  /// [cardId]: os candidatos a adicionais (dependentes) dele.
  List<ShareCard> dependentCardOptions(String cardId, SharedState? s) {
    if (s == null || s.userId.isEmpty) return const [];
    final seen = <String>{};
    return [
      for (final g in s.groups)
        // Grupos arquivados também: as partes deles seguem no orçamento.
        if (sharedGroupCardIds(g.id).contains(cardId))
          for (final k in g.cards)
            if (k.ownerId != s.userId && seen.add(k.id)) k,
    ];
  }

  /// Adicionais escolhidos do meu cartão [cardId]; sem escolha, todos os
  /// cartões dos outros participantes nos grupos dele.
  Set<String> dependentShareCardIds(String cardId, SharedState? s) {
    final chosen = data.settings.dependentShareCards[cardId];
    if (chosen != null) return chosen.toSet();
    return {for (final k in dependentCardOptions(cardId, s)) k.id};
  }

  /// Marca ([on]) ou desmarca o cartão do grupo [shareCardId] como adicional
  /// do meu cartão [cardId] e refaz a ligação com o banco.
  Future<void> setDependentShareCard(
    String cardId,
    String shareCardId,
    bool on,
  ) async {
    final s = _lastShared;
    final ids = dependentShareCardIds(cardId, s);
    on ? ids.add(shareCardId) : ids.remove(shareCardId);
    final st = data.settings;
    final u = st.copyWith(
      dependentShareCards: {
        ...st.dependentShareCards,
        cardId: ids.toList()..sort(),
      },
    );
    data = data.copyWith(settings: u);
    notifyListeners();
    await repo.saveSettings(u);
    await reconcileGroupCards(s);
  }

  Future<BankSyncResult> _syncOnce(OpenFinanceConnection c) async {
    if (c.consentStatus != ConsentStatus.active) {
      throw StateError('Consentimento não está ativo');
    }
    try {
      final changes = await openFinance.fetchChanges(
        c,
        cursor: c.syncCursor,
        // Sem cursor (sandbox / primeira vez): revisita alguns dias antes
        // da última sincronização; repetidos são ignorados.
        since: c.lastSyncAt?.subtract(const Duration(days: 10)),
      );
      var horizon = Dates.addDays(Dates.today(), BankSync.toleranceDays + 1);
      for (final f in changes.transactions) {
        final h = Dates.addDays(f.date, BankSync.toleranceDays + 1);
        if (h.isAfter(horizon)) horizon = h;
      }
      final plan = BankSync.plan(
        connection: c,
        fetched: changes.transactions,
        existing: externalTransactions,
        candidates: engine.transactionsUntil(horizon),
        categoryFor: (d, income) => ruleCategoryFor(
          d,
          income ? CategoryKind.income : CategoryKind.expense,
        ),
        groupPurchases: groupPurchasesFor(c, _lastShared),
      );
      final updated = c.copyWith(
        lastSyncAt: DateTime.now(),
        lastError: null,
        syncCursor: changes.cursor ?? c.syncCursor,
      );
      await _commit([
        ...plan.transactions.map(_putTx),
        for (final id in plan.deletedTransactionIds)
          WriteOp.delete(Coll.transactions, id),
        for (final e in plan.externals)
          WriteOp.put(Coll.externalTransactions, e.id, e.toJson()),
        WriteOp.put(Coll.openFinanceConnections, updated.id, updated.toJson()),
      ]);
      connections = await repo.loadConnections();
      externalTransactions = await repo.loadExternalTransactions();
      notifyListeners();
      try {
        await reconcileGroupCards(_lastShared);
      } catch (e) {
        // A sincronização já foi gravada; a ligação refaz na próxima vez.
        debugPrint('Cartão do grupo: $e');
      }
      return plan;
    } catch (e) {
      final failed = c.copyWith(lastError: _syncErrorText(e));
      await repo.write([
        WriteOp.put(Coll.openFinanceConnections, failed.id, failed.toJson()),
      ]);
      connections = await repo.loadConnections();
      notifyListeners();
      rethrow;
    }
  }

  static String _syncErrorText(Object e) {
    final s = e.toString();
    return s
        .replaceFirst(RegExp(r'^(Bad state|Exception|ApiException[^:]*): '), '')
        .trim();
  }

  /// Importa uma transação externa como lançamento manual.
  Future<void> importExternal(
    ExternalTransaction e,
    OpenFinanceConnection c, {
    String? categoryId,
  }) async {
    final isIncome = e.signedAmount.isPositive;
    String? accountId = c.linkedAccountId;
    final cardId = c.linkedCardId;
    if (accountId == null && cardId == null) {
      accountId = data.accounts.where((a) => a.active).firstOrNull?.id;
    }
    if (accountId == null && cardId == null) {
      throw StateError('Cadastre ou vincule uma conta antes de importar');
    }
    final tx = FinTransaction(
      // Mesmo ID em qualquer aparelho: importar duas vezes não duplica.
      id: BankSync.transactionDocId(e.externalId),
      type: isIncome ? TransactionType.income : TransactionType.expense,
      amount: e.signedAmount.abs(),
      description: e.description,
      categoryId:
          categoryId ??
          ruleCategoryFor(
            e.description,
            isIncome ? CategoryKind.income : CategoryKind.expense,
          ) ??
          (isIncome ? 'cat_other_income' : 'cat_other_expense'),
      date: e.date,
      accountId: cardId == null ? accountId : null,
      cardId: cardId,
      // Ainda agendado no banco: entra como previsto; vira concluído quando
      // o banco confirmar.
      status: e.providerPending
          ? TransactionStatus.planned
          : TransactionStatus.completed,
      externalId: e.externalId,
      notes: 'Importado via Open Finance (${c.institutionName})',
    );
    final u = e.copyWith(
      status: ExternalTxStatus.imported,
      matchedTransactionId: tx.id,
    );
    await _commit([
      _putTx(tx),
      WriteOp.put(Coll.externalTransactions, u.id, u.toJson()),
    ]);
    externalTransactions = await repo.loadExternalTransactions();
    notifyListeners();
  }

  /// Concilia manualmente com um lançamento existente.
  Future<void> reconcileExternal(
    ExternalTransaction e,
    FinTransaction target,
  ) async {
    final u = e.copyWith(
      status: ExternalTxStatus.matched,
      matchedTransactionId: target.id,
    );
    await _commit([
      _putTx(target.copyWith(externalId: e.externalId)),
      WriteOp.put(Coll.externalTransactions, u.id, u.toJson()),
    ]);
    externalTransactions = await repo.loadExternalTransactions();
    notifyListeners();
  }

  Future<void> ignoreExternal(ExternalTransaction e) async {
    final u = e.copyWith(status: ExternalTxStatus.ignored);
    await repo.write([
      WriteOp.put(Coll.externalTransactions, u.id, u.toJson()),
    ]);
    externalTransactions = await repo.loadExternalTransactions();
    notifyListeners();
  }

  /// Contas da mesma conexão (item) no provedor compartilham o
  /// consentimento: revogar uma revoga todas.
  Iterable<OpenFinanceConnection> _sameItem(OpenFinanceConnection c) =>
      c.providerItemId == null
      ? [c]
      : connections.where((x) => x.providerItemId == c.providerItemId);

  Future<void> revokeConnection(OpenFinanceConnection c) async {
    await openFinance.revokeConsent(c);
    await repo.write([
      for (final x in _sameItem(c))
        () {
          final u = x.copyWith(consentStatus: ConsentStatus.revoked);
          return WriteOp.put(Coll.openFinanceConnections, u.id, u.toJson());
        }(),
    ]);
    connections = await repo.loadConnections();
    notifyListeners();
  }

  Future<void> deleteConnection(OpenFinanceConnection c) async {
    // Última conta de um item: o servidor também esquece a conexão.
    if (c.providerItemId != null &&
        c.consentStatus == ConsentStatus.active &&
        _sameItem(c).length == 1) {
      await openFinance.revokeConsent(c);
    }
    await repo.write([
      WriteOp.delete(Coll.openFinanceConnections, c.id),
      for (final e in externalTransactions.where((e) => e.connectionId == c.id))
        WriteOp.delete(Coll.externalTransactions, e.id),
    ]);
    connections = await repo.loadConnections();
    externalTransactions = await repo.loadExternalTransactions();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Utilidades para formulários

  DateTime get today => engine.today;

  /// Lançamentos (e regras/parcelamentos) marcados com o dependente.
  int dependentUsage(String dependentId) =>
      data.transactions.where((t) => t.holderId == dependentId).length +
      data.recurringRules.where((r) => r.holderId == dependentId).length;

  List<Account> get activeAccounts =>
      data.accounts.where((a) => a.active).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  // ---------------------------------------------------------------------------
  // Escopo de conta (seletor no topo, ao lado do mês)

  /// Modo atual do seletor de contas.
  AccountScopeMode get scopeMode => _scopeMode;

  /// Contas marcadas no modo "Múltiplas" (só as que ainda existem).
  Set<String> get scopeSelection => {
    for (final id in _scopeAccounts)
      if (data.accountById.containsKey(id)) id,
  };

  /// Ids das contas no escopo atual, ou `null` quando são todas (sem filtro).
  Set<String>? get scopeAccountIds {
    switch (_scopeMode) {
      case AccountScopeMode.total:
        return null;
      case AccountScopeMode.joint:
        final ids = {
          for (final a in data.accounts)
            if (a.joint) a.id,
        };
        return ids.isEmpty ? null : ids;
      case AccountScopeMode.multiple:
        final ids = scopeSelection;
        return ids.isEmpty ? null : ids;
    }
  }

  bool get hasAccountScope => scopeAccountIds != null;

  /// Conta única do escopo (null quando são várias contas ou todas). Mantido
  /// para telas que destacam uma só conta.
  Account? get scopedAccount {
    final ids = scopeAccountIds;
    return (ids != null && ids.length == 1)
        ? data.accountById[ids.first]
        : null;
  }

  /// Compat: id da conta única do escopo (null nos demais casos).
  String? get accountScope => scopedAccount?.id;

  /// Dados vistos pelas telas de leitura: filtrados pelas contas do escopo, ou
  /// completos quando são todas as contas. Os formulários e as telas de
  /// cadastro continuam usando [data] (completo).
  FinanceData get viewData =>
      hasAccountScope ? (_scopedData ??= _buildScoped(scopeAccountIds!)) : data;

  /// Motor sobre [viewData]. Sem escopo, é o [engine] completo.
  FinancialEngine get viewEngine => hasAccountScope
      ? (_scopedEngine ??= FinancialEngine(viewData, today: engine.today))
      : engine;

  /// Compat: escolhe uma única conta no topo (null = todas). Usa o modo
  /// "Múltiplas" com uma conta só.
  void setAccountScope(String? id) {
    if (id != null && data.accountById.containsKey(id)) {
      _applyScope(AccountScopeMode.multiple, {id}, save: {'id': id});
    } else {
      _applyScope(AccountScopeMode.total, const {}, save: {'id': null});
    }
  }

  /// Escolhe o modo do seletor do topo e lembra entre sessões. Em
  /// "Múltiplas", [ids] são as contas escolhidas.
  void setAccountScopeMode(
    AccountScopeMode mode, {
    Set<String> ids = const {},
  }) {
    _applyScope(mode, ids);
  }

  void _applyScope(
    AccountScopeMode mode,
    Set<String> ids, {
    Map<String, Object?>? save,
  }) {
    final sel = {
      for (final id in ids)
        if (data.accountById.containsKey(id)) id,
    };
    var next = mode;
    if (next == AccountScopeMode.multiple && sel.isEmpty) {
      next = AccountScopeMode.total;
    }
    if (next == AccountScopeMode.joint && !data.accounts.any((a) => a.joint)) {
      next = AccountScopeMode.total;
    }
    final sameSel =
        sel.length == _scopeAccounts.length && sel.containsAll(_scopeAccounts);
    if (next == _scopeMode && (next != AccountScopeMode.multiple || sameSel)) {
      return;
    }
    _scopeMode = next;
    if (next == AccountScopeMode.multiple) {
      _scopeAccounts = sel;
    } else {
      _scopeAccounts = {};
    }
    _scopedData = null;
    _scopedEngine = null;
    saveGridFilter(
      'account-scope',
      save ??
          {
            'mode': next.name,
            if (next == AccountScopeMode.multiple) 'ids': sel.toList(),
          },
    );
    notifyListeners();
  }

  /// [FinanceData] só com as contas [ids]: seus lançamentos (inclusive as
  /// transferências que entram ou saem delas), recorrências, parcelamentos e
  /// pagamentos de fatura. Cartões e fechamentos manuais do mês (que valem
  /// para o total) ficam de fora da visão por conta.
  FinanceData _buildScoped(Set<String> ids) {
    bool inSet(String? id) => id != null && ids.contains(id);
    // Cartões cuja fatura é paga por uma conta do escopo entram junto: filtrar
    // por conta inclui as faturas (compras, parcelas, recorrências e pagamentos)
    // dos cartões vinculados a ela, igual à tela de Faturas. Sem isso, as telas
    // divergiam — a conta mostrava só o próprio caixa e sumia com as faturas.
    // (Compras no cartão não debitam a conta; o saldo da conta não muda.)
    final cards = [
      for (final c in data.cards)
        if (inSet(c.paymentAccountId)) c,
    ];
    final cardIds = {for (final c in cards) c.id};
    bool inCards(String? id) => id != null && cardIds.contains(id);
    return FinanceData(
      accounts: [
        for (final a in data.accounts)
          if (ids.contains(a.id)) a,
      ],
      cards: cards,
      categories: data.categories,
      projects: data.projects,
      transactions: data.transactions
          .where(
            (t) =>
                inSet(t.accountId) ||
                inSet(t.destinationAccountId) ||
                inCards(t.cardId),
          )
          .toList(),
      recurringRules: data.recurringRules
          .where((r) => inSet(r.accountId) || inCards(r.cardId))
          .toList(),
      installmentGroups: data.installmentGroups
          .where((g) => inSet(g.accountId) || inCards(g.cardId))
          .toList(),
      invoicePayments: data.invoicePayments
          .where((p) => inSet(p.accountId) || inCards(p.cardId))
          .toList(),
      settings: data.settings,
      monthClosings: const [],
    );
  }

  /// Contas ativas compartilhadas do casal ([Account.joint]).
  List<Account> get jointAccounts => [
    for (final a in activeAccounts)
      if (a.joint) a,
  ];

  /// Contas ativas só minhas.
  /// Contas do casal que ficam no servidor (aparecem nos dois orçamentos).
  List<Account> get serverJointAccounts => [
    for (final a in data.accounts)
      if (JointOverlay.isAccount(a.id)) a,
  ];

  /// Conta do casal (servidor) por id virtual.
  JointAccount? jointAccountOf(String? accountId) =>
      JointOverlay.isAccount(accountId)
      ? _lastShared?.jointAccount(JointOverlay.serverAccountId(accountId!))
      : null;

  /// Meu id de usuário no servidor (vazio sem conta na nuvem).
  String get sharedUserId => _lastShared?.userId ?? '';

  List<Account> get personalAccounts => [
    for (final a in activeAccounts)
      if (!a.joint) a,
  ];

  /// Saldo somado das contas do casal.
  Money get jointBalance =>
      jointAccounts.fold(Money.zero, (s, a) => s + engine.accountBalance(a.id));

  List<CreditCard> get activeCards =>
      data.cards.where((c) => c.active).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  /// Cartão inativo: some das listas e filtros (só aparece com a opção
  /// "Mostrar" de contas e cartões inativos). Sem cartão = falso.
  bool isInactiveCard(String? id) =>
      id != null && data.cardById[id]?.active == false;

  /// Conta inativa (ver [isInactiveCard]).
  bool isInactiveAccount(String? id) =>
      id != null && data.accountById[id]?.active == false;

  /// `a:<conta>`/`c:<cartão>` de um filtro "Conta ou cartão" é inativo.
  bool isInactiveLocation(String loc) => loc.startsWith('c:')
      ? isInactiveCard(loc.substring(2))
      : isInactiveAccount(loc.substring(2));

  List<Project> get activeProjects =>
      data.projects.where((p) => !p.archived).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  /// Fatura em que uma compra no cartão cairá (para exibir no formulário).
  String? invoiceHint(String? cardId, DateTime date) {
    final card = data.cardById[cardId];
    if (card == null) return null;
    final inv = BillingCycle.invoiceFor(card, date);
    return 'Fatura ${inv.shortLabel} · vence ${Dates.format(BillingCycle.dueDate(card, inv))}';
  }
}

const _keep = Object();

/// Por onde uma despesa é paga: uma conta ou um cartão (um dos dois).
@immutable
class PayMethod {
  final String? accountId;
  final String? cardId;
  const PayMethod.account(String id) : accountId = id, cardId = null;
  const PayMethod.card(String id) : accountId = null, cardId = id;

  /// Da origem de um lançamento; null quando não tem nenhum dos dois.
  static PayMethod? of(String? accountId, String? cardId) => cardId != null
      ? PayMethod.card(cardId)
      : accountId != null
      ? PayMethod.account(accountId)
      : null;

  bool get isCard => cardId != null;

  bool sameAs(String? accountId, String? cardId) => this.cardId != null
      ? this.cardId == cardId
      : this.accountId == accountId && cardId == null;

  @override
  bool operator ==(Object other) =>
      other is PayMethod &&
      other.accountId == accountId &&
      other.cardId == cardId;

  @override
  int get hashCode => Object.hash(accountId, cardId);

  @override
  String toString() => cardId != null ? 'card:$cardId' : 'account:$accountId';
}
