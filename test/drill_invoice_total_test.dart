import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/projection/drilldown_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

/// Coluna "Total da fatura" no detalhe das despesas por conta e cartão.
void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  const ana = 'u-ana', bia = 'u-bia';
  final now = Dates.today();

  /// Cartão "Casa" (compra de 100, 40 da Ana), cartão "Loja" (compra de 50,
  /// só dela) e uma despesa de 30 na conta, no mês da fatura.
  Future<(FinanceController, SharedController, YearMonth)> setup() async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    await fc.saveAccount(Account(id: 'acc', name: 'Banco'));
    FinTransaction buy(String id, int cents, {String? card, DateTime? date}) =>
        FinTransaction(
          id: id,
          type: TransactionType.expense,
          amount: Money(cents),
          description: 'Compra $id',
          date: date ?? now,
          cardId: card,
          accountId: card == null ? 'acc' : null,
          status: TransactionStatus.pending,
        );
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
    await fc.saveTransaction(buy('tx-a', 10000, card: 'casa'));
    await fc.saveTransaction(buy('tx-b', 5000, card: 'loja'));
    final month = YearMonth.of(
      fc.engine.dueDateOf(
        fc.data.transactions.firstWhere((t) => t.id == 'tx-a'),
      ),
    );
    await fc.saveTransaction(buy('tx-c', 3000, date: month.firstDay));
    final sc = SharedController(
      FakeSharedApi(
        SharedState(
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
              expenses: [
                SharedExpense(
                  id: 'a',
                  groupId: 'g1',
                  ownerId: ana,
                  categoryId: 'c',
                  categoryName: 'Casa',
                  description: 'Compra a',
                  total: 10000,
                  date: now,
                  dueDate: now,
                  source: 'card',
                  sourceKey: 'tx-a',
                  allocations: const [
                    ShareAllocation(ana, 4000, 4000),
                    ShareAllocation(bia, 6000, 6000),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
      fc,
    );
    await sc.refresh();
    await fc.setSharedBudget(accountId: 'acc', mode: SharedBudgetMode.mine);
    return (fc, sc, month);
  }

  Finder byKey(String k) => find.byKey(ValueKey(k));
  Finder inRow(String row, int cents) => find.descendant(
    of: byKey(row),
    matching: find.text(Money(cents).format()),
  );

  testWidgets('mostra a fatura inteira do cartão compartilhado e pode ser '
      'ocultada', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (fc, sc, month) = (await tester.runAsync(setup))!;

    Future<void> open(DrillRow row) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: fc),
            ChangeNotifierProvider<SharedController>.value(value: sc),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: DrilldownScreen(month: month, row: row),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> toggle(String col) async {
      await tester.tap(byKey('drill-group-columns'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('drill-group-col-$col').first);
      await tester.pumpAndSettle();
      await tester.tap(byKey('drill-group-columns'));
      await tester.pumpAndSettle();
    }

    final header = byKey('drill-group-sort-invoice');
    await open(DrillRow.expenses);
    expect(header, findsOneWidget);
    // Compartilhado: parte da Ana em "Valor", fatura inteira na coluna.
    expect(inRow('drill-group-row-c:casa', 4000), findsOneWidget);
    expect(inRow('drill-group-row-c:casa', 10000), findsOneWidget);
    // Sem divisão, os dois são iguais; conta não tem fatura.
    expect(inRow('drill-group-row-c:loja', 5000), findsNWidgets(2));
    expect(
      find.descendant(
        of: byKey('drill-group-row-a:acc'),
        matching: find.text('—'),
      ),
      findsOneWidget,
    );
    // Rodapé: soma das faturas e o total do orçamento, que não muda.
    expect(inRow('drill-group-footer', 15000), findsOneWidget);
    expect(inRow('drill-group-footer', 12000), findsOneWidget);

    // Ordena pela fatura sem erro.
    await tester.tap(header);
    await tester.pumpAndSettle();

    await toggle('invoice');
    expect(header, findsNothing);
    expect(inRow('drill-group-row-c:casa', 10000), findsNothing);

    // Mexer nas colunas da visão por categoria não traz a coluna de volta.
    await tester.tap(find.text('Categoria').first);
    await tester.pumpAndSettle();
    expect(header, findsNothing);
    await toggle('count');
    await tester.tap(find.text('Conta e cartão'));
    await tester.pumpAndSettle();
    expect(header, findsNothing);

    // A escolha fica salva ao reabrir; marcar de novo traz a coluna.
    await open(DrillRow.expenses);
    expect(header, findsNothing);
    await toggle('invoice');
    expect(header, findsOneWidget);
    expect(tester.takeException(), isNull);
    sc.dispose();
  });

  test('fatura paga em partes conta em cada mês só o que caiu nele', () async {
    final (fc, sc, month) = await setup();
    final inv = fc.engine.invoiceOf(
      fc.data.transactions.firstWhere((t) => t.id == 'tx-a'),
    )!;
    expect(fc.engine.invoiceTotalsIn(month)['casa'], const Money(10000));
    await fc.payInvoice(
      inv,
      const Money(3000),
      date: month.add(-1).firstDay,
      accountId: 'acc',
    );
    expect(fc.engine.invoiceTotalsIn(month.add(-1))['casa'], const Money(3000));
    expect(fc.engine.invoiceTotalsIn(month)['casa'], const Money(7000));
    sc.dispose();
  });
}
