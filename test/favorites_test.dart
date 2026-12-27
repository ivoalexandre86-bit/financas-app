import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

/// Favoritos: estrela em cada destino marca/desmarca; os marcados aparecem numa
/// seção "Favoritos" no topo; persistem em [AppSettings.favorites].
void main() {
  group('AppSettings.favorites (modelo)', () {
    test('round-trip toJson/fromJson preserva a ordem', () {
      const s = AppSettings(favorites: ['invoices', 'wallet']);
      final back = AppSettings.fromJson(s.toJson());
      expect(back.favorites, ['invoices', 'wallet']);
    });

    test('vazio por padrão e omitido do JSON', () {
      const s = AppSettings();
      expect(s.favorites, isEmpty);
      expect(s.toJson().containsKey('favorites'), isFalse);
    });

    test('copyWith troca a lista', () {
      const s = AppSettings();
      expect(s.copyWith(favorites: ['home']).favorites, ['home']);
    });
  });

  group('SideMenu (estrelas e seção)', () {
    Future<List<String>> pumpMenu(
      WidgetTester tester, {
      List<String> favorites = const [],
      void Function(String)? onToggleFavorite,
      bool withToggle = true,
    }) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final toggled = <String>[];
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AuthController(LocalAuthService()),
          child: MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  SideMenu(
                    selected: 'home',
                    expanded: true,
                    onToggle: () {},
                    onSelect: (_) {},
                    favorites: favorites,
                    onToggleFavorite: withToggle
                        ? (onToggleFavorite ?? toggled.add)
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      return toggled;
    }

    testWidgets('sem onToggleFavorite não há estrelas nem seção', (
      tester,
    ) async {
      await pumpMenu(tester, withToggle: false);
      expect(find.byKey(const ValueKey('fav-toggle-menu-invoices')), findsNothing);
      expect(find.text('FAVORITOS'), findsNothing);
    });

    testWidgets('destino visível ganha estrela que chama o toggle', (
      tester,
    ) async {
      final toggled = await pumpMenu(tester);
      // Faturas está na seção Lançamentos, que começa aberta.
      final star = find.byKey(const ValueKey('fav-toggle-menu-invoices'));
      expect(star, findsOneWidget);
      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(toggled, ['invoices']);
    });

    testWidgets('favorito aparece na seção Favoritos com estrela cheia', (
      tester,
    ) async {
      await pumpMenu(tester, favorites: ['invoices']);
      expect(find.text('FAVORITOS'), findsOneWidget);
      final favRow = find.byKey(const ValueKey('fav-invoices'));
      expect(favRow, findsOneWidget);
      // A estrela da seção de favoritos é a cheia (star), não a vazada.
      final favStar = find.byKey(const ValueKey('fav-toggle-fav-invoices'));
      expect(favStar, findsOneWidget);
      final icon = tester.widget<Icon>(
        find.descendant(of: favStar, matching: find.byType(Icon)),
      );
      expect(icon.icon, Icons.star);
    });

    Future<void> openShortcuts(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('side-menu-group-shortcuts')));
      await tester.pumpAndSettle();
    }

    testWidgets('Atalhos abre e fecha como as outras categorias', (
      tester,
    ) async {
      await pumpMenu(tester);
      final manual = find.byKey(const ValueKey('menu-manual'));
      expect(manual, findsNothing);
      await openShortcuts(tester);
      expect(manual, findsOneWidget);
      await openShortcuts(tester);
      expect(manual, findsNothing);
    });

    testWidgets('só Sair fica fixo; Atalhos rola com o menu', (tester) async {
      await pumpMenu(tester);
      await openShortcuts(tester);
      final list = find.byType(ListView);
      Finder inList(String key) =>
          find.descendant(of: list, matching: find.byKey(ValueKey(key)));
      expect(inList('side-menu-group-shortcuts'), findsOneWidget);
      expect(inList('menu-manual'), findsOneWidget);
      expect(inList('menu-logout'), findsNothing);
      // Tela baixa: a lista rola e o Sair não sai do lugar.
      tester.view.physicalSize = const Size(1000, 420);
      await tester.pumpAndSettle();
      final logout = find.byKey(const ValueKey('menu-logout'));
      final before = tester.getRect(logout);
      expect(before.bottom, lessThanOrEqualTo(420));
      await tester.drag(list, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.getRect(logout), before);
      expect(
        tester.getRect(find.byKey(const ValueKey('menu-manual'))).bottom,
        lessThanOrEqualTo(before.top),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('item de Atalhos tem estrela e chama o toggle; Sair não', (
      tester,
    ) async {
      final toggled = await pumpMenu(tester);
      await openShortcuts(tester);
      await tester.tap(
        find.byKey(const ValueKey('fav-toggle-menu-menu-manual')),
      );
      await tester.pumpAndSettle();
      expect(toggled, ['menu-manual']);
      expect(
        find.byKey(const ValueKey('fav-toggle-menu-menu-logout')),
        findsNothing,
      );
    });

    testWidgets('atalho favoritado aparece na seção Favoritos', (tester) async {
      await pumpMenu(tester, favorites: ['menu-manual']);
      expect(find.text('FAVORITOS'), findsOneWidget);
      expect(find.byKey(const ValueKey('fav-menu-manual')), findsOneWidget);
      final favStar = find.byKey(const ValueKey('fav-toggle-fav-menu-manual'));
      expect(favStar, findsOneWidget);
      final icon = tester.widget<Icon>(
        find.descendant(of: favStar, matching: find.byType(Icon)),
      );
      expect(icon.icon, Icons.star);
    });
  });

  group('Favoritos ponta a ponta (AppShell + controller)', () {
    testWidgets('marcar persiste e mostra a seção; desmarcar remove', (
      tester,
    ) async {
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

      expect(fc.data.settings.favorites, isEmpty);
      expect(find.text('FAVORITOS'), findsNothing);

      // Marca Faturas como favorita pela estrela do item no menu.
      await tester.tap(find.byKey(const ValueKey('fav-toggle-menu-invoices')));
      await tester.pumpAndSettle();
      expect(fc.data.settings.favorites, ['invoices']);
      expect(find.text('FAVORITOS'), findsOneWidget);
      expect(find.byKey(const ValueKey('fav-invoices')), findsOneWidget);

      // Desmarca pela estrela da seção de favoritos.
      await tester.tap(find.byKey(const ValueKey('fav-toggle-fav-invoices')));
      await tester.pumpAndSettle();
      expect(fc.data.settings.favorites, isEmpty);
      expect(find.text('FAVORITOS'), findsNothing);

      // Ocultar valores também vai aos Favoritos e funciona de lá.
      await tester.tap(find.byKey(const ValueKey('side-menu-group-shortcuts')));
      await tester.pumpAndSettle();
      final star = find.byKey(
        const ValueKey('fav-toggle-menu-menu-hide-values'),
      );
      await tester.ensureVisible(star);
      await tester.pumpAndSettle();
      await tester.tap(star);
      await tester.pumpAndSettle();
      expect(fc.data.settings.favorites, ['menu-hide-values']);
      final fav = find.byKey(
        const ValueKey('fav-menu-hide-values'),
        skipOffstage: false,
      );
      await tester.ensureVisible(fav);
      await tester.pumpAndSettle();
      await tester.tap(fav);
      await tester.pumpAndSettle();
      expect(fc.data.settings.hideValues, isTrue);
      await tester.runAsync(() => fc.setHideValues(false));
    });
  });
}
