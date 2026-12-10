import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/engine/other_entries_engine.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/engine/shared_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

ShareGroup _group(List<SharedExpense> expenses) => ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: ana,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
    ShareMember(userId: bia, name: 'Bia'),
  ],
  categories: const [
    ShareCategory(
      id: 'c-casa',
      name: 'Casa',
      percentages: {ana: 3000, bia: 7000},
    ),
  ],
  expenses: expenses,
);

SharedExpense _aluguel({
  String id = 'e1',
  String sourceKey = 'tx-aluguel',
  DateTime? date,
  List<SharePayment> payments = const [],
}) {
  final d = date ?? DateTime(2026, 12, 10);
  return SharedExpense(
    id: id,
    groupId: 'g1',
    ownerId: ana,
    categoryId: 'c-casa',
    categoryName: 'Casa',
    description: 'Aluguel',
    total: 100000,
    date: d,
    dueDate: d,
    source: 'account',
    sourceKey: sourceKey,
    allocations: const [
      ShareAllocation(ana, 3000, 30000),
      ShareAllocation(bia, 7000, 70000),
    ],
    payments: payments,
  );
}

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  final dec = YearMonth(2026, 12);

  Future<(FinanceController, SharedController, FakeSharedApi)> setup([
    FakeSharedApi Function(SharedState s) make = FakeSharedApi.new,
  ]) async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
    await fc.saveAccount(Account(id: 'casa', name: 'Conta casa'));
    await fc.saveTransaction(
      FinTransaction(
        id: 'tx-aluguel',
        type: TransactionType.expense,
        amount: const Money(100000),
        description: 'Aluguel',
        date: DateTime(2026, 12, 10),
        accountId: 'acc',
        status: TransactionStatus.pending,
      ),
    );
    final api = make(
      SharedState(
        userId: ana,
        groups: [
          _group([
            _aluguel(
              payments: [
                SharePayment(
                  id: 'p1',
                  userId: bia,
                  amount: 20000,
                  date: DateTime(2026, 12, 12),
                ),
              ],
            ),
          ]),
        ],
      ),
    );
    final sc = SharedController(api, fc);
    await sc.refresh();
    return (fc, sc, api);
  }

  test('padrão: total da despesa e parte dos outros a receber', () async {
    final (fc, sc, _) = await setup();
    expect(fc.sharedBudgetMode, SharedBudgetMode.total);
    expect(fc.sharedAccount?.id, 'acc');
    final t = fc.engine.monthTotals(ProjectionFilter.none, dec);
    // Despesa cheia; recebido 200 + a receber 500 da Bia.
    expect(t.expenses.cents, 100000);
    expect(t.income.cents, 70000);
    final ids = fc.data.transactions.map((t) => t.id).toSet();
    expect(ids, containsAll(['sh_rp_p1', 'sh_rr_e1_$bia']));
    sc.dispose();
  });

  test('só a minha parte: despesa conta 30%, sem a receber, reembolso só '
      'no saldo', () async {
    final (fc, sc, _) = await setup();
    await fc.setSharedBudget(accountId: 'casa', mode: SharedBudgetMode.mine);
    expect(fc.sharedAccount?.id, 'casa');
    expect(
      AppSettings.fromJson(fc.data.settings.toJson()).sharedBudgetMode,
      SharedBudgetMode.mine,
    );
    final t = fc.engine.monthTotals(ProjectionFilter.none, dec);
    expect(t.expenses.cents, 30000);
    expect(t.income.cents, 0);
    // O que a Bia já pagou entra na conta (saldo), com parte zero no
    // orçamento; nada "a receber".
    expect(
      fc.data.transactions
          .where((t) => t.id.startsWith('sh_'))
          .map((t) => t.id),
      ['sh_rp_p1'],
    );
    expect(fc.engine.accountBalance('casa').cents, 20000);
    // O lançamento de origem continua com o valor cheio (é o que saiu).
    final src = fc.data.transactions.firstWhere((t) => t.id == 'tx-aluguel');
    expect(src.amount.cents, 100000);

    // De volta ao total: a receber volta, na conta escolhida.
    await fc.setSharedBudget(accountId: 'casa', mode: SharedBudgetMode.total);
    final rr = fc.data.transactions.firstWhere((t) => t.id == 'sh_rr_e1_$bia');
    expect(rr.accountId, 'casa');
    expect(
      fc.engine.monthTotals(ProjectionFilter.none, dec).expenses.cents,
      100000,
    );
    sc.dispose();
  });

  test(
    'só a minha parte: reembolso recebido mexe no saldo, não no orçamento',
    () {
      final s = SharedState(
        userId: ana,
        groups: [
          _group([
            _aluguel(
              payments: [
                SharePayment(
                  id: 'p1',
                  userId: bia,
                  amount: 70000,
                  date: DateTime(2026, 12, 12),
                ),
              ],
            ),
          ]),
        ],
      );
      final txs = SharedBudgetSync.desired(
        state: s,
        categories: const [],
        accountId: 'casa',
        mode: SharedBudgetMode.mine,
      );
      // Recebido entra na conta; nada fica "a receber" no orçamento.
      expect(txs.map((t) => t.id), ['sh_rp_p1']);
      expect(txs.single.amount.cents, 70000);
      final shares = SharedBudgetSync.budgetShares(state: s, rules: const []);
      expect(shares[FinancialEngine.txKey('sh_rp_p1')], (0, 70000));
      expect(shares[FinancialEngine.txKey('tx-aluguel')], (30000, 100000));

      // Total, mas a despesa é do cartão do grupo: igual ao "só a minha parte".
      final card = SharedBudgetSync.desired(
        state: s,
        categories: const [],
        accountId: 'casa',
        partOnly: (e) => true,
      );
      expect(card.map((t) => t.id), ['sh_rp_p1']);
      expect(
        SharedBudgetSync.budgetShares(
          state: s,
          rules: const [],
          where: (e) => false,
        ),
        isEmpty,
      );
    },
  );

  test('fatura do grupo: baixa do que cada um deve nas compras', () async {
    final (fc, sc, api) = await setup(_PayApi.new);
    final tx = fc.data.transactions.firstWhere((t) => t.id == 'tx-aluguel');
    // A mesma compra duas vezes conta uma só; a Bia deve 700 − 200 pagos.
    final owed = sc.receivablesOf([tx, tx]);
    expect(owed.keys, [bia]);
    expect(owed[bia]!.single.$2, 50000);
    await sc.receiveMany(
      [for (final (e, v) in owed[bia]!) (e, bia, v)],
      date: DateTime(2026, 12, 20),
      note: 'Fatura CASA – dez/26',
    );
    expect((api as _PayApi).paid, ['e1 $bia 50000 Fatura CASA – dez/26']);
    sc.dispose();
  });

  test('participante: minha parte vai para a conta escolhida', () {
    final s = SharedState(
      userId: bia,
      groups: [
        _group([_aluguel()]),
      ],
    );
    for (final mode in SharedBudgetMode.values) {
      final txs = SharedBudgetSync.desired(
        state: s,
        categories: const [],
        accountId: 'casa',
        mode: mode,
      );
      expect(txs.map((t) => t.id), ['sh_pr_e1']);
      expect(txs.single.amount.cents, 70000);
      expect(txs.single.accountId, 'casa');
    }
  });

  test('recorrência compartilhada: todas as versões da regra usam a parte', () {
    final rules = [
      RecurringRule(
        id: 'r1',
        type: TransactionType.expense,
        amount: const Money(100000),
        description: 'Aluguel',
        accountId: 'acc',
        startDate: DateTime(2026, 1, 10),
        endDate: DateTime(2026, 11, 30),
      ),
      RecurringRule(
        id: 'r2',
        previousRuleId: 'r1',
        type: TransactionType.expense,
        amount: const Money(100000),
        description: 'Aluguel',
        accountId: 'acc',
        startDate: DateTime(2026, 12, 10),
      ),
    ];
    final s = SharedState(
      userId: ana,
      groups: [
        _group([_aluguel(sourceKey: 'r:r1:2026-12-10')]),
      ],
    );
    final shares = SharedBudgetSync.budgetShares(state: s, rules: rules);
    expect(
      shares[FinancialEngine.occurrenceKey('r2', DateTime(2026, 12, 10))],
      (30000, 100000),
    );
    final engine = FinancialEngine(
      FinanceData(
        accounts: [Account(id: 'acc', name: 'Conta')],
        recurringRules: rules,
      ),
      budgetShares: shares,
      today: DateTime(2026, 11, 30),
    );
    // Dezembro (compartilhado) conta só a parte; janeiro (fora do grupo)
    // continua cheio.
    expect(
      engine.monthTotals(ProjectionFilter.none, dec).expenses.cents,
      30000,
    );
    expect(
      engine
          .monthTotals(ProjectionFilter.none, YearMonth(2027, 1))
          .expenses
          .cents,
      100000,
    );
  });

  test('outra despesa vinculada só pela minha parte (Ivo 30% de 3.200)', () {
    const people = {
      'ivo': Person(id: 'ivo', name: 'Ivo', isMe: true),
      'elis': Person(id: 'elis', name: 'Elis'),
      'eder': Person(id: 'eder', name: 'Eder'),
    };
    OtherEntry apto({bool mine = false}) => OtherEntry(
      id: 'o1',
      type: TransactionType.expense,
      description: 'Apartamento',
      amount: 320000,
      month: YearMonth(2027, 1),
      linkMineOnly: mine,
      allocations: const [
        Allocation('elis', AllocMode.percent, 30),
        Allocation('eder', AllocMode.percent, 40),
        Allocation('ivo', AllocMode.percent, 30),
      ],
      payments: [
        OtherPayment(
          id: 'p1',
          personId: 'eder',
          amount: 128000,
          date: DateTime(2027, 1, 6),
        ),
      ],
    );
    final total = OtherSync.desired(
      entries: [apto()],
      people: people,
      accountId: 'acc',
    );
    expect(total.first.amount.cents, 320000);
    expect(total.where((t) => t.type == TransactionType.income), hasLength(1));

    final mine = apto(mine: true);
    expect(OtherEntry.fromJson(mine.toJson()).linkMineOnly, isTrue);
    final txs = OtherSync.desired(
      entries: [mine],
      people: people,
      accountId: 'acc',
    );
    expect(txs, hasLength(1));
    expect(txs.single.amount.cents, 96000);
  });
}

class _PayApi extends FakeSharedApi {
  _PayApi(super.current);
  final paid = <String>[];
  @override
  Future<void> addPayment(
    String expenseId, {
    required String userId,
    required int amount,
    required DateTime date,
    String note = '',
  }) async => paid.add('$expenseId $userId $amount $note');
}
