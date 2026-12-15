import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

/// Layout no celular em pé: menu em gaveta, nada espremido.
void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  Future<void> pumpShell(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(
            create: (_) => AuthController(LocalAuthService()),
          ),
          ChangeNotifierProvider.value(value: fc),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const AppShell()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('celular: menu vira gaveta e abre pelo botão', (tester) async {
    await pumpShell(tester, const Size(360, 800));
    expect(tester.takeException(), isNull);
    // Sem trilho de ícones ocupando a lateral.
    expect(find.byType(SideMenu), findsNothing);
    expect(find.byKey(const ValueKey('shell-menu-button')), findsOneWidget);
    // Botão largo vira só o "+".
    expect(find.text('Nova transação'), findsNothing);
    expect(find.byKey(const ValueKey('fab-home')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('shell-menu-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shell-drawer')), findsOneWidget);
    expect(find.text('Movimentações'), findsOneWidget);

    // Escolher um destino fecha a gaveta e abre a tela, com o ☰ na barra.
    await tester.tap(find.byKey(const ValueKey('side-menu-transactions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shell-drawer')), findsNothing);
    expect(find.byKey(const ValueKey('shell-menu-button')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('celular: telas principais sem estouro de layout', (
    tester,
  ) async {
    await pumpShell(tester, const Size(360, 800));
    expect(tester.takeException(), isNull);
    final ctx = tester.element(find.byKey(const ValueKey('fab-home')));
    for (final id in [
      'transactions',
      'invoices',
      'wallet-manage',
      'projection',
      'calendar',
      'recurring',
      'installments',
      'budgets',
      'goals',
      'settings',
    ]) {
      AppShell.goTo(ctx, id);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: id);
    }
  });

  testWidgets('tela larga: menu lateral fixo, sem botão ☰', (tester) async {
    await pumpShell(tester, const Size(1200, 900));
    expect(find.byType(SideMenu), findsOneWidget);
    expect(find.byKey(const ValueKey('shell-menu-button')), findsNothing);
    expect(find.text('Nova transação'), findsOneWidget);
  });

  testWidgets('início vazio: "Ir para Contas" abre Contas e cartões', (
    tester,
  ) async {
    await pumpShell(tester, const Size(1200, 1000));
    expect(find.text('Comece cadastrando uma conta'), findsOneWidget);
    await tester.ensureVisible(find.text('Ir para Contas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ir para Contas'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Contas'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Compartilhados'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
