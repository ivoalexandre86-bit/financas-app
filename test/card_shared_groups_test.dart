import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/cards/cards_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

ShareGroup _group(String id, String name) => ShareGroup(
  id: id,
  name: name,
  ownerId: ana,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
    ShareMember(userId: bia, name: 'Bia'),
  ],
  categories: const [
    ShareCategory(id: 'c', name: 'Casa', percentages: {ana: 5000, bia: 5000}),
  ],
);

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  Future<(FinanceController, SharedController)> setup(
    WidgetTester tester,
  ) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    await tester.runAsync(() async {
      await fc.saveCard(
        CreditCard(
          id: 'velho',
          name: 'Cartão velho',
          closingDay: 5,
          dueDay: 12,
        ),
      );
      await fc.saveSharedGroupCard('g2', 'velho');
    });
    final sc = SharedController(
      FakeSharedApi(
        SharedState(
          userId: ana,
          groups: [_group('g1', 'Casa'), _group('g2', 'Viagem')],
        ),
      ),
      fc,
    );
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    return (fc, sc);
  }

  Future<void> pumpForm(
    WidgetTester tester,
    FinanceController fc,
    SharedController sc, {
    CreditCard? card,
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => CardFormScreen(card: card),
                    ),
                  ),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    // Deixa o aviso de "Cartão salvo" sumir.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  }

  testWidgets('novo cartão já vinculado ao grupo das compartilhadas', (
    tester,
  ) async {
    final (fc, sc) = await setup(tester);
    await pumpForm(tester, fc, sc);
    expect(find.text('Despesas compartilhadas'), findsOneWidget);
    expect(find.text('Usar no grupo Casa'), findsOneWidget);
    expect(
      find.text('Hoje o cartão do grupo é o Cartão velho'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextFormField).first, 'CASA EDER');
    await tester.enterText(find.widgetWithText(TextFormField, 'Final'), '1234');
    await tester.tap(find.byKey(const ValueKey('card-shared-g1')));
    await tester.pump();
    expect(
      find.text('Entram as compras das faturas pagas a partir deste mês'),
      findsOneWidget,
    );
    await save(tester);

    final card = fc.data.cards.firstWhere((c) => c.name == 'CASA EDER');
    // Limite em branco: cadastra com zero.
    expect(card.limit.isZero, isTrue);
    expect(fc.data.settings.sharedGroupCards['g1'], card.id);
    expect(fc.data.settings.sharedGroupCardSince['g1'], isNotNull);
    // O outro grupo continua com o cartão dele.
    expect(fc.data.settings.sharedGroupCards['g2'], 'velho');
    expect(sc.groupCard('g1')?.id, card.id);
    expect(sc.defaultSharingCardId, isNull); // dois cartões diferentes
  });

  testWidgets('editar: trocar o cartão do grupo e desvincular', (tester) async {
    final (fc, sc) = await setup(tester);
    await tester.runAsync(
      () => fc.saveCard(
        CreditCard(
          id: 'casa',
          name: 'Cartão casa',
          closingDay: 5,
          dueDay: 12,
          lastFour: '9999',
        ),
      ),
    );
    await pumpForm(tester, fc, sc, card: fc.data.cardById['casa']);
    await tester.tap(find.byKey(const ValueKey('card-shared-g2')));
    await tester.pump();
    expect(
      find.text('Substitui o Cartão velho como cartão do grupo'),
      findsOneWidget,
    );
    await save(tester);
    expect(fc.data.settings.sharedGroupCards['g2'], 'casa');

    await pumpForm(tester, fc, sc, card: fc.data.cardById['casa']);
    final tile = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('card-shared-g2')),
    );
    expect(tile.value, isTrue);
    await tester.tap(find.byKey(const ValueKey('card-shared-g2')));
    await save(tester);
    expect(fc.data.settings.sharedGroupCards.containsKey('g2'), isFalse);
  });

  testWidgets('excluir o cartão tira o vínculo do grupo', (tester) async {
    final (fc, _) = await setup(tester);
    await tester.runAsync(() => fc.deleteCard(fc.data.cardById['velho']!));
    expect(fc.data.settings.sharedGroupCards, isEmpty);
    expect(fc.data.settings.sharedGroupCardSince, isEmpty);
  });

  testWidgets('sem conta na nuvem: explica em vez de listar grupos', (
    tester,
  ) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final sc = SharedController(null, fc);
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpForm(tester, fc, sc);
    expect(find.textContaining('conta na nuvem'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
  });
}
