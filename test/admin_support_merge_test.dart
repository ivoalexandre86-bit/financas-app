// Suporte do administrador (dados do usuário, só leitura) e junção de
// grupos: o app segue o grupo de destino nas próprias referências.

import 'package:financas_app/data/cloud/support_api.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/admin/user_support_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

class _Support implements SupportApi {
  final calls = <String>[];
  @override
  Future<Map<String, Object?>> overview(String userId) async {
    calls.add('overview $userId');
    return {
      'user': {'id': userId, 'name': 'Elis'},
      'cards': [
        {'id': 'c1', 'name': 'Infinity', 'bank': 'Santander', 'active': true},
      ],
      'accounts': <Object>[],
      'usage': [
        {'cardId': 'c1', 'transactions': 12, 'fromBank': 0},
      ],
      'groups': [
        {
          'id': 'g1',
          'name': 'Casa',
          'archived': false,
          'createdAt': '2026-10-11T20:54:25Z',
          'expenses': 52,
          'members': [
            {'name': 'Elis', 'role': 'manager'},
            {'name': 'Ivo', 'role': 'owner'},
          ],
          'cards': <Object>[],
        },
      ],
      'openFinance': <Object>[],
    };
  }

  @override
  Future<Map<String, Object?>> duplicates(String userId) async {
    calls.add('duplicates $userId');
    return {
      'days': 3,
      'transactions': [
        {
          'a': {'id': 't1', 'description': 'Queijo', 'date': '2026-12-09'},
          'b': {'id': 't2', 'description': 'Queijo', 'date': '2026-12-10'},
          'amount': 3079,
          'type': 'expense',
          'source': 'c1',
        },
      ],
      'shared': [
        {
          'description': 'Celesc',
          'total': 40200,
          'a': {
            'id': 'e1',
            'date': '2026-12-03',
            'groupId': 'g1',
            'group': 'Casa',
          },
          'b': {
            'id': 'e2',
            'date': '2026-12-05',
            'groupId': 'g2',
            'group': 'Casa',
          },
        },
      ],
    };
  }
}

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  testWidgets('suporte mostra duplicadas, cartões, grupos e Open Finance', (
    tester,
  ) async {
    final api = _Support();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: UserSupportScreen(userId: 'u-elis', userName: 'Elis', api: api),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.calls, ['overview u-elis', 'duplicates u-elis']);
    expect(find.text('Somente leitura'), findsOneWidget);
    expect(find.byKey(const ValueKey('support-dup-tx-t1')), findsOneWidget);
    expect(find.textContaining('Queijo'), findsOneWidget);
    expect(find.textContaining('(grupos diferentes)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('support-no-of')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Infinity · Santander'), findsOneWidget);
    expect(find.textContaining('12 lançamento(s)'), findsOneWidget);
    expect(find.textContaining('Elis, Ivo'), findsOneWidget);
  });

  test(
    'grupo juntado: cartões do grupo e WhatsApp passam para o destino',
    () async {
      final fc = FinanceController(MemoryRepo());
      await fc.load();
      await fc.saveAccount(Account(id: 'acc', name: 'Conta'));
      await fc.saveCard(
        CreditCard(
          id: 'casa',
          name: 'Cartão casa',
          closingDay: 5,
          dueDay: 12,
          paymentAccountId: 'acc',
          whatsappCategories: const [
            CardWhatsCategory(
              categoryId: 'mercado',
              groupId: 'old',
              shareCategoryId: 'cat-old',
            ),
          ],
        ),
      );
      await fc.linkSharedGroupCard('old', 'casa', true);
      expect(fc.sharedGroupCardIds('old'), ['casa']);
      final since = fc.sharedGroupCardSinceOf('old', 'casa');

      const me = 'u-ivo';
      final api = FakeSharedApi(
        SharedState(
          userId: me,
          groups: [
            const ShareGroup(
              id: 'old',
              name: 'Casa',
              ownerId: me,
              archived: true,
              mergedInto: 'new',
              mergedCategories: {'cat-old': 'cat-new'},
            ),
            const ShareGroup(id: 'new', name: 'Casa', ownerId: me),
          ],
        ),
      );
      final sc = SharedController(api, fc);
      await sc.refresh();
      // Espera a reconciliação depois da carga.
      for (var i = 0; i < 20 && fc.refersToSharedGroup('old'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(fc.refersToSharedGroup('old'), isFalse);
      expect(fc.sharedGroupCardIds('new'), ['casa']);
      expect(fc.sharedGroupCardSinceOf('new', 'casa'), since);
      final w = fc.data.cards.single.whatsappCategories.single;
      expect(w.groupId, 'new');
      expect(w.shareCategoryId, 'cat-new');
      sc.dispose();
    },
  );

  test('estado do servidor traz o destino da junção', () {
    final g = ShareGroup.fromJson({
      'id': 'old',
      'name': 'Casa',
      'ownerId': 'u',
      'archived': true,
      'mergedInto': 'new',
      'mergeMap': {
        'categories': {'a': 'b'},
      },
    });
    expect(g.mergedInto, 'new');
    expect(g.mergedCategories, {'a': 'b'});
  });
}
