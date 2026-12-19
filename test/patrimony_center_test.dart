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

/// Central de patrimônio: Patrimônio · FGTS · Dívidas em abas; os ids antigos
/// 'fgts'/'debts' abrem a aba certa; a aba Dívidas usa seletor inline de
/// pílulas (sem segunda fileira de abas).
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
    return tester.element(find.byType(SideMenu));
  }

  int tabIndex(WidgetTester tester) =>
      tester.widget<TabBar>(find.byType(TabBar)).controller!.index;

  testWidgets('abas de Patrimônio aparecem e os ids antigos abrem a aba certa', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);

    AppShell.goTo(ctx, 'networth');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Tab, 'Patrimônio'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'FGTS'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Dívidas'), findsOneWidget);
    expect(tabIndex(tester), 0);

    AppShell.goTo(ctx, 'fgts');
    await tester.pumpAndSettle();
    expect(tabIndex(tester), 1);

    AppShell.goTo(ctx, 'debts');
    await tester.pumpAndSettle();
    expect(tabIndex(tester), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a frio: id "debts" abre direto na aba Dívidas', (tester) async {
    final ctx = await pumpShell(tester);
    AppShell.goTo(ctx, 'debts');
    await tester.pumpAndSettle();
    expect(tabIndex(tester), 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('aba Dívidas usa seletor de pílulas (sem segunda fileira de abas)', (
    tester,
  ) async {
    final ctx = await pumpShell(tester);
    AppShell.goTo(ctx, 'debts');
    await tester.pumpAndSettle();

    // As quatro seções viram pílulas; só a TabBar da central existe (uma só).
    expect(find.byType(TabBar), findsOneWidget);
    expect(find.byKey(const ValueKey('debts-pill-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('debts-pill-3')), findsOneWidget);

    // Trocar de seção pela pílula "Comparar dívidas" (índice 2) mostra o campo
    // daquela seção, sem mexer na aba da central.
    await tester.tap(find.byKey(const ValueKey('debts-pill-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cmp-cash')), findsOneWidget);
    expect(tabIndex(tester), 2);
    expect(tester.takeException(), isNull);
  });
}
