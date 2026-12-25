import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/billing_cycle.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/cards/invoices_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

/// Meses até o vencimento da fatura atual (fecha dia 25, vence dia 5): a
/// partir do fechamento, a compra de hoje já cai na fatura seguinte.
int get _monthsAhead => Dates.today().day >= 25 ? 2 : 1;

Future<void> _toCurrentInvoice(WidgetTester tester) async {
  for (var i = 0; i < _monthsAhead; i++) {
    await tester.tap(find.byKey(const ValueKey('invoices-period-next')));
    await tester.pump();
  }
}

void main() {
  Future<(FinanceController, String)> setup(WidgetTester tester) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    final fc = FinanceController(MemoryRepo());
    late String key;
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      final card = CreditCard(
        id: 'c6',
        name: 'C6',
        closingDay: 25,
        dueDay: 5,
        limit: const Money(500000),
      );
      await fc.saveCard(card);
      final cur = BillingCycle.currentInvoice(card, fc.today);
      key = 'c6|${cur.key}';
      // A grade abre no mês do vencimento da fatura atual.
      await fc.saveGridFilter('invoices', {
        'months': [YearMonth.of(BillingCycle.dueDate(card, cur)).key],
      });
      final start = BillingCycle.cycleStart(card, cur);
      final cats = fc.data.categories
          .where((c) => c.kind == CategoryKind.expense && c.parentId == null)
          .toList();
      await fc.saveTransaction(
        FinTransaction(
          id: 'm',
          type: TransactionType.expense,
          amount: const Money(30000),
          description: 'Mercado',
          date: start,
          cardId: 'c6',
          categoryId: cats[0].id,
          status: TransactionStatus.pending,
        ),
      );
    });
    return (fc, key);
  }

  Widget app(FinanceController fc) => ChangeNotifierProvider.value(
    value: fc,
    child: MaterialApp(theme: AppTheme.dark(), home: const InvoicesScreen()),
  );

  testWidgets('grid de faturas: ação "marcar como paga" paga a fatura inteira', (
    tester,
  ) async {
    final (fc, key) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc));
    await tester.pump();
    // A tela abre no mês atual; a fatura atual vence no mês seguinte, então
    // avança um mês para exibi-la.
    await _toCurrentInvoice(tester);
    await tester.pump();

    // A fatura em aberto tem a ação de pagar direto na linha.
    final payBtn = find.byKey(ValueKey('invoices-pay-$key'));
    expect(payBtn, findsOneWidget);
    expect(fc.data.invoicePayments, isEmpty);

    // Abre o diálogo de baixa (fatura inteira = saldo restante).
    await tester.tap(payBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settle-confirm')), findsOneWidget);

    // Confirma o pagamento.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('settle-confirm')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    // Pagamento gravado na fatura e a ação some (fatura quitada).
    expect(fc.data.invoicePayments, isNotEmpty);
    expect(fc.data.invoicePayments.first.cardId, 'c6');
    expect(find.byKey(ValueKey('invoices-pay-$key')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
