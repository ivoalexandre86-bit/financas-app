import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/cloud/shared_api.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/engine/shared_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/shared/shared_expense_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

const ivo = 'u-ivo', elis = 'u-elis', eder = 'u-eder';

/// Celesc: R$ 402,00, 30/30/40.
const _split = {ivo: 3000, elis: 3000, eder: 4000};

List<ShareAllocation> _alloc(int total, [Map<String, int> split = _split]) => [
  for (final x in split.entries)
    ShareAllocation(x.key, x.value, total * x.value ~/ 10000),
];

ShareGroup _group({
  List<SharedExpense> expenses = const [],
  List<ShareRecurrence> recurrences = const [],
}) => ShareGroup(
  id: 'g1',
  name: 'Beraldo Soares',
  ownerId: ivo,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: ivo, name: 'Ivo', role: ShareRole.owner),
    ShareMember(userId: elis, name: 'Elis'),
    ShareMember(userId: eder, name: 'Seu Eder'),
  ],
  categories: const [
    ShareCategory(id: 'c-outras', name: 'Outras despesas', percentages: _split),
  ],
  recurrences: recurrences,
  expenses: expenses,
);

SharedExpense _occ(
  String id,
  String rec,
  String ruleId,
  DateTime d, {
  int total = 40200,
  List<SharePayment> payments = const [],
}) => SharedExpense(
  id: id,
  groupId: 'g1',
  ownerId: ivo,
  categoryId: 'c-outras',
  categoryName: 'Outras despesas',
  description: 'Celesc',
  total: total,
  date: d,
  source: 'recurring',
  sourceKey: OwnerReconcile.recurringKey(ruleId, d),
  recurrenceId: rec,
  occurrenceDate: d,
  allocations: _alloc(total),
  payments: payments,
);

ShareRecurrence _rec(String id, String ruleId, DateTime created) =>
    ShareRecurrence(
      id: id,
      ownerId: ivo,
      sourceRuleId: ruleId,
      categoryId: 'c-outras',
      description: 'Celesc',
      createdAt: created,
    );

RecurringRule _rule(
  String id, {
  required DateTime start,
  DateTime? end,
  String? previous,
  int amount = 40200,
  int? day,
}) => RecurringRule(
  id: id,
  type: TransactionType.expense,
  amount: Money(amount),
  description: 'Celesc',
  accountId: 'acc',
  frequency: RecurrenceFrequency.monthly,
  startDate: start,
  endDate: end,
  previousRuleId: previous,
  dayOfMonth: day,
);

/// API falsa que guarda as chamadas.
class _Api implements SharedApi {
  SharedState current;
  final calls = <String>[];
  final bodies = <String, Map<String, Object?>>{};
  _Api(this.current);

  @override
  Future<SharedState> state() async => current;
  @override
  Future<String> upsertExpense(Map<String, Object?> body) async {
    calls.add('upsert ${body['sourceKey']}');
    bodies['upsert ${body['sourceKey']}'] = body;
    return 'new';
  }

  @override
  Future<void> updateExpense(String id, Map<String, Object?> body) async {
    calls.add('update $id');
    bodies['update $id'] = body;
  }

  @override
  Future<void> deleteExpense(String id) async => calls.add('delete $id');
  @override
  Future<String> createRecurrence(Map<String, Object?> body) async {
    calls.add('create ${body['sourceRuleId']}');
    return 'r-new';
  }

  @override
  Future<void> updateRecurrence(String id, Map<String, Object?> body) async {
    calls.add('recurrence $id');
    bodies['recurrence $id'] = body;
  }

  @override
  Future<void> cancelRecurrence(
    String id,
    DateTime today, {
    DateTime? from,
  }) async => calls.add('cancel $id');

  @override
  dynamic noSuchMethod(Invocation i) => Future.value();
}

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  testWidgets('Editar recorrência no detalhe: valor e divisão em todas', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    final start = YearMonth.of(Dates.today()).firstDay;
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      await fc.createRule(_rule('v1', start: start));
    });
    final api = _Api(
      SharedState(
        userId: ivo,
        groups: [
          _group(
            recurrences: [_rec('r1', 'v1', start)],
            expenses: [
              _occ('a', 'r1', 'v1', start),
              _occ('b', 'r1', 'v1', Dates.addMonths(start, 1)),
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
          home: const SharedExpenseScreen(expenseId: 'b'),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sh-edit-series')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('series-amount')), '450');
    await tester.tap(find.byKey(const ValueKey('series-scope-all')));
    await tester.pump();
    api.calls.clear();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('series-save')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    // Regra do orçamento com o valor novo, inteira.
    expect(
      fc.data.recurringRules.map((r) => r.amount.cents),
      everyElement(45000),
    );
    // Divisão gravada na recorrência e em todas as ocorrências.
    expect(api.calls, containsAll(['recurrence r1', 'update a', 'update b']));
    expect(api.bodies['update a']!['override'], _split);
    sc.dispose();
  });

  testWidgets('Editar recorrência mostra "Pago com" e troca para o cartão', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    final start = YearMonth.of(Dates.today()).firstDay;
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      await fc.saveCard(
        CreditCard(
          id: 'casa',
          name: 'CARTÃO CASA',
          closingDay: 25,
          dueDay: 5,
          lastFour: '1234',
          limit: const Money(500000),
        ),
      );
      await fc.createRule(_rule('v1', start: start));
    });
    final api = _Api(
      SharedState(
        userId: ivo,
        groups: [
          _group(
            recurrences: [_rec('r1', 'v1', start)],
            expenses: [_occ('a', 'r1', 'v1', start)],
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
          home: const SharedExpenseScreen(expenseId: 'a'),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sh-edit-series')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('series-pay')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('series-pay')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CARTÃO CASA •••• 1234').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('entra na fatura'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('series-scope-all')));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('series-save')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(fc.data.recurringRules.map((r) => r.cardId), everyElement('casa'));
    expect(
      fc.data.recurringRules.map((r) => r.accountId),
      everyElement(isNull),
    );
    sc.dispose();
  });

  group('Recorrência compartilhada repetida (o caso da Celesc)', () {
    // A regra foi editada 3 vezes ("esta e as próximas") e cada versão
    // acabou compartilhada de novo: 4 recorrências no grupo, 4 lançamentos
    // por mês a partir de janeiro (4 × 160,80 = 643,20 para o Eder).
    final today = DateTime(2026, 12, 4);
    final rules = [
      _rule('v1', start: DateTime(2026, 12, 3), end: DateTime(2026, 12, 3)),
      _rule(
        'v2',
        start: DateTime(2026, 12, 4),
        end: DateTime(2026, 12, 4),
        previous: 'v1',
      ),
      _rule(
        'v3',
        start: DateTime(2026, 12, 5),
        end: DateTime(2026, 12, 5),
        previous: 'v2',
      ),
      _rule('v4', start: DateTime(2026, 12, 6), previous: 'v3', day: 3),
    ];
    final recs = [
      _rec('r1', 'v1', DateTime(2026, 12, 3)),
      _rec('r2', 'v2', DateTime(2026, 12, 4, 1)),
      _rec('r3', 'v3', DateTime(2026, 12, 4, 2)),
      _rec('r4', 'v4', DateTime(2026, 12, 4, 3)),
    ];
    FinancialEngine engine() => FinancialEngine(
      FinanceData(
        accounts: [Account(id: 'acc', name: 'Conta')],
        recurringRules: rules,
      ),
      today: today,
    );

    test('fica uma recorrência e um lançamento por mês', () {
      final jan = DateTime(2027, 1, 3);
      final s = SharedState(
        userId: ivo,
        groups: [
          _group(
            recurrences: recs,
            expenses: [
              _occ('j1', 'r1', 'v1', jan),
              _occ('j2', 'r2', 'v2', jan),
              _occ('j3', 'r3', 'v3', jan),
              _occ('j4', 'r4', 'v4', jan),
            ],
          ),
        ],
      );
      expect(OwnerReconcile.lineageRoot('v4', rules), 'v1');
      expect(OwnerReconcile.lineage('v3', rules), {'v1', 'v2', 'v3', 'v4'});
      expect(OwnerReconcile.duplicateRecurrences(state: s, rules: rules), [
        'r2',
        'r3',
        'r4',
      ]);
      final (ups, dels) = OwnerReconcile.plan(state: s, engine: engine());
      expect(dels.toSet(), {'j2', 'j3', 'j4'});
      final keys = ups.map((u) => u.sourceKey).toList();
      // Janeiro: só a do j1 (atualizada), nunca uma segunda.
      expect(keys.where((k) => k.contains('2027-01')), ['r:v1:2027-01-03']);
      expect(keys.toSet().length, keys.length);
      expect(keys.every((k) => k.startsWith('r:v1:')), isTrue);
      expect(ups.every((u) => u.recurrenceId == 'r1'), isTrue);
      expect(ups.every((u) => u.total == 40200), isTrue);
    });

    test('a repetida que já tem pagamento fica; a outra sai', () {
      final fev = DateTime(2027, 2, 3);
      final s = SharedState(
        userId: ivo,
        groups: [
          _group(
            recurrences: recs.take(2).toList(),
            expenses: [
              _occ('f1', 'r1', 'v1', fev),
              _occ(
                'f2',
                'r2',
                'v2',
                fev,
                payments: [
                  SharePayment(
                    id: 'p1',
                    userId: eder,
                    amount: 16080,
                    date: DateTime(2027, 2, 5),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      final (ups, dels) = OwnerReconcile.plan(state: s, engine: engine());
      expect(dels, ['f1']);
      expect(
        ups.map((u) => u.sourceKey),
        isNot(anyOf(contains('r:v1:2027-02-03'), contains('r:v2:2027-02-03'))),
      );
    });
  });

  test('mesma conta compartilhada por duas regras diferentes (Condomínio): '
      'fica uma por mês', () {
    final today = DateTime(2026, 12, 4);
    final rules = [
      _rule('c1', start: DateTime(2026, 11, 5)),
      _rule('c2', start: DateTime(2026, 12, 3)),
    ];
    SharedExpense occ(String id, String rec, String rule, DateTime d) {
      final e = _occ(id, rec, rule, d);
      return SharedExpense(
        id: e.id,
        groupId: e.groupId,
        ownerId: e.ownerId,
        categoryId: e.categoryId,
        categoryName: e.categoryName,
        description: 'Condomínio (460) e água (85)',
        total: e.total,
        date: e.date,
        source: e.source,
        sourceKey: e.sourceKey,
        recurrenceId: e.recurrenceId,
        occurrenceDate: e.occurrenceDate,
        allocations: e.allocations,
      );
    }

    ShareRecurrence rec(String id, String rule, DateTime c) => ShareRecurrence(
      id: id,
      ownerId: ivo,
      sourceRuleId: rule,
      categoryId: 'c-outras',
      description: 'Condomínio (460) e água (85)',
      createdAt: c,
    );
    final s = SharedState(
      userId: ivo,
      groups: [
        _group(
          recurrences: [
            rec('ra', 'c1', DateTime(2026, 11, 5)),
            rec('rb', 'c2', DateTime(2026, 12, 3)),
          ],
          expenses: [
            occ('a12', 'ra', 'c1', DateTime(2026, 12, 5)),
            occ('a01', 'ra', 'c1', DateTime(2027, 1, 5)),
            occ('b12', 'rb', 'c2', DateTime(2026, 12, 3)),
            occ('b01', 'rb', 'c2', DateTime(2027, 1, 3)),
          ],
        ),
      ],
    );
    expect(OwnerReconcile.duplicateRecurrences(state: s, rules: rules), ['rb']);
    final engine = FinancialEngine(
      FinanceData(
        accounts: [Account(id: 'acc', name: 'Conta')],
        recurringRules: rules,
      ),
      today: today,
    );
    final (ups, dels) = OwnerReconcile.plan(state: s, engine: engine);
    expect(dels.toSet(), {'b12', 'b01'});
    final keys = ups.map((u) => u.sourceKey).toList();
    expect(keys.every((k) => k.startsWith('r:c1:')), isTrue);
    expect(keys.where((k) => k.contains('2027-01')), ['r:c1:2027-01-05']);
  });

  group('Editar série recorrente no orçamento', () {
    test(
      'esta e as próximas: divide a regra na data, antes fica igual',
      () async {
        final fc = FinanceController(MemoryRepo());
        await fc.load();
        await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
        final start = Dates.addMonths(Dates.today(), -2);
        await fc.createRule(_rule('rule', start: start));
        final rule = fc.data.recurringRules.single;
        final from = Dates.addMonths(start, 3);
        await fc.updateRuleSeries(rule, from: from, amount: const Money(45000));
        final until = Dates.addMonths(start, 6);
        final occ = fc.engine
            .transactionsUntil(until)
            .where((t) => t.recurringId != null)
            .toList();
        for (final t in occ) {
          final d = t.occurrenceDate!;
          expect(
            t.amount.cents,
            d.isBefore(from) ? 40200 : 45000,
            reason: Dates.toIso(d),
          );
        }
        // Uma ocorrência por mês, sem buraco nem repetição.
        final months = occ.map((t) => YearMonth.of(t.occurrenceDate!)).toList();
        expect(months.toSet().length, months.length);
        expect(months.length, 7);
        expect(fc.data.recurringRules, hasLength(2));
      },
    );

    test('todas: muda todas as versões e a 1ª ocorrência registrada', () async {
      final fc = FinanceController(MemoryRepo());
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      final start = Dates.addMonths(Dates.today(), -1);
      await fc.createRule(_rule('rule', start: start));
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-first',
          type: TransactionType.expense,
          amount: const Money(40200),
          description: 'Celesc',
          date: start,
          accountId: 'acc',
          recurringId: 'rule',
          occurrenceDate: start,
          status: TransactionStatus.pending,
        ),
      );
      // Uma edição "esta e as próximas" antes (versão nova)…
      await fc.updateRuleSeries(
        fc.data.recurringRules.single,
        from: Dates.addMonths(start, 2),
        amount: const Money(41000),
      );
      // …e agora "todas".
      await fc.updateRuleSeries(
        fc.data.recurringRules.first,
        amount: const Money(40200),
        description: 'Celesc casa',
      );
      expect(
        fc.data.recurringRules.map((r) => r.amount.cents),
        everyElement(40200),
      );
      final first = fc.data.transactions.firstWhere((t) => t.id == 'tx-first');
      expect(first.amount.cents, 40200);
      expect(first.description, 'Celesc casa');
    });
  });

  group('SharedController', () {
    Future<(FinanceController, SharedController, _Api)> setup(
      SharedState Function(DateTime start) s,
    ) async {
      final fc = FinanceController(MemoryRepo());
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      final start = YearMonth.of(Dates.today()).firstDay;
      await fc.createRule(_rule('v1', start: start));
      final api = _Api(s(start));
      final sc = SharedController(api, fc);
      await sc.refresh();
      return (fc, sc, api);
    }

    test('divisão nova em "esta e as próximas" vale para a recorrência e '
        'as ocorrências a partir desta', () async {
      late SharedExpense a, b, c;
      final (_, sc, api) = await setup((start) {
        a = _occ('a', 'r1', 'v1', start);
        b = _occ('b', 'r1', 'v1', Dates.addMonths(start, 1));
        c = _occ('c', 'r1', 'v1', Dates.addMonths(start, 2));
        return SharedState(
          userId: ivo,
          groups: [
            _group(recurrences: [_rec('r1', 'v1', start)], expenses: [a, b, c]),
          ],
        );
      });
      expect(sc.isRecurringSeries(b), isTrue);
      expect(sc.seriesExpenses(b).map((x) => x.id), ['a', 'b', 'c']);
      api.calls.clear();
      const split = {ivo: 5000, elis: 2500, eder: 2500};
      await sc.editSeries(b, SeriesScope.next, split: split);
      expect(api.calls, containsAll(['recurrence r1', 'update b', 'update c']));
      expect(api.calls, isNot(contains('update a')));
      expect(api.bodies['recurrence r1']!['override'], split);
      expect(api.bodies['update c']!['override'], split);

      api.calls.clear();
      await sc.editSeries(b, SeriesScope.all, split: split);
      expect(api.calls, containsAll(['update a', 'update b', 'update c']));

      api.calls.clear();
      await sc.editSeries(b, SeriesScope.one, split: split);
      expect(api.calls.where((c) => c.startsWith('update')), ['update b']);
      expect(api.calls, isNot(contains('recurrence r1')));
      sc.dispose();
    });

    test('Bug 3: editar valor e divisão juntos propaga o novo total para o '
        'grupo (ocorrência não paga)', () async {
      late SharedExpense a, b;
      final (_, sc, api) = await setup((start) {
        a = _occ('a', 'r1', 'v1', start);
        b = _occ('b', 'r1', 'v1', Dates.addMonths(start, 1));
        return SharedState(
          userId: ivo,
          groups: [
            _group(recurrences: [_rec('r1', 'v1', start)], expenses: [a, b]),
          ],
        );
      });
      api.calls.clear();
      api.bodies.clear();
      const split = {ivo: 5000, elis: 2500, eder: 2500};
      await sc.editSeries(
        b,
        SeriesScope.all,
        amount: const Money(45000),
        split: split,
      );
      // O novo valor (não só o %) tem de chegar ao grupo: upsert com total novo.
      final totals = api.bodies.entries
          .where((e) => e.key.startsWith('upsert'))
          .map((e) => e.value['total'])
          .toList();
      expect(totals, isNotEmpty, reason: 'o valor novo não foi ao grupo');
      expect(totals, everyElement(45000));
      sc.dispose();
    });

    test('Bug 3: numa edição em lote, a ocorrência já paga mantém valor e '
        'divisão (não reescreve mês acertado)', () async {
      late SharedExpense a, b;
      final (fc, sc, api) = await setup((start) {
        a = _occ('a', 'r1', 'v1', start);
        b = _occ('b', 'r1', 'v1', Dates.addMonths(start, 1));
        return SharedState(
          userId: ivo,
          groups: [
            _group(recurrences: [_rec('r1', 'v1', start)], expenses: [a, b]),
          ],
        );
      });
      final start = YearMonth.of(Dates.today()).firstDay;
      // A ocorrência de "a" já está paga/concluída no orçamento.
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-a',
          type: TransactionType.expense,
          amount: const Money(40200),
          description: 'Celesc',
          date: start,
          accountId: 'acc',
          recurringId: 'v1',
          occurrenceDate: start,
          status: TransactionStatus.completed,
        ),
      );
      await sc.refresh();
      api.calls.clear();
      api.bodies.clear();
      const split = {ivo: 5000, elis: 2500, eder: 2500};
      await sc.editSeries(
        b,
        SeriesScope.all,
        amount: const Money(45000),
        split: split,
      );
      // Divisão: o mês já pago não é reescrito (sem "update a"); o futuro sim;
      // a recorrência guarda o novo % para as próximas.
      expect(api.calls, isNot(contains('update a')));
      expect(api.calls, contains('update b'));
      expect(api.calls, contains('recurrence r1'));
      // Valor: o mês pago mantém o valor antigo (congelado); o futuro recebe
      // o novo. (O reconcile re-alinha a série inteira de forma idempotente,
      // então o mês pago aparece num upsert, mas com o total antigo.)
      final aKey = OwnerReconcile.recurringKey('v1', start);
      final bKey = OwnerReconcile.recurringKey('v1', Dates.addMonths(start, 1));
      expect(api.bodies['upsert $aKey']?['total'], 40200);
      expect(api.bodies['upsert $bKey']?['total'], 45000);
      sc.dispose();
    });

    test('Pago com: passa a recorrência para o cartão (esta e as próximas) '
        'sem duplicar, e volta para a conta só numa ocorrência', () async {
      late SharedExpense a, b;
      final (fc, sc, api) = await setup((start) {
        a = _occ('a', 'r1', 'v1', start);
        b = _occ('b', 'r1', 'v1', Dates.addMonths(start, 1));
        return SharedState(
          userId: ivo,
          groups: [
            _group(recurrences: [_rec('r1', 'v1', start)], expenses: [a, b]),
          ],
        );
      });
      await fc.saveCard(
        CreditCard(
          id: 'casa',
          name: 'CARTÃO CASA',
          closingDay: 25,
          dueDay: 5,
          lastFour: '1234',
          limit: const Money(500000),
        ),
      );
      await fc.saveAccount(Account(id: 'acc2', name: 'Outra conta'));
      expect(sc.paidWith(b)?.accountId, 'acc');
      await sc.editSeries(
        b,
        SeriesScope.next,
        pay: const PayMethod.card('casa'),
      );
      final rules = fc.data.recurringRules.toList()
        ..sort((x, y) => x.startDate.compareTo(y.startDate));
      expect(rules, hasLength(2));
      expect(rules.first.accountId, 'acc');
      expect(rules.first.cardId, isNull);
      expect(rules.last.cardId, 'casa');
      expect(rules.last.accountId, isNull);
      // Nenhum lançamento a mais: uma ocorrência por mês.
      final until = Dates.addMonths(Dates.today(), 4);
      final occ = fc.engine
          .transactionsUntil(until)
          .where((t) => t.recurringId != null)
          .toList();
      final months = occ.map((t) => YearMonth.of(t.occurrenceDate!)).toList();
      expect(months.toSet().length, months.length);
      expect(sc.paidWith(b)?.cardId, 'casa');

      // Só esta: a ocorrência de "b" volta para uma conta.
      await sc.editSeries(
        b,
        SeriesScope.one,
        pay: const PayMethod.account('acc2'),
      );
      final t = sc.occurrenceTx(b)!;
      expect(t.accountId, 'acc2');
      expect(t.cardId, isNull);
      expect(fc.data.recurringRules.last.cardId, 'casa');
      // Sem divisão/categoria, nada muda nas despesas do grupo além do
      // alinhamento normal.
      expect(api.calls.where((c) => c.startsWith('recurrence')), isEmpty);
      sc.dispose();
    });

    test('compartilhar de novo outra versão da regra não cria outra '
        'recorrência', () async {
      final (fc, sc, api) = await setup(
        (start) => SharedState(
          userId: ivo,
          groups: [
            _group(recurrences: [_rec('r1', 'v1', start)]),
          ],
        ),
      );
      // Edição "esta e as próximas": versão nova da regra.
      await fc.updateRuleSeries(
        fc.data.recurringRules.single,
        from: Dates.addMonths(YearMonth.of(Dates.today()).firstDay, 1),
        amount: const Money(41000),
      );
      final v2 = fc.data.recurringRules.firstWhere((r) => r.id != 'v1');
      expect(sc.recurrenceForRule(v2)?.id, 'r1');
      api.calls.clear();
      final g = sc.groups.single;
      await sc.shareRule(v2, group: g, category: g.categories.single);
      expect(api.calls.where((c) => c.startsWith('create')), isEmpty);
      expect(api.calls, contains('recurrence r1'));
      sc.dispose();
    });

    test('a sincronização encerra as recorrências repetidas', () async {
      late DateTime start;
      final (fc, sc, api) = await setup((s) {
        start = s;
        return SharedState(
          userId: ivo,
          groups: [
            _group(recurrences: [_rec('r1', 'v1', s)]),
          ],
        );
      });
      expect(api.calls.where((c) => c.startsWith('cancel')), isEmpty);
      await fc.createRule(
        _rule('v2', start: Dates.addMonths(start, 2), previous: 'v1'),
      );
      api.current = SharedState(
        userId: ivo,
        groups: [
          _group(
            recurrences: [
              _rec('r1', 'v1', start),
              _rec('r2', 'v2', start.add(const Duration(hours: 1))),
            ],
          ),
        ],
      );
      api.calls.clear();
      await sc.refresh();
      expect(api.calls, contains('cancel r2'));
      expect(api.calls, isNot(contains('cancel r1')));
      sc.dispose();
    });
  });
}
