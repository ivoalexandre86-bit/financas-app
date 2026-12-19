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

/// Central de cadastros: Categorias, Regras e Estabelecimentos em abas, com
/// os ids antigos abrindo a aba certa.
void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  Future<Element> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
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
    // Contexto DESCENDENTE do AppShell (goTo busca o State ancestral).
    return tester.element(find.byType(SideMenu));
  }

  testWidgets('abas de Cadastros aparecem e o id antigo abre a aba certa', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);

    AppShell.goTo(ctx, 'categories');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Categorias'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Regras'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Estabelecimentos'), findsOneWidget);
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova categoria'),
      findsOneWidget,
    );

    AppShell.goTo(ctx, 'rules');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova regra'),
      findsOneWidget,
    );

    AppShell.goTo(ctx, 'establishments');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Novo'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a frio: id "rules" abre direto na aba Regras', (tester) async {
    final ctx = await pumpShell(tester);
    AppShell.goTo(ctx, 'rules');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova regra'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a frio: id "establishments" abre direto na aba Estabelecimentos', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);
    AppShell.goTo(ctx, 'establishments');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Novo'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
