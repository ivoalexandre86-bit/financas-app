import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:financas_app/ui/screens/admin/screen_access_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

class _FakeApi implements ScreenAccessApi {
  Set<String> saved = {'goals'};
  bool fails = false;
  @override
  Future<Set<String>> load() async => saved;
  @override
  Future<Set<String>> save(Set<String> adminScreens) async {
    if (fails) throw const AuthException('Falhou');
    return saved = adminScreens;
  }
}

AppUser _user({bool isAdmin = false}) => AppUser(
  id: 'u',
  name: 'Ana',
  email: 'ana@x.com',
  isAdmin: isAdmin,
  adminScreens: const {'goals', 'networth', 'settings'},
);

void main() {
  test('tela só do admin some para os demais, com as abas dela', () {
    final ana = _user();
    expect(screenVisibleTo(ana, 'goals'), isFalse);
    expect(screenVisibleTo(ana, 'fgts'), isFalse); // aba de Patrimônio
    expect(screenVisibleTo(ana, 'budgets'), isTrue);
    expect(screenVisibleTo(ana, 'business'), isFalse);
    // Preferências nunca some; o administrador vê tudo.
    expect(screenVisibleTo(ana, 'settings'), isTrue);
    expect(screenVisibleTo(_user(isAdmin: true), 'goals'), isTrue);

    final paths = menuPaths(isAdmin: false, adminScreens: ana.adminScreens);
    expect(paths.keys, isNot(contains('goals')));
    expect(paths.keys, isNot(contains('debts')));
    expect(paths.keys, contains('recurring'));
    expect(
      menuSearchResults('fgts', isAdmin: false, adminScreens: ana.adminScreens),
      isEmpty,
    );
  });

  testWidgets('menu, favoritos e atalhos sem as telas só do admin', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthController(LocalAuthService())..user = _user();
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: auth,
        child: MaterialApp(
          home: Scaffold(
            body: SideMenu(
              selected: 'home',
              expanded: true,
              onToggle: () {},
              onSelect: (_) {},
              favorites: const ['goals', 'budgets'],
              shortcuts: const ['goals', 'budgets'],
              onToggleFavorite: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('fav-goals')), findsNothing);
    expect(find.byKey(const ValueKey('fav-budgets')), findsOneWidget);
    // Seção que ficou sem nenhuma tela não aparece.
    expect(
      find.byKey(const ValueKey('side-menu-group-patrimony')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('side-menu-group-planning')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('side-menu-goals')), findsNothing);
    expect(find.byKey(const ValueKey('side-menu-budgets')), findsOneWidget);
  });

  testWidgets('aberta por um botão avisa; escondida em uso volta ao Início', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final auth = AuthController(LocalAuthService())..user = _user();
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider.value(value: fc),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const AppShell()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    String selected() =>
        tester.widget<SideMenu>(find.byType(SideMenu)).selected;
    void go(String id) =>
        tester.widget<SideMenu>(find.byType(SideMenu)).onSelect(id);
    go('goals');
    await tester.pump();
    expect(selected(), 'home');
    expect(find.textContaining('não está disponível'), findsOneWidget);
    go('budgets');
    await tester.pump();
    expect(selected(), 'budgets');

    auth.user = const AppUser(
      id: 'u',
      name: 'Ana',
      email: 'ana@x.com',
      adminScreens: {'budgets'},
    );
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    auth.notifyListeners();
    await tester.pump();
    expect(selected(), 'home');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('escolha das telas: liga, desliga, volta se falhar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _FakeApi();
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => AuthController(LocalAuthService()),
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ScreenAccessScreen(api: api),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder tile(String id) => find.byKey(ValueKey('screen-access-$id'));
    bool on(String id) => tester.widget<SwitchListTile>(tile(id)).value;
    expect(on('goals'), isFalse);
    expect(on('budgets'), isTrue);
    // Sempre visíveis e as que já são do administrador não entram.
    expect(tile('settings'), findsNothing);
    expect(tile('business'), findsNothing);

    await tester.tap(tile('budgets'));
    await tester.pumpAndSettle();
    expect(api.saved, {'goals', 'budgets'});
    await tester.tap(tile('goals'));
    await tester.pumpAndSettle();
    expect(api.saved, {'budgets'});

    api.fails = true;
    await tester.tap(tile('projects'));
    await tester.pumpAndSettle();
    expect(on('projects'), isTrue);

    api.fails = false;
    await tester.tap(find.text('Liberar todas'));
    await tester.pumpAndSettle();
    expect(api.saved, isEmpty);
  });
}
