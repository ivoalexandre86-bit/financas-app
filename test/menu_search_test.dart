import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Pesquisa global do menu: encontra destinos e abas de centrais pelo nome
/// (ignorando acentos) e navega pelo id/alias.
void main() {
  group('menuSearchResults (função pura)', () {
    List<String> ids(String q, {bool isAdmin = false}) =>
        menuSearchResults(q, isAdmin: isAdmin).map((e) => e.id).toList();

    test('vazio quando a busca é vazia ou só espaços', () {
      expect(menuSearchResults('', isAdmin: false), isEmpty);
      expect(menuSearchResults('   ', isAdmin: false), isEmpty);
    });

    test('encontra destino por nome', () {
      expect(ids('patrim'), contains('networth'));
      expect(ids('faturas'), contains('invoices'));
    });

    test('ignora acentos nos dois sentidos', () {
      // Busca sem acento casa rótulo com acento ("Dívidas", "Análises").
      expect(ids('divida'), contains('debts'));
      // Busca com acento casa normalmente.
      expect(ids('relatórios'), contains('dashboards'));
    });

    test('encontra abas de centrais pelo nome antigo (alias)', () {
      expect(ids('fgts'), contains('fgts'));
      expect(ids('exportar'), contains('export'));
      expect(ids('recorr'), contains('recurring'));
      expect(ids('estabelec'), contains('establishments'));
    });

    test('item só de admin só aparece para admin', () {
      expect(ids('usuários', isAdmin: false), isNot(contains('users')));
      expect(ids('usuários', isAdmin: true), contains('users'));
    });
  });

  group('pesquisa no SideMenu', () {
    Future<List<String>> pumpMenu(
      WidgetTester tester, {
      bool expanded = true,
    }) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final picked = <String>[];
      var selected = 'home';
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AuthController(LocalAuthService()),
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Row(
                  children: [
                    SideMenu(
                      selected: selected,
                      expanded: expanded,
                      onToggle: () {},
                      onSelect: (id) => setState(() {
                        picked.add(id);
                        selected = id;
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return picked;
    }

    testWidgets('digitar filtra; tocar num resultado navega pelo alias', (
      tester,
    ) async {
      final picked = await pumpMenu(tester);
      // Normalmente as seções aparecem.
      expect(find.byKey(const ValueKey('side-menu-group-finance')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('menu-search')), 'fgts');
      await tester.pumpAndSettle();

      // Some a lista de seções; aparece o resultado (aba FGTS da central).
      expect(find.byKey(const ValueKey('side-menu-group-finance')), findsNothing);
      final result = find.byKey(const ValueKey('search-result-fgts'));
      expect(result, findsOneWidget);

      await tester.tap(result);
      await tester.pumpAndSettle();
      // Navega pelo id alias 'fgts' (que a central resolve para a aba certa).
      expect(picked, ['fgts']);
      // Depois de escolher, a busca é limpa e as seções voltam.
      expect(find.byKey(const ValueKey('side-menu-group-finance')), findsOneWidget);
    });

    testWidgets('busca sem resultado mostra "Nada encontrado"', (tester) async {
      await pumpMenu(tester);
      await tester.enterText(
        find.byKey(const ValueKey('menu-search')),
        'zzzxyzzy',
      );
      await tester.pumpAndSettle();
      expect(find.text('Nada encontrado'), findsOneWidget);
    });

    testWidgets('menu recolhido não mostra o campo de busca', (tester) async {
      await pumpMenu(tester, expanded: false);
      expect(find.byKey(const ValueKey('menu-search')), findsNothing);
      // As seções continuam acessíveis (modo recolhido normal).
      expect(
        find.byKey(const ValueKey('side-menu-group-finance')),
        findsOneWidget,
      );
    });
  });
}
