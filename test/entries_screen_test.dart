import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/core/dates.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/ui/screens/transactions/entries_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  Future<FinanceController> setup(
    WidgetTester tester, {
    Map<String, Object?>? txFilter,
  }) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      final today = fc.engine.today;
      for (final (id, desc, type) in [
        ('t1', 'Aluguel', TransactionType.expense),
        ('t2', 'Salário', TransactionType.income),
        (
          'oe_expense_${today.year}-${today.month.toString().padLeft(2, '0')}',
          'Outras despesas do mês',
          TransactionType.expense,
        ),
      ]) {
        await fc.saveTransaction(
          FinTransaction(
            id: id,
            type: type,
            amount: Money(10000),
            description: desc,
            date: today,
            accountId: 'a',
            status: TransactionStatus.pending,
          ),
        );
      }
      if (txFilter != null) await fc.saveGridFilter('transactions', txFilter);
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const EntriesScreen(),
        ),
      ),
    );
    await tester.pump();
    return fc;
  }

  testWidgets('lista única com resumo e atalho por origem', (tester) async {
    final fc = await setup(tester);
    await tester.runAsync(
      () => fc.saveOtherEntry(
        OtherEntry(
          id: 'despesa-teste',
          description: 'Material dividido',
          type: TransactionType.expense,
          month: YearMonth.of(fc.engine.today),
          amount: 12000,
          linked: false,
          allocations: const [Allocation('visitante', AllocMode.fixed, 5000)],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Movimentações'), findsOneWidget);
    expect(find.byKey(const ValueKey('entries-views')), findsNothing);
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text('Material dividido'), findsOneWidget);
    expect(
      find.text('Total de outras despesas: ${Money(12000).format()}'),
      findsOneWidget,
    );
    expect(find.text('A receber: ${Money(5000).format()}'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('movements-summary')));
    await tester.pumpAndSettle();
    expect(find.text('Por pessoa'), findsOneWidget);

    EntriesScreen.requested.value = EntriesView.other;
    await tester.pumpAndSettle();
    expect(find.text('Aluguel'), findsNothing);
    expect(find.text('Material dividido'), findsWidgets);
    expect(EntriesScreen.requested.value, isNull);
    await tester.tap(find.byKey(const ValueKey('movements-summary')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tx-options')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tx-view-grid')));
    await tester.pumpAndSettle();
    expect(find.text('ORIGEM'), findsOneWidget);
    expect(find.text('Material dividido'), findsOneWidget);
    expect(fc.gridFilter('transactions')?['origins'], [
      'otherExpense',
      'shared',
    ]);
  });

  testWidgets('compras divididas no mesmo cartão viram uma linha', (
    tester,
  ) async {
    final fc = await setup(tester);
    final month = YearMonth.of(fc.engine.today);
    await tester.runAsync(() async {
      await fc.saveCard(
        CreditCard(id: 'casa', name: 'Casa', closingDay: 25, dueDay: 5),
      );
      for (final (id, desc, cents) in [
        ('m1', 'Mercado dividido', 9000),
        ('m2', 'Feira dividida', 3000),
      ]) {
        await fc.saveOtherEntry(
          OtherEntry(
            id: id,
            description: desc,
            type: TransactionType.expense,
            month: month,
            amount: cents,
            linked: false,
            cardId: 'casa',
            allocations: [Allocation('visitante', AllocMode.fixed, cents ~/ 3)],
          ),
        );
      }
    });
    await tester.pumpAndSettle();
    // Abre na tabela, com os indicadores no topo e as colunas à mão.
    for (final k in ['income', 'expenses', 'net', 'open']) {
      expect(find.byKey(ValueKey('tx-kpi-$k')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('tx-columns')), findsOneWidget);
    // Extrato visual (Movimentações abre na tabela).
    await tester.tap(find.byKey(const ValueKey('tx-options')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tx-view-statement')));
    await tester.pumpAndSettle();

    // Uma linha só para o cartão, com o total e o que falta receber.
    expect(find.text('Mercado dividido'), findsNothing);
    expect(find.text('Feira dividida'), findsNothing);
    final row = find.textContaining('Casa – ');
    expect(row, findsOneWidget);
    expect(find.textContaining('2 compras'), findsOneWidget);
    expect(
      find.textContaining('A receber ${Money(4000).format()}'),
      findsOneWidget,
    );

    // Os detalhes listam cada compra.
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('card-group-sheet')), findsOneWidget);
    expect(find.text('Mercado dividido'), findsOneWidget);
    expect(find.text('Feira dividida'), findsOneWidget);
    expect(find.text('Total: ${Money(12000).format()}'), findsOneWidget);
    Navigator.of(tester.element(find.text('Feira dividida'))).pop();
    await tester.pumpAndSettle();

    // Na Tabela detalhada também é uma linha só.
    await tester.tap(find.byKey(const ValueKey('tx-options')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tx-view-grid')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Casa – '), findsOneWidget);
    expect(find.text('2 compras'), findsOneWidget);
    expect(find.text('Mercado dividido'), findsNothing);

    // Na busca, cada compra volta a aparecer.
    await tester.tap(find.byTooltip('Buscar'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'divid');
    await tester.pumpAndSettle();
    expect(find.text('Mercado dividido'), findsOneWidget);
    expect(find.text('Feira dividida'), findsOneWidget);
    expect(find.textContaining('Casa – '), findsNothing);
  });

  Future<void> twoOnCard(
    WidgetTester tester,
    FinanceController fc, {
    bool oneShared = false,
  }) async {
    final month = YearMonth.of(fc.engine.today);
    await tester.runAsync(() async {
      await fc.saveCard(
        CreditCard(id: 'casa', name: 'Casa', closingDay: 25, dueDay: 5),
      );
      for (final (id, desc, cents) in [
        ('m1', 'Mercado dividido', 9000),
        ('m2', 'Feira dividida', 3000),
      ]) {
        await fc.saveOtherEntry(
          OtherEntry(
            id: id,
            description: desc,
            type: id == 'm2' && oneShared
                ? TransactionType.income
                : TransactionType.expense,
            month: month,
            amount: cents,
            linked: false,
            cardId: 'casa',
            categoryId: id == 'm2' && oneShared ? null : 'cat_other_expense',
            allocations: [Allocation('visitante', AllocMode.fixed, cents ~/ 3)],
          ),
        );
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets('filtro rápido de categoria mostra as compras uma a uma', (
    tester,
  ) async {
    final fc = await setup(
      tester,
      txFilter: {'quickCategory': 'cat_other_expense'},
    );
    await twoOnCard(tester, fc);
    expect(find.textContaining('Casa – '), findsNothing);
    expect(find.text('Mercado dividido'), findsOneWidget);
    expect(find.text('Feira dividida'), findsOneWidget);
  });

  testWidgets('filtro rápido Cartão continua mostrando as faturas', (
    tester,
  ) async {
    final fc = await setup(tester, txFilter: {'quickCategory': 'card'});
    await tester.runAsync(() async {
      await fc.saveSettings(fc.data.settings.copyWith(groupCardInvoices: true));
      await fc.saveCard(
        CreditCard(id: 'casa', name: 'Casa', closingDay: 5, dueDay: 20),
      );
      // Fecha dia 5 e vence dia 20: a fatura é deste mês.
      await fc.saveTransaction(
        FinTransaction(
          id: 'c1',
          type: TransactionType.expense,
          amount: Money(5000),
          description: 'Compra no cartão',
          date: DateTime(fc.engine.today.year, fc.engine.today.month),
          cardId: 'casa',
        ),
      );
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Casa'), findsWidgets);
    expect(find.text('Aluguel'), findsNothing);
  });
  testWidgets('receita no cartão não entra no grupo de despesas', (
    tester,
  ) async {
    final fc = await setup(tester);
    await twoOnCard(tester, fc, oneShared: true);
    // Uma despesa e uma receita: não há duas da mesma origem para juntar.
    expect(find.textContaining('Casa – '), findsNothing);
    expect(find.text('Mercado dividido'), findsOneWidget);
  });
  Finder quick(String name) => find.byKey(ValueKey('tx-quick-$name'));

  testWidgets('filtro de tipo lembrado aparece marcado ao lado do mês', (
    tester,
  ) async {
    // Filtro de tipo "Despesa" esquecido no painel (lembrado entre visitas).
    final fc = await setup(
      tester,
      txFilter: {
        'types': ['expense'],
      },
    );
    expect(find.text('Salário'), findsNothing);
    expect(
      tester.getSemantics(find.text('Despesas')),
      isSemantics(isSelected: true, isButton: true),
    );
    // Sem etiqueta repetida: o próprio filtro rápido mostra e desmarca.
    expect(find.byTooltip('Remover filtro'), findsNothing);

    await tester.tap(quick('expense'));
    await tester.pumpAndSettle();
    expect(find.text('Salário'), findsOneWidget);
    expect(fc.gridFilter('transactions')!['types'], isEmpty);
  });

  testWidgets('filtros rápidos de movimento e situação', (tester) async {
    final fc = await setup(tester);
    final today = fc.engine.today;
    await tester.runAsync(
      () => fc.saveTransaction(
        FinTransaction(
          id: 't3',
          type: TransactionType.expense,
          amount: Money(5000),
          description: 'Farmácia',
          date: today,
          accountId: 'a',
          status: TransactionStatus.completed,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Na mesma linha do mês.
    expect(
      tester.getCenter(quick('income')).dy,
      closeTo(tester.getCenter(find.byTooltip('Próximo mês')).dy, 2),
    );

    await tester.tap(quick('income'));
    await tester.pumpAndSettle();
    expect(find.text('Salário'), findsOneWidget);
    expect(find.text('Aluguel'), findsNothing);

    // Mais de um movimento ao mesmo tempo.
    await tester.tap(quick('expense'));
    await tester.pumpAndSettle();
    expect(find.text('Salário'), findsOneWidget);
    expect(find.text('Aluguel'), findsOneWidget);

    await tester.tap(quick('open'));
    await tester.pumpAndSettle();
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text('Farmácia'), findsNothing);

    // Concluídas troca a situação; tocar de novo desmarca.
    await tester.tap(quick('done'));
    await tester.pumpAndSettle();
    expect(find.text('Aluguel'), findsNothing);
    expect(find.text('Farmácia'), findsOneWidget);
    expect(fc.gridFilter('transactions')!['statuses'], ['completed']);
    await tester.tap(quick('done'));
    await tester.pumpAndSettle();
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text('Farmácia'), findsOneWidget);
  });

  testWidgets('no celular os filtros rápidos ficam abaixo do mês', (
    tester,
  ) async {
    await setup(tester);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(quick('income')).dy,
      greaterThan(tester.getCenter(find.byTooltip('Próximo mês')).dy),
    );
    await tester.ensureVisible(quick('done'));
    await tester.pumpAndSettle();
    await tester.tap(quick('done'));
    await tester.pumpAndSettle();
    expect(find.text('Aluguel'), findsNothing);
  });

  testWidgets('tipo de registro no painel e remoção pelo cabeçalho', (
    tester,
  ) async {
    final fc = await setup(tester);
    final origin = find.byKey(const ValueKey('tx-filter-origins-otherExpense'));
    await tester.tap(find.byKey(const ValueKey('tx-filters')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(origin);
    await tester.pumpAndSettle();
    expect(find.text('Transação (2)'), findsOneWidget);
    await tester.tap(origin);
    await tester.tap(find.byKey(const ValueKey('tx-filters-done')));
    await tester.pumpAndSettle();

    expect(find.text('Aluguel'), findsNothing);
    expect(find.text('Salário'), findsNothing);
    expect(find.text('Outras despesas do mês'), findsOneWidget);
    expect(fc.gridFilter('transactions')!['origins'], ['otherExpense']);

    await tester.tap(find.byTooltip('Remover filtro'));
    await tester.pumpAndSettle();
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text('Salário'), findsOneWidget);
  });
}
