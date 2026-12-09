import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/billing_cycle.dart';
import 'package:financas_app/data/finance_repository.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/models/dashboard.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/month_closing.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/domain/models/simulation.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Repositório em memória para testar regras de negócio do controlador.
class MemoryRepo implements FinanceRepository {
  final stores = <Coll, Map<String, Map<String, Object?>>>{
    for (final c in Coll.values) c: {},
  };
  AppSettings settings = const AppSettings();

  List<T> _all<T>(Coll c, T Function(Map<String, Object?>) f) =>
      stores[c]!.values.map(f).toList();

  @override
  Future<FinanceData> load() async => FinanceData(
    accounts: _all(Coll.accounts, Account.fromJson),
    cards: _all(Coll.cards, CreditCard.fromJson),
    categories: _all(Coll.categories, FinCategory.fromJson),
    projects: _all(Coll.projects, Project.fromJson),
    transactions: _all(Coll.transactions, FinTransaction.fromJson),
    recurringRules: _all(Coll.recurringTransactions, RecurringRule.fromJson),
    installmentGroups: _all(Coll.installmentGroups, InstallmentGroup.fromJson),
    invoicePayments: _all(Coll.invoicePayments, InvoicePayment.fromJson),
    settings: settings,
    monthClosings: _all(Coll.monthClosings, MonthClosing.fromJson),
  );
  @override
  Future<List<OpenFinanceConnection>> loadConnections() async =>
      _all(Coll.openFinanceConnections, OpenFinanceConnection.fromJson);
  @override
  Future<List<ExternalTransaction>> loadExternalTransactions() async =>
      _all(Coll.externalTransactions, ExternalTransaction.fromJson);
  @override
  Future<List<Dashboard>> loadDashboards() async =>
      _all(Coll.dashboards, Dashboard.fromJson);
  @override
  Future<List<Simulation>> loadSimulations() async =>
      _all(Coll.simulations, Simulation.fromJson);
  @override
  Future<List<OtherEntry>> loadOtherEntries() async =>
      _all(Coll.otherEntries, OtherEntry.fromJson);
  @override
  Future<List<Person>> loadPeople() async => _all(Coll.people, Person.fromJson);
  @override
  Future<List<Map<String, Object?>>> loadRaw(Coll c) async => _all(c, (j) => j);
  @override
  Future<void> write(List<WriteOp> ops) async {
    for (final op in ops) {
      if (op.json == null) {
        stores[op.coll]!.remove(op.id);
      } else {
        stores[op.coll]![op.id] = op.json!;
      }
    }
  }

  @override
  Future<void> saveSettings(AppSettings s) async => settings = s;
  @override
  Future<void> close() async {}
  @override
  Future<void> destroy() async {}
}

void main() {
  late MemoryRepo repo;
  late FinanceController fc;
  final today = Dates.today();

  setUp(() async {
    repo = MemoryRepo();
    fc = FinanceController(repo);
    await fc.load();
    await fc.saveAccount(Account(id: 'a', name: 'Conta'));
  });

  test('editar regra "somente futuras" preserva histórico concluído', () async {
    final rule = RecurringRule(
      id: 'r',
      type: TransactionType.expense,
      amount: const Money(5590),
      description: 'Netflix',
      accountId: 'a',
      startDate: Dates.addMonths(today, -3),
    );
    await fc.createRule(rule);
    final past = Dates.addMonths(today, -2);
    await fc.saveTransaction(
      FinancialEngine.virtualOccurrence(
        rule,
        past,
      ).copyWith(status: TransactionStatus.completed),
    );

    await fc.updateRule(
      rule,
      rule.copyWith(amount: const Money(6590)),
      RuleEditScope.futureOnly,
    );

    final rules = fc.data.recurringRules;
    expect(rules.length, 2);
    final old = rules.firstWhere((r) => r.id == 'r');
    expect(old.endDate, today.subtract(const Duration(days: 1)));
    final completed = fc.data.transactions.single;
    expect(completed.amount, const Money(5590));
    expect(completed.recurringId, 'r');
    final next = fc.engine
        .transactionsUntil(Dates.addMonths(today, 2))
        .where((t) => t.isVirtual && !t.date.isBefore(today));
    expect(next.every((t) => t.amount == const Money(6590)), isTrue);
  });

  test('editar de novo a versão antiga não cria recorrências em paralelo',
      () async {
    final rule = RecurringRule(
      id: 'r',
      type: TransactionType.expense,
      amount: const Money(40200),
      description: 'Celesc',
      accountId: 'a',
      startDate: Dates.addMonths(today, -3),
    );
    await fc.createRule(rule);
    // A tela ainda segura a versão original (já substituída) e edita três
    // vezes, como aconteceu com a Celesc.
    for (final v in [41000, 42000, 43000]) {
      await fc.updateRule(
        rule,
        rule.copyWith(amount: Money(v)),
        RuleEditScope.futureOnly,
      );
    }
    bool open(RecurringRule r) =>
        r.endDate == null || !r.endDate!.isBefore(today);
    final active = fc.data.recurringRules.where(open).toList();
    expect(active.length, 1);
    expect(active.single.amount, const Money(43000));
    final old = fc.data.recurringRules.firstWhere((r) => r.id == 'r');
    expect(old.endDate, today.subtract(const Duration(days: 1)));
    final next = fc.engine
        .transactionsUntil(Dates.addMonths(today, 2))
        .where((t) => t.isVirtual && !t.date.isBefore(today));
    final months = next.map((t) => '${t.date.year}-${t.date.month}');
    expect(months.length, months.toSet().length); // uma por mês
  });

  test('editar recorrência já encerrada não a reabre', () async {
    final rule = RecurringRule(
      id: 'r',
      type: TransactionType.expense,
      amount: const Money(54500),
      description: 'Condomínio',
      accountId: 'a',
      startDate: Dates.addMonths(today, -4),
      endDate: Dates.addMonths(today, -1),
    );
    await fc.createRule(rule);
    await fc.updateRule(
      rule,
      rule.copyWith(amount: const Money(60000)),
      RuleEditScope.futureOnly,
    );
    expect(fc.data.recurringRules.length, 1);
    expect(fc.data.recurringRules.single.endDate, rule.endDate);
  });

  test('excluir regra mantém lançamentos concluídos', () async {
    final rule = RecurringRule(
      id: 'r',
      type: TransactionType.expense,
      amount: const Money(1000),
      description: 'Academia',
      accountId: 'a',
      startDate: Dates.addMonths(today, -2),
    );
    await fc.createRule(rule);
    final occ = fc.engine.transactionsUntil(today).where((t) => t.isVirtual);
    await fc.saveTransaction(
      occ.first.copyWith(status: TransactionStatus.completed),
    );
    await fc.saveTransaction(
      occ.last.copyWith(status: TransactionStatus.pending),
    );
    await fc.deleteRule(rule);
    expect(fc.data.recurringRules, isEmpty);
    expect(fc.data.transactions.length, 1);
    expect(fc.data.transactions.single.status, TransactionStatus.completed);
  });

  test('pausar e retomar recorrência', () async {
    final rule = RecurringRule(
      id: 'r',
      type: TransactionType.income,
      amount: const Money(100),
      description: 'Aluguel recebido',
      accountId: 'a',
      frequency: RecurrenceFrequency.weekly,
      startDate: today.subtract(const Duration(days: 30)),
    );
    await fc.createRule(rule);
    await fc.pauseRule(fc.data.ruleById['r']!);
    expect(fc.data.ruleById['r']!.isPaused, isTrue);
    final future = fc.engine
        .transactionsUntil(today.add(const Duration(days: 60)))
        .where((t) => t.isVirtual && !t.date.isBefore(today));
    expect(future, isEmpty);
    await fc.resumeRule(fc.data.ruleById['r']!);
    expect(fc.data.ruleById['r']!.isPaused, isFalse);
  });

  test('cancelar parcelas futuras preserva as já faturadas', () async {
    await fc.saveCard(
      CreditCard(id: 'c', name: 'Cartão', closingDay: 10, dueDay: 17),
    );
    final g = await fc.createInstallmentPurchase(
      InstallmentGroup(
        id: 'g',
        description: 'Laptop',
        totalAmount: const Money(360000),
        count: 12,
        purchaseDate: Dates.addMonths(today, -3),
        cardId: 'c',
      ),
    );
    final n = await fc.cancelFutureInstallments(g.id);
    final parts = fc.installmentsOf(g.id);
    final cancelled = parts
        .where((t) => t.status == TransactionStatus.cancelled)
        .length;
    expect(cancelled, n);
    expect(n, inInclusiveRange(7, 9));
    expect(parts.length, 12);
  });

  test('alternar status direto da lista atualiza os indicadores', () async {
    final t = FinTransaction(
      id: 'p',
      type: TransactionType.expense,
      amount: const Money(10000),
      description: 'Luz',
      date: today,
      accountId: 'a',
      status: TransactionStatus.pending,
    );
    await fc.saveTransaction(t);
    expect(fc.engine.accountBalance('a'), Money.zero);
    final pending = fc.toggleCompleted(t, true);
    // Otimista: já refletido antes de terminar a gravação.
    expect(fc.engine.accountBalance('a'), const Money(-10000));
    await pending;
    expect(fc.data.transactions.single.status, TransactionStatus.completed);
    expect(
      repo.stores[Coll.transactions]!['p']!['status'],
      TransactionStatus.completed.name,
    );
    await fc.toggleCompleted(fc.data.transactions.single, false);
    expect(fc.data.transactions.single.status, TransactionStatus.pending);
  });

  test('ocorrência prevista é materializada ao concluir', () async {
    final rule = RecurringRule(
      id: 'r',
      type: TransactionType.expense,
      amount: const Money(5000),
      description: 'Internet',
      accountId: 'a',
      startDate: today,
    );
    await fc.createRule(rule);
    final v = fc.engine.transactionsUntil(today).firstWhere((t) => t.isVirtual);
    await fc.toggleCompleted(v, true);
    final saved = fc.data.transactions.single;
    expect(saved.isVirtual, isFalse);
    expect(saved.recurringId, 'r');
    expect(saved.status, TransactionStatus.completed);
    expect(
      fc.engine.transactionsUntil(today).where((t) => t.isVirtual),
      isEmpty,
    );
  });

  test('painéis: padrão criado, duplicar, padrão e excluir', () async {
    expect(fc.dashboards.length, 1);
    final first = fc.defaultDashboard!;
    expect(first.charts, isNotEmpty);
    final copy = await fc.duplicateDashboard(first);
    expect(fc.dashboards.length, 2);
    expect(copy.charts.length, first.charts.length);
    expect(copy.charts.first.id, isNot(first.charts.first.id));
    await fc.setDefaultDashboard(copy);
    expect(fc.defaultDashboard!.id, copy.id);
    await fc.deleteDashboard(fc.dashboardById(copy.id)!);
    expect(fc.defaultDashboard!.id, first.id);
    expect(fc.defaultDashboard!.isDefault, isTrue);
    expect(() => fc.deleteDashboard(fc.defaultDashboard!), throwsStateError);
    final reloaded = await repo.loadDashboards();
    expect(reloaded.single.id, first.id);
  });

  test('validações de transação', () {
    FinTransaction t({
      String? acc,
      String? card,
      String? dest,
      TransactionType type = TransactionType.expense,
    }) => FinTransaction(
      id: 'x',
      type: type,
      amount: const Money(100),
      description: 'x',
      date: today,
      accountId: acc,
      cardId: card,
      destinationAccountId: dest,
    );
    expect(fc.validateTransaction(t()), isNotNull);
    expect(fc.validateTransaction(t(acc: 'a', card: 'c')), isNotNull);
    expect(fc.validateTransaction(t(acc: 'a')), isNull);
    expect(
      fc.validateTransaction(
        t(acc: 'a', dest: 'a', type: TransactionType.transfer),
      ),
      isNotNull,
    );
  });

  group('fatura: editar compra salva, parcelar e recorrência', () {
    late CreditCard card;
    setUp(() async {
      card = CreditCard(id: 'c', name: 'Cartão', closingDay: 10, dueDay: 17);
      await fc.saveCard(card);
    });

    FinTransaction purchase({int cents = 120000}) => FinTransaction(
      id: 'p',
      type: TransactionType.expense,
      amount: Money(cents),
      description: 'TV',
      date: today,
      cardId: 'c',
      status: TransactionStatus.pending,
    );

    test('parcelar compra à vista já salva', () async {
      await fc.saveTransaction(purchase(cents: 100001));
      await fc.convertToInstallments(
        fc.data.transactions.single,
        InstallmentGroup(
          id: 'g',
          description: 'TV',
          totalAmount: const Money(100001),
          count: 3,
          purchaseDate: today,
          cardId: 'c',
        ),
      );
      final parts = fc.installmentsOf('g');
      expect(parts.length, 3);
      // A 1ª parcela mantém o ID do lançamento original.
      expect(parts.first.id, 'p');
      expect(fc.data.transactions.where((t) => t.id == 'p').length, 1);
      expect(parts.map((t) => t.amount.cents).reduce((a, b) => a + b), 100001);
      final first = BillingCycle.invoiceFor(card, today);
      expect(parts.map((t) => BillingCycle.invoiceForTransaction(card, t)), [
        first,
        first.add(1),
        first.add(2),
      ]);
      expect(fc.engine.invoice(card, first).total, parts.first.amount);
    });

    test('alterar número de parcelas e voltar para à vista', () async {
      await fc.createInstallmentPurchase(
        InstallmentGroup(
          id: 'g',
          description: 'Sofá',
          totalAmount: const Money(60000),
          count: 3,
          purchaseDate: today,
          cardId: 'c',
        ),
        firstStatus: TransactionStatus.pending,
      );
      final ids = fc.installmentsOf('g').map((t) => t.id).toList();
      InstallmentGroup edited(int n, int cents) => InstallmentGroup(
        id: 'g',
        description: 'Sofá novo',
        totalAmount: Money(cents),
        count: n,
        purchaseDate: today,
        cardId: 'c',
      );

      await fc.updateInstallmentGroup(edited(6, 90000));
      var parts = fc.installmentsOf('g');
      expect(parts.length, 6);
      expect(parts.every((t) => t.amount.cents == 15000), isTrue);
      expect(parts.every((t) => t.installmentCount == 6), isTrue);
      expect(parts.every((t) => t.description == 'Sofá novo'), isTrue);
      expect(parts.take(3).map((t) => t.id), ids); // mantém as existentes
      expect(fc.data.groupById['g']!.count, 6);

      await fc.updateInstallmentGroup(edited(2, 90000));
      parts = fc.installmentsOf('g');
      expect(parts.length, 2);
      expect(fc.data.transactions.length, 2);

      await fc.updateInstallmentGroup(edited(1, 90000));
      expect(fc.data.groupById['g'], isNull);
      final single = fc.data.transactions.single;
      expect(single.isInstallment, isFalse);
      expect(single.amount.cents, 90000);
    });

    test('tornar recorrente não duplica a 1ª cobrança', () async {
      await fc.saveTransaction(
        purchase(cents: 3990).copyWith(description: 'Streaming'),
      );
      final t = fc.data.transactions.single;
      await fc.convertToRecurring(
        t,
        RecurringRule(
          id: 'r',
          type: TransactionType.expense,
          amount: const Money(3990),
          description: 'Streaming',
          cardId: 'c',
          startDate: today,
        ),
      );
      final first = BillingCycle.invoiceFor(card, today);
      final inv = fc.engine.invoice(card, first);
      expect(inv.transactions.length, 1);
      expect(inv.transactions.single.isVirtual, isFalse);
      expect(inv.transactions.single.recurringId, 'r');
      final next = fc.engine.invoice(card, first.add(1));
      expect(next.transactions.single.isVirtual, isTrue);
      expect(next.total.cents, 3990);
    });
  });
}
