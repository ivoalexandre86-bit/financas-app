// Cartão do grupo visível para todos: quem vincula envia o cartão ao
// servidor, e os demais participantes o veem na tela do grupo e em Cartões.

import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/enums.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/cards/cards_screen.dart';
import 'package:financas_app/ui/screens/shared/group_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const robson = 'u-robson', gabriela = 'u-gabriela';

class _Api extends FakeSharedApi {
  _Api(super.current);
  final cards = <Map<String, Object?>>[];

  @override
  Future<void> upsertGroupCard(
    String groupId, {
    required String cardKey,
    required String name,
    int? color,
    DateTime? since,
  }) async {
    calls.add('card $groupId $cardKey');
    cards.add({'name': name, 'color': color, 'since': since});
  }

  @override
  Future<void> removeGroupCard(String groupId, String cardKey) async =>
      calls.add('uncard $groupId $cardKey');
}

ShareGroup _group({
  required String me,
  List<ShareCard> cards = const [],
  List<SharedExpense> expenses = const [],
}) => ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: robson,
  myRole: me == robson ? ShareRole.owner : ShareRole.member,
  members: const [
    ShareMember(userId: robson, name: 'Robson', role: ShareRole.owner),
    ShareMember(userId: gabriela, name: 'Gabriela'),
  ],
  categories: const [
    ShareCategory(
      id: 'c-casa',
      name: 'Casa',
      percentages: {robson: 5000, gabriela: 5000},
    ),
  ],
  cards: cards,
  expenses: expenses,
);

const _cartaoCasa = ShareCard(
  id: 'sc1',
  ownerId: robson,
  ownerName: 'Robson',
  name: 'Cartão casa',
  color: 0xFF1E88E5,
);

SharedExpense _compra(String id, {String? card, int total = 30000}) =>
    SharedExpense(
      id: id,
      groupId: 'g1',
      ownerId: robson,
      categoryId: 'c-casa',
      categoryName: 'Casa',
      description: 'Mercado $id',
      total: total,
      date: DateTime.now(),
      dueDate: DateTime.now(),
      source: 'card',
      groupCardId: card,
      allocations: [
        ShareAllocation(robson, 5000, total ~/ 2),
        ShareAllocation(gabriela, 5000, total - total ~/ 2),
      ],
    );

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  test('estado do servidor traz os cartões do grupo e o cartão da compra', () {
    final g = ShareGroup.fromJson({
      'id': 'g1',
      'name': 'Casa',
      'ownerId': robson,
      'cards': [
        {
          'id': 'sc1',
          'ownerId': robson,
          'ownerName': 'Robson',
          'cardKey': null,
          'name': 'Cartão casa',
          'color': 0xFF1E88E5,
          'since': '2026-11-01',
        },
      ],
      'expenses': [
        {
          'id': 'e1',
          'ownerId': robson,
          'description': 'Mercado',
          'total': 1000,
          'date': '2026-11-10',
          'cardId': 'sc1',
        },
      ],
    });
    expect(g.cards.single.name, 'Cartão casa');
    expect(g.cards.single.ownerName, 'Robson');
    expect(g.cards.single.color, 0xFF1E88E5);
    expect(g.cards.single.since, DateTime(2026, 11, 1));
    expect(g.expensesOfCard('sc1').single.id, 'e1');
  });

  group('quem vincula o cartão (Robson)', () {
    Future<(FinanceController, SharedController, _Api)> setup(
      ShareGroup g,
    ) async {
      final fc = FinanceController(MemoryRepo());
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      await fc.saveCard(
        CreditCard(
          id: 'casa',
          name: 'Cartão casa',
          color: 0xFF1E88E5,
          closingDay: 5,
          dueDay: 12,
          paymentAccountId: 'acc',
        ),
      );
      final api = _Api(SharedState(userId: robson, groups: [g]));
      final sc = SharedController(api, fc);
      await sc.refresh();
      return (fc, sc, api);
    }

    test('o vínculo vai para o servidor, para todos verem o cartão', () async {
      final (_, sc, api) = await setup(_group(me: robson));
      expect(api.calls.where((c) => c.startsWith('card')), isEmpty);
      await sc.linkGroupCard('g1', 'casa', true);
      await sc.refresh();
      expect(api.calls, contains('card g1 casa'));
      expect(api.cards.last['name'], 'Cartão casa');
      expect(api.cards.last['color'], 0xFF1E88E5);
      expect(api.cards.last['since'], isNotNull);
      sc.dispose();
    });

    test('cartão inativo vinculado continua indo para o servidor', () async {
      final (fc, sc, api) = await setup(_group(me: robson));
      await sc.linkGroupCard('g1', 'casa', true);
      // O dono desativa o cartão, mas mantém o vínculo com o grupo: ele não
      // pode sumir para os outros participantes.
      await fc.saveCard(fc.data.cardById['casa']!.copyWith(active: false));
      api.calls.clear();
      api.cards.clear();
      await sc.refresh();
      // A lista de cartões ativos não traz o inativo...
      expect(fc.sharedGroupCardList('g1'), isEmpty);
      // ...mas a lista de vínculos a sincronizar traz, e o PUT acontece.
      expect(fc.sharedGroupLinkedCards('g1').map((c) => c.id), contains('casa'));
      expect(sc.groupCardLinks().put.map((x) => x.card.id), contains('casa'));
      expect(api.calls, contains('card g1 casa'));
      expect(api.cards.last['name'], 'Cartão casa');
      sc.dispose();
    });

    test(
      'já no servidor e igual: não reenvia; fora do orçamento: tira',
      () async {
        final (fc, sc, api) = await setup(_group(me: robson));
        await sc.linkGroupCard('g1', 'casa', true);
        final since = fc.sharedGroupCardSinceOf('g1', 'casa');
        api.current = SharedState(
          userId: robson,
          groups: [
            _group(
              me: robson,
              cards: [
                ShareCard(
                  id: 'sc1',
                  ownerId: robson,
                  cardKey: 'casa',
                  name: 'Cartão casa',
                  color: 0xFF1E88E5,
                  since: since,
                ),
              ],
            ),
          ],
        );
        api.calls.clear();
        await sc.refresh();
        expect(sc.groupCardLinks().isEmpty, isTrue);
        expect(api.calls.where((c) => c.startsWith('card')), isEmpty);
        // Tirou o cartão do grupo no orçamento: sai do servidor também.
        await sc.linkGroupCard('g1', 'casa', false);
        await sc.refresh();
        expect(api.calls, contains('uncard g1 casa'));
        sc.dispose();
      },
    );

    test('compra no cartão do grupo vai com o cartão de origem', () async {
      final (fc, sc, api) = await setup(_group(me: robson));
      await sc.linkGroupCard('g1', 'casa', true);
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-mercado',
          type: TransactionType.expense,
          amount: const Money(30000),
          description: 'Mercado',
          date: DateTime.now(),
          cardId: 'casa',
          status: TransactionStatus.completed,
        ),
      );
      api.bodies.clear();
      await sc.refresh();
      final body = api.bodies.firstWhere((b) => b['sourceKey'] == 'tx-mercado');
      expect(body['cardKey'], 'casa');
      sc.dispose();
    });

    test(
      'compra já lançada no grupo por outra pessoa não entra de novo',
      () async {
        final now = DateTime.now();
        final dela = SharedExpense(
          id: 'e-dela',
          groupId: 'g1',
          ownerId: gabriela,
          categoryId: 'c-casa',
          categoryName: 'Casa',
          description: 'Mercado (lançado pela Gabriela)',
          total: 30000,
          date: now.subtract(const Duration(days: 2)),
          source: 'manual',
          allocations: const [
            ShareAllocation(robson, 5000, 15000),
            ShareAllocation(gabriela, 5000, 15000),
          ],
        );
        final (fc, sc, api) = await setup(_group(me: robson, expenses: [dela]));
        await sc.linkGroupCard('g1', 'casa', true);
        for (final (id, cents) in [('tx-igual', 30000), ('tx-outra', 4500)]) {
          await fc.saveTransaction(
            FinTransaction(
              id: id,
              type: TransactionType.expense,
              amount: Money(cents),
              description: 'Mercado',
              date: now,
              cardId: 'casa',
              status: TransactionStatus.completed,
            ),
          );
        }
        api.bodies.clear();
        await sc.refresh();
        final keys = api.bodies.map((b) => b['sourceKey']).toSet();
        expect(keys, isNot(contains('tx-igual')));
        expect(keys, contains('tx-outra'));
        sc.dispose();
      },
    );

    test('compra já no grupo sem o cartão: reenviada com ele', () async {
      final (fc, sc, api) = await setup(_group(me: robson));
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-antiga',
          type: TransactionType.expense,
          amount: const Money(30000),
          description: 'Mercado antigo',
          date: DateTime.now(),
          cardId: 'casa',
          status: TransactionStatus.completed,
        ),
      );
      final old = SharedExpense(
        id: 'e-old',
        groupId: 'g1',
        ownerId: robson,
        categoryId: 'c-casa',
        categoryName: 'Casa',
        description: 'Mercado antigo',
        total: 30000,
        date: DateTime.now(),
        source: 'card',
        sourceKey: 'tx-antiga',
      );
      api.current = SharedState(
        userId: robson,
        groups: [
          _group(
            me: robson,
            cards: const [
              ShareCard(
                id: 'sc1',
                ownerId: robson,
                cardKey: 'casa',
                name: 'Cartão casa',
              ),
            ],
            expenses: [old],
          ),
        ],
      );
      await sc.refresh();
      final tags = sc.groupCardTags();
      expect(tags.single['sourceKey'], 'tx-antiga');
      expect(tags.single['cardKey'], 'casa');
      expect(tags.single['total'], 30000);
      sc.dispose();
    });
  });

  group('quem participa (Gabriela)', () {
    Future<void> pump(WidgetTester tester, Widget home, ShareGroup g) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fc = FinanceController(MemoryRepo());
      await tester.runAsync(fc.load);
      final api = _Api(SharedState(userId: gabriela, groups: [g]));
      final sc = SharedController(api, fc);
      await tester.runAsync(sc.refresh);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: fc),
            ChangeNotifierProvider.value(value: sc),
          ],
          child: MaterialApp(theme: AppTheme.light(), home: home),
        ),
      );
      await tester.pump();
    }

    testWidgets('vê o cartão do Robson e as compras na tela do grupo', (
      tester,
    ) async {
      await pump(
        tester,
        const GroupScreen(groupId: 'g1'),
        _group(
          me: gabriela,
          cards: const [_cartaoCasa],
          expenses: [_compra('e1', card: 'sc1')],
        ),
      );
      final tile = find.byKey(
        const ValueKey('group-card-shared-sc1'),
        skipOffstage: false,
      );
      expect(tile, findsOneWidget);
      await tester.ensureVisible(tile);
      await tester.pump();
      expect(
        find.descendant(of: tile, matching: find.text('Cartão casa')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tile,
          matching: find.textContaining('Cartão de Robson'),
        ),
        findsOneWidget,
      );
      // Sem botão de tirar do grupo: o cartão não é dela.
      expect(
        find.byKey(const ValueKey('group-card-remove-casa')),
        findsNothing,
      );
      expect(
        find.textContaining('1 compra', skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('vê o cartão em Cartões, com a parte dela no mês', (
      tester,
    ) async {
      await pump(
        tester,
        const CardsScreen(),
        _group(
          me: gabriela,
          cards: const [_cartaoCasa],
          expenses: [_compra('e1', card: 'sc1')],
        ),
      );
      expect(find.text('Cartões compartilhados comigo'), findsOneWidget);
      final tile = find.byKey(const ValueKey('cards-shared-sc1'));
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.text('Cartão casa')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: tile,
          matching: find.textContaining('De Robson · grupo Casa · 1 compra'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.textContaining('150,00')),
        findsOneWidget,
      );
      // Toque abre o grupo.
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byType(GroupScreen), findsOneWidget);
    });

    testWidgets('grupo sem cartão: nada aparece para quem participa', (
      tester,
    ) async {
      await pump(tester, const CardsScreen(), _group(me: gabriela));
      expect(find.text('Cartões compartilhados comigo'), findsNothing);
    });
  });
}
