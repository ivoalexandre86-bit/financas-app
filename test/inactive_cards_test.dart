import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/cards/invoices_screen.dart';
import 'package:financas_app/ui/screens/projection/projection_filters_screen.dart';
import 'package:financas_app/ui/screens/transactions/entries_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:financas_app/ui/widgets/filters_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

/// Cartões inativos somem das listas e filtros; o filtro "Contas e cartões
/// inativos → Mostrar" traz o histórico de volta.
void main() {
  Future<FinanceController> setup(
    WidgetTester tester, {
    String? filterKey,
    Map<String, Object?>? filter,
  }) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      await fc.saveCard(
        CreditCard(id: 'novo', name: 'Cartão Novo', closingDay: 25, dueDay: 5),
      );
      await fc.saveCard(
        CreditCard(
          id: 'velho',
          name: 'Cartão Velho',
          closingDay: 25,
          dueDay: 5,
          active: false,
        ),
      );
      for (final (id, card) in [('p1', 'novo'), ('p2', 'velho')]) {
        await fc.saveTransaction(
          FinTransaction(
            id: id,
            type: TransactionType.expense,
            amount: const Money(10000),
            description: 'Compra $card',
            date: DateTime(fc.today.year, fc.today.month - 1, 1),
            cardId: card,
          ),
        );
      }
      if (filter != null) await fc.saveGridFilter(filterKey!, filter);
    });
    return fc;
  }

  Widget app(FinanceController fc, Widget home) => ChangeNotifierProvider.value(
    value: fc,
    child: MaterialApp(theme: AppTheme.light(), home: home),
  );

  test('controlador identifica conta/cartão inativo', () async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    await fc.saveCard(
      CreditCard(id: 'x', name: 'X', closingDay: 1, dueDay: 10, active: false),
    );
    await fc.saveAccount(Account(id: 'a', name: 'A'));
    expect(fc.isInactiveCard('x'), isTrue);
    expect(fc.isInactiveCard(null), isFalse);
    expect(fc.isInactiveLocation('c:x'), isTrue);
    expect(fc.isInactiveLocation('a:a'), isFalse);
  });

  testWidgets('faturas: cartão inativo só com "Mostrar"', (tester) async {
    final fc = await setup(tester);
    await tester.pumpWidget(app(fc, const InvoicesScreen()));
    await tester.pump();
    expect(find.text('Cartão Novo'), findsWidgets);
    expect(find.text('Cartão Velho'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('invoices-filters')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('invoices-filter-inactive-dropdown-false')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mostrar').last);
    await tester.pumpAndSettle();
    expect(find.text('Cartão Velho', skipOffstage: false), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('movimentações: compras do cartão inativo ficam ocultas', (
    tester,
  ) async {
    final fc = await setup(tester);
    await tester.runAsync(
      () =>
          fc.saveSettings(fc.data.settings.copyWith(groupCardInvoices: false)),
    );
    await tester.pumpWidget(app(fc, const EntriesScreen()));
    await tester.pump();
    expect(find.text('Compra novo'), findsOneWidget);
    expect(find.text('Compra velho'), findsNothing);
  });

  testWidgets('movimentações: filtro salvo "Mostrar" traz o histórico', (
    tester,
  ) async {
    final fc = await setup(
      tester,
      filterKey: 'transactions',
      filter: {'inactive': true},
    );
    await tester.runAsync(
      () =>
          fc.saveSettings(fc.data.settings.copyWith(groupCardInvoices: false)),
    );
    await tester.pumpWidget(app(fc, const EntriesScreen()));
    await tester.pump();
    expect(find.text('Compra velho'), findsOneWidget);
  });

  testWidgets('projeção: filtro de cartões lista só os ativos', (tester) async {
    final fc = await setup(tester);
    final now = YearMonth.now();
    await tester.pumpWidget(
      app(
        fc,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showFilterPanel<ProjectionFilterResult>(
                context,
                ProjectionFiltersScreen(
                  initial: const ProjectionFilter(),
                  range: MonthRange(now, now.add(5)),
                ),
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Cartão Novo', skipOffstage: false), findsOneWidget);
    expect(find.text('Cartão Velho', skipOffstage: false), findsNothing);
    final toggle = find.byKey(
      const ValueKey('proj-filter-inactive-dropdown-false'),
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mostrar').last);
    await tester.pumpAndSettle();
    expect(find.text('Cartão Velho', skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
