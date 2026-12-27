import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/accounts/accounts_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  late FinanceController fc;

  Future<void> account(
    String id,
    int cents, {
    AccountType type = AccountType.checking,
    bool active = true,
    bool joint = false,
  }) => fc.saveAccount(
    Account(
      id: id,
      name: 'Conta $id',
      initialBalance: Money(cents),
      type: type,
      active: active,
      joint: joint,
    ),
  );

  Future<void> start() async {
    fc = FinanceController(MemoryRepo());
    await fc.load();
  }

  Money balance(String id) => fc.engine.accountBalance(id);

  group('regras', () {
    setUp(start);

    test('sugere o que falta, da conta que cobre tudo', () async {
      await account('neg', -80000);
      await account('zero', 0);
      await account('a', 100000);
      final c = fc.engine.negativeCovers().single;
      expect(c.account.id, 'neg');
      expect(c.missing, const Money(80000));
      expect(c.sources.map((s) => s.account.id), ['a']);
      expect(c.suggested(c.sources.first), const Money(80000));
    });

    test('sem saldo que cubra tudo, sugere o que há', () async {
      await account('neg', -80000);
      await account('a', 30000);
      final c = fc.engine.negativeCovers().single;
      expect(c.suggested(c.sources.single), const Money(30000));
    });

    test('poupança só vem antes quando é a única que cobre tudo', () async {
      await account('neg', -50000);
      await account('poup', 900000, type: AccountType.savings);
      await account('a', 60000);
      await account('b', 10000);
      List<String> ids() => [
        for (final s in fc.engine.negativeCovers().single.sources) s.account.id,
      ];
      expect(ids(), ['a', 'poup', 'b']);
      await account('neg', -70000);
      expect(ids(), ['poup', 'a', 'b']);
    });

    test('não usa investimento, casal, inativa nem o reservado', () async {
      await account('neg', -50000);
      await account('inv', 900000, type: AccountType.investment);
      await account('casal', 900000, joint: true);
      await account('velha', 900000, active: false);
      expect(fc.engine.negativeCovers(), isEmpty);

      await account('a', 60000);
      await fc.saveProject(Project(id: 'p', name: 'Reforma'));
      await fc.reserveForProject(
        'p',
        amount: const Money(45000),
        accountId: 'a',
        date: fc.today,
      );
      final s = fc.engine.negativeCovers().single.sources.single;
      expect(s.free, const Money(15000));
      expect(s.balance, const Money(60000));
    });

    test('sem conta negativa não há sugestão', () async {
      await account('a', 100);
      await account('b', 0);
      expect(fc.engine.negativeCovers(), isEmpty);
    });
  });

  Future<void> open(WidgetTester tester, {Size size = const Size(400, 1000)}) {
    return () async {
      Intl.defaultLocale = 'pt_BR';
      await initializeDateFormatting('pt_BR');
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        await start();
        await account('neg', -80000);
        await account('a', 100000);
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fc,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const AccountsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }();
  }

  testWidgets('só lança depois de confirmar, e zera a conta', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('cover-transfer-neg')));
    await tester.pumpAndSettle();
    expect(find.textContaining('O app só registra'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(fc.data.transactions, isEmpty);

    await tester.tap(find.byKey(const ValueKey('cover-transfer-neg')));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const ValueKey('cover-amount')),
      matching: find.byType(TextFormField),
    );
    // Mais do que a origem tem: não deixa.
    await tester.enterText(field, '1000,01');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('cover-confirm')));
    await tester.pumpAndSettle();
    expect(fc.data.transactions, isEmpty);

    await tester.enterText(field, '800,00');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('cover-confirm')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    final t = fc.data.transactions.single;
    expect(t.type, TransactionType.transfer);
    expect(balance('neg'), Money.zero);
    expect(balance('a'), const Money(20000));
    expect(find.byKey(const ValueKey('cover-neg')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('"Agora não" esconde até o valor mudar', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('cover-dismiss-neg')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cover-neg')), findsNothing);
    // Continua escondida ao reabrir a tela.
    expect(fc.gridFilter('accounts')!['dismissedCovers'], {'neg': 80000});

    await tester.runAsync(() => account('neg', -90000));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cover-neg')), findsOneWidget);
  });
}
