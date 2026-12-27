import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/asset.dart';
import 'package:financas_app/domain/models/debt.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/networth/networth_screen.dart';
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
  final today = Dates.today();

  Future<void> start() async {
    repo = MemoryRepo();
    fc = FinanceController(repo);
    await fc.load();
    await fc.saveAccount(
      Account(id: 'a', name: 'Conta', initialBalance: const Money(100000)),
    );
  }

  Asset tesouro() => Asset(
    id: 't',
    name: 'Tesouro Selic',
    kind: AssetKind.investment,
    value: Money.zero,
  );
  Money balance(String id) => fc.engine.accountBalance(id);
  Money total() => fc.netWorthEngine.compute(fc.assets).total;
  FinTransaction tx() => fc.data.transactions.single;
  Future<void> invest(int cents, {String? from = 'a', DateTime? date}) =>
      fc.addInvestment(
        fc.assets.firstOrNull ?? tesouro(),
        amount: Money(cents),
        date: date ?? today,
        accountId: from,
      );

  group('regras', () {
    setUp(start);

    test('sai da conta, entra no investimento e fica gravado', () async {
      await invest(30000);
      expect(balance('a'), const Money(70000));
      expect(total(), const Money(30000));
      expect(tx().type, TransactionType.expense);
      expect(fc.data.categoryById[tx().categoryId]!.name, 'Investimentos');

      await invest(20000);
      expect(fc.assets.single.value, const Money(50000));
      expect(
        fc.data.categories.where((c) => c.id == 'cat_investing').length,
        1,
      );

      final again = FinanceController(repo);
      await again.load();
      expect(again.assets.single.value, const Money(50000));
      expect(again.assets.single.moves.length, 2);
    });

    test('já estava investido: nenhum saldo muda', () async {
      await invest(30000, from: null);
      expect(balance('a'), const Money(100000));
      expect(fc.data.transactions, isEmpty);
      expect(total(), const Money(30000));
    });

    test('mudar ou excluir o lançamento acompanha no investimento', () async {
      await invest(30000);
      // O rendimento registrado depois é preservado.
      await fc.updateAssetValue(fc.assets.single, const Money(31000));

      await fc.saveTransaction(tx().copyWith(amount: const Money(40000)));
      expect(fc.assets.single.value, const Money(41000));

      await fc.setStatusInline(tx(), TransactionStatus.pending);
      expect(fc.assets.single.value, const Money(1000));
      await fc.setStatusInline(tx(), TransactionStatus.completed);
      expect(fc.assets.single.value, const Money(41000));

      await fc.deleteTransaction(tx());
      expect(fc.assets.single.value, const Money(1000));
      expect(fc.assets.single.moves, isEmpty);
      final again = FinanceController(repo);
      await again.load();
      expect(again.assets.single.value, const Money(1000));
    });

    test('data passada entra na evolução a partir daquele mês', () async {
      await invest(30000, from: null);
      await invest(10000, date: Dates.addMonths(today, -2));
      final points = fc.netWorthEngine.history(fc.assets);
      expect(points.length, 3);
      expect(points.first.value, const Money(10000));
      expect(points.last.value, const Money(40000));
    });

    test('valor zero, data futura e nome vazio são recusados', () async {
      expect(() => invest(0), throwsArgumentError);
      expect(
        () => invest(100, date: Dates.addDays(today, 1)),
        throwsArgumentError,
      );
      expect(
        () => fc.addInvestment(
          tesouro().copyWith(name: ' '),
          amount: const Money(100),
          date: today,
        ),
        throwsArgumentError,
      );
    });

    test('conta de investimentos conta no patrimônio e recebe por '
        'transferência', () async {
      await fc.saveAccount(
        Account(
          id: 'inv',
          name: 'Corretora',
          type: AccountType.investment,
          initialBalance: const Money(5000),
        ),
      );
      expect(total(), const Money(5000));
      await fc.transferToInvestment(
        fc.data.accountById['inv']!,
        amount: const Money(20000),
        date: today,
        accountId: 'a',
      );
      expect(tx().isTransfer, isTrue);
      expect(balance('a'), const Money(80000));
      expect(total(), const Money(25000));
      expect(
        fc.netWorthEngine.history(fc.assets).last.value,
        const Money(25000),
      );
    });

    test('contrato ativo da aba Dívidas desconta; arquivado não', () async {
      final d = DebtContract(
        id: 'd',
        name: 'Carro',
        outstanding: const Money(40000),
      );
      await fc.saveDebt(d);
      expect(total(), const Money(-40000));
      await fc.saveDebt(d.copyWith(archived: true));
      expect(total(), Money.zero);
    });
  });

  Future<void> open(WidgetTester tester, Size size) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(start);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const NetWorthScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    final button = find.byKey(const ValueKey('investment-save'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  for (final size in const [Size(1200, 1000), Size(360, 800)]) {
    testWidgets('lança pela tela e investe mais (${size.width.toInt()})', (
      tester,
    ) async {
      await open(tester, size);
      await tester.tap(find.byKey(const ValueKey('networth-invest')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('investment-name')),
        'Tesouro Selic',
      );
      await tester.enterText(
        find.byKey(const ValueKey('investment-amount')),
        '300,00',
      );
      await tester.pumpAndSettle();
      // Uma conta só já vem escolhida, e a tela diz o que vai acontecer.
      expect(find.byKey(const ValueKey('investment-summary')), findsOneWidget);
      await save(tester);
      expect(tester.takeException(), isNull);
      expect(balance('a'), const Money(70000));

      final tile = find.widgetWithText(ListTile, 'Tesouro Selic');
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('Atualizar valor'), findsOneWidget);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('investment-amount')),
        '100,00',
      );
      await tester.tap(find.byKey(const ValueKey('investment-existing')));
      await tester.pumpAndSettle();
      await save(tester);
      expect(fc.assets.single.value, const Money(40000));
      expect(balance('a'), const Money(70000));
    });
  }
}
