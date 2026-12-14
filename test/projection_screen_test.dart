import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/scenario.dart';
import 'package:financas_app/core/dates.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/projection/drilldown_screen.dart';
import 'package:financas_app/ui/screens/projection/projection_screen.dart';
import 'package:financas_app/ui/screens/transactions/transaction_form_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:financas_app/ui/widgets/tx_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  testWidgets('projeção mostra KPIs no topo e grade no estilo de Transações', (
    tester,
  ) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      await fc.saveTransaction(
        FinTransaction(
          id: 'r',
          type: TransactionType.income,
          amount: const Money(100000),
          description: 'Salário',
          date: DateTime.now(),
          accountId: 'a',
        ),
      );
      await fc.saveTransaction(
        FinTransaction(
          id: 'd',
          type: TransactionType.expense,
          amount: const Money(150000),
          description: 'Aluguel',
          date: DateTime.now(),
          accountId: 'a',
        ),
      );
    });

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ProjectionScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('proj-kpi-income')), findsOneWidget);
    expect(find.byKey(const ValueKey('proj-kpi-expenses')), findsOneWidget);
    expect(find.byKey(const ValueKey('proj-kpi-net')), findsOneWidget);
    expect(find.byKey(const ValueKey('proj-kpi-balance')), findsOneWidget);
    expect(find.text('1 de 6 meses negativos'), findsOneWidget);
    expect(find.text('Resumo do período'), findsNothing);

    // KPIs acima da grade, que usa o painel neon de Transações.
    expect(find.byType(GridPanel), findsOneWidget);
    expect(find.text('INDICADOR'), findsOneWidget);
    final kpiY = tester
        .getTopLeft(find.byKey(const ValueKey('proj-kpi-net')))
        .dy;
    final gridY = tester.getTopLeft(find.byType(GridPanel)).dy;
    expect(kpiY, lessThan(gridY));
    expect(find.text('Saldo acumulado'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'detalhe resume por conta/cartão, alterna para categoria e abre a grade',
    (tester) async {
      Intl.defaultLocale = 'pt_BR';
      await initializeDateFormatting('pt_BR');
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fc = FinanceController(MemoryRepo());
      await tester.runAsync(() async {
        await fc.load();
        await fc.saveAccount(Account(id: 'a', name: 'Conta'));
        final cats = fc.data.categories
            .where((c) => c.parentId == null && c.kind == CategoryKind.expense)
            .take(2)
            .toList();
        for (final (i, c) in cats.indexed) {
          await fc.saveTransaction(
            FinTransaction(
              id: 'd$i',
              type: TransactionType.expense,
              amount: Money(10000 * (i + 1)),
              description: 'Despesa $i',
              date: DateTime.now(),
              accountId: 'a',
              categoryId: c.id,
            ),
          );
        }
      });

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fc,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: DrilldownScreen(
              month: YearMonth.now(),
              row: DrillRow.expenses,
            ),
          ),
        ),
      );
      await tester.pump();

      // Primeiro nível: grade-resumo por conta/cartão (uma conta).
      expect(find.byKey(const ValueKey('drill-group-row-a:a')), findsOneWidget);
      expect(find.text('Total · 2 itens'), findsOneWidget);

      // Botão alterna para categorias (duas linhas).
      await tester.tap(find.text('Categoria').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drill-group-row-a:a')), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey &&
              '${(w.key as ValueKey).value}'.startsWith('drill-group-row-'),
        ),
        findsNWidgets(2),
      );
      await tester.tap(find.text('Conta e cartão'));
      await tester.pumpAndSettle();

      // Linha da conta abre a grade com os lançamentos dela.
      await tester.tap(find.byKey(const ValueKey('drill-group-row-a:a')));
      await tester.pumpAndSettle();
      expect(find.byType(GridHeader), findsOneWidget);
      expect(find.text('Despesa 0'), findsOneWidget);
      expect(find.text('Despesa 1'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('drill-total')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('drill-total')));
      await tester.pumpAndSettle();

      // Próximo nível: grade no estilo de Transações com os dois lançamentos.
      expect(find.byType(GridPanel), findsOneWidget);
      expect(find.byType(GridHeader), findsOneWidget);
      expect(find.text('Despesa 0'), findsOneWidget);
      expect(find.text('Despesa 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'escopo de conta: mostra o seletor e não aplica o cenário à conta',
    (tester) async {
      Intl.defaultLocale = 'pt_BR';
      await initializeDateFormatting('pt_BR');
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fc = FinanceController(MemoryRepo());
      await tester.runAsync(() async {
        await fc.load();
        await fc.saveAccount(
          Account(id: 'eu', name: 'Minha', initialBalance: const Money(50000)),
        );
        await fc.saveAccount(
          Account(
            id: 'casal',
            name: 'Casal',
            initialBalance: const Money(30000),
            joint: true,
          ),
        );
        await fc.saveTransaction(
          FinTransaction(
            id: 't3',
            type: TransactionType.transfer,
            amount: const Money(5000),
            description: 'Aporte',
            date: DateTime.now(),
            accountId: 'eu',
            destinationAccountId: 'casal',
            status: TransactionStatus.completed,
          ),
        );
        await fc.saveScenario(
          PlanScenario(
            id: 's1',
            name: 'Plano',
            flows: [
              ScenarioFlow(
                id: 'f1',
                date: DateTime.now(),
                amount: const Money(100000),
                description: 'Bônus',
              ),
            ],
          ),
        );
        fc.selectScenario('s1');
        fc.setAccountScope('eu');
      });

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fc,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const ProjectionScreen(),
          ),
        ),
      );
      await tester.pump();

      // Com 2+ contas, o seletor aparece; com uma conta escopada, o cenário
      // (fluxos globais) não se aplica e a barra de cenário some.
      expect(
        find.byKey(const ValueKey('account-scope-picker')),
        findsOneWidget,
      );
      expect(find.byType(ScenarioBar), findsNothing);
      // E o Tudo/Titular/Casal some no escopo de uma conta.
      expect(find.byKey(const ValueKey('proj-balance-view')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('botão Lançar abre o formulário de despesa ou receita', (
    tester,
  ) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ProjectionScreen(),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('proj-new-entry')));
    await tester.pumpAndSettle();
    expect(find.text('Despesa'), findsOneWidget);
    expect(find.text('Receita'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('proj-new-income')));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionFormScreen), findsOneWidget);
    final form = tester.widget<TransactionFormScreen>(
      find.byType(TransactionFormScreen),
    );
    expect(form.initialType, TransactionType.income);
    expect(YearMonth.of(form.initialDate!), YearMonth.now());
    expect(tester.takeException(), isNull);
  });
}
