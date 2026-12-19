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

/// Central de lançamentos: Movimentações, Recorrências e Parcelamentos em
/// abas, com os ids antigos abrindo a aba certa.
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
    // Um contexto DESCENDENTE do AppShell (goTo busca o State ancestral).
    return tester.element(find.byType(SideMenu));
  }

  testWidgets('abas de Lançamentos aparecem e o id antigo abre a aba certa', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);

    AppShell.goTo(ctx, 'transactions');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Movimentações'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Recorrências'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Parcelamentos'), findsOneWidget);
    // Aba Movimentações não usa o FAB da central (tem o próprio "+").
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova recorrência'),
      findsNothing,
    );

    // id antigo 'recurring' abre a aba Recorrências.
    AppShell.goTo(ctx, 'recurring');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova recorrência'),
      findsOneWidget,
    );

    // id antigo 'installments' abre a aba Parcelamentos.
    AppShell.goTo(ctx, 'installments');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova compra'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a frio: id "recurring" abre direto na aba Recorrências', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);
    // Central NUNCA montada antes: vai direto para Recorrências.
    AppShell.goTo(ctx, 'recurring');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova recorrência'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a frio: id "installments" abre direto na aba Parcelamentos', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);
    AppShell.goTo(ctx, 'installments');
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FloatingActionButton, 'Nova compra'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
