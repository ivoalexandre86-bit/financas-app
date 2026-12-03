import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/cards/card_whatsapp_categories.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

ShareGroup _group() => const ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: ana,
  myRole: ShareRole.owner,
  categoryMap: {'cat-feira': 'c-merc'},
  members: [
    ShareMember(userId: ana, name: 'Ana Lima', role: ShareRole.owner),
    ShareMember(userId: bia, name: 'Bia Souza'),
  ],
  categories: [
    ShareCategory(
      id: 'c-merc',
      name: 'Mercado',
      percentages: {ana: 6000, bia: 4000},
    ),
    ShareCategory(
      id: 'c-luz',
      name: 'Energia',
      percentages: {ana: 5000, bia: 5000},
    ),
    ShareCategory(id: 'c-sem', name: 'Sem par no orçamento'),
  ],
);

FinCategory _cat(String id, String name, {String? parent}) => FinCategory(
  id: id,
  name: name,
  kind: CategoryKind.expense,
  parentId: parent,
);

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  test('categorias do cartão no WhatsApp vão e voltam do JSON', () {
    final card = CreditCard(
      id: 'k',
      name: 'Casa',
      closingDay: 1,
      dueDay: 8,
      whatsappCategories: const [
        CardWhatsCategory(
          categoryId: 'a',
          groupId: 'g1',
          shareCategoryId: 'c-merc',
          percentages: {ana: 5000, bia: 5000},
        ),
        CardWhatsCategory(categoryId: 'b'),
      ],
    );
    final json = card.toJson();
    expect(json['whatsappCategories'], [
      {
        'categoryId': 'a',
        'groupId': 'g1',
        'shareCategoryId': 'c-merc',
        'percentages': {ana: 5000, bia: 5000},
      },
      {'categoryId': 'b'},
    ]);
    final back = CreditCard.fromJson(json);
    expect(back.whatsappCategories.first.isShared, isTrue);
    expect(back.whatsappCategories.first.percentages, {ana: 5000, bia: 5000});
    expect(back.whatsappCategories.last.isShared, isFalse);
    // Cartão sem a lista não grava o campo.
    expect(
      CreditCard(
        id: 'k',
        name: 'x',
        closingDay: 1,
        dueDay: 1,
      ).toJson().containsKey('whatsappCategories'),
      isFalse,
    );
  });

  test('trazer do grupo: última escolha ou mesmo nome, sem repetir', () {
    final cats = [
      _cat('cat-feira', 'Feira'),
      _cat('cat-energia', 'Energia'),
      _cat('cat-lazer', 'Lazer'),
    ];
    final out = fillFromGroup(const [], _group(), cats);
    expect(out.map((c) => (c.categoryId, c.shareCategoryId)), [
      ('cat-feira', 'c-merc'),
      ('cat-energia', 'c-luz'),
    ]);
    expect(fillFromGroup(out, _group(), cats).length, 2);
  });

  testWidgets('seção do cartão: traz as categorias do grupo com a divisão', (
    tester,
  ) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    await tester.runAsync(() async {
      await fc.saveCategory(_cat('cat-feira', 'Feira'));
      await fc.saveCard(
        CreditCard(id: 'casa', name: 'Cartão casa', closingDay: 5, dueDay: 12),
      );
      await fc.saveSharedGroupCard('g1', 'casa');
    });
    final sc = SharedController(
      FakeSharedApi(SharedState(userId: ana, groups: [_group()])),
      fc,
    );
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer<FinanceController>(
                builder: (_, fc, _) =>
                    CardWhatsappSection(card: fc.data.cardById['casa']!),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('todas as categorias valem'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('card-wa-fill')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    final card = fc.data.cardById['casa']!;
    // Mercado vai na última escolha (Feira); Energia, pelo mesmo nome.
    expect(card.whatsappCategories.map((c) => c.categoryId), [
      'cat-feira',
      'cat_energy',
    ]);
    expect(find.text('Casa › Mercado · Você 60% · Bia 40%'), findsOneWidget);
    expect(find.byKey(const ValueKey('card-wa-row-cat-feira')), findsOneWidget);

    // Tirar uma.
    await tester.tap(find.byKey(const ValueKey('card-wa-del-cat-feira')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(
      fc.data.cardById['casa']!.whatsappCategories.map((c) => c.categoryId),
      ['cat_energy'],
    );

    // Adicionar pelo quadro: divisão sugerida pelo grupo do cartão, com
    // percentuais só deste cartão.
    await tester.tap(find.byKey(const ValueKey('card-wa-add')));
    await tester.pumpAndSettle();
    expect(find.text('Categoria no WhatsApp'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('card-wa-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('card-wa-save')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final added = fc.data.cardById['casa']!.whatsappCategories.last;
    expect(added.isShared, isTrue);
    expect(added.groupId, 'g1');
    expect(added.percentages, isNotNull);
    expect(find.textContaining('(só neste cartão)'), findsOneWidget);
    sc.dispose();
  });
}
