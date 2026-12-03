import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/finance_repository.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/transactions/transactions_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  late MemoryRepo repo;
  late FinanceController fc;
  late DateTime today;

  FinTransaction bill(String id, int cents, {DateTime? date}) => FinTransaction(
    id: id,
    type: TransactionType.expense,
    amount: Money(cents),
    description: 'Conta $id',
    date: date ?? today,
    accountId: 'a',
    status: TransactionStatus.pending,
  );

  setUp(() async {
    repo = MemoryRepo();
    fc = FinanceController(repo);
    await fc.load();
    await fc.saveAccount(Account(id: 'a', name: 'Conta A'));
    await fc.saveAccount(Account(id: 'b', name: 'Conta B'));
    today = fc.engine.today;
  });

  FinTransaction tx(String id) =>
      fc.data.transactions.firstWhere((t) => t.id == id);

  test(
    'baixa com juros muda data, valor e conta; estorno devolve tudo',
    () async {
      final due = Dates.addMonths(today, -1);
      await fc.saveTransaction(bill('x', 10000, date: due));
      final paidAt = Dates.dateOnly(today);
      await fc.settle(
        tx('x'),
        date: paidAt,
        accountId: 'b',
        amount: const Money(10350),
      );
      final s = tx('x');
      expect(s.status, TransactionStatus.completed);
      expect(s.date, paidAt);
      expect(s.dueDate, Dates.dateOnly(due)); // vencimento original mantido
      expect(s.amount, const Money(10350));
      expect(s.accountId, 'b');
      expect(s.settlement!.interest, const Money(350));
      expect(fc.engine.accountBalance('b'), const Money(-10350));
      // Persistido e relido do banco.
      expect(
        (repo.stores[Coll.transactions]!['x']!['settlement']
            as Map)['prevAmount'],
        10000,
      );

      await fc.unsettleMany([tx('x')]);
      final u = tx('x');
      expect(u.status, TransactionStatus.pending);
      expect(u.date, Dates.dateOnly(due));
      expect(u.dueDate, isNull);
      expect(u.amount, const Money(10000));
      expect(u.accountId, 'a');
      expect(u.settlement, isNull);
    },
  );

  test(
    'baixa parcial deixa o saldo em aberto; estorno remove o saldo',
    () async {
      await fc.saveTransaction(bill('p', 10000));
      await fc.settle(
        tx('p'),
        date: today,
        amount: const Money(4000),
        partial: true,
      );
      expect(tx('p').amount, const Money(4000));
      final rest = fc.data.transactions.where((t) => t.id != 'p').single;
      expect(rest.amount, const Money(6000));
      expect(rest.status, TransactionStatus.pending);
      expect(rest.description, 'Conta p (saldo)');
      expect(tx('p').settlement!.remainderTxId, rest.id);

      await fc.unsettleMany([tx('p')]);
      expect(fc.data.transactions.single.amount, const Money(10000));
    },
  );

  test('desconto sem baixa parcial', () async {
    await fc.saveTransaction(bill('d', 10000));
    await fc.settle(tx('d'), date: today, amount: const Money(9500));
    expect(fc.data.transactions.length, 1);
    expect(tx('d').settlement!.discount, const Money(500));
  });

  test('baixa em lote ignora cartão e já pagos', () async {
    await fc.saveTransaction(bill('1', 1000));
    await fc.saveTransaction(bill('2', 2000));
    await fc.saveTransaction(
      bill('3', 3000).copyWith(status: TransactionStatus.completed),
    );
    final n = await fc.settleMany(fc.data.transactions, date: today);
    expect(n, 2);
    expect(
      fc.data.transactions.every(
        (t) => t.status == TransactionStatus.completed,
      ),
      isTrue,
    );
    expect(tx('3').settlement, isNull);
  });

  test('ocorrência prevista de recorrência é materializada na baixa', () async {
    await fc.createRule(
      RecurringRule(
        id: 'r',
        type: TransactionType.expense,
        amount: const Money(5000),
        description: 'Internet',
        accountId: 'a',
        startDate: today,
      ),
    );
    final v = fc.engine.transactionsUntil(today).firstWhere((t) => t.isVirtual);
    await fc.settle(v, date: today);
    final saved = fc.data.transactions.single;
    expect(saved.isVirtual, isFalse);
    expect(saved.recurringId, 'r');
    expect(saved.settlement, isNotNull);
    expect(
      fc.engine.transactionsUntil(today).where((t) => t.isVirtual),
      isEmpty,
    );
  });

  testWidgets('Movimentações: selecionar vários e dar baixa', (tester) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await c.load();
      await c.saveAccount(Account(id: 'a', name: 'Conta'));
      for (final (id, cents) in [('t1', 10000), ('t2', 5000)]) {
        await c.saveTransaction(
          FinTransaction(
            id: id,
            type: TransactionType.expense,
            amount: Money(cents),
            description: 'Conta $id',
            date: c.engine.today,
            accountId: 'a',
            status: TransactionStatus.pending,
          ),
        );
      }
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: c,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const TransactionsScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tx-select')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pick-open')));
    await tester.pump();
    expect(find.text('2 selecionados'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bulk-settle')));
    await tester.pumpAndSettle();
    expect(find.text('Dar baixa em 2 títulos'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('settle-confirm')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(
      c.data.transactions.every((t) => t.status == TransactionStatus.completed),
      isTrue,
    );
    expect(c.data.transactions.every((t) => t.settlement != null), isTrue);
  });
}
