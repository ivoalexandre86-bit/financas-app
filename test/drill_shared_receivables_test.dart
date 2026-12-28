import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/projection/drilldown_screen.dart';
import 'package:financas_app/ui/screens/projection/shared_receivables_section.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia', caio = 'u-caio';

/// Servidor de mentira que guarda os pagamentos.
class _Api extends FakeSharedApi {
  _Api(super.current);
  final paid = <String>[];

  @override
  Future<void> addPayment(
    String expenseId, {
    required String userId,
    required int amount,
    required DateTime date,
    String note = '',
  }) async {
    paid.add('$expenseId $userId $amount');
    current = _state([
      for (final e in current.groups.single.expenses)
        e.id != expenseId
            ? e
            : _exp(e.id, e.allocations, e.dueDate!, [
                ...e.payments,
                SharePayment(
                  id: 'p${paid.length}',
                  userId: userId,
                  amount: amount,
                  date: date,
                ),
              ]),
    ]);
  }

  @override
  Future<void> deletePayment(String id) async {
    current = _state([
      for (final e in current.groups.single.expenses)
        _exp(e.id, e.allocations, e.dueDate!, [
          for (final p in e.payments)
            if (p.id != id) p,
        ]),
    ]);
  }
}

SharedExpense _exp(
  String id,
  List<ShareAllocation> parts,
  DateTime due, [
  List<SharePayment> payments = const [],
]) => SharedExpense(
  id: id,
  groupId: 'g1',
  ownerId: ana,
  categoryId: 'c',
  categoryName: 'Casa',
  description: 'Compra $id',
  total: parts.fold(0, (a, p) => a + p.amount),
  date: due,
  dueDate: due,
  source: 'card',
  sourceKey: 'tx-$id',
  allocations: parts,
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
        ShareMember(userId: caio, name: 'Caio'),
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

  final now = Dates.today();
  final month = YearMonth.of(now);

  /// Cartão "Casa" com duas compras (Bia deve 60 e 30; Caio, 20 na
  /// segunda), cartão "Loja" com uma (Bia deve 10) e uma do mês que vem.
  /// Nenhuma fatura foi paga ainda.
  Future<(FinanceController, SharedController, _Api)> setup(
    SharedBudgetMode mode,
  ) async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    await fc.saveAccount(Account(id: 'acc', name: 'Banco'));
    for (final id in ['casa', 'loja']) {
      await fc.saveCard(
        CreditCard(
          id: id,
          name: 'Cartão $id',
          limit: const Money(1000000),
          closingDay: 28,
          dueDay: 5,
          paymentAccountId: 'acc',
        ),
      );
    }
    for (final (id, card) in [
      ('a', 'casa'),
      ('b', 'casa'),
      ('c', 'loja'),
      ('d', 'casa'),
    ]) {
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-$id',
          type: TransactionType.expense,
          amount: const Money(10000),
          description: 'Compra $id',
          date: now,
          cardId: card,
          status: TransactionStatus.pending,
        ),
      );
    }
    await fc.saveTransaction(
      FinTransaction(
        id: 'sal',
        type: TransactionType.income,
        amount: const Money(100000),
        description: 'Salário',
        date: now,
        accountId: 'acc',
        status: TransactionStatus.completed,
      ),
    );
    final api = _Api(
      _state([
        _exp('a', const [
          ShareAllocation(ana, 4000, 4000),
          ShareAllocation(bia, 6000, 6000),
        ], month.firstDay),
        _exp('b', const [
          ShareAllocation(ana, 5000, 5000),
          ShareAllocation(bia, 3000, 3000),
          ShareAllocation(caio, 2000, 2000),
        ], month.lastDay),
        _exp('c', const [
          ShareAllocation(ana, 9000, 9000),
          ShareAllocation(bia, 1000, 1000),
        ], now),
        _exp('d', const [
          ShareAllocation(ana, 5000, 5000),
          ShareAllocation(bia, 5000, 5000),
        ], month.add(1).lastDay),
      ]),
    );
    final sc = SharedController(api, fc);
    await sc.refresh();
    await fc.setSharedBudget(accountId: 'acc', mode: mode);
    return (fc, sc, api);
  }

  Future<(FinanceController, SharedController, _Api)> open(
    WidgetTester tester,
    SharedBudgetMode mode, {
    Size size = const Size(1400, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (fc, sc, api) = (await tester.runAsync(() => setup(mode)))!;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: DrilldownScreen(month: month, row: DrillRow.income),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (fc, sc, api);
  }

  Finder byKey(String k) => find.byKey(ValueKey(k));
  String text(WidgetTester t, String k) => t.widget<Text>(byKey(k)).data!;
  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(byKey('drill-shared-confirm'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lista por cartão, mesmo com a fatura em aberto, e recebe '
      'na própria tela', (tester) async {
    final (fc, sc, api) = await open(tester, SharedBudgetMode.mine);
    expect(byKey('drill-group-row-a:acc'), findsOneWidget);
    expect(text(tester, 'drill-shared-total'), const Money(12000).format());
    expect(text(tester, 'drill-shared-note'), startsWith('Não entra no total'));
    expect(find.text('Cartão casa'), findsOneWidget);
    expect(find.text('Cartão loja'), findsOneWidget);

    // Abre o cartão: só as compras deste mês.
    await tester.tap(byKey('drill-shared-group-k:casa'));
    await tester.pumpAndSettle();
    expect(find.text('Compra a'), findsOneWidget);
    expect(find.text('Compra b'), findsNWidgets(2));
    expect(find.text('Compra d'), findsNothing);

    // Cartão inteiro, só a Bia, valor parcial: abate a mais antiga.
    await tester.tap(byKey('drill-shared-receive-k:casa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Caio pagou'));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: byKey('drill-shared-amount'),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '900');
    await confirm(tester);
    expect(api.paid, isEmpty);
    expect(find.textContaining('passa do que falta'), findsOneWidget);
    await tester.enterText(field, '70');
    await confirm(tester);
    expect(api.paid, ['a $bia 6000', 'b $bia 1000']);
    expect(text(tester, 'drill-shared-total'), const Money(5000).format());

    // Uma compra só, pela linha.
    await tester.tap(byKey('drill-shared-receive-sh:b|sh~$caio'));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(api.paid.last, 'b $caio 2000');

    // Tudo do outro cartão, com um toque e a confirmação.
    await tester.tap(byKey('drill-shared-receive-k:loja'));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(api.paid.last, 'c $bia 1000');
    // Pago continua na lista, sem o botão Receber.
    expect(byKey('drill-shared-group-k:loja'), findsOneWidget);
    expect(byKey('drill-shared-receive-k:loja'), findsNothing);
    expect(find.text('Pago'), findsOneWidget);

    // O recebido não vira receita e a última baixa também avisa.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tester.tap(byKey('drill-shared-receive-k:casa'));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(text(tester, 'drill-shared-total'), Money.zero.format());
    expect(text(tester, 'drill-shared-note'), 'Tudo recebido.');
    expect(find.textContaining('Recebimento de'), findsOneWidget);
    expect(
      fc.engine.monthTotals(ProjectionFilter.none, month).income.cents,
      100000,
    );
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    sc.dispose();
  });

  for (final (name, width) in [('computador', 1400.0), ('celular', 460.0)]) {
    testWidgets('status do cartão: pago com um toque e volta ($name)', (
      tester,
    ) async {
      final (fc, sc, api) = await open(
        tester,
        SharedBudgetMode.mine,
        size: Size(width, 1400),
      );
      final status = byKey('drill-shared-status-k:casa');
      Finder shows(String t) =>
          find.descendant(of: status, matching: find.text(t));
      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();
      }

      expect(shows('Pendente'), findsOneWidget);
      await tester.tap(status);
      await settle();
      expect(api.paid, ['a $bia 6000', 'b $bia 3000', 'b $caio 2000']);
      expect(shows('Pago'), findsOneWidget);
      expect(find.text(const Money(11000).format()), findsOneWidget);
      expect(text(tester, 'drill-shared-total'), const Money(1000).format());
      expect(fc.engine.currentBalance.cents, 111000);
      expect(
        fc.engine.monthTotals(ProjectionFilter.none, month).income.cents,
        100000,
      );

      // Voltar pede confirmação.
      await tester.tap(status);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(shows('Pago'), findsOneWidget);
      await tester.tap(status);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Voltar para pendente'));
      await settle();
      expect(shows('Pendente'), findsOneWidget);
      expect(text(tester, 'drill-shared-total'), const Money(12000).format());
      expect(fc.engine.currentBalance.cents, 100000);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      sc.dispose();
    });
  }

  testWidgets('no modo Total da despesa avisa que já está somado; cabe no '
      'celular', (tester) async {
    final (_, sc, _) = await open(
      tester,
      SharedBudgetMode.total,
      size: const Size(460, 1600),
    );
    expect(text(tester, 'drill-shared-note'), 'Já está somado no total acima.');
    await tester.tap(find.text('Cartão casa'));
    await tester.pumpAndSettle();
    expect(find.text('Compra a'), findsOneWidget);
    expect(tester.takeException(), isNull);
    sc.dispose();
  });

  test(
    'respeita o filtro e a fatura já paga conta no mês do pagamento',
    () async {
      final (fc, sc, _) = await setup(SharedBudgetMode.mine);
      List<String> keys(ProjectionFilter f, [YearMonth? m]) => [
        for (final g in SharedReceivableGroup.of(fc, sc, m ?? month, f)) g.key,
      ];
      expect(keys(const ProjectionFilter(cardIds: {'loja'})), ['k:loja']);
      expect(keys(const ProjectionFilter(accountIds: {'x'})), isEmpty);
      expect(
        keys(const ProjectionFilter(types: {TransactionType.expense})),
        [],
      );

      expect(keys(ProjectionFilter.none, month.add(1)), ['k:casa']);
      final inv = fc.engine.invoiceOf(
        fc.data.transactions.firstWhere((t) => t.id == 'tx-d'),
      )!;
      await fc.payInvoice(inv, inv.remaining, date: now, accountId: 'acc');
      // A compra "d" está na fatura paga hoje: passa para este mês.
      expect(keys(ProjectionFilter.none, month.add(1)), isEmpty);
      final casa = SharedReceivableGroup.of(
        fc,
        sc,
        month,
        ProjectionFilter.none,
      ).first;
      expect(casa.open, 16000);

      // Paga, continua no mês do pagamento da fatura; no filtro só do que
      // está pendente, não aparece.
      await sc.receiveMany([
        for (final r in casa.rows) (r.shared!, r.userId!, r.open),
      ], date: now);
      final after = SharedReceivableGroup.of(
        fc,
        sc,
        month,
        ProjectionFilter.none,
      ).first;
      expect(after.paid, isTrue);
      expect(after.received, 16000);
      expect(keys(ProjectionFilter.none, month.add(1)), isEmpty);
      expect(
        keys(const ProjectionFilter(statuses: {TransactionStatus.planned})),
        ['k:loja'],
      );
      sc.dispose();
    },
  );
}
