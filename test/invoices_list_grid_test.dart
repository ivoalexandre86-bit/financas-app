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
  Future<(FinanceController, String)> setup(
    WidgetTester tester, {
    bool showDueMonth = true,
  }) async {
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
      await fc.saveCard(
        CreditCard(id: 'nu', name: 'Nubank', closingDay: 3, dueDay: 10),
      );
      final cur = BillingCycle.currentInvoice(card, fc.today);
      key = 'c6|${cur.key}';
      // A fatura atual vence no mês seguinte; a grade abre no mês atual.
      if (showDueMonth) {
        await fc.saveGridFilter('invoices', {
          'months': [YearMonth.of(BillingCycle.dueDate(card, cur)).key],
        });
      }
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
      await fc.createInstallmentPurchase(
        InstallmentGroup(
          id: 'g',
          description: 'Notebook',
          totalAmount: const Money(120000),
          count: 12,
          purchaseDate: start.add(const Duration(days: 1)),
          cardId: 'c6',
          categoryId: cats[1].id,
        ),
      );
    });
    return (fc, key);
  }

  Widget app(FinanceController fc) => ChangeNotifierProvider.value(
    value: fc,
    child: MaterialApp(theme: AppTheme.dark(), home: const InvoicesScreen()),
  );

  testWidgets('lista de faturas mostra indicadores, grade e compras', (
    tester,
  ) async {
    final (fc, key) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc));
    await tester.pump();
    final now = YearMonth.of(fc.today);
    // A tela abre no mês atual; a fatura atual vence no mês seguinte. Amplia
    // para 6 meses e filtra pelo vencimento desse mês para focar nela.
    await tester.tap(find.byKey(const ValueKey('invoices-period-6')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('invoices-filters')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(ValueKey('invoices-filter-months-month-${now.add(_monthsAhead).key}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('invoices-filters-done')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('invoices-kpi-open')), findsOneWidget);
    // Parcelas 2..12 depois da fatura atual: 11 × R$ 100,00.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('invoices-kpi-installments')),
        matching: find.textContaining('1.100,00'),
      ),
      findsOneWidget,
    );
    final row = find.byKey(ValueKey('invoices-row-$key'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.textContaining('400,00')),
      findsNWidgets(2),
    ); // total e restante
    expect(
      find.descendant(of: row, matching: find.textContaining('300,00')),
      findsOneWidget,
    ); // à vista
    expect(find.text('Notebook'), findsNothing);

    // Expandir mostra as compras da fatura.
    await tester.tap(find.byKey(ValueKey('invoices-expand-$key')));
    await tester.pump();
    expect(find.byKey(ValueKey('invoices-purchases-$key')), findsOneWidget);
    // Mesma grade da fatura, com o botão de colunas.
    expect(
      find.descendant(
        of: find.byKey(ValueKey('invoices-purchases-$key')),
        matching: find.byKey(const ValueKey('invoice-columns')),
      ),
      findsOneWidget,
    );
    expect(find.text('Notebook'), findsOneWidget);
    expect(find.text('Parcela 1/12'), findsOneWidget);

    // Grade única: os dois cartões no mês escolhido, com a coluna Cartão.
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('invoices-row-'),
      skipOffstage: false,
    );
    expect(rows, findsNWidgets(2));
    expect(find.text('Nubank'), findsWidgets);
    expect(find.byKey(const ValueKey('invoices-sort-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('invoices-footer')), findsOneWidget);

    // Filtro por cartão, no painel aberto pelo botão Filtros.
    await tester.tap(find.byKey(const ValueKey('invoices-filters')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('invoices-filter-cards-card-nu')),
    );
    await tester.pumpAndSettle();
    expect(rows, findsNWidgets(1));
    expect(
      find.byKey(ValueKey('invoices-row-$key'), skipOffstage: false),
      findsNothing,
    );

    // Limpar o filtro de mês mostra todos os cartões em todo o período
    // (padrão: 6 meses a partir do atual) → 2 cartões × 6 meses.
    await tester.tap(find.byKey(const ValueKey('invoices-filters-clear')));
    await tester.pumpAndSettle();
    expect(rows, findsNWidgets(12));

    // Mês filtra pelo vencimento: no C6 (fecha 25, vence 5) a fatura que
    // vence neste mês é a de referência do mês anterior.
    await tester.tap(
      find.byKey(ValueKey('invoices-filter-months-month-${now.key}')),
    );
    await tester.pumpAndSettle();
    final cur = BillingCycle.currentInvoice(fc.data.cardById['c6']!, fc.today);
    final dueNow = [for (var i = -2; i <= 2; i++) cur.add(i)].firstWhere(
      (m) =>
          YearMonth.of(BillingCycle.dueDate(fc.data.cardById['c6']!, m)) == now,
    );
    expect(
      find.byKey(
        ValueKey('invoices-row-c6|${dueNow.key}'),
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey('invoices-row-c6|${dueNow.next.key}'),
        skipOffstage: false,
      ),
      findsNothing,
    );

    // Pronto fecha o painel.
    await tester.tap(find.byKey(const ValueKey('invoices-filters-done')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('invoices-filter-cards-card-nu')),
      findsNothing,
    );
  });

  testWidgets('celular usa linhas compactas', (tester) async {
    final (fc, key) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc));
    await tester.pump();
    // Abre no mês atual; avança um mês para a fatura atual (vence no seguinte).
    await _toCurrentInvoice(tester);
    await tester.pump();
    expect(find.byKey(ValueKey('invoices-row-$key')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('invoices-row-$key')));
    await tester.pump();
    expect(find.text('Notebook'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('padrão é o mês atual (por vencimento) e não é lembrado', (
    tester,
  ) async {
    final (fc, key) = await setup(tester, showDueMonth: false);
    await tester.binding.setSurfaceSize(const Size(1800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc));
    await tester.pump();
    Finder row() =>
        find.byKey(ValueKey('invoices-row-$key'), skipOffstage: false);
    bool periodSelected(int months) => tester
        .widget<ChoiceChip>(find.byKey(ValueKey('invoices-period-$months')))
        .selected;

    // Padrão: "Mês atual" (1 mês). A fatura atual vence no mês seguinte, então
    // NÃO aparece já na abertura (é filtrada por vencimento).
    expect(periodSelected(1), isTrue);
    expect(periodSelected(6), isFalse);
    expect(row(), findsNothing);

    // Avança um mês: a fatura atual aparece e o rótulo oferece voltar ao atual.
    await _toCurrentInvoice(tester);
    await tester.pump();
    expect(row(), findsOneWidget);
    expect(find.text('tocar p/ mês atual'), findsOneWidget);

    // Tocar no rótulo volta ao mês atual.
    await tester.tap(find.text('tocar p/ mês atual'));
    await tester.pump();
    expect(row(), findsNothing);

    // Escolhe 6 meses: reancora no mês atual (passa a incluir o vencimento).
    await tester.tap(find.byKey(const ValueKey('invoices-period-6')));
    await tester.pumpAndSettle();
    expect(periodSelected(6), isTrue);
    expect(row(), findsOneWidget);

    // Reabre a tela: o período volta ao mês atual (não é lembrado).
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(fc));
    await tester.pump();
    expect(periodSelected(1), isTrue);
    expect(periodSelected(6), isFalse);
    expect(row(), findsNothing);
  });

  testWidgets('modo cartões: uma fatura por cartão e lembra a escolha', (
    tester,
  ) async {
    final (fc, key) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(fc));
    await tester.pump();
    // Abre no mês atual; avança um mês para a fatura atual (vence no seguinte).
    await _toCurrentInvoice(tester);
    await tester.pump();
    expect(find.byKey(ValueKey('invoices-row-$key')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('invoices-view-cards')));
    await tester.pump();
    expect(find.byKey(ValueKey('invoices-row-$key')), findsNothing);
    final card = find.byKey(ValueKey('invoices-card-$key'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.textContaining('C6')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.textContaining('400,00')),
      findsOneWidget,
    );
    expect(
      ((fc.repo as MemoryRepo).settings.gridFilters?['invoices']
          as Map?)?['view'],
      'cards',
    );

    // Reabre a tela: continua no modo cartões (a visão é lembrada), mas o
    // período volta ao mês atual — avança um mês de novo para a fatura atual.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(fc));
    await tester.pump();
    await _toCurrentInvoice(tester);
    await tester.pump();
    expect(find.byKey(ValueKey('invoices-card-$key')), findsOneWidget);
  });
}
