import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/shared/group_grids.dart';
import 'package:financas_app/ui/screens/shared/group_screen.dart';
import 'package:financas_app/ui/screens/shared/shared_invites.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia', caio = 'u-caio';

class _Api extends FakeSharedApi {
  _Api(super.current);
  final pct = <Map<String, int>>[];
  @override
  Future<void> setRole(String groupId, String userId, ShareRole role) async =>
      calls.add('role $userId ${role.name}');
  @override
  Future<void> updateCategory(
    String id, {
    String? name,
    Map<String, int>? percentages,
    bool? archived,
  }) async {
    calls.add('category $id');
    if (percentages != null) pct.add(percentages);
  }

  @override
  Future<String> addGuest(String groupId, String name, int bp) async {
    calls.add('guest $name $bp');
    return 'g-new';
  }

  @override
  Future<void> linkGuest(
    String groupId,
    String guestId,
    String email,
    ShareRole role,
  ) async => calls.add('link $guestId $email ${role.name}');

  @override
  Future<void> respondInvite(String groupId, bool accept) async {
    calls.add('${accept ? 'accept' : 'reject'} $groupId');
    current = SharedState(userId: current.userId, groups: current.groups);
  }
}

ShareGroup _group(List<ShareMember> members, Map<String, int> luz) =>
    ShareGroup(
      id: 'g1',
      name: 'Casa',
      ownerId: ana,
      myRole: ShareRole.owner,
      members: members,
      categories: [
        ShareCategory(id: 'c-luz', name: 'Luz e água', percentages: luz),
      ],
    );

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  group('rebalancePercentages', () {
    test('com duas pessoas, a outra fica com o resto', () {
      expect(rebalancePercentages({ana: 10000}, [ana, bia], bia, 4000), {
        ana: 6000,
        bia: 4000,
      });
      expect(
        rebalancePercentages({ana: 6000, bia: 4000}, [ana, bia], ana, 2500),
        {ana: 2500, bia: 7500},
      );
    });

    test('com três, o dono absorve; editar o dono deixa a linha aberta', () {
      final ids = [ana, bia, caio];
      expect(rebalancePercentages({ana: 10000}, ids, caio, 3000), {
        ana: 7000,
        bia: 0,
        caio: 3000,
      });
      expect(rebalancePercentages({ana: 7000, caio: 3000}, ids, ana, 5000), {
        ana: 5000,
        bia: 0,
        caio: 3000,
      });
      // Passou de 100%: o dono não fica negativo.
      expect(rebalancePercentages({ana: 5000, bia: 5000}, ids, caio, 6000), {
        ana: 5000,
        bia: 5000,
        caio: 6000,
      });
    });

    test('parsePercentBp', () {
      expect(parsePercentBp('60'), 6000);
      expect(parsePercentBp('33,33'), 3333);
      expect(parsePercentBp('101'), isNull);
      expect(parsePercentBp('abc'), isNull);
    });
  });

  Future<(_Api, SharedController)> pumpGroup(
    WidgetTester tester,
    ShareGroup g, {
    List<Person> people = const [],
  }) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    if (people.isNotEmpty) await tester.runAsync(() => fc.savePeople(people));
    final api = _Api(SharedState(userId: ana, groups: [g]));
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const GroupScreen(groupId: 'g1'),
        ),
      ),
    );
    await tester.pump();
    return (api, sc);
  }

  testWidgets('dono troca o papel na grade de participantes', (tester) async {
    final (api, _) = await pumpGroup(
      tester,
      _group(
        const [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
          ShareMember(userId: bia, name: 'Bia', email: 'bia@x.com'),
          ShareMember(
            userId: caio,
            name: 'Caio',
            email: 'caio@x.com',
            status: 'rejected',
          ),
        ],
        const {ana: 10000},
      ),
    );
    expect(find.byKey(const ValueKey('members-grid')), findsOneWidget);
    expect(find.text('Recusou'), findsOneWidget);
    expect(find.byTooltip('Convidar de novo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('role-$bia')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gestor').last);
    await tester.pumpAndSettle();
    expect(api.calls, contains('role $bia manager'));
  });

  testWidgets('percentual editado na célula grava quando soma 100%', (
    tester,
  ) async {
    final (api, _) = await pumpGroup(
      tester,
      _group(
        const [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
          ShareMember(userId: bia, name: 'Bia'),
        ],
        const {ana: 10000},
      ),
    );
    // Colunas para os dois, não só para o dono.
    expect(find.text('Bia'), findsWidgets);
    final cell = find.descendant(
      of: find.byKey(const ValueKey('pct-c-luz-$bia')),
      matching: find.byType(TextField),
    );
    await tester.enterText(cell, '40');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(api.pct.single, {ana: 6000, bia: 4000});
  });

  testWidgets('linha que não soma 100% fica em aberto, sem gravar', (
    tester,
  ) async {
    final (api, _) = await pumpGroup(
      tester,
      _group(
        const [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
          ShareMember(userId: bia, name: 'Bia'),
          ShareMember(userId: caio, name: 'Caio'),
        ],
        const {ana: 5000, bia: 5000},
      ),
    );
    final cell = find.descendant(
      of: find.byKey(const ValueKey('pct-c-luz-$ana')),
      matching: find.byType(TextField),
    );
    await tester.enterText(cell, '30');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(api.pct, isEmpty);
    final total = tester.widget<Text>(
      find.byKey(const ValueKey('total-c-luz')),
    );
    expect(total.data, '80%');
    // Caio completa a linha: o dono não é mexido (soma exata) e grava.
    final caioCell = find.descendant(
      of: find.byKey(const ValueKey('pct-c-luz-$caio')),
      matching: find.byType(TextField),
    );
    await tester.enterText(caioCell, '20');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(api.pct.single, {ana: 3000, bia: 5000, caio: 2000});
  });

  testWidgets('participante sem login: adicionar e vincular a um usuário', (
    tester,
  ) async {
    final (api, _) = await pumpGroup(
      tester,
      _group(
        const [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
          ShareMember(userId: 'g-elis', name: 'Elis', guest: true),
        ],
        const {ana: 6000, 'g-elis': 4000},
      ),
    );
    expect(find.text('Sem login'), findsWidgets);
    // Sem papel editável para quem não tem login.
    expect(find.byKey(const ValueKey('role-g-elis')), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Sem login'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('guest-name')), 'Caio');
    await tester.enterText(find.byKey(const ValueKey('guest-pct')), '25');
    await tester.tap(find.text('Adicionar'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('guest Caio 2500'));

    await tester.tap(find.byKey(const ValueKey('link-g-elis')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('link-email')),
      'elis@x.com',
    );
    await tester.tap(find.text('Vincular'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('link g-elis elis@x.com member'));
  });

  testWidgets('sem login sugere as Pessoas de Outras despesas fora do grupo', (
    tester,
  ) async {
    final (api, _) = await pumpGroup(
      tester,
      _group(
        const [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
          ShareMember(userId: 'g-elis', name: 'Elis', guest: true),
        ],
        const {ana: 6000, 'g-elis': 4000},
      ),
      people: const [
        Person(id: 'p1', name: 'Elis'),
        Person(id: 'p2', name: 'Elida'),
        Person(id: 'p3', name: 'Ivo', isMe: true),
      ],
    );
    await tester.tap(find.widgetWithText(TextButton, 'Sem login'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('guest-suggest-Elis')), findsNothing);
    expect(find.byKey(const ValueKey('guest-suggest-Ivo')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('guest-suggest-Elida')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('guest-pct')), '20');
    await tester.tap(find.text('Adicionar'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('guest Elida 2000'));
  });

  testWidgets('convidado vê o aviso e aceita o grupo', (tester) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final api = _Api(
      const SharedState(
        userId: bia,
        invites: [ShareInvite('g9', 'Beraldo Soares', 'Ivo', 'Ivo')],
      ),
    );
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SharedInvitePrompt(
            child: Scaffold(body: SharedInvitesCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Diálogo ao abrir o app.
    expect(find.text('Convite: Beraldo Soares'), findsOneWidget);
    await tester.tap(find.text('Agora não'));
    await tester.pumpAndSettle();
    // O aviso continua na tela até responder.
    expect(find.textContaining('convidou você'), findsOneWidget);
    await tester.tap(find.text('Aceitar'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('accept g9'));
    expect(find.textContaining('convidou você'), findsNothing);
  });
}
