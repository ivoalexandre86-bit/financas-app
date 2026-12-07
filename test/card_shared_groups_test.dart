import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/cards/cards_screen.dart';
import 'package:financas_app/ui/screens/shared/group_screen.dart'
    show createGroupFlow;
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

  group('replicar grupo', replicaTests);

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
      find.text(
        'Cartões do grupo: Cartão velho. Marque para somar este também '
        '(os dois ficam)',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('card-shared-new-group')), findsOneWidget);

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

  testWidgets('editar: somar ao cartão do grupo e desvincular', (tester) async {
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
      find.text(
        'Entram as compras das faturas pagas a partir deste mês · '
        'Cartão velho continua no grupo',
      ),
      findsOneWidget,
    );
    await save(tester);
    // Os dois cartões ficam no grupo; o antigo continua o principal.
    expect(sc.groupCards('g2').map((c) => c.id), ['velho', 'casa']);
    expect(fc.data.settings.sharedGroupCards['g2'], 'velho');

    await pumpForm(tester, fc, sc, card: fc.data.cardById['casa']);
    final tile = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('card-shared-g2')),
    );
    expect(tile.value, isTrue);
    await tester.tap(find.byKey(const ValueKey('card-shared-g2')));
    await save(tester);
    expect(sc.groupCards('g2').map((c) => c.id), ['velho']);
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

/// Servidor de mentira que cria grupos, participantes e categorias.
class _ReplicaApi extends FakeSharedApi {
  _ReplicaApi(super.current);
  final groups = <ShareGroup>[];
  int _n = 0;

  void _put(ShareGroup g) {
    groups
      ..removeWhere((x) => x.id == g.id)
      ..add(g);
    current = SharedState(
      userId: current.userId,
      groups: [...current.groups.where((x) => x.id != g.id), g],
    );
  }

  ShareGroup _g(String id) => current.groups.firstWhere((g) => g.id == id);

  ShareGroup _with(
    ShareGroup g, {
    List<ShareMember>? members,
    List<ShareCategory>? categories,
  }) => ShareGroup(
    id: g.id,
    name: g.name,
    kind: g.kind,
    ownerId: g.ownerId,
    myRole: g.myRole,
    members: members ?? g.members,
    categories: categories ?? g.categories,
  );

  @override
  Future<String> createGroup(
    String name,
    GroupKind kind, {
    List<String>? categories,
  }) async {
    calls.add('create $name ${categories?.join('|')}');
    _put(
      ShareGroup(
        id: 'novo',
        name: name,
        kind: kind,
        ownerId: ana,
        myRole: ShareRole.owner,
        members: const [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
        ],
        categories: [
          for (final (i, n) in (categories ?? ['Outras despesas']).indexed)
            ShareCategory(id: 'n$i', name: n, percentages: const {ana: 10000}),
        ],
      ),
    );
    return 'novo';
  }

  @override
  Future<String> addGuest(String groupId, String name, int bp) async {
    final id = 'guest${_n++}';
    calls.add('guest $name');
    final g = _g(groupId);
    _put(
      _with(
        g,
        members: [
          ...g.members,
          ShareMember(userId: id, name: name, guest: true),
        ],
      ),
    );
    return id;
  }

  @override
  Future<void> invite(String groupId, String email, ShareRole role) async {
    calls.add('invite $email ${role.name}');
    final g = _g(groupId);
    _put(
      _with(
        g,
        members: [
          ...g.members,
          ShareMember(userId: bia, name: 'Bia', role: role, status: 'invited'),
        ],
      ),
    );
  }

  @override
  Future<void> updateCategory(
    String id, {
    String? name,
    Map<String, int>? percentages,
    bool? archived,
  }) async {
    calls.add('pct $id $percentages');
    final g = _g('novo');
    _put(
      _with(
        g,
        categories: [
          for (final c in g.categories)
            c.id == id
                ? ShareCategory(
                    id: c.id,
                    name: c.name,
                    percentages: percentages ?? c.percentages,
                  )
                : c,
        ],
      ),
    );
  }
}

void replicaTests() {
  ShareGroup source() => const ShareGroup(
    id: 'g1',
    name: 'Beraldo Soares',
    ownerId: ana,
    myRole: ShareRole.owner,
    members: [
      ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
      ShareMember(
        userId: bia,
        name: 'Bia',
        email: 'bia@x.com',
        role: ShareRole.manager,
      ),
      ShareMember(userId: 'caio', name: 'Caio', guest: true),
      ShareMember(userId: 'dani', name: 'Dani', status: 'left'),
    ],
    categories: [
      ShareCategory(
        id: 'c1',
        name: 'Casa',
        percentages: {ana: 5000, bia: 3000, 'caio': 2000},
      ),
      ShareCategory(id: 'c2', name: 'Luz', percentages: {ana: 4000, bia: 6000}),
      ShareCategory(id: 'c3', name: 'Velha', archived: true),
    ],
  );

  test('replicar grupo: participantes, categorias e percentuais', () async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    final api = _ReplicaApi(SharedState(userId: ana, groups: [source()]));
    final sc = SharedController(api, fc);
    await sc.refresh();
    final r = await sc.replicateGroup(sc.group('g1')!, name: 'Casa nova');
    expect(r.id, 'novo');
    expect(r.skipped, isEmpty);
    expect(api.calls, contains('create Casa nova Casa|Luz'));
    expect(api.calls, contains('invite bia@x.com manager'));
    expect(api.calls, contains('guest Caio'));
    expect(api.calls.where((c) => c.contains('Dani')), isEmpty);
    final g = sc.group('novo')!;
    expect(g.splitIds.toSet(), {ana, bia, 'guest0'});
    expect(g.activeCategories.map((c) => c.name), ['Casa', 'Luz']);
    expect(g.activeCategories.first.percentages, {
      ana: 5000,
      bia: 3000,
      'guest0': 2000,
    });
    expect(g.activeCategories.last.percentages, {ana: 4000, bia: 6000});
    sc.dispose();
  });

  test('replicar só as categorias: tudo fica comigo', () async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    final api = _ReplicaApi(SharedState(userId: ana, groups: [source()]));
    final sc = SharedController(api, fc);
    await sc.refresh();
    await sc.replicateGroup(sc.group('g1')!, name: 'Só eu', members: false);
    expect(api.calls.where((c) => c.startsWith('invite')), isEmpty);
    expect(api.calls.where((c) => c.startsWith('pct')), isEmpty);
    final g = sc.group('novo')!;
    expect(g.splitIds, [ana]);
    expect(g.activeCategories.map((c) => c.name), ['Casa', 'Luz']);
    sc.dispose();
  });

  test('sem e-mail visível (não sou o dono): avisa quem convidar', () async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    final src = source();
    final api = _ReplicaApi(
      SharedState(
        userId: ana,
        groups: [
          ShareGroup(
            id: src.id,
            name: src.name,
            ownerId: src.ownerId,
            myRole: src.myRole,
            categories: src.categories,
            members: [
              for (final m in src.members)
                ShareMember(
                  userId: m.userId,
                  name: m.name,
                  role: m.role,
                  status: m.status,
                  guest: m.guest,
                ),
            ],
          ),
        ],
      ),
    );
    final sc = SharedController(api, fc);
    await sc.refresh();
    final r = await sc.replicateGroup(sc.group('g1')!, name: 'X');
    expect(r.skipped, ['Bia']);
    // A parte da Bia fica comigo até ela ser convidada.
    expect(sc.group('novo')!.activeCategories.first.percentages, {
      ana: 8000,
      'guest0': 2000,
    });
    sc.dispose();
  });

  testWidgets('tela: replicar abre com o nome e cria o grupo', (tester) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final api = _ReplicaApi(SharedState(userId: ana, groups: [source()]));
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? created;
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
              body: TextButton(
                onPressed: () async => created = await createGroupFlow(
                  context,
                  copyFromId: 'g1',
                  open: false,
                ),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Replicar grupo'), findsOneWidget);
    expect(find.text('Beraldo Soares (cópia)'), findsOneWidget);
    expect(find.text('Copiar participantes'), findsOneWidget);
    expect(find.text('Bia, Caio (sem login)'), findsOneWidget);
    expect(find.text('Copiar categorias e percentuais'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('new-group-create')));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(created, 'novo');
    expect(api.calls.first, 'create Beraldo Soares (cópia) Casa|Luz');
    expect(sc.group('novo')!.splitIds.length, 3);
    sc.dispose();
  });
}
