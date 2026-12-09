import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// Cartão do grupo compartilhado: no orçamento do titular entra só a parte
/// dele em cada compra, também na soma da fatura.
void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  final acc = Account(id: 'a', name: 'Conta');
  final card = CreditCard(
    id: 'c',
    name: 'CASA',
    closingDay: 10,
    dueDay: 17,
    paymentAccountId: 'a',
  );
  FinTransaction buy(String id, int cents) => FinTransaction(
    id: id,
    type: TransactionType.expense,
    amount: Money(cents),
    description: 'Compra $id',
    date: DateTime(2026, 8, 5),
    cardId: 'c',
  );
  final data = FinanceData(
    accounts: [acc],
    cards: [card],
    transactions: [buy('t1', 100000), buy('t2', 20000)],
  );

  test('fatura do cartão do grupo conta só a parte do titular', () {
    final e = FinancialEngine(
      data,
      today: DateTime(2026, 8, 6),
      // t1: titular com 30%; t2 ainda sem divisão (fica inteira).
      budgetShares: {FinancialEngine.txKey('t1'): (30000, 100000)},
      sharedCardIds: {'c'},
    );
    expect(e.isSharedCard('c'), isTrue);
    final inv = e.invoice(card, YearMonth(2026, 8));
    final slice = inv.slices.single;
    expect(slice.amount, const Money(120000));
    expect(e.invoiceBudgetPart(inv, slice), const Money(50000));
    expect(
      e.budgetPart(data.transactions.first, const Money(100000)),
      const Money(30000),
    );
    final p = e.projection(MonthRange(YearMonth(2026, 8), YearMonth(2026, 8)));
    expect(p.columns.single.expenses, const Money(50000));
  });

  test('sem divisão, a fatura conta inteira', () {
    final e = FinancialEngine(data, today: DateTime(2026, 8, 6));
    final inv = e.invoice(card, YearMonth(2026, 8));
    expect(e.invoiceBudgetPart(inv, inv.slices.single), const Money(120000));
  });
}
