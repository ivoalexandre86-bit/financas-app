import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/cards/invoice_details_screen.dart';
import 'package:financas_app/ui/screens/cards/invoice_purchases.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:financas_app/ui/widgets/tx_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/shared_controller.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

void main() {
  Future<(FinanceController, YearMonth)> setup(WidgetTester tester) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    final fc = FinanceController(MemoryRepo());
    late YearMonth month;
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      await fc.saveCard(
        CreditCard(id: 'c6', name: 'C6', closingDay: 25, dueDay: 5),
      );
      // Fatura que fecha no próximo mês: compras de 26/(mês-1) a 24/(mês).
      month = YearMonth.now().next;
      final start = Dates.clampedDate(
        month.previous.year,
        month.previous.month,
        26,
      );
      final cats = fc.data.categories
          .where((c) => c.kind == CategoryKind.expense && c.parentId == null)
          .toList();
      await fc.saveTransaction(
        FinTransaction(
          id: 'big',
          type: TransactionType.expense,
          amount: const Money(30000),
          description: 'Mercado',
          notes: 'compra do mês',
          date: start,
          cardId: 'c6',
          categoryId: cats[0].id,
          status: TransactionStatus.pending,
        ),
      );
      await fc.saveTransaction(
        FinTransaction(
          id: 'small',
          type: TransactionType.expense,
          amount: const Money(10000),
          description: 'Cinema',
          date: start.add(const Duration(days: 1)),
          cardId: 'c6',
          categoryId: cats[1].id,
          status: TransactionStatus.pending,
        ),
      );
      await fc.createInstallmentPurchase(
        InstallmentGroup(
          id: 'g',
          description: 'Notebook',
          totalAmount: const Money(120000),
          count: 12,
          purchaseDate: start.add(const Duration(days: 2)),
          cardId: 'c6',
          categoryId: cats[0].id,
        ),
      );
    });
    return (fc, month);
  }

  Widget app(FinanceController fc, YearMonth month) =>
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: InvoiceDetailsScreen(cardId: 'c6', month: month),
        ),
      );

  testWidgets('fatura mostra indicadores e grade de compras', (tester) async {
    final (fc, month) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1600, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc, month));
    await tester.pump();

    // Indicadores.
    expect(find.byKey(const ValueKey('invoice-kpi-count')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('invoice-kpi-biggest')),
        matching: find.text('Mercado'),
      ),
      findsOneWidget,
    );
    // Parcela 1/12 de R$ 100,00: R$ 1.100,00 ainda por vir.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('invoice-kpi-installments')),
        matching: find.textContaining('1.100,00'),
      ),
      findsOneWidget,
    );

    // Grade com cabeçalho, tipo, observação, % e total.
    expect(find.byKey(const ValueKey('invoice-sort-amount')), findsOneWidget);
    expect(find.text('Parcela 1/12'), findsOneWidget);
    expect(find.text('À vista'), findsNWidgets(2));
    expect(find.text('compra do mês'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget); // 300 de 500
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('invoice-footer')),
        matching: find.textContaining('500,00'),
      ),
      findsOneWidget,
    );

    // Ordena por valor (maior primeiro).
    await tester.tap(find.byKey(const ValueKey('invoice-sort-amount')));
    await tester.pump();
    final y = {
      for (final d in ['Mercado', 'Notebook', 'Cinema'])
        d: tester.getTopLeft(find.text(d).last).dy,
    };
    expect(y['Mercado']! < y['Notebook']!, isTrue);
    expect(y['Notebook']! < y['Cinema']!, isTrue);

    // Busca filtra as linhas e o total.
    await tester.enterText(
      find.byKey(const ValueKey('invoice-search')),
      'cine',
    );
    await tester.pump();
    expect(find.text('Notebook'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('invoice-footer')),
        matching: find.textContaining('100,00'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('descrição é editada direto na grade da fatura', (tester) async {
    final (fc, month) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1600, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc, month));
    await tester.pump();

    final cell = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(
            'invoice-edit-description-small',
          ),
    );
    await tester.tap(cell);
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Cinema IMAX');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(
      fc.data.transactions.firstWhere((t) => t.id == 'small').description,
      'Cinema IMAX',
    );
  });

  testWidgets('celular usa linhas compactas', (tester) async {
    final (fc, month) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc, month));
    await tester.pump();
    expect(find.byKey(const ValueKey('invoice-sort-amount')), findsNothing);
    expect(find.text('Mercado'), findsWidgets);
    expect(find.text('Parcela 1/12'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fatura: coluna Divisão mostra o grupo e compartilha o resto', (
    tester,
  ) async {
    final (fc, month) = await setup(tester);
    const me = 'u-ana';
    final g = ShareGroup(
      id: 'g1',
      name: 'Casa',
      ownerId: me,
      myRole: ShareRole.owner,
      members: const [
        ShareMember(userId: me, name: 'Ana', role: ShareRole.owner),
        ShareMember(userId: 'u-bia', name: 'Bia'),
      ],
      categories: const [
        ShareCategory(
          id: 'c',
          name: 'Casa',
          percentages: {me: 6000, 'u-bia': 4000},
        ),
      ],
      expenses: [
        SharedExpense(
          id: 'e1',
          groupId: 'g1',
          ownerId: me,
          categoryId: 'c',
          categoryName: 'Casa',
          description: 'Mercado',
          total: 30000,
          date: DateTime(2026, 1, 1),
          source: 'card',
          sourceKey: 'big',
          allocations: const [
            ShareAllocation(me, 6000, 18000),
            ShareAllocation('u-bia', 4000, 12000),
          ],
        ),
      ],
    );
    final api = _SplitApi(SharedState(userId: me, groups: [g]));
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(1800, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider<SharedController>.value(
        value: sc,
        child: app(fc, month),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('invoice-sort-split')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoice-split-big')), findsOneWidget);
    expect(find.text('Casa 60/40'), findsOneWidget);
    // Uma coluna para cada pessoa do grupo, com % e valor.
    expect(find.byKey(const ValueKey('invoice-sort-p:u-ana')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoice-sort-p:u-bia')), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('invoice-footer-person-u-bia')),
          )
          .data,
      Money(12000).format(),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('person-amt-e1-u-ana')))
          .data,
      Money(18000).format(),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('person-amt-e1-u-bia')))
          .data,
      Money(12000).format(),
    );
    expect(find.byKey(const ValueKey('invoice-share-small')), findsOneWidget);
    // O % é editado direto na célula: a outra pessoa fica com o resto.
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('person-pct-e1-u-ana')),
        matching: find.byType(TextField),
      ),
      '70',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(api.overrides, [
      {
        'e1': {me: 7000, 'u-bia': 3000},
      },
    ]);
    // A coluna de uma pessoa pode ser ocultada na janela de colunas.
    await tester.tap(find.byKey(const ValueKey('invoice-columns')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('invoice-col-p:u-bia')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('invoice-col-visible-p:u-bia')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('invoice-columns-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('invoice-sort-p:u-bia')), findsNothing);
    expect(find.byKey(const ValueKey('invoice-sort-p:u-ana')), findsOneWidget);
    expect(InvoiceColumnsConfig.of(fc).setting('p:u-bia')!.visible, isFalse);
    sc.dispose();
  });

  testWidgets('colunas: ocultar, reordenar e largura ficam salvas', (
    tester,
  ) async {
    final (fc, month) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1800, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc, month));
    await tester.pump();
    expect(find.byKey(const ValueKey('invoice-sort-notes')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('invoice-columns')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('invoice-col-visible-notes')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('invoice-columns-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('invoice-sort-notes')), findsNothing);
    var cfg = InvoiceColumnsConfig.of(fc);
    expect(cfg.columns.firstWhere((c) => c.id == 'notes').visible, isFalse);
    // Arrastar a borda muda a largura da coluna.
    final before = tester
        .getSize(find.byKey(const ValueKey('invoice-sort-category')))
        .width;
    await tester.drag(
      find.byKey(const ValueKey('invoice-resize-category')),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    final after = tester
        .getSize(find.byKey(const ValueKey('invoice-sort-category')))
        .width;
    expect(after, greaterThan(before + 30));
    cfg = InvoiceColumnsConfig.of(fc);
    expect(
      cfg.columns.firstWhere((c) => c.id == 'category').width,
      greaterThan(InvoiceColumn.category.width + 30),
    );
    // Ordem e JSON tolerante; "Divisão" antiga (larga) volta ao padrão.
    final moved = InvoiceColumnsConfig([
      ...InvoiceColumnsConfig.standard.columns.skip(1),
      InvoiceColumnsConfig.standard.columns.first,
    ]);
    final back = InvoiceColumnsConfig.fromJson(moved.toJson());
    expect(back.columns.last.id, 'date');
    expect(
      InvoiceColumnsConfig.fromJson([
        {'id': 'split', 'width': 340},
        {'id': 'p:u-x', 'width': 180, 'visible': false},
      ]).setting('split')!.width,
      InvoiceColumn.split.width,
    );
    final tolerant = InvoiceColumnsConfig.fromJson([
      {'id': 'xyz'},
      {'id': 'amount', 'visible': true, 'width': 200},
    ]);
    expect(tolerant.columns, hasLength(InvoiceColumn.values.length));
    expect(tolerant.columns.firstWhere((c) => c.id == 'amount').width, 200);
  });

  testWidgets('resumo da fatura pode ser minimizado e fica lembrado', (
    tester,
  ) async {
    final (fc, month) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1600, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc, month));
    await tester.pump();
    expect(find.byKey(const ValueKey('invoice-kpi-count')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('invoice-collapse-head')));
    await tester.pump();
    expect(find.byKey(const ValueKey('invoice-head-compact')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoice-kpi-count')), findsNothing);
    expect(find.text('Fechamento'), findsNothing);
    // Reabrir a tela mantém minimizado.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(fc, month));
    await tester.pump();
    expect(find.byKey(const ValueKey('invoice-head-compact')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('invoice-head-compact')));
    await tester.pump();
    expect(find.text('Fechamento'), findsOneWidget);
  });

  testWidgets('divisão fora de 100%: linha vermelha, aviso e correção', (
    tester,
  ) async {
    final (fc, month) = await setup(tester);
    const me = 'u-ana';
    final g = ShareGroup(
      id: 'g1',
      name: 'Casa',
      ownerId: me,
      myRole: ShareRole.owner,
      members: const [
        ShareMember(userId: me, name: 'Ana', role: ShareRole.owner),
        ShareMember(userId: 'u-bia', name: 'Bia'),
        ShareMember(userId: 'u-caio', name: 'Caio'),
      ],
      categories: const [
        ShareCategory(
          id: 'c',
          name: 'Casa',
          percentages: {me: 2000, 'u-bia': 4000, 'u-caio': 4000},
        ),
      ],
      expenses: [
        SharedExpense(
          id: 'e1',
          groupId: 'g1',
          ownerId: me,
          categoryId: 'c',
          categoryName: 'Casa',
          description: 'Mercado',
          total: 30000,
          date: DateTime(2026, 1, 1),
          source: 'card',
          sourceKey: 'big',
          allocations: const [
            ShareAllocation(me, 2000, 6000),
            ShareAllocation('u-bia', 4000, 12000),
            ShareAllocation('u-caio', 4000, 12000),
          ],
        ),
      ],
    );
    final api = _SplitApi(SharedState(userId: me, groups: [g]));
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(2000, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider<SharedController>.value(
        value: sc,
        child: app(fc, month),
      ),
    );
    await tester.pump();
    // Bia 90%: o dono não consegue absorver (soma 150%).
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('person-pct-e1-u-bia')),
        matching: find.byType(TextField),
      ),
      '90',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(api.overrides, isEmpty);
    expect(
      find.byKey(const ValueKey('invoice-split-off-banner')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('invoice-split-imbalance-big')),
      findsOneWidget,
    );
    expect(find.textContaining('sobram 50'), findsOneWidget);
    final shell = tester.widget<GridRowShell>(
      find.byKey(const ValueKey('invoice-row-big')),
    );
    expect(shell.tint, isNotNull);
    // "Só estas" deixa só a compra com problema.
    await tester.tap(find.byKey(const ValueKey('invoice-only-off')));
    await tester.pump();
    expect(find.byKey(const ValueKey('invoice-row-small')), findsNothing);
    // Correção rápida: manter Bia em 90% e dividir o resto.
    await tester.tap(find.byKey(const ValueKey('invoice-split-fix-big')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ajustar Bia para 40'), findsOneWidget);
    await tester.tap(find.textContaining('Manter Bia em 90'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(api.overrides, [
      {
        'e1': {me: 333, 'u-bia': 9000, 'u-caio': 667},
      },
    ]);
    expect(
      find.byKey(const ValueKey('invoice-split-off-banner')),
      findsNothing,
    );
    sc.dispose();
  });
}

class _SplitApi extends FakeSharedApi {
  final overrides = <Map<String, Object?>>[];
  _SplitApi(super.current);

  @override
  Future<void> updateExpense(String id, Map<String, Object?> body) async {
    overrides.add({id: body['override']});
  }
}
