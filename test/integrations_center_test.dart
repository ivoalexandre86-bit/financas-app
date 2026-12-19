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

/// Central de integrações: Open Finance e Importar em abas, com o id antigo
/// 'import' abrindo a aba certa.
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

  int tabIndex(WidgetTester tester) =>
      tester.widget<TabBar>(find.byType(TabBar)).controller!.index;

  testWidgets('abas de Integrações aparecem e o id antigo abre a aba certa', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);

    AppShell.goTo(ctx, 'open-finance');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Open Finance'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Importar'), findsOneWidget);
    expect(tabIndex(tester), 0);

    AppShell.goTo(ctx, 'import');
    await tester.pumpAndSettle();
    expect(tabIndex(tester), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a frio: id "import" abre direto na aba Importar', (tester) async {
    final ctx = await pumpShell(tester);
    AppShell.goTo(ctx, 'import');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Importar'), findsOneWidget);
    expect(tabIndex(tester), 1);
    expect(tester.takeException(), isNull);
  });
}
