import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/engine/shared_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/ui/screens/shared/invoice_split.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

// Regressão do Bug 2: "Pular esta cobrança" de uma
// ocorrência recorrente no orçamento não pode apagar a ocorrência do MÊS
// SEGUINTE no grupo. Pular = materializar uma transação cancelada para aquela
// competência (finance_controller.deleteTransaction do virtual). O reconcile
// deve excluir do grupo exatamente a competência pulada — nunca a vizinha —
// inclusive quando o vencimento cai no mês seguinte.

const ivo = 'u-ivo', elis = 'u-elis';
const _split = {ivo: 5000, elis: 5000};

List<ShareAllocation> _alloc(int total) => [
  for (final x in _split.entries)
    ShareAllocation(x.key, x.value, total * x.value ~/ 10000),
];

SharedExpense _occ(
  String id,
  DateTime competencia, {
  DateTime? vencimento,
  int total = 12000,
  List<SharePayment> payments = const [],
}) => SharedExpense(
  id: id,
  groupId: 'g1',
  ownerId: ivo,
  categoryId: 'c-outras',
  categoryName: 'Outras despesas',
  description: 'Apartamento',
  total: total,
  date: competencia,
  dueDate: vencimento ?? competencia,
  source: 'recurring',
  sourceKey: OwnerReconcile.recurringKey('v1', competencia),
  recurrenceId: 'r1',
  occurrenceDate: competencia,
  allocations: _alloc(total),
  payments: payments,
);

ShareGroup _group(List<SharedExpense> expenses) => ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: ivo,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: ivo, name: 'Ivo', role: ShareRole.owner),
    ShareMember(userId: elis, name: 'Elis'),
  ],
  categories: const [
    ShareCategory(id: 'c-outras', name: 'Outras despesas', percentages: _split),
  ],
  recurrences: [
    ShareRecurrence(
      id: 'r1',
      ownerId: ivo,
      sourceRuleId: 'v1',
      categoryId: 'c-outras',
      description: 'Apartamento',
      createdAt: DateTime(2026, 11, 5),
    ),
  ],
  expenses: expenses,
);

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  final today = DateTime(2026, 12, 4);
  RecurringRule rule(int dueOffsetDays) => RecurringRule(
    id: 'v1',
    type: TransactionType.expense,
    amount: const Money(12000),
    description: 'Apartamento',
    accountId: 'acc',
    frequency: RecurrenceFrequency.monthly,
    startDate: DateTime(2026, 11, 5),
    dayOfMonth: 5,
    dueOffsetDays: dueOffsetDays,
  );

  FinancialEngine engine(List<FinTransaction> txs, {int dueOffsetDays = 0}) =>
      FinancialEngine(
        FinanceData(
          accounts: [Account(id: 'acc', name: 'Conta')],
          recurringRules: [rule(dueOffsetDays)],
          transactions: txs,
        ),
        today: today,
      );

  FinTransaction skip(DateTime competencia, {DateTime? vencimento}) =>
      FinTransaction(
        id: 'tx-skip-${competencia.month}',
        type: TransactionType.expense,
        amount: const Money(12000),
        description: 'Apartamento',
        date: competencia,
        dueDate: vencimento,
        accountId: 'acc',
        recurringId: 'v1',
        occurrenceDate: competencia,
        status: TransactionStatus.cancelled,
      );

  final dez = DateTime(2026, 12, 5);
  final jan = DateTime(2027, 1, 5);
  final fev = DateTime(2027, 2, 5);

  test('pular competência (vencimento no mesmo dia): some só o mês pulado', () {
    final s = SharedState(
      userId: ivo,
      groups: [
        _group([_occ('e-dez', dez), _occ('e-jan', jan), _occ('e-fev', fev)]),
      ],
    );
    final (ups, dels) = OwnerReconcile.plan(
      state: s,
      engine: engine([skip(jan)]),
    );
    expect(dels, ['e-jan']);
    // O mês seguinte continua no grupo, sem ser reescrito (a divisão fica).
    expect(ups.map((u) => u.sourceKey), isNot(contains('r:v1:2027-02-05')));
    expect(ups.map((u) => u.sourceKey), isNot(contains('r:v1:2027-01-05')));
  });

  test('pular competência (vencimento no mês seguinte): some só o pulado', () {
    // Ocorrência no dia 5 com vencimento 31 dias depois, já no outro mês.
    const offset = 31;
    DateTime venc(DateTime d) => DateTime(d.year, d.month, d.day + offset);
    final s = SharedState(
      userId: ivo,
      groups: [
        _group([
          _occ('e-dez', dez, vencimento: venc(dez)),
          _occ('e-jan', jan, vencimento: venc(jan)),
          _occ('e-fev', fev, vencimento: venc(fev)),
        ]),
      ],
    );
    final (ups, dels) = OwnerReconcile.plan(
      state: s,
      engine: engine([skip(jan, vencimento: venc(jan))], dueOffsetDays: offset),
    );
    expect(dels, ['e-jan']);
    expect(ups.map((u) => u.sourceKey), isNot(contains('r:v1:2027-02-05')));
    expect(ups.map((u) => u.sourceKey), isNot(contains('r:v1:2027-01-05')));
  });

  group('no cartão que fecha num mês e vence no outro', () {
    final card = CreditCard(id: 'c', name: 'Casa', closingDay: 28, dueDay: 5);
    final cardRule = RecurringRule(
      id: 'v1',
      type: TransactionType.expense,
      amount: const Money(12000),
      description: 'Apartamento',
      cardId: 'c',
      startDate: DateTime(2026, 11, 5),
      dayOfMonth: 5,
    );
    FinancialEngine cardEngine(DateTime? skipped, DateTime today) =>
        FinancialEngine(
          FinanceData(
            cards: [card],
            recurringRules: [cardRule],
            transactions: [
              if (skipped != null)
                FinancialEngine.virtualOccurrence(cardRule, skipped).copyWith(
                  id: 'tx-skip',
                  isVirtual: false,
                  status: TransactionStatus.cancelled,
                ),
            ],
          ),
          today: today,
        );
    SharedState state({List<SharePayment> dezPayments = const []}) =>
        SharedState(
          userId: ivo,
          groups: [
            _group([
              _occ(
                'e-dez',
                dez,
                vencimento: DateTime(2027, 1, 5),
                payments: dezPayments,
              ),
              _occ('e-jan', jan, vencimento: DateTime(2027, 2, 5)),
              _occ('e-fev', fev, vencimento: DateTime(2027, 3, 5)),
            ]),
          ],
        );

    test('pular a da fatura de fevereiro tira a que o grupo mostra em '
        'março, e o aviso diz isso', () {
      final (ups, dels) = OwnerReconcile.plan(
        state: state(),
        engine: cardEngine(fev, today),
      );
      expect(dels, ['e-fev']);
      expect(ups.map((u) => u.sourceKey), isNot(contains('r:v1:2027-01-05')));
      final g = state().groups.single;
      final note = skipSharedNote(
        g,
        g.expenses.firstWhere((e) => e.id == 'e-fev'),
      );
      expect(note, contains('Março de 2027'));
      expect(note, contains('05/03/2027'));
    });

    test('compra já passada com fatura a vencer: a pulada sai do grupo', () {
      final now = DateTime(2026, 12, 23);
      final (_, dels) = OwnerReconcile.plan(
        state: state(),
        engine: cardEngine(dez, now),
      );
      expect(dels, ['e-dez']);
    });

    test('sem pular, ou já vencida, ou com pagamento: fica no grupo', () {
      final now = DateTime(2026, 12, 23);
      expect(
        OwnerReconcile.plan(state: state(), engine: cardEngine(null, now)).$2,
        isEmpty,
      );
      expect(
        OwnerReconcile.plan(
          state: state(),
          engine: cardEngine(dez, DateTime(2027, 1, 6)),
        ).$2,
        isEmpty,
      );
      expect(
        OwnerReconcile.plan(
          state: state(
            dezPayments: [
              SharePayment(
                id: 'p',
                userId: elis,
                amount: 6000,
                date: DateTime(2026, 12, 10),
              ),
            ],
          ),
          engine: cardEngine(dez, now),
        ).$2,
        isEmpty,
      );
    });
  });
}
