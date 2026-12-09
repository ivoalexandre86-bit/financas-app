import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/data/cloud/shared_api.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/engine/shared_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/shared/shared_expense_screen.dart';
import 'package:financas_app/ui/screens/shared/shared_screen.dart';
import 'package:financas_app/ui/screens/shared/shared_widgets.dart';
import 'package:financas_app/ui/screens/simulations/other_entries.dart';
import 'package:financas_app/ui/screens/simulations/other_shared.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

const ana = 'u-ana', bia = 'u-bia', caio = 'u-caio';

ShareGroup _group({
  List<SharedExpense> expenses = const [],
  List<ShareRecurrence> recurrences = const [],
  ShareRole role = ShareRole.owner,
}) => ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: ana,
  myRole: role,
  members: const [
    ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
    ShareMember(userId: bia, name: 'Bia'),
  ],
  categories: const [
    ShareCategory(
      id: 'c-luz',
      name: 'Luz e água',
      percentages: {ana: 6000, bia: 4000},
    ),
    ShareCategory(
      id: 'c-outras',
      name: 'Outras despesas',
      percentages: {ana: 5000, bia: 5000},
    ),
  ],
  recurrences: recurrences,
  expenses: expenses,
);

SharedExpense _luz({
  List<SharePayment> payments = const [],
  DateTime? deletedAt,
  String? sourceKey = 'tx-luz',
}) => SharedExpense(
  id: 'e1',
  groupId: 'g1',
  ownerId: ana,
  categoryId: 'c-luz',
  categoryName: 'Luz e água',
  description: 'Conta de luz',
  total: 30000,
  date: DateTime(2026, 10, 10),
  dueDate: DateTime(2026, 10, 15),
  source: 'account',
  sourceKey: sourceKey,
  allocations: const [
    ShareAllocation(ana, 6000, 18000),
    ShareAllocation(bia, 4000, 12000),
  ],
  payments: payments,
  deletedAt: deletedAt,
);

/// API falsa: guarda o estado e registra as chamadas.
class FakeSharedApi implements SharedApi {
  SharedState current;
  final calls = <String>[];
  final bodies = <Map<String, Object?>>[];
  FakeSharedApi(this.current);

  @override
  Future<SharedState> state() async => current;
  @override
  Future<String> upsertExpense(Map<String, Object?> body) async {
    calls.add('upsert ${body['sourceKey']}');
    bodies.add(body);
    return 'new';
  }

  @override
  Future<void> deleteExpense(String id) async => calls.add('delete $id');
  @override
  Future<String> createRecurrence(Map<String, Object?> body) async {
    calls.add('recurrence ${body['sourceRuleId']}');
    bodies.add(body);
    return 'r1';
  }

  @override
  dynamic noSuchMethod(Invocation i) => Future.value();
}

/// Servidor recusando o 2º grupo do plano Grátis (402).
class _LimitedSharedApi extends FakeSharedApi {
  _LimitedSharedApi(super.current);
  @override
  Future<String> createGroup(
    String name,
    GroupKind kind, {
    List<String>? categories,
  }) async => throw const AuthException(
    'O plano Grátis tem 1 grupo de despesas compartilhadas. Assine o Básico para criar mais.',
  );
}

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  group('ShareMath', () {
    test('divide sem perder centavos (igual ao servidor)', () {
      final a = ShareMath.allocate(30000, {ana: 6000, bia: 4000});
      expect(a.map((x) => x.amount), [18000, 12000]);
      final t = ShareMath.allocate(10000, {ana: 3334, bia: 3333, caio: 3333});
      expect(t.map((x) => x.amount), [3334, 3333, 3333]);
      final odd = ShareMath.allocate(101, {ana: 5000, bia: 5000});
      expect(odd.map((x) => x.amount), [51, 50]);
    });

    test('convidado entra na divisão; ex-participante não', () {
      const g = ShareGroup(
        id: 'g',
        name: 'Casa',
        ownerId: ana,
        members: [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
          ShareMember(userId: bia, name: 'Bia', status: 'invited'),
          ShareMember(userId: caio, name: 'Caio', status: 'left'),
        ],
      );
      expect(g.splitIds, [ana, bia]);
      expect(g.splitLabel(bia), 'Bia (convidado)');
      expect(
        ShareMath.checkPercentages({ana: 5000, bia: 5000}, g.splitIds),
        isNull,
      );
      expect(
        ShareMath.checkPercentages({ana: 5000, caio: 5000}, g.splitIds),
        isNotNull,
      );
    });

    test('valida 100% e participantes do grupo', () {
      expect(
        ShareMath.checkPercentages({ana: 6000, bia: 3000}, [ana, bia]),
        contains('100%'),
      );
      expect(
        ShareMath.checkPercentages({ana: 6000, caio: 4000}, [ana, bia]),
        contains('participantes do grupo'),
      );
      expect(
        ShareMath.checkPercentages({ana: 6000, bia: 4000}, [ana, bia]),
        isNull,
      );
      expect(
        ShareMath.equal([ana, bia, caio]).values.reduce((a, b) => a + b),
        fullBp,
      );
      expect(parseBp('33,33'), 3333);
      expect(parseBp('abc'), isNull);
      expect(bpLabel(3333), '33,33%');
    });
  });

  group('Orçamento de cada participante', () {
    final cats = [
      FinCategory(id: 'luz', name: 'Luz e Agua', kind: CategoryKind.expense),
    ];

    test('participante recebe só a parte dele; pagamento parcial divide', () {
      final s = SharedState(
        userId: bia,
        groups: [
          _group(
            role: ShareRole.member,
            expenses: [
              _luz(
                payments: [
                  SharePayment(
                    id: 'p1',
                    userId: bia,
                    amount: 5000,
                    date: DateTime(2026, 10, 20),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final txs = SharedBudgetSync.desired(
        state: s,
        categories: cats,
        accountId: 'acc',
      );
      expect(txs.map((t) => t.id), ['sh_pp_p1', 'sh_pr_e1']);
      final paid = txs.first, open = txs.last;
      expect(paid.amount.cents, 5000);
      expect(paid.status, TransactionStatus.completed);
      expect(open.amount.cents, 7000);
      expect(open.type, TransactionType.expense);
      expect(open.date, DateTime(2026, 10, 15));
      // Categoria pelo nome, ignorando acento e maiúsculas.
      expect(open.categoryId, 'luz');
      // Nunca o valor total (não duplica a despesa original).
      expect(txs.fold(0, (a, t) => a + t.amount.cents), 12000);
    });

    test('quem pagou recebe reembolsos (recebido e a receber)', () {
      final s = SharedState(
        userId: ana,
        groups: [
          _group(
            expenses: [
              _luz(
                payments: [
                  SharePayment(
                    id: 'p1',
                    userId: bia,
                    amount: 2000,
                    date: DateTime(2026, 10, 20),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final txs = SharedBudgetSync.desired(
        state: s,
        categories: const [],
        accountId: 'acc',
      );
      expect(txs.map((t) => t.id), ['sh_rp_p1', 'sh_rr_e1_$bia']);
      expect(txs.every((t) => t.type == TransactionType.income), isTrue);
      expect(txs.last.amount.cents, 10000);
      expect(txs.last.status, TransactionStatus.planned);
    });

    test('despesa excluída mantém só o que já foi pago', () {
      final s = SharedState(
        userId: bia,
        groups: [
          _group(
            expenses: [
              _luz(
                deletedAt: DateTime(2026, 10, 21),
                payments: [
                  SharePayment(
                    id: 'p1',
                    userId: bia,
                    amount: 5000,
                    date: DateTime(2026, 10, 20),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final txs = SharedBudgetSync.desired(
        state: s,
        categories: const [],
        accountId: 'acc',
      );
      expect(txs.map((t) => t.id), ['sh_pp_p1']);
    });

    test('ao sair do grupo, pendentes saem e pagos ficam', () {
      final existing = [
        FinTransaction(
          id: 'sh_pr_e1',
          type: TransactionType.expense,
          amount: const Money(100),
          description: 'x',
          date: DateTime(2026, 10, 1),
          accountId: 'acc',
          status: TransactionStatus.pending,
        ),
        FinTransaction(
          id: 'sh_pp_p1',
          type: TransactionType.expense,
          amount: const Money(100),
          description: 'x',
          date: DateTime(2026, 10, 1),
          accountId: 'acc',
          status: TransactionStatus.completed,
        ),
        FinTransaction(
          id: 'normal',
          type: TransactionType.expense,
          amount: const Money(100),
          description: 'x',
          date: DateTime(2026, 10, 1),
          accountId: 'acc',
        ),
      ];
      final (puts, deletes) = SharedBudgetSync.diff(
        existing: existing,
        desired: const [],
      );
      expect(puts, isEmpty);
      expect(deletes, ['sh_pr_e1']);
    });
  });

  group('Mudanças no orçamento de quem compartilhou', () {
    FinanceData data({
      List<FinTransaction> txs = const [],
      List<RecurringRule> rules = const [],
    }) => FinanceData(
      accounts: [Account(id: 'acc', name: 'Conta')],
      transactions: txs,
      recurringRules: rules,
    );
    final luzTx = FinTransaction(
      id: 'tx-luz',
      type: TransactionType.expense,
      amount: const Money(30000),
      description: 'Conta de luz',
      date: DateTime(2026, 10, 10),
      dueDate: DateTime(2026, 10, 15),
      accountId: 'acc',
    );

    test('sem mudança, nada a enviar; valor editado e exclusão sobem', () {
      final s = SharedState(
        userId: ana,
        groups: [
          _group(expenses: [_luz()]),
        ],
      );
      var engine = FinancialEngine(
        data(txs: [luzTx]),
        today: DateTime(2026, 10, 11),
      );
      var (ups, dels) = OwnerReconcile.plan(state: s, engine: engine);
      expect(ups, isEmpty);
      expect(dels, isEmpty);

      final edited = FinTransaction.fromJson({
        ...luzTx.toJson(),
        'amount': 32000,
      });
      engine = FinancialEngine(
        data(txs: [edited]),
        today: DateTime(2026, 10, 11),
      );
      (ups, dels) = OwnerReconcile.plan(state: s, engine: engine);
      expect(ups.single.total, 32000);
      expect(ups.single.sourceKey, 'tx-luz');

      engine = FinancialEngine(data(), today: DateTime(2026, 10, 11));
      (ups, dels) = OwnerReconcile.plan(state: s, engine: engine);
      expect(dels, ['e1']);
    });

    test('recorrência compartilhada gera as ocorrências do horizonte', () {
      final rule = RecurringRule(
        id: 'rule-net',
        type: TransactionType.expense,
        amount: const Money(12000),
        description: 'Internet',
        accountId: 'acc',
        frequency: RecurrenceFrequency.monthly,
        startDate: DateTime(2026, 1, 5),
      );
      final rec = ShareRecurrence(
        id: 'r1',
        ownerId: ana,
        sourceRuleId: 'rule-net',
        categoryId: 'c-outras',
        description: 'Internet',
        createdAt: DateTime(2026, 10, 1),
      );
      final s = SharedState(
        userId: ana,
        groups: [
          _group(recurrences: [rec]),
        ],
      );
      final engine = FinancialEngine(
        data(rules: [rule]),
        today: DateTime(2026, 10, 11),
      );
      final (ups, _) = OwnerReconcile.plan(state: s, engine: engine);
      // Out/2026 até Out/2027 (13 ocorrências), nenhuma antes de compartilhar.
      expect(ups.length, 13);
      expect(ups.first.sourceKey, 'r:rule-net:2026-10-05');
      expect(ups.first.recurrenceId, 'r1');
      expect(ups.first.source, 'recurring');

      // Pausada: nada novo.
      final paused = SharedState(
        userId: ana,
        groups: [
          _group(
            recurrences: [
              ShareRecurrence(
                id: 'r1',
                ownerId: ana,
                sourceRuleId: 'rule-net',
                description: 'Internet',
                paused: true,
                createdAt: DateTime(2026, 10, 1),
              ),
            ],
          ),
        ],
      );
      expect(OwnerReconcile.plan(state: paused, engine: engine).$1, isEmpty);

      // Ocorrência excluída do grupo ("só esta"): não volta.
      final skipped = SharedState(
        userId: ana,
        groups: [
          _group(
            recurrences: [
              ShareRecurrence(
                id: 'r1',
                ownerId: ana,
                sourceRuleId: 'rule-net',
                description: 'Internet',
                createdAt: DateTime(2026, 10, 1),
                skippedKeys: const {'r:rule-net:2026-11-05'},
              ),
            ],
          ),
        ],
      );
      final (ups2, _) = OwnerReconcile.plan(state: skipped, engine: engine);
      expect(ups2.length, 12);
      expect(
        ups2.map((u) => u.sourceKey),
        isNot(contains('r:rule-net:2026-11-05')),
      );
      expect(
        ShareRecurrence.fromJson({
          'id': 'r1',
          'ownerId': ana,
          'skippedKeys': ['r:x:2026-01-05'],
        }).skippedKeys,
        {'r:x:2026-01-05'},
      );
    });

    test('avulsa que virou recorrente não duplica a 1ª ocorrência', () {
      final rule = RecurringRule(
        id: 'rule-luz',
        type: TransactionType.expense,
        amount: const Money(30000),
        description: 'Conta de luz',
        accountId: 'acc',
        frequency: RecurrenceFrequency.monthly,
        startDate: DateTime(2026, 10, 10),
        dueOffsetDays: 5,
      );
      final converted = luzTx.copyWith(
        recurringId: 'rule-luz',
        occurrenceDate: DateTime(2026, 10, 10),
      );
      final s = SharedState(
        userId: ana,
        groups: [
          _group(
            expenses: [_luz()],
            recurrences: [
              ShareRecurrence(
                id: 'r1',
                ownerId: ana,
                sourceRuleId: 'rule-luz',
                categoryId: 'c-luz',
                description: 'Conta de luz',
                createdAt: DateTime(2026, 10, 11),
              ),
            ],
          ),
        ],
      );
      final engine = FinancialEngine(
        data(txs: [converted], rules: [rule]),
        today: DateTime(2026, 10, 11),
      );
      final (ups, dels) = OwnerReconcile.plan(state: s, engine: engine);
      expect(dels, isEmpty);
      final keys = ups.map((u) => u.sourceKey).toList();
      expect(keys, isNot(contains('r:rule-luz:2026-10-10')));
      expect(keys, isNot(contains('tx-luz')));
      expect(keys.first, 'r:rule-luz:2026-11-10');
      expect(ups.every((u) => u.recurrenceId == 'r1'), isTrue);
    });

    test('participante comum não envia nada', () {
      final s = SharedState(
        userId: ana,
        groups: [
          _group(role: ShareRole.member, expenses: [_luz()]),
        ],
      );
      final engine = FinancialEngine(data(), today: DateTime(2026, 10, 11));
      final (ups, dels) = OwnerReconcile.plan(state: s, engine: engine);
      expect(ups, isEmpty);
      expect(dels, isEmpty);
    });
  });

  group('Relatórios e simulação', () {
    test('totais por pessoa, filtro por situação e saldo entre pares', () {
      final e = _luz(
        payments: [
          SharePayment(
            id: 'p1',
            userId: bia,
            amount: 2000,
            date: DateTime(2026, 10, 20),
          ),
        ],
      );
      final s = SharedState(
        userId: ana,
        groups: [
          _group(expenses: [e]),
        ],
      );
      final t = SharedReport.totals([e]);
      expect(t.total, 30000);
      expect(t.user(ana).owed, 18000);
      expect(t.user(ana).paid, 18000);
      expect(t.user(ana).fronted, 30000);
      expect(t.user(bia).outstanding, 10000);
      expect(e.status, PayStatus.partial);
      expect(SharedReport.owedBetween([e], bia, ana), 10000);
      expect(
        SharedReport.filter(s, const SharedFilter(status: PayStatus.paid)),
        isEmpty,
      );
      expect(
        SharedReport.filter(
          s,
          const SharedFilter(participantId: ana, status: PayStatus.paid),
        ),
        hasLength(1),
      );
    });

    test('simulação muda percentuais sem tocar nos dados reais', () {
      final g = _group(expenses: [_luz()]);
      final base = SharedScenario.of(g);
      final sim = SharedScenario(
        percentages: {
          ...base.percentages,
          'c-luz': {ana: 5000, bia: 5000},
        },
        participants: base.participants,
        extra: const [SimSharedItem('Faxina', 'c-outras', 40000)],
      );
      final r = SharedSimulation.run(
        g,
        sim,
        from: YearMonth(2026, 10),
        months: 2,
      );
      expect(r[0].current[bia], 12000);
      expect(r[0].sim[bia], 15000 + 20000);
      expect(r[1].sim[bia], 20000);
      expect(r[0].simTotal, 70000);
      // Dados reais intactos.
      expect(g.expenses.first.allocationOf(bia)!.amount, 12000);

      // Pessoa hipotética entrando com 1/3 em tudo.
      final three = SharedScenario(
        percentages: {
          'c-luz': {ana: 3334, bia: 3333, 'sim:1': 3333},
          'c-outras': {ana: 3334, bia: 3333, 'sim:1': 3333},
        },
        participants: [ana, bia, 'sim:1'],
      );
      expect(three.error(g), isNull);
      final r3 = SharedSimulation.run(
        g,
        three,
        from: YearMonth(2026, 10),
        months: 1,
      );
      expect(r3[0].sim['sim:1'], 9999);
    });
  });

  group('SharedController', () {
    Future<(FinanceController, SharedController, FakeSharedApi)> setup(
      SharedState s,
    ) async {
      final fc = FinanceController(MemoryRepo());
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      final api = FakeSharedApi(s);
      final sc = SharedController(api, fc);
      await sc.refresh();
      return (fc, sc, api);
    }

    test('refresh grava a parte da participante no orçamento dela', () async {
      final (fc, sc, _) = await setup(
        SharedState(
          userId: bia,
          groups: [
            _group(role: ShareRole.member, expenses: [_luz()]),
          ],
        ),
      );
      final mine = fc.data.transactions
          .where((t) => t.id.startsWith('sh_'))
          .toList();
      expect(mine.single.amount.cents, 12000);
      expect(
        fc.data.categories.any(
          (c) => c.id == SharedBudgetSync.sharedCategoryId,
        ),
        isTrue,
      );
      // Idempotente: um novo refresh não duplica.
      await sc.refresh();
      expect(
        fc.data.transactions.where((t) => t.id.startsWith('sh_')),
        hasLength(1),
      );
      sc.dispose();
    });

    test(
      'marcar a minha parte como paga no orçamento registra o pagamento',
      () async {
        final (fc, sc, api) = await setup(
          SharedState(
            userId: bia,
            groups: [
              _group(role: ShareRole.member, expenses: [_luz()]),
            ],
          ),
        );
        final open = fc.data.transactions.firstWhere((t) => t.id == 'sh_pr_e1');
        expect(sc.paidInBudget(), isEmpty);
        await fc.toggleCompleted(open, true);
        final p = sc.paidInBudget().single;
        expect(p.userId, bia);
        expect(p.amount, 12000);
        expect(p.expense.id, 'e1');
        sc.dispose();
      },
    );

    test(
      'compartilhar compra no cartão usa a data de pagamento da fatura',
      () async {
        final (fc, sc, api) = await setup(
          SharedState(userId: ana, groups: [_group()]),
        );
        await fc.saveCard(
          CreditCard(
            id: 'card',
            name: 'C6',
            closingDay: 5,
            dueDay: 12,
            paymentAccountId: 'acc',
          ),
        );
        final t = FinTransaction(
          id: 'tx-mercado',
          type: TransactionType.expense,
          amount: const Money(50000),
          description: 'Mercado',
          date: DateTime(2026, 10, 10),
          cardId: 'card',
          categoryId: 'cat-food',
        );
        await fc.saveTransaction(t);
        final g = sc.groups.single;
        await sc.shareTransaction(t, group: g, category: g.categories.last);
        final body = api.bodies.single;
        expect(body['source'], 'card');
        expect(body['total'], 50000);
        expect(body['dueDate'], '2026-11-12');
        expect(body['categoryId'], 'c-outras');
        expect(body['budgetCategoryId'], 'cat-food');
        expect(body.containsKey('override'), isFalse);
        expect(
          () => sc.shareTransaction(
            t,
            group: g,
            category: g.categories.last,
            override: {ana: 9000},
          ),
          throwsArgumentError,
        );
        sc.dispose();
      },
    );
  });

  test('Mês a mês: origem e ocorrências da recorrência numa linha só; '
      'parcelas também', () {
    SharedExpense x(
      String id,
      String desc,
      int total,
      DateTime d, {
      String? rec,
    }) => SharedExpense(
      id: id,
      groupId: 'g1',
      ownerId: ana,
      categoryName: 'Outras despesas',
      description: desc,
      total: total,
      date: d,
      recurrenceId: rec,
    );
    final g = _group(
      expenses: [
        x('net0', 'Internet', 12800, DateTime(2026, 12, 5)),
        x('net1', 'Internet', 12800, DateTime(2027, 1, 5), rec: 'r-net'),
        x('net2', 'Internet', 12800, DateTime(2027, 2, 5), rec: 'r-net'),
        x('tv1', 'TV', 33334, DateTime(2026, 12, 1)),
        x('tv2', 'TV', 33333, DateTime(2027, 1, 1)),
        x('m1', 'Mercado', 5000, DateTime(2026, 12, 1)),
        x('m2', 'Mercado', 9000, DateTime(2027, 1, 1)),
      ],
    );
    final s = seriesOf(g);
    expect(s['net0'], ('shr:r-net', 'Recorrente'));
    expect(s['net2'], ('shr:r-net', 'Recorrente'));
    expect(s['tv1']?.$1, s['tv2']?.$1);
    expect(s['tv1']?.$2, 'Parcelada');
    expect(s.containsKey('m1'), isFalse);
    final (entries, extras) = OtherExtras.fromShared(
      SharedState(userId: ana, groups: [g]),
    );
    final keys = {for (final e in entries) extras.rowKeyOf(e)};
    expect(keys.length, 4); // Internet, TV, Mercado ×2
  });

  group('Compartilhada que vira recorrente ou parcelada', () {
    final luzTx = FinTransaction(
      id: 'tx-luz',
      type: TransactionType.expense,
      amount: const Money(30000),
      description: 'Conta de luz',
      date: DateTime(2026, 10, 10),
      dueDate: DateTime(2026, 10, 15),
      accountId: 'acc',
      status: TransactionStatus.pending,
    );

    Future<(FinanceController, SharedController, FakeSharedApi)> setup({
      bool overridden = false,
    }) async {
      final fc = FinanceController(MemoryRepo());
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      await fc.saveTransaction(luzTx);
      final e = overridden
          ? SharedExpense(
              id: 'e1',
              groupId: 'g1',
              ownerId: ana,
              categoryId: 'c-luz',
              categoryName: 'Luz e água',
              description: 'Conta de luz',
              total: 30000,
              date: DateTime(2026, 10, 10),
              sourceKey: 'tx-luz',
              overridden: true,
              allocations: const [
                ShareAllocation(ana, 7000, 21000),
                ShareAllocation(bia, 3000, 9000),
              ],
            )
          : _luz();
      final api = FakeSharedApi(
        SharedState(
          userId: ana,
          groups: [
            _group(expenses: [e]),
          ],
        ),
      );
      final sc = SharedController(api, fc);
      await sc.refresh();
      return (fc, sc, api);
    }

    test('parcelar: a 1ª parcela continua a despesa e as outras '
        'entram no grupo com a mesma categoria', () async {
      final (fc, sc, api) = await setup();
      final e = sc.state.expense('e1')!;
      expect(sc.sourceTxOf(e)?.id, 'tx-luz');
      expect(sc.canExtendToSeries(e), isFalse);
      await fc.convertToInstallments(
        fc.data.transactions.firstWhere((t) => t.id == 'tx-luz'),
        InstallmentGroup(
          id: 'ig',
          description: 'Conta de luz',
          totalAmount: const Money(30000),
          count: 3,
          purchaseDate: DateTime(2026, 10, 10),
          accountId: 'acc',
        ),
      );
      expect(sc.sourceTxOf(e)?.installmentNumber, 1);
      expect(sc.canExtendToSeries(e), isTrue);
      api.bodies.clear();
      expect(await sc.extendToSeries(e), 'installments');
      // A despesa original acompanha a 1ª parcela (mesmo lançamento).
      expect(
        api.bodies.firstWhere((b) => b['sourceKey'] == 'tx-luz')['total'],
        10000,
      );
      final ups = api.bodies.where((b) => b['sourceKey'] != 'tx-luz').toList();
      expect(ups, hasLength(2));
      expect(ups.map((b) => b['total']), [10000, 10000]);
      expect(ups.every((b) => b['categoryId'] == 'c-luz'), isTrue);
      expect(ups.every((b) => !b.containsKey('override')), isTrue);
      expect(ups.map((b) => b['sourceKey']), isNot(contains('tx-luz')));
      sc.dispose();
    });

    test(
      'tornar recorrente compartilha a regra com a divisão manual',
      () async {
        final (fc, sc, api) = await setup(overridden: true);
        final e = sc.state.expense('e1')!;
        await fc.convertToRecurring(
          fc.data.transactions.firstWhere((t) => t.id == 'tx-luz'),
          RecurringRule(
            id: 'rule-luz',
            type: TransactionType.expense,
            amount: const Money(30000),
            description: 'Conta de luz',
            accountId: 'acc',
            frequency: RecurrenceFrequency.monthly,
            startDate: DateTime(2026, 10, 10),
          ),
        );
        expect(sc.canExtendToSeries(e), isTrue);
        api.bodies.clear();
        expect(await sc.extendToSeries(e), 'recurring');
        final body = api.bodies.firstWhere((b) => b['sourceRuleId'] != null);
        expect(body['sourceRuleId'], 'rule-luz');
        expect(body['categoryId'], 'c-luz');
        expect(body['override'], {ana: 7000, bia: 3000});
        sc.dispose();
      },
    );
  });

  testWidgets('Outras despesas e compartilhadas na mesma tela, com filtro', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    final now = Dates.today();
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      await fc.saveOtherEntry(
        OtherEntry(
          id: 'o1',
          type: TransactionType.expense,
          description: 'Apartamento',
          amount: 100000,
          month: YearMonth.of(now),
        ),
      );
    });
    final e = SharedExpense(
      id: 'e1',
      groupId: 'g1',
      ownerId: ana,
      categoryId: 'c-luz',
      categoryName: 'Luz e água',
      description: 'Conta de luz',
      total: 30000,
      date: now,
      allocations: const [
        ShareAllocation(ana, 6000, 18000),
        ShareAllocation(bia, 4000, 12000),
      ],
    );
    final api = FakeSharedApi(
      SharedState(
        userId: bia,
        groups: [
          _group(role: ShareRole.member, expenses: [e]),
        ],
      ),
    );
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(
            body: OtherEntriesView(type: TransactionType.expense),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // As duas na grade, com a coluna "Tipo".
    expect(find.text('Apartamento'), findsOneWidget);
    expect(find.text('Conta de luz'), findsOneWidget);
    expect(find.text('TIPO'), findsOneWidget);
    expect(find.text('Compartilhada'), findsOneWidget);
    expect(find.text('Outra despesa'), findsOneWidget);
    // Bia deve a parte dela (R\$ 120,00) para a Ana.
    expect(find.textContaining(RegExp(r'devo R\$\s120,00')), findsOneWidget);
    // Ações secundárias no menu ⋯.
    await tester.tap(find.byKey(const ValueKey('oe-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-shared-groups')), findsOneWidget);
    expect(find.byKey(const ValueKey('oe-menu-summary')), findsOneWidget);
    expect(find.byKey(const ValueKey('oe-people')), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    // Resumo completo recolhido; abre com o botão.
    expect(find.byKey(const ValueKey('oe-shared-summary')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('oe-summary-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-shared-summary')), findsOneWidget);
    expect(find.text('Atribuído a outras pessoas'), findsOneWidget);

    // Uma grade só: o antigo botão Todas/Outras/Compartilhadas saiu.
    expect(find.byKey(const ValueKey('oe-source')), findsNothing);

    // Filtro "Tipo" (como o antigo atalho "Compartilhadas"): só
    // compartilhadas, com os indicadores do grupo.
    OtherEntriesView.requestedSource.value = OtherSource.shared;
    await tester.pumpAndSettle();
    expect(find.text('Apartamento'), findsNothing);
    expect(find.text('Conta de luz'), findsOneWidget);
    expect(find.byKey(const ValueKey('oe-kpi-group-total')), findsOneWidget);
    expect(find.byKey(const ValueKey('oe-kpi-i-owe')), findsOneWidget);
    expect(find.byKey(const ValueKey('oe-people')), findsNothing);

    // Só outras despesas.
    OtherEntriesView.requestedSource.value = OtherSource.other;
    await tester.pumpAndSettle();
    expect(find.text('Apartamento'), findsOneWidget);
    expect(find.text('Conta de luz'), findsNothing);

    // Volta a mostrar as duas (limpa os filtros).
    await tester.tap(find.byKey(const ValueKey('oe-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-filters-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-filters-done')));
    await tester.pumpAndSettle();
    expect(find.text('Apartamento'), findsOneWidget);
    expect(find.text('Conta de luz'), findsOneWidget);

    // Padrão com compartilhadas: Tipo › Cartão/conta.
    expect(find.text('Agrupar: Tipo › Cartão/conta'), findsOneWidget);

    // Só Tipo: um cabeçalho por tipo, com subtotal; recolhe.
    await tester.tap(find.byKey(const ValueKey('oe-group-by')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-group-by-payWith')).first);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('Agrupar: Tipo'), findsOneWidget);
    final sharedGroup = find.byKey(
      ValueKey('oe-group-/${OtherSource.shared.index}'),
    );
    expect(sharedGroup, findsOneWidget);
    expect(
      find.byKey(ValueKey('oe-group-/${OtherSource.other.index}')),
      findsOneWidget,
    );
    await tester.tap(sharedGroup);
    await tester.pumpAndSettle();
    expect(find.text('Conta de luz'), findsNothing);
    expect(find.text('Apartamento'), findsOneWidget);
    await tester.tap(sharedGroup);
    await tester.pumpAndSettle();
    expect(find.text('Conta de luz'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oe-group-by')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-group-by-clear')).first);
    await tester.pumpAndSettle();

    // Mês a mês com período da Projeção e agrupado por categoria.
    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-period')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-preset-3')));
    await tester.pumpAndSettle();
    final m = YearMonth.of(now);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('oe-sheet-range'))).data,
      '${m.shortLabel} – ${m.add(2).shortLabel}',
    );
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group-category')));
    await tester.pumpAndSettle();
    expect(find.text('Luz e água'), findsOneWidget);
    expect(find.text('Outras despesas'), findsWidgets);

    // Mês a mês com os níveis do "Agrupar por": linhas por Tipo.
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-group-by')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-group-by-source')).first);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('TIPO'), findsOneWidget);
    expect(find.text('Compartilhadas'), findsWidgets);
    expect(find.text('LANÇAMENTO'), findsNothing);
    sc.dispose();
  });

  testWidgets('tela de despesas e detalhe da despesa', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
    });
    final now = Dates.today();
    final e = SharedExpense(
      id: 'e1',
      groupId: 'g1',
      ownerId: ana,
      categoryId: 'c-luz',
      categoryName: 'Luz e água',
      description: 'Conta de luz',
      total: 30000,
      date: now,
      allocations: const [
        ShareAllocation(ana, 6000, 18000),
        ShareAllocation(bia, 4000, 12000),
      ],
    );
    final api = FakeSharedApi(
      SharedState(
        userId: bia,
        groups: [
          _group(role: ShareRole.member, expenses: [e]),
        ],
      ),
    );
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    Widget app(Widget home) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: fc),
        ChangeNotifierProvider.value(value: sc),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: home),
    );
    await tester.pumpWidget(app(const SharedScreen()));
    await tester.pump();
    expect(find.text('Conta de luz'), findsOneWidget);
    expect(find.textContaining('minha:'), findsOneWidget);
    await tester.pumpWidget(app(const SharedExpenseScreen(expenseId: 'e1')));
    await tester.pump();
    expect(find.text('Divisão'), findsOneWidget);
    expect(find.textContaining('em aberto'), findsOneWidget);
    expect(find.text('Pendente'), findsWidgets);
  });

  testWidgets('quem pagou edita a despesa e pode torná-la recorrente ou '
      'parcelada', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    final now = Dates.today();
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-luz',
          type: TransactionType.expense,
          amount: const Money(30000),
          description: 'Conta de luz',
          date: now,
          accountId: 'acc',
        ),
      );
    });
    final api = FakeSharedApi(
      SharedState(
        userId: ana,
        groups: [
          _group(
            expenses: [
              SharedExpense(
                id: 'e1',
                groupId: 'g1',
                ownerId: ana,
                categoryId: 'c-luz',
                categoryName: 'Luz e água',
                description: 'Conta de luz',
                total: 30000,
                date: now,
                source: 'account',
                sourceKey: 'tx-luz',
                allocations: const [
                  ShareAllocation(ana, 6000, 18000),
                  ShareAllocation(bia, 4000, 12000),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SharedExpenseScreen(expenseId: 'e1'),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sh-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('sh-make-recurring')), findsOneWidget);
    expect(find.byKey(const ValueKey('sh-make-installments')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sh-make-installments')));
    await tester.pumpAndSettle();
    // Abre o formulário do lançamento já com o parcelamento ligado.
    expect(find.text('Conta de luz'), findsWidgets);
    expect(find.textContaining('parcela'), findsWidgets);
    sc.dispose();
  });

  group('plano Grátis: 1 grupo como dono', () {
    Future<void> openNewGroup(WidgetTester tester, SharedApi api) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fc = FinanceController(MemoryRepo());
      await tester.runAsync(fc.load);
      final sc = SharedController(api, fc);
      await tester.runAsync(sc.refresh);
      final auth = AuthController(LocalAuthService())
        ..user = AppUser(
          id: 'u',
          name: 'Ana',
          email: 'ana@x.com',
          access: const Access(status: 'expired', plan: 'gratis'),
        );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: fc),
            ChangeNotifierProvider.value(value: sc),
            ChangeNotifierProvider.value(value: auth),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const SharedScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grupos'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Novo grupo'));
      await tester.pumpAndSettle();
    }

    testWidgets('dono de um grupo vê o plano Básico sem o formulário', (
      tester,
    ) async {
      await openNewGroup(
        tester,
        FakeSharedApi(SharedState(userId: ana, groups: [_group()])),
      );
      expect(find.text('Recurso do plano Básico'), findsOneWidget);
      expect(find.text('Criar'), findsNothing);
    });

    testWidgets('recusa do servidor (402) também mostra o plano', (
      tester,
    ) async {
      await openNewGroup(
        tester,
        _LimitedSharedApi(
          SharedState(
            userId: bia,
            groups: [_group(role: ShareRole.member)],
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'Viagem');
      await tester.tap(find.text('Criar'));
      await tester.pumpAndSettle();
      expect(find.text('Recurso do plano Básico'), findsOneWidget);
    });
  });

  testWidgets('divisão por pessoa: adicionar, editar % e R\$', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, int>? value;
    String? error;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: PercentEditor(
            ids: const [ana, bia],
            nameOf: (id) => id == ana ? 'Ana' : 'Bia',
            initial: const {ana: fullBp},
            total: 10000,
            onChanged: (v, e) {
              value = v;
              error = e;
            },
          ),
        ),
      ),
    );
    // Todos do grupo aparecem, mesmo quem está com 0%.
    expect(find.byKey(const ValueKey('share-person-1')), findsOneWidget);
    expect(find.text('Tudo distribuído (100%)'), findsOneWidget);
    expect(find.byKey(const ValueKey('share-add-person')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('share-value-0')), '60');
    await tester.pump();
    expect(find.text('Falta distribuir 40%'), findsOneWidget);
    expect(error, isNotNull);
    await tester.enterText(find.byKey(const ValueKey('share-value-1')), '40');
    await tester.pump();
    expect(value, {ana: 6000, bia: 4000});
    expect(error, isNull);
    // Em R\$: 25,00 de 100,00 = 25%.
    await tester.tap(find.text('R\$').last);
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('share-value-1')), '25');
    await tester.pump();
    expect(value, {ana: 6000, bia: 2500});
    await tester.enterText(find.byKey(const ValueKey('share-value-0')), '75');
    await tester.pump();
    expect(value, {ana: 7500, bia: 2500});
    expect(error, isNull);
    // Remover a pessoa.
    await tester.tap(find.byTooltip('Remover').last);
    await tester.pump();
    expect(value, {ana: 7500});
    expect(find.text('Falta distribuir 25%'), findsOneWidget);
    // Quem foi removido pode voltar.
    await tester.tap(find.byKey(const ValueKey('share-add-person')));
    await tester.pump();
    expect(value, {ana: 7500, bia: 2500});
  });
}
