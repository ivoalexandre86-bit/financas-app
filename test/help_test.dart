import 'package:financas_app/ui/help/help_content.dart';
import 'package:financas_app/ui/help/help_sheet.dart';
import 'package:financas_app/ui/help/welcome_tour.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('helpFor devolve o guia da tela e cai no genérico quando não existe', () {
    expect(helpFor('home').title, 'Início');
    expect(helpHasGuide('home'), isTrue);
    expect(helpHasGuide('tela-que-nao-existe'), isFalse);
    expect(helpFor('tela-que-nao-existe'), same(helpFallback));
  });

  testWidgets('botão "Como fazer?" abre o passo a passo da tela atual', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: HelpButton(selectedId: 'invoices', child: SizedBox.expand()),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('help-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('help-button')));
    await tester.pumpAndSettle();
    // Abriu a folha com o guia de Faturas.
    expect(find.text('Faturas'), findsOneWidget);
    expect(find.textContaining('pagamento'), findsWidgets);
    expect(find.text('Rever o tour'), findsOneWidget);
  });

  testWidgets('tour de boas-vindas avança as páginas e fecha em "Começar"', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showWelcomeTour(ctx, markSeen: false),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Bem-vindo ao Finanças!'), findsOneWidget);
    for (var i = 0; i < welcomeTour.length - 1; i++) {
      await tester.tap(find.byKey(const ValueKey('tour-next')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Começar'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tour-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tour-next')), findsNothing);
  });
}
