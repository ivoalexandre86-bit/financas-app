import 'package:financas_app/core/dates.dart';
import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:financas_app/ui/screens/settings/shortcuts_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:financas_app/ui/widgets/page_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  test('conta de meses e dias igual à do calendário', () {
    for (var y = 1899; y <= 2101; y++) {
      for (var m = -14; m <= 26; m++) {
        final d = DateTime(y, m, 1);
        final ym = YearMonth(y, m);
        expect((ym.year, ym.month), (d.year, d.month));
        expect(Dates.daysInMonth(d.year, d.month), ym.lastDay.day);
      }
    }
    expect(Dates.addMonths(DateTime(2026, 1, 31), -11), DateTime(2025, 2, 28));
    expect(Dates.clampedDate(2027, 14, 31), DateTime(2028, 2, 29));
  });

  testWidgets('página fora da tela só é refeita ao voltar', (tester) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    var builds = 0;
    var seen = false;
    final page = Builder(
      builder: (c) {
        builds++;
        seen = c.watch<FinanceController>().data.settings.hideValues;
        return const SizedBox();
      },
    );
    Widget app(bool active) => ChangeNotifierProvider.value(
      value: fc,
      child: PageGate(active: active, child: page),
    );
    await tester.pumpWidget(app(true));
    await tester.pumpWidget(app(false));
    expect(builds, 1);
    await tester.runAsync(() => fc.setHideValues(true));
    await tester.pump();
    expect(builds, 1, reason: 'oculta: não refaz');
    await tester.pumpWidget(app(true));
    expect((builds, seen), (2, true), reason: 'ao voltar, mostra o atual');
    await tester.runAsync(() => fc.setHideValues(false));
    await tester.pump();
    expect((builds > 2, seen), (true, false));
  });

  group('Atalhos do menu', () {
    test('modelo: nulo = padrão; salva e lê; Sair antigo é ignorado', () {
      expect(const AppSettings().toJson().containsKey('shortcuts'), isFalse);
      const s = AppSettings(shortcuts: ['invoices']);
      expect(AppSettings.fromJson(s.toJson()).shortcuts, ['invoices']);
      expect(s.copyWith(resetShortcuts: true).shortcuts, isNull);
      expect(resolveShortcuts(null).first, 'menu-hide-values');
      expect(resolveShortcuts(null), isNot(contains('menu-logout')));
      expect(resolveShortcuts(['invoices', 'x', 'invoices']), ['invoices']);
      expect(resolveShortcuts(['menu-logout', 'home']), ['home']);
    });

    Future<FinanceController> pump(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(1200, 2400);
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
          child: MaterialApp(theme: AppTheme.light(), home: home),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      return fc;
    }

    testWidgets('tela: tirar, incluir, ordenar e voltar ao padrão', (
      tester,
    ) async {
      final fc = await pump(tester, const ShortcutsScreen());
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pump();
      }

      await tap('shortcut-remove-menu-calculator');
      await tap('shortcut-add-invoices');
      await tap('shortcut-up-invoices');
      expect(fc.data.settings.shortcuts, [
        'menu-hide-values',
        'menu-appearance',
        'menu-lock',
        'invoices',
        'menu-manual',
      ]);
      // Sair não é atalho: fica fixo no rodapé do menu.
      expect(find.text('Sair'), findsNothing);
      await tap('shortcuts-reset');
      expect(fc.data.settings.shortcuts, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('menu mostra o escolhido e a tela abre pelo atalho', (
      tester,
    ) async {
      final fc = await pump(tester, const AppShell());
      await tester.tap(find.byKey(const ValueKey('side-menu-group-shortcuts')));
      await tester.pump();
      expect(find.byKey(const ValueKey('menu-calculator')), findsOneWidget);
      await tester.runAsync(() => fc.saveShortcuts(['invoices']));
      await tester.pump();
      expect(find.byKey(const ValueKey('menu-calculator')), findsNothing);
      expect(find.byKey(const ValueKey('menu-logout')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('shortcut-invoices')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('page-invoices')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
