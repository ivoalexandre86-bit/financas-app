import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/transactions/transaction_details_screen.dart';
import 'package:financas_app/ui/screens/transactions/transactions_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:financas_app/ui/widgets/tx_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

/// O filtro rápido ao lado do mês está marcado.
bool quickSelected(WidgetTester tester, String name) => tester
    .widgetList<Semantics>(
      find.descendant(
        of: find.byKey(ValueKey('tx-quick-$name')),
        matching: find.byType(Semantics),
      ),
    )
    .any((s) => s.properties.selected ?? false);

void main() {
  Finder key(String value) => find.byKey(ValueKey(value));

  Future<void> chooseView(WidgetTester tester, String view) async {
    await tester.tap(key('tx-visualization'));
    await tester.pumpAndSettle();
    await tester.tap(key('tx-view-$view'));
    await tester.pumpAndSettle();
  }

  Future<FinanceController> setup(
    WidgetTester tester,
    Size size, {
    bool grid = true,
    bool demo = false,
    bool planned = false,
  }) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo(), isDemo: demo);
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      final today = fc.engine.today;
      for (final (id, desc, cents) in [
        ('t1', 'Aluguel', 210000),
        ('t2', 'Mercado', 50000),
        if (planned) ('t3', 'Seguro previsto', 23000),
      ]) {
        final notes = id == 't1' ? 'Reajuste em janeiro' : '';
        await fc.saveTransaction(
          FinTransaction(
            id: id,
            type: TransactionType.expense,
            amount: Money(cents),
            description: desc,
            date: today,
            accountId: 'a',
            status: id == 't3'
                ? TransactionStatus.planned
                : TransactionStatus.pending,
            notes: notes,
          ),
        );
      }
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const TransactionsScreen(),
        ),
      ),
    );
    await tester.pump();
    if (grid) await chooseView(tester, 'grid');
    return fc;
  }

  testWidgets('grade larga: cabeçalho, ordenação e status em lista suspensa', (
    tester,
  ) async {
    final fc = await setup(tester, const Size(1200, 800));
    expect(find.text('DATA'), findsOneWidget);
    expect(find.text('SUBCATEGORIA'), findsOneWidget);

    // Ordena por valor (maior primeiro) e depois inverte.
    await tester.tap(find.byKey(const ValueKey('grid-sort-amount')));
    await tester.pump();
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('Mercado') < y('Aluguel'), isTrue); // -500 > -2100
    await tester.tap(find.byKey(const ValueKey('grid-sort-amount')));
    await tester.pump();
    expect(y('Aluguel') < y('Mercado'), isTrue);

    // O status abre uma lista com todas as opções, sem abrir os detalhes.
    await tester.tap(find.text('Pendente').first);
    await tester.pumpAndSettle();
    expect(find.text('Prevista'), findsOneWidget);
    expect(find.text('Cancelada'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Paga').last);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(
      fc.data.transactions.where(
        (t) => t.status == TransactionStatus.completed,
      ),
      hasLength(1),
    );
    expect(find.text('Paga'), findsOneWidget);

    // Escolhe outro status direto na lista: cancelada.
    await tester.tap(find.text('Paga'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Cancelada').last);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(
      fc.data.transactions.where(
        (t) => t.status == TransactionStatus.cancelled,
      ),
      hasLength(1),
    );
  });

  testWidgets('celular: linhas compactas sem cabeçalho de colunas', (
    tester,
  ) async {
    await setup(tester, const Size(620, 900));
    expect(find.text('DATA'), findsNothing);
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text('Pendente'), findsNWidgets(2));
  });

  testWidgets('coluna de observações e configuração de colunas', (
    tester,
  ) async {
    final fc = await setup(tester, const Size(1400, 800));
    expect(find.text('OBSERVAÇÕES'), findsOneWidget);
    expect(find.text('Reajuste em janeiro'), findsOneWidget);

    // Oculta Subcategoria pela folha de configuração.
    await tester.tap(find.byKey(const ValueKey('grid-configure')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('col-visible-subcategory')));
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('grid-columns-save')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('SUBCATEGORIA'), findsNothing);
    final saved = GridColumnsConfig.fromJson(fc.data.settings.txGridColumns);
    expect(saved.isVisible(GridColumn.subcategory), isFalse);

    // Arrastar a borda do cabeçalho alarga a coluna Data.
    final before = tester.getSize(find.byKey(const ValueKey('grid-sort-date')));
    await tester.runAsync(() async {
      await tester.drag(
        find.byKey(const ValueKey('grid-resize-date')),
        const Offset(60, 0),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    final after = tester.getSize(find.byKey(const ValueKey('grid-sort-date')));
    expect(after.width, greaterThan(before.width + 30));
    final w = GridColumnsConfig.fromJson(fc.data.settings.txGridColumns).columns
        .firstWhere((c) => c.column == GridColumn.date)
        .width;
    expect(w, greaterThan(GridColumn.date.defaultWidth + 30));
  });

  testWidgets('edição direta nas células da grade', (tester) async {
    final fc = await setup(tester, const Size(1400, 800));
    FinTransaction t1() => fc.data.transactions.firstWhere((t) => t.id == 't1');
    final key = 't1-${t1().date.toIso8601String()}';

    Future<void> edit(String col, String text) async {
      await tester.tap(find.byKey(ValueKey('tx-edit-$col-$key')));
      await tester.pump();
      await tester.pump();
      await tester.enterText(find.byType(TextField), text);
      await tester.runAsync(() async {
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
    }

    await edit('description', 'Aluguel apto');
    expect(t1().description, 'Aluguel apto');
    expect(find.text('Aluguel apto'), findsOneWidget);

    await edit('amount', '2.300,50');
    expect(t1().amount, Money(230050));
    // O total de despesas é recalculado.
    expect(find.text(Money(280050).format()), findsWidgets);

    await edit('notes', 'Contrato novo');
    expect(t1().notes, 'Contrato novo');

    // Valor inválido não é gravado e mantém o campo aberto com o erro.
    await tester.tap(find.byKey(ValueKey('tx-edit-amount-$key')));
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byType(TextField), '0');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(t1().amount, Money(230050));
    // Esc desfaz.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(TextField), findsNothing);

    // Categoria pelo menu da célula.
    final root = fc.data.categories.firstWhere(
      (c) => c.kind == CategoryKind.expense && c.parentId == null,
    );
    await tester.tap(find.byKey(ValueKey('tx-edit-category-$key')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text(root.name).last);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(t1().categoryId, root.id);

    // A seta da linha abre os detalhes.
    await tester.tap(find.byKey(ValueKey('tx-open-$key')));
    await tester.pumpAndSettle();
    expect(find.text('Aluguel apto'), findsWidgets);
    expect(find.byKey(ValueKey('tx-open-$key')), findsNothing);
  });

  testWidgets('celular: descrição e valor editam na própria linha', (
    tester,
  ) async {
    final fc = await setup(tester, const Size(620, 900));
    final t2 = fc.data.transactions.firstWhere((t) => t.id == 't2');
    final key = 't2-${t2.date.toIso8601String()}';
    await tester.tap(find.byKey(ValueKey('tx-edit-amount-$key')));
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byType(TextField), '612,30');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(
      fc.data.transactions.firstWhere((t) => t.id == 't2').amount,
      Money(61230),
    );
  });

  test('preferência de colunas: JSON tolerante e reordenação', () {
    final cfg = GridColumnsConfig.fromJson([
      {'id': 'amount', 'visible': true, 'width': 5000},
      {'id': 'xyz'},
      {'id': 'date', 'visible': false, 'width': 100},
    ]);
    expect(cfg.columns.first.column, GridColumn.amount);
    expect(cfg.columns.first.width, GridColumn.maxWidth);
    expect(cfg.isVisible(GridColumn.date), isFalse);
    expect(cfg.columns, hasLength(GridColumn.values.length));
    expect(cfg.isVisible(GridColumn.notes), isTrue);

    final moved = GridColumnsConfig.standard.moved(0, 2);
    expect(moved.columns[2].column, GridColumn.date);

    var one = GridColumnsConfig.standard;
    for (final c in GridColumn.values) {
      one = one.withVisible(c, false);
    }
    expect(one.visible, hasLength(1));

    // Tela estreita: colunas de texto encolhem antes de rolar.
    // (sem dependentes a coluna "Quem usou" fica oculta, e sem
    // compartilhadas a "Divisão" e o "Valor titular" também, como nas telas)
    final l = GridLayout.of(
      1000,
      GridColumnsConfig.standard
          .showingIf(GridColumn.holder, false)
          .showingIf(GridColumn.mine, false)
          .showingIf(GridColumn.split, false),
    );
    expect(l.totalWidth, closeTo(1000, 0.01));
  });

  testWidgets('extrato padrão e cartões com acesso aos detalhes', (
    tester,
  ) async {
    final fc = await setup(tester, const Size(1200, 800), grid: false);
    expect(key('tx-statement-list'), findsOneWidget);
    expect(
      find.text(DateFormat('dd/MM/yyyy').format(fc.engine.today)),
      findsOneWidget,
    );
    expect(find.text('Aluguel'), findsOneWidget);
    expect(find.text('Mercado'), findsOneWidget);

    await chooseView(tester, 'cards');
    expect(fc.gridFilter('transactions')?['view'], 'cards');
    expect(find.text('DATA'), findsNothing);
    final card = key('tx-cards-t:t1|${fc.engine.today.toIso8601String()}');
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('Aluguel')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('Pendente')),
      findsOneWidget,
    );
    expect(find.text('Mercado'), findsOneWidget);

    // Tocar no cartão abre os detalhes, como na grade.
    await tester.tap(find.text('Aluguel'));
    await tester.pumpAndSettle();
    expect(find.byType(TransactionDetailsScreen), findsOneWidget);
  });
  testWidgets('demo: alterna os três formatos preservando o recorte', (
    tester,
  ) async {
    final fc = await setup(
      tester,
      const Size(1280, 800),
      grid: false,
      demo: true,
    );
    expect(fc.data.settings.isSampleData, isTrue);
    expect(fc.data.transactions.length, greaterThan(2));
    final count = key('tx-item-count');
    expect(count, findsOneWidget);
    final fullCount = tester.widget<Text>(count).data;
    await chooseView(tester, 'grid');
    expect(find.text('DATA'), findsOneWidget);
    expect(find.text(fullCount!), findsOneWidget);

    await tester.tap(key('tx-filters'));
    await tester.pumpAndSettle();
    await tester.tap(key('tx-filter-statuses-open'));
    await tester.tap(key('tx-filters-done'));
    await tester.pumpAndSettle();
    final filteredCount = key('tx-item-count');
    expect(filteredCount, findsOneWidget);
    final result = tester.widget<Text>(filteredCount).data!;
    expect(result, endsWith('no recorte'));
    expect(result.split(' ').first, isNot(fullCount.split(' ').first));
    for (final view in ['cards', 'statement']) {
      await chooseView(tester, view);
      expect(key('tx-$view-list'), findsOneWidget);
      expect(find.text(result), findsOneWidget);
      expect(quickSelected(tester, 'open'), isTrue);
    }
  });

  for (final size in [const Size(1280, 800), const Size(360, 740)]) {
    testWidgets('filtros com confirmação em ${size.width.toInt()} px', (
      tester,
    ) async {
      await setup(tester, size, grid: false, planned: true);
      Future<void> open() async {
        await tester.tap(key('tx-filters'));
        await tester.pumpAndSettle();
      }

      Future<void> tap(String name) async {
        await tester.tap(key(name));
        await tester.pumpAndSettle();
      }

      await open();
      // O filtro usa o mesmo nome de status do lançamento e da ajuda.
      expect(
        find.descendant(
          of: key('tx-filter-statuses-planned'),
          matching: find.text('Prevista'),
        ),
        findsOneWidget,
      );
      expect(find.text('Planejada'), findsNothing);
      await tap('tx-filter-statuses-pending');
      await tap('tx-filters-close');
      expect(find.text('Seguro previsto'), findsOneWidget);
      expect(key('tx-active-filters'), findsNothing);

      await open();
      await tap('tx-filter-statuses-pending');
      await tap('tx-filters-done');
      expect(find.text('Seguro previsto'), findsNothing);
      expect(find.text('Mercado'), findsOneWidget);
      expect(find.text('Situação: Pendente'), findsOneWidget);

      await open();
      await tap('tx-filters-clear');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(key('tx-filters-close'), findsNothing);
      expect(find.text('Seguro previsto'), findsNothing);

      await open();
      await tap('tx-filter-statuses-open');
      await tap('tx-filters-done');
      expect(find.text('Mercado'), findsOneWidget);
      expect(find.text('Seguro previsto'), findsOneWidget);
      expect(quickSelected(tester, 'open'), isTrue);

      if (size.width > 760) {
        await open();
        await tap('tx-filters-clear');
        await tester.tapAt(const Offset(20, 200));
        await tester.pumpAndSettle();
        expect(quickSelected(tester, 'open'), isTrue);
      }

      await open();
      await tap('tx-filters-clear');
      await tap('tx-filters-done');
      expect(key('tx-active-filters'), findsNothing);
      expect(find.text('Seguro previsto'), findsOneWidget);
      await chooseView(tester, 'cards');
      expect(key('tx-cards-list'), findsOneWidget);
      expect(find.text('Seguro previsto'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
