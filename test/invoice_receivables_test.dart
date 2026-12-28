import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/projection/projection_screen.dart';
import 'package:financas_app/ui/screens/shared/invoice_receipt_dialog.dart';
import 'package:financas_app/ui/screens/simulations/other_receivables.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

/// Servidor de mentira que guarda os pagamentos.
class _Api extends FakeSharedApi {
  _Api(super.current);
  int n = 0;

  @override
  Future<void> addPayment(
    String expenseId, {
    required String userId,
    required int amount,
    required DateTime date,
    String note = '',
  }) async {
    final g = current.groups.single;
    current = _state([
      for (final e in g.expenses)
        e.id != expenseId
            ? e
            : _exp(e.id, e.total, [
                ...e.payments,
                SharePayment(
                  id: 'p${++n}',
                  userId: userId,
                  amount: amount,
                  date: date,
                ),
              ]),
    ]);
  }
}

SharedExpense _exp(
  String id,
  int total, [
  List<SharePayment> payments = const [],
]) => SharedExpense(
  id: id,
  groupId: 'g1',
  ownerId: ana,
  categoryId: 'c',
  categoryName: 'Casa',
  description: 'Compra $id',
  total: total,
  date: Dates.today(),
  dueDate: Dates.today(),
  source: 'card',
  sourceKey: 'tx-$id',
  allocations: [
    ShareAllocation(ana, 4000, total * 4 ~/ 10),
    ShareAllocation(bia, 6000, total * 6 ~/ 10),
  ],
  payments: payments,
);

SharedState _state(List<SharedExpense> expenses) => SharedState(
  userId: ana,
  groups: [
    ShareGroup(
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
          id: 'c',
          name: 'Casa',
          percentages: {ana: 4000, bia: 6000},
        ),
      ],
      expenses: expenses,
    ),
  ],
);

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  final month = YearMonth.of(Dates.today());

  /// Cartão com duas compras divididas (100 e 50; a Bia deve 60%).
  Future<(FinanceController, SharedController)> setup() async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
    await fc.saveCard(
      CreditCard(
        id: 'card',
        name: 'Casa',
        limit: const Money(1000000),
        closingDay: 28,
        dueDay: 5,
        paymentAccountId: 'acc',
      ),
    );
    for (final (id, v) in [('a', 10000), ('b', 5000)]) {
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-$id',
          type: TransactionType.expense,
          amount: Money(v),
          description: 'Compra $id',
          date: Dates.today(),
          cardId: 'card',
          status: TransactionStatus.pending,
        ),
      );
    }
    final sc = SharedController(
      _Api(_state([_exp('a', 10000), _exp('b', 5000)])),
      fc,
    );
    await sc.refresh();
    await fc.setSharedBudget(accountId: 'acc', mode: SharedBudgetMode.mine);
    return (fc, sc);
  }

  List<FinTransaction> lines(FinanceController fc) => [
    for (final t in fc.data.transactions)
      if (t.id.startsWith('sh_rf_')) t,
  ];

  Future<void> pay(FinanceController fc) async {
    final inv = fc.engine.invoiceOf(
      fc.data.transactions.firstWhere((t) => t.id == 'tx-a'),
    )!;
    await fc.payInvoice(
      inv,
      inv.remaining,
      date: Dates.today(),
      accountId: 'acc',
    );
  }

  test('fatura paga: uma linha a receber, sem mexer no resultado', () async {
    final (fc, sc) = await setup();
    expect(lines(fc), isEmpty);
    await pay(fc);
    final l = lines(fc).single;
    expect(l.amount.cents, 9000);
    expect(l.description, startsWith('A receber de Bia – Fatura Casa'));
    expect(l.status, TransactionStatus.planned);

    final e = fc.engine;
    final t = e.monthTotals(ProjectionFilter.none, month);
    expect(t.income.cents, 0);
    expect(t.expenses.cents, 6000);
    expect(e.othersReceivable()[month]!.cents, 9000);
    expect(e.monthPendings(month).incomes.total.cents, 9000);
    expect(e.monthPendings(month).overdue.count, 0);
    final b = e.balanceBridge;
    expect(b.current.cents, -15000);
    expect(b.toReceive.cents, 9000);
    expect(b.projected.cents, -6000);
    expect(b.othersShare.cents + b.earlier.cents, 0);

    // Sincronizar de novo não duplica.
    await sc.refresh();
    expect(lines(fc), hasLength(1));

    // Pagamento desfeito: a linha sai.
    await fc.deleteInvoicePayment(fc.data.invoicePayments.single);
    expect(lines(fc), isEmpty);
    sc.dispose();
  });

  test(
    'baixa parcial reduz a linha; total tira a linha e sobe o saldo',
    () async {
      final (fc, sc) = await setup();
      await pay(fc);
      final r = fc.invoiceReceivables.single;
      await sc.receiveMany([
        (r.items.first.$1, bia, 1000),
      ], date: Dates.today());
      expect(lines(fc).single.amount.cents, 8000);
      await sc.receiveMany([
        for (final (e, v) in fc.invoiceReceivables.single.items) (e, bia, v),
      ], date: Dates.today());
      expect(lines(fc), isEmpty);
      expect(fc.engine.currentBalance.cents, -6000);
      expect(
        fc.engine.monthTotals(ProjectionFilter.none, month).income.cents,
        0,
      );
      sc.dispose();
    },
  );

  test('linha marcada como recebida vira pagamento em cada compra', () async {
    final (fc, sc) = await setup();
    await pay(fc);
    await fc.setStatus(lines(fc).single, TransactionStatus.completed);
    expect(sc.paidInBudget().map((p) => (p.expense.id, p.userId, p.amount)), [
      ('a', bia, 6000),
      ('b', bia, 3000),
    ]);
    sc.dispose();
  });

  testWidgets('pergunta ao pagar; "Ainda não" deixa na Projeção com baixa', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    late SharedController sc;
    await tester.runAsync(() async {
      (fc, sc) = await setup();
      await pay(fc);
    });
    final inv = fc.invoiceReceivables.single.invoice;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (c) => Column(
                children: [
                  TextButton(
                    onPressed: () => offerInvoiceReceipt(c, inv),
                    child: const Text('pagar'),
                  ),
                  const Expanded(child: ProjectionScreen()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('pagar'));
    await tester.pumpAndSettle();
    expect(find.text('Os outros já pagaram a parte deles?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('invoice-receipt-skip')));
    await tester.pumpAndSettle();
    expect(find.textContaining('em receitas a receber'), findsOneWidget);
    expect(lines(fc), hasLength(1));

    expect(find.text('Outros a receber'), findsOneWidget);
    await tester.tap(find.text('90,00'));
    await tester.pumpAndSettle();
    // A baixa abre com as compras da fatura já marcadas.
    expect(find.byType(ReceivablesScreen), findsOneWidget);
    expect(find.textContaining('2 selecionados'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('rcv-confirm')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(lines(fc), isEmpty);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    sc.dispose();
  });
}
