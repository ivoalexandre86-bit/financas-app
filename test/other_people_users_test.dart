import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/data/cloud/account_api.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/ui/screens/simulations/other_entries.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'account_members_test.dart' show FakeAccountApi;

void main() {
  test('Person guarda o vínculo com o usuário do sistema', () {
    const p = Person(id: 'a', name: 'Ana', userId: 'u1', email: 'ana@x.com');
    final j = p.toJson();
    expect(j['userId'], 'u1');
    final back = Person.fromJson(j);
    expect(back.isUser, isTrue);
    expect(back.email, 'ana@x.com');
    expect(back.copyWith(name: 'Ana B').userId, 'u1');
    final unlinked = back.linkedTo(null);
    expect(unlinked.isUser, isFalse);
    expect(unlinked.toJson().containsKey('userId'), isFalse);
    expect(
      const Person(id: 'b', name: 'B').toJson().containsKey('email'),
      isFalse,
    );
  });

  Future<void> open(
    WidgetTester tester,
    List<Person> people, {
    AccountApi? api,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              await showDialog<List<Person>>(
                context: context,
                builder: (_) => PersonsDialog(
                  people: people,
                  api: api,
                  me: const AppUser(id: 'ivo', name: 'Ivo', email: 'ivo@x.com'),
                ),
              );
            },
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('adiciona usuário do sistema e vincula pessoa existente', (
    tester,
  ) async {
    final api = FakeAccountApi()
      ..known.add(const KnownPerson('m', 'Maria', 'maria@x.com'))
      ..members.add(
        const AccountMember(
          id: 'x1',
          userId: 'ana',
          name: 'Ana',
          email: 'ana@x.com',
          status: 'active',
        ),
      );
    List<Person>? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              saved = await showDialog<List<Person>>(
                context: context,
                builder: (_) => PersonsDialog(
                  people: const [Person(id: 'p1', name: 'Tio')],
                  api: api,
                  me: const AppUser(id: 'ivo', name: 'Ivo', email: 'ivo@x.com'),
                ),
              );
            },
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    // Adicionar usuário: lista eu, a pessoa da conta e o conhecido.
    await tester.tap(find.byKey(const ValueKey('oe-person-add-user')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('person-ivo@x.com')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-ana@x.com')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-maria@x.com')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('person-ivo@x.com')));
    await tester.pumpAndSettle();
    expect(
      find.text('Usuário do sistema: ivo@x.com', findRichText: true),
      findsOneWidget,
    );

    // Vincula o "Tio" à Ana; o Ivo, já usado, não aparece de novo.
    await tester.tap(find.byKey(const ValueKey('oe-person-link-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('person-ivo@x.com')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('person-ana@x.com')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('oe-people-save')));
    await tester.pumpAndSettle();
    expect(saved, hasLength(2));
    expect(saved![0].name, 'Tio');
    expect(saved![0].userId, 'ana');
    expect(saved![0].isMe, isFalse);
    expect(saved![1].name, 'Ivo');
    expect(saved![1].userId, 'ivo');
    expect(saved![1].isMe, isTrue, reason: 'vincular a si mesmo marca Sou eu');
  });

  testWidgets('desvincular e sem nuvem não mostra a opção', (tester) async {
    await open(tester, const [
      Person(id: 'p1', name: 'Ana', userId: 'ana', email: 'ana@x.com'),
    ]);
    expect(find.byKey(const ValueKey('oe-person-add-user')), findsNothing);
    expect(
      find.text('Usuário do sistema: ana@x.com', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('oe-person-unlink-0')));
    await tester.pumpAndSettle();
    expect(
      find.text('Usuário do sistema: ana@x.com', findRichText: true),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('oe-person-link-0')), findsNothing);
  });
}
