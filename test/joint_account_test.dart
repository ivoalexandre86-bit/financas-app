// Conta compartilhada do casal: ao lançar em conta, o app pergunta sempre
// se o dinheiro sai (ou entra) da minha conta ou da do casal, e o saldo do
// casal aparece à parte. Dados fictícios.

import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/accounts/accounts_screen.dart';
import 'package:financas_app/ui/screens/transactions/transaction_form_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  test('conta do casal sobrevive ao salvar e ler', () {
    final a = Account(id: 'casal', name: 'Casal', joint: true);
    expect(Account.fromJson(a.toJson()).joint, isTrue);
    final b = Account(id: 'eu', name: 'Minha');
    expect(b.toJson().containsKey('joint'), isFalse);
    expect(Account.fromJson(b.toJson()).joint, isFalse);
    expect(b.copyWith(joint: true).joint, isTrue);
  });

  Future<FinanceController> setup(
    WidgetTester tester, {
    bool withJoint = true,
  }) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(
        Account(id: 'eu', name: 'Minha conta', initialBalance: Money(50000)),
      );
      if (withJoint) {
        await fc.saveAccount(
          Account(
            id: 'casal',
            name: 'Conta do casal',
            initialBalance: Money(30000),
            joint: true,
          ),
        );
      }
    });
    await tester.binding.setSurfaceSize(const Size(900, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    return fc;
  }

  Widget app(FinanceController fc, Widget home) => ChangeNotifierProvider.value(
    value: fc,
    child: MaterialApp(theme: AppTheme.light(), home: home),
  );

  Future<void> save(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String desc) async {
    await tester.enterText(find.byType(TextFormField).first, '80');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Descrição'),
      desc,
    );
  }

  testWidgets('pergunta sempre de qual conta sai a despesa', (tester) async {
    final fc = await setup(tester);
    await tester.pumpWidget(app(fc, const TransactionFormScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Debitar de'), findsOneWidget);
    await fill(tester, 'Mercado da semana');

    // Sem escolher, não salva.
    await save(tester);
    expect(
      find.text('Escolha de onde sai: da sua conta ou da do casal'),
      findsOneWidget,
    );
    expect(fc.data.transactions, isEmpty);

    // Escolhe a conta do casal.
    await tester.tap(find.byKey(const ValueKey('joint-ours')));
    await tester.pumpAndSettle();
    await save(tester);
    final t = fc.data.transactions.single;
    expect(t.description, 'Mercado da semana');
    expect(t.accountId, 'casal');
  });

  testWidgets('minha conta debita o meu saldo', (tester) async {
    final fc = await setup(tester);
    await tester.pumpWidget(app(fc, const TransactionFormScreen()));
    await tester.pumpAndSettle();
    await fill(tester, 'Farmácia');
    await tester.tap(find.byKey(const ValueKey('joint-mine')));
    await tester.pumpAndSettle();
    await save(tester);
    expect(fc.data.transactions.single.accountId, 'eu');
  });

  testWidgets('sem conta do casal, nada muda', (tester) async {
    final fc = await setup(tester, withJoint: false);
    await tester.pumpWidget(app(fc, const TransactionFormScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Debitar de'), findsNothing);
    await fill(tester, 'Padaria');
    await save(tester);
    expect(fc.data.transactions.single.accountId, 'eu');
  });

  testWidgets('saldo do casal aparece à parte do meu', (tester) async {
    final fc = await setup(tester);
    await tester.pumpWidget(app(fc, const AccountsScreen()));
    await tester.pump();
    expect(fc.jointBalance, Money(30000));
    expect(find.byKey(const ValueKey('acc-balance-mine')), findsOneWidget);
    expect(find.byKey(const ValueKey('acc-balance-joint')), findsOneWidget);
    expect(find.text(Money(50000).format()), findsWidgets);
    expect(find.text(Money(30000).format()), findsWidgets);
    expect(find.textContaining('Conta do casal'), findsWidgets);
  });
}
