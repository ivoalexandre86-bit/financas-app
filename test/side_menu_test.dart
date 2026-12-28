import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  Future<List<String>> pumpMenu(
    WidgetTester tester, {
    required bool expanded,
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

  testWidgets('menu em seções: Mais sumiu e Categorias fica em Configurações', (
    tester,
  ) async {
    final picked = await pumpMenu(tester, expanded: true);
    // Por chave: 'Finanças' também é a marca do app no topo, então o texto
    // não é único.
    for (final id in ['finance', 'planning', 'patrimony', 'settings-group']) {
      expect(
        find.byKey(ValueKey('side-menu-group-$id')),
        findsOneWidget,
        reason: id,
      );
    }
    expect(find.text('Mais'), findsNothing);
    expect(find.text('Lançamentos'), findsOneWidget);
    expect(find.text('Outras despesas'), findsNothing);
    expect(find.text('Compartilhadas'), findsNothing);
    // Só Lançamentos começa aberta; Faturas fica nela.
    expect(find.text('Faturas'), findsOneWidget);
    expect(find.text('Integrações'), findsNothing);
    expect(find.text('Cadastros'), findsNothing);
    // Usuários só para administradores.
    await tester.tap(
      find.byKey(const ValueKey('side-menu-group-settings-group')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cadastros'), findsOneWidget);
    expect(find.text('Preferências'), findsOneWidget);
    expect(find.text('Usuários'), findsNothing);
    await tester.tap(find.text('Cadastros'));
    expect(picked, ['categories']);
    // Recolher uma seção esconde os itens.
    await tester.tap(find.byKey(const ValueKey('side-menu-group-finance')));
    await tester.pumpAndSettle();
    expect(find.text('Lançamentos'), findsNothing);
  });

  testWidgets('recolhido: tocar na seção abre a lista dos itens', (
    tester,
  ) async {
    final picked = await pumpMenu(tester, expanded: false);
    expect(find.text('Integrações'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('side-menu-group-intelligence')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Integrações'), findsOneWidget);
    await tester.tap(find.text('Integrações'));
    await tester.pumpAndSettle();
    expect(picked, ['open-finance']);
    // Atalhos também vira ícone com lista; Sair segue direto no rodapé.
    await tester.tap(find.byKey(const ValueKey('side-menu-group-shortcuts')));
    await tester.pumpAndSettle();
    expect(find.text('Manual do usuário'), findsOneWidget);
    expect(find.byKey(const ValueKey('menu-logout')), findsOneWidget);
  });
}
