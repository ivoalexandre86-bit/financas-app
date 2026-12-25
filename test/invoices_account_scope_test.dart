// Escopo de contas do topo na tela de Faturas. Regressão: ao escolher contas
// (modo "Múltiplas"), os cartões SEM conta de pagamento vinculada
// (paymentAccountId == null) sumiam de tudo que não fosse "Todas" — inclusive
// ao marcar todas as contas —, dando a impressão de que o filtro não carregava
// nada. Agora esses cartões aparecem em qualquer escopo, pois não pertencem a
// conta nenhuma. Dados fictícios.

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
  // Cria o controller com duas contas e dois cartões: um vinculado à conta 'a',
  // outro sem conta de pagamento. Devolve as chaves de linha de cada cartão.
  Future<(FinanceController, String linkedKey, String freeKey)> setup(
    WidgetTester tester,
  ) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    final fc = FinanceController(MemoryRepo());
    late String linkedKey;
    late String freeKey;
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta A'));
      await fc.saveAccount(Account(id: 'b', name: 'Conta B'));
      final linked = CreditCard(
        id: 'linked',
        name: 'Cartão Vinculado',
        closingDay: 25,
        dueDay: 5,
        limit: const Money(500000),
        paymentAccountId: 'a',
      );
      final free = CreditCard(
        id: 'free',
        name: 'Cartão Sem Conta',
        closingDay: 25,
        dueDay: 5,
        limit: const Money(500000),
        // paymentAccountId: null — sem conta de pagamento.
      );
      await fc.saveCard(linked);
      await fc.saveCard(free);
      final curL = BillingCycle.currentInvoice(linked, fc.today);
      final curF = BillingCycle.currentInvoice(free, fc.today);
      linkedKey = 'linked|${curL.key}';
      freeKey = 'free|${curF.key}';
      // A grade abre no mês de vencimento da fatura atual.
      await fc.saveGridFilter('invoices', {
        'months': [YearMonth.of(BillingCycle.dueDate(linked, curL)).key],
      });
      final cats = fc.data.categories
          .where((c) => c.kind == CategoryKind.expense && c.parentId == null)
          .toList();
      for (final cardId in ['linked', 'free']) {
        final card = fc.data.cardById[cardId]!;
        final start = BillingCycle.cycleStart(
          card,
          BillingCycle.currentInvoice(card, fc.today),
        );
        await fc.saveTransaction(
          FinTransaction(
            id: 'tx-$cardId',
            type: TransactionType.expense,
            amount: const Money(30000),
            description: 'Compra $cardId',
            date: start,
            cardId: cardId,
            categoryId: cats[0].id,
            status: TransactionStatus.pending,
          ),
        );
      }
    });
    return (fc, linkedKey, freeKey);
  }

  Widget app(FinanceController fc) => ChangeNotifierProvider.value(
    value: fc,
    child: MaterialApp(theme: AppTheme.dark(), home: const InvoicesScreen()),
  );

  Finder row(String key) =>
      find.byKey(ValueKey('invoices-row-$key'), skipOffstage: false);

  testWidgets(
    'escolher todas as contas lista também os cartões sem conta vinculada',
    (tester) async {
      final (fc, linkedKey, freeKey) = await setup(tester);
      await tester.binding.setSurfaceSize(const Size(1800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Marca todas as contas (modo "Múltiplas"), como no diálogo "4 contas".
      fc.setAccountScopeMode(AccountScopeMode.multiple, ids: {'a', 'b'});
      expect(fc.hasAccountScope, isTrue);

      await tester.pumpWidget(app(fc));
      await tester.pump();
      // A tela abre no mês atual; a fatura atual vence no mês seguinte, então
      // avança um mês para exibi-la.
      await _toCurrentInvoice(tester);
      await tester.pump();

      // Antes da correção, o cartão sem conta sumia e a grade ficava vazia.
      expect(row(linkedKey), findsOneWidget);
      expect(row(freeKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('escopo numa conta sem cartões: só os cartões sem conta aparecem', (
    tester,
  ) async {
    final (fc, linkedKey, freeKey) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // Escopo só na conta B (que não paga nenhum cartão): o cartão vinculado à
    // conta A some (filtrado corretamente), mas o cartão sem conta permanece.
    fc.setAccountScopeMode(AccountScopeMode.multiple, ids: {'b'});

    await tester.pumpWidget(app(fc));
    await tester.pump();
    // Avança um mês para a fatura atual (vence no mês seguinte).
    await _toCurrentInvoice(tester);
    await tester.pump();

    expect(row(linkedKey), findsNothing);
    expect(row(freeKey), findsOneWidget);
  });

  testWidgets('escopo na conta que paga o cartão lista o cartão vinculado', (
    tester,
  ) async {
    final (fc, linkedKey, freeKey) = await setup(tester);
    await tester.binding.setSurfaceSize(const Size(1800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    fc.setAccountScopeMode(AccountScopeMode.multiple, ids: {'a'});

    await tester.pumpWidget(app(fc));
    await tester.pump();
    // Avança um mês para a fatura atual (vence no mês seguinte).
    await _toCurrentInvoice(tester);
    await tester.pump();

    // Conta A paga o 'linked'; o 'free' (sem conta) também aparece sempre.
    expect(row(linkedKey), findsOneWidget);
    expect(row(freeKey), findsOneWidget);
  });
}
