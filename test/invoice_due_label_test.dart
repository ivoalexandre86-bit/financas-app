import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/billing_cycle.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opção "Nomear a fatura pelo mês do vencimento" (Preferências): só muda o
/// rótulo exibido; a fatura continua identificada pelo mês de fechamento.
void main() {
  // Fecha dia 25, vence dia 1: a fatura que fecha em dezembro/26 vence em
  // 01/01/2027 — ou seja, o vencimento cai em janeiro.
  final card = CreditCard(id: 'c6', name: 'C6', closingDay: 25, dueDay: 1);
  final dec = YearMonth(2026, 12);

  test('dueMonth é o mês do vencimento da fatura', () {
    expect(BillingCycle.dueMonth(card, dec), YearMonth(2027, 1));
  });

  group('BillingCycle.invoiceLabel', () {
    test('desligado: usa o mês de fechamento', () {
      expect(
        BillingCycle.invoiceLabel(card, dec, byDueMonth: false),
        'Dez/26',
      );
      expect(
        BillingCycle.invoiceLongLabel(card, dec, byDueMonth: false),
        'Dezembro de 2026',
      );
    });

    test('ligado: usa o mês do vencimento', () {
      expect(
        BillingCycle.invoiceLabel(card, dec, byDueMonth: true),
        'Jan/27',
      );
      expect(
        BillingCycle.invoiceLongLabel(card, dec, byDueMonth: true),
        'Janeiro de 2027',
      );
    });
  });

  FinancialEngine engineWith({required bool byDueMonth}) => FinancialEngine(
    FinanceData(
      accounts: [Account(id: 'a', name: 'Conta')],
      cards: [card],
      transactions: [
        FinTransaction(
          id: 'compra',
          type: TransactionType.expense,
          amount: const Money(5000),
          description: 'Compra',
          date: DateTime(2026, 12, 10),
          cardId: 'c6',
          status: TransactionStatus.pending,
        ),
      ],
      settings: AppSettings(invoiceByDueMonth: byDueMonth),
    ),
    today: DateTime(2026, 12, 15),
  );

  group('Invoice.label/title seguem a opção', () {
    test('desligado rotula pela fatura de fechamento (dezembro)', () {
      final inv = engineWith(byDueMonth: false).invoice(card, dec);
      expect(inv.month, dec); // identidade interna inalterada
      expect(inv.label, 'Dez/26');
      expect(inv.longLabel, 'Dezembro de 2026');
      expect(inv.title, 'Fatura C6 – Dez/26');
    });

    test('ligado rotula pelo vencimento (janeiro), sem mudar a identidade', () {
      final inv = engineWith(byDueMonth: true).invoice(card, dec);
      expect(inv.month, dec); // ainda é a fatura de fechamento de dezembro
      expect(inv.label, 'Jan/27');
      expect(inv.longLabel, 'Janeiro de 2027');
      expect(inv.title, 'Fatura C6 – Jan/27');
    });
  });
}
