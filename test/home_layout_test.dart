import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/home_layout.dart';
import 'package:financas_app/ui/screens/home/home_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  group('HomeLayout', () {
    test('padrão: todos os cards, Receitas e Despesas lado a lado', () {
      final l = HomeLayout.resolve(null);
      expect(l.cards.map((c) => c.id), homeCardDefs.map((d) => d.id));
      expect(l.of('income').span, 6);
      expect(l.of('balance').span, 12);
      expect(l.isDefault, isTrue);
    });

    test(
      'salvo: respeita ordem, ignora cards desconhecidos e acrescenta novos',
      () {
        final l = HomeLayout.resolve([
          {'id': 'net', 'span': 4, 'height': 'large', 'hidden': true},
          {'id': 'nao-existe', 'span': 3},
          {'id': 'balance', 'span': 99},
        ]);
        expect(l.cards.first.id, 'net');
        expect(l.cards.first.span, 4);
        expect(l.cards.first.height, HomeCardHeight.large);
        expect(l.cards.first.hidden, isTrue);
        expect(l.cards[1].id, 'balance');
        expect(l.cards[1].span, 12); // inválido volta ao padrão
        expect(l.cards.length, homeCardDefs.length);
        expect(l.isDefault, isFalse);
        // Ida e volta pelo JSON.
        final again = HomeLayout.resolve(l.toJson());
        expect(again.cards, l.cards);
      },
    );

    test('mover e largura efetiva no celular', () {
      final l = HomeLayout.defaults.move('net', -100);
      expect(l.cards.first.id, 'net');
      expect(HomeLayout.effectiveSpan(3, 400), 6);
      expect(HomeLayout.effectiveSpan(8, 400), 12);
      expect(HomeLayout.effectiveSpan(3, 800), 4);
      expect(HomeLayout.effectiveSpan(3, 1200), 3);
    });

    test('AppSettings guarda homeLayout e restaura o padrão', () {
      final s = const AppSettings().copyWith(
        homeLayout: HomeLayout.defaults.move('net', -1).toJson(),
      );
      final back = AppSettings.fromJson(s.toJson());
      expect(back.homeLayout, isNotNull);
      expect(back.copyWith(resetHomeLayout: true).homeLayout, isNull);
    });
  });

  testWidgets('Início: personalizar oculta card e muda largura', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta A'));
      final now = DateTime.now();
      await fc.saveTransaction(
        FinTransaction(
          id: 'sal',
          type: TransactionType.income,
          amount: const Money(100000),
          description: 'salário',
          date: DateTime(now.year, now.month, 1),
          accountId: 'a',
          status: TransactionStatus.completed,
        ),
      );
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(
            create: (_) => AuthController(LocalAuthService()),
          ),
          ChangeNotifierProvider.value(value: fc),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const HomeScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('home-card-income')), findsOneWidget);
    final w0 = tester.getSize(find.byKey(const ValueKey('home-card-income')));
    expect(w0.width, lessThan(700)); // metade

    await tester.tap(find.byKey(const ValueKey('home-customize')));
    await tester.pumpAndSettle();
    expect(find.text('Personalizando a tela inicial'), findsOneWidget);

    // Oculta Receitas.
    await tester.tap(find.byKey(const ValueKey('home-card-visibility-income')));
    await tester.pumpAndSettle();
    expect(
      HomeLayout.resolve(fc.data.settings.homeLayout).of('income').hidden,
      isTrue,
    );

    // Despesas em largura inteira.
    await tester.tap(find.byKey(const ValueKey('home-card-width-expenses')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Largura inteira').last);
    await tester.pumpAndSettle();
    expect(
      HomeLayout.resolve(fc.data.settings.homeLayout).of('expenses').span,
      12,
    );

    // Altura grande no Resultado do mês.
    await tester.tap(find.byKey(const ValueKey('home-card-height-net')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grande').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('home-layout-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-card-income')), findsNothing);
    final exp = tester.getSize(
      find.byKey(const ValueKey('home-card-expenses')),
    );
    expect(exp.width, greaterThan(1000));
    final net = tester.getSize(find.byKey(const ValueKey('home-card-net')));
    expect(net.height, greaterThanOrEqualTo(320));

    // Restaurar padrão.
    await tester.tap(find.byKey(const ValueKey('home-customize')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-layout-reset')));
    await tester.pumpAndSettle();
    expect(fc.data.settings.homeLayout, isNull);
  });
}
