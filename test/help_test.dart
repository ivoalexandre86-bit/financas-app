import 'package:financas_app/ui/help/help_catalog.dart';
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

  group('catálogo do assistente', () {
    test('foldHelp tira acentos e maiúsculas', () {
      expect(foldHelp('Projeção'), 'projecao');
      expect(foldHelp('ORÇAMENTO'), 'orcamento');
    });

    test('interpreta a pergunta e acha o tópico certo', () {
      expect(bestHelpTopic('como lanço um gasto?')?.id, 'lancamento');
      expect(bestHelpTopic('quero registrar uma despesa')?.id, 'lancamento');
      expect(bestHelpTopic('pagar a fatura do cartão')?.id, 'fatura');
      expect(bestHelpTopic('como cadastrar uma conta')?.id, 'conta');
      expect(bestHelpTopic('cadastrar cartão')?.id, 'cartao');
      expect(bestHelpTopic('exportar relatório em pdf')?.id, 'relatorio');
      expect(bestHelpTopic('esconder os valores')?.id, 'ocultar');
      expect(bestHelpTopic('ver a apresentação de novo')?.id, 'apresentacao');
    });

    test('pergunta sem relação não casa com nada', () {
      expect(bestHelpTopic('zxcvbnm qwerty asdfgh'), isNull);
      // "como" e palavras soltas não bastam: antes, todas estas recebiam o
      // passo a passo errado.
      for (final q in [
        'Como excluo minha conta?',
        'Como cadastro uma dívida?',
        'Como saco o FGTS?',
        'Como faço uma simulação?',
        'Qual é a capital da França?',
        'Como troco a senha?',
        'Como fecho o mês?',
        'Como conecto meu banco pelo Open Finance?',
        'Como atinjo 1 milhão até agosto de 2027?',
      ]) {
        expect(bestHelpTopic(q), isNull, reason: q);
      }
    });

    test('tópicos principais têm "Mostrar na tela"', () {
      expect(helpTopicById('lancamento')!.hasTour, isTrue);
      expect(helpTopicById('orcamento')!.hasTour, isTrue);
      // a 1ª etapa de um tour aponta a tela de destino.
      expect(helpTopicById('lancamento')!.tour.first.goto, 'transactions');
    });
  });

  testWidgets('botão de ajuda abre o Assistente e responde um tópico', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HelpButton(
            selectedId: 'invoices',
            onNavigate: (_) {},
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('help-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('help-button')));
    await tester.pumpAndSettle();
    // Abriu o assistente com a saudação e as sugestões.
    expect(find.textContaining('Pergunte com suas palavras'), findsOneWidget);
    final chip = find.text('Como registro o pagamento da fatura?');
    expect(chip, findsOneWidget);
    // Toca na sugestão da tela de Faturas e vê a resposta em passos.
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text('Ver a fatura do cartão e registrar o pagamento.'), findsOneWidget);
    expect(find.text('Mostrar na tela'), findsOneWidget);
    expect(find.text('Ler no manual'), findsOneWidget);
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
                onPressed: () => showWelcomeTour(ctx),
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
