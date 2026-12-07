import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/shared_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/shared/invoice_split.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

ShareGroup _group({
  List<SharedExpense> expenses = const [],
  List<ShareRecurrence> recurrences = const [],
}) => ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: ana,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
    ShareMember(userId: bia, name: 'Bia'),
  ],
  categories: const [
    ShareCategory(
      id: 'c-casa',
      name: 'Casa',
      percentages: {ana: 5000, bia: 5000},
    ),
  ],
  recurrences: recurrences,
  expenses: expenses,
);

SharedExpense _mercado() => SharedExpense(
  id: 'e1',
  groupId: 'g1',
  ownerId: ana,
  categoryId: 'c-casa',
  categoryName: 'Casa',
  description: 'Mercado',
  total: 40000,
  date: DateTime(2026, 10, 10),
  dueDate: DateTime(2026, 10, 10),
  source: 'account',
  sourceKey: 'tx-mercado',
  allocations: const [
    ShareAllocation(ana, 5000, 20000),
    ShareAllocation(bia, 5000, 20000),
  ],
);

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  Future<(FinanceController, SharedController, FakeSharedApi)> setup(
    SharedState s,
  ) async {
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
      ),
    );
    final api = FakeSharedApi(s);
    final sc = SharedController(api, fc);
    await sc.refresh();
    return (fc, sc, api);
  }

  test('cartão do grupo fica salvo e é sugerido nas despesas novas', () async {
    final (fc, sc, _) = await setup(
      SharedState(userId: ana, groups: [_group()]),
    );
    expect(sc.groupCard('g1'), isNull);
    expect(sc.defaultSharingCardId, isNull);
    await sc.setGroupCard('g1', 'casa');
    expect(sc.groupCard('g1')?.name, 'Cartão casa');
    expect(sc.defaultSharingCardId, 'casa');
    final json = fc.data.settings.toJson();
    expect(AppSettings.fromJson(json).sharedGroupCards, {'g1': 'casa'});
    await sc.setGroupCard('g1', null);
    expect(sc.groupCard('g1'), isNull);
    expect(fc.data.settings.toJson().containsKey('sharedGroupCards'), isFalse);
    sc.dispose();
  });

  test(
    'vincular cartão move o mesmo lançamento para a fatura, sem duplicar',
    () async {
      final (fc, sc, api) = await setup(
        SharedState(userId: ana, groups: [_group()]),
      );
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx-mercado',
          type: TransactionType.expense,
          amount: const Money(40000),
          description: 'Mercado',
          date: DateTime(2026, 10, 10),
          accountId: 'acc',
          status: TransactionStatus.completed,
        ),
      );
      api.current = SharedState(
        userId: ana,
        groups: [
          _group(expenses: [_mercado()]),
        ],
      );
      await sc.refresh();
      api.bodies.clear();
      final e = sc.state.expense('e1')!;
      expect(sc.paidWith(e)?.accountId, 'acc');
      expect(sc.canLinkCard(e), isTrue);

      await sc.linkCard(e, 'casa');
      final txs = fc.data.transactions
          .where((t) => t.description == 'Mercado')
          .toList();
      expect(txs, hasLength(1));
      final t = txs.single;
      expect(t.id, 'tx-mercado');
      expect(t.cardId, 'casa');
      expect(t.accountId, isNull);
      expect(t.status, TransactionStatus.pending);
      expect(sc.paidWith(e)?.cardId, 'casa');
      // Entra na fatura (fecha dia 5, vence dia 12 do mês seguinte).
      final up = api.bodies.single;
      expect(up['sourceKey'], 'tx-mercado');
      expect(up['source'], 'card');
      expect(up['dueDate'], '2026-11-12');
      sc.dispose();
    },
  );

  test('grupo com dois cartões: os dois entram, sem trocar o primeiro', () async {
    final (fc, sc, _) = await setup(
      SharedState(userId: ana, groups: [_group()]),
    );
    await fc.saveCard(
      CreditCard(id: 'casa2', name: 'Casa Elida', closingDay: 5, dueDay: 12),
    );
    final today = Dates.today();
    for (final (id, card) in [('tx-1', 'casa'), ('tx-2', 'casa2')]) {
      await fc.saveTransaction(
        FinTransaction(
          id: id,
          type: TransactionType.expense,
          amount: const Money(10000),
          description: id,
          date: today,
          cardId: card,
        ),
      );
    }
    await sc.linkGroupCard('g1', 'casa', true);
    await sc.linkGroupCard('g1', 'casa2', true);
    expect(sc.groupCards('g1').map((c) => c.id), ['casa', 'casa2']);
    // O principal continua (versões antigas e despesas novas usam ele).
    expect(sc.groupCard('g1')?.id, 'casa');
    expect(fc.data.settings.sharedGroupCards, {'g1': 'casa'});
    expect(fc.data.settings.sharedGroupMoreCards, {
      'g1': ['casa2'],
    });
    expect(fc.sharedGroupsOfCard('casa2'), {'g1'});
    final back = AppSettings.fromJson(fc.data.settings.toJson());
    expect(back.sharedGroupMoreCards, {
      'g1': ['casa2'],
    });
    expect(
      sc.groupCardPlan().expenses.map((x) => x.source.sourceKey).toSet(),
      {'tx-1', 'tx-2'},
    );

    // Tirar o principal: o outro vira o principal.
    await sc.linkGroupCard('g1', 'casa', false);
    expect(fc.data.settings.sharedGroupCards, {'g1': 'casa2'});
    expect(fc.data.settings.sharedGroupMoreCards, isEmpty);
    expect(
      sc.groupCardPlan().expenses.map((x) => x.source.sourceKey).toList(),
      ['tx-2'],
    );
    // Trocar pelo menu do grupo deixa só um.
    await sc.linkGroupCard('g1', 'casa', true);
    await sc.setGroupCard('g1', 'casa');
    expect(sc.groupCards('g1').map((c) => c.id), ['casa']);
    sc.dispose();
  });

  test('despesa de outra pessoa não pode ser vinculada', () async {
    final other = SharedExpense.fromJson('g1', {
      ..._mercadoJson(),
      'ownerId': bia,
    });
    final (_, sc, _) = await setup(
      SharedState(
        userId: ana,
        groups: [
          _group(expenses: [other]),
        ],
      ),
    );
    expect(sc.canLinkCard(sc.state.expense('e1')!), isFalse);
    sc.dispose();
  });

  test('recorrência compartilhada: a regra passa para o cartão', () async {
    final (fc, sc, _) = await setup(
      SharedState(userId: ana, groups: [_group()]),
    );
    final rule = RecurringRule(
      id: 'rule-net',
      type: TransactionType.expense,
      amount: const Money(12000),
      description: 'Internet',
      accountId: 'acc',
      frequency: RecurrenceFrequency.monthly,
      startDate: DateTime(2020, 1, 5),
    );
    await fc.createRule(rule);
    final rec = ShareRecurrence(
      id: 'r1',
      ownerId: ana,
      sourceRuleId: 'rule-net',
      categoryId: 'c-casa',
      description: 'Internet',
    );
    final occ = SharedExpense.fromJson('g1', {
      ..._mercadoJson(),
      'description': 'Internet',
      'sourceKey': OwnerReconcile.recurringKey(
        'rule-net',
        DateTime(2026, 12, 5),
      ),
      'recurrenceId': 'r1',
    });
    final api = sc.api as FakeSharedApi;
    api.current = SharedState(
      userId: ana,
      groups: [
        _group(expenses: [occ], recurrences: [rec]),
      ],
    );
    await sc.refresh();
    final e = sc.state.expense('e1')!;
    expect(sc.sourceRuleOf(e)?.id, 'rule-net');
    await sc.linkCard(e, 'casa');
    final now = sc.sourceRuleOf(e)!;
    expect(now.cardId, 'casa');
    expect(now.accountId, isNull);
    sc.dispose();
  });

  test('compras do cartão do grupo entram sozinhas no grupo', () async {
    final (fc, sc, api) = await setup(
      SharedState(userId: ana, groups: [_group()]),
    );
    final today = Dates.today();
    FinTransaction buy(String id, DateTime d, {String? card, String? acc}) =>
        FinTransaction(
          id: id,
          type: TransactionType.expense,
          amount: const Money(10000),
          description: id,
          date: d,
          cardId: card,
          accountId: acc,
        );
    await fc.saveTransaction(buy('tx-hoje', today, card: 'casa'));
    await fc.saveTransaction(
      buy('tx-antiga', DateTime(today.year, today.month - 4, 1), card: 'casa'),
    );
    await fc.saveTransaction(buy('tx-conta', today, acc: 'acc'));
    await fc.createRule(
      RecurringRule(
        id: 'rule-stream',
        type: TransactionType.expense,
        amount: const Money(4000),
        description: 'Streaming',
        cardId: 'casa',
        frequency: RecurrenceFrequency.monthly,
        startDate: DateTime(2026, 1, 3),
      ),
    );
    // Sem cartão no grupo, nada acontece.
    expect(sc.groupCardPlan().isEmpty, isTrue);

    await sc.setGroupCard('g1', 'casa');
    expect(
      fc.data.settings.sharedGroupCardSince['g1'],
      Dates.toIso(DateTime(today.year, today.month)),
    );
    final plan = sc.groupCardPlan();
    expect(plan.expenses.map((x) => x.source.sourceKey), ['tx-hoje']);
    expect(plan.expenses.single.categoryId, 'c-casa');
    expect(plan.expenses.single.source.source, 'card');
    expect(plan.rules.single.rule.id, 'rule-stream');

    api.calls.clear();
    await sc.refresh();
    expect(api.calls, contains('upsert tx-hoje'));
    expect(api.calls, contains('recurrence rule-stream'));
    expect(api.calls.where((c) => c.contains('tx-conta')), isEmpty);
    expect(api.calls.where((c) => c.contains('tx-antiga')), isEmpty);

    // Já no grupo: não manda de novo.
    final e = SharedExpense.fromJson('g1', {
      ..._mercadoJson(),
      'sourceKey': 'tx-hoje',
      'source': 'card',
      'date': Dates.toIso(today),
    });
    api.current = SharedState(
      userId: ana,
      groups: [
        _group(
          expenses: [e],
          recurrences: [
            const ShareRecurrence(
              id: 'r1',
              ownerId: ana,
              sourceRuleId: 'rule-stream',
              categoryId: 'c-casa',
              description: 'Streaming',
            ),
          ],
        ),
      ],
    );
    await sc.refresh();
    expect(sc.groupCardPlan().expenses, isEmpty);
    expect(sc.groupCardPlan().rules, isEmpty);
    // Na fatura: divisão do grupo.
    final (g, shared) = sharedOfPurchase(
      sc,
      fc.data.transactions.firstWhere((t) => t.id == 'tx-hoje'),
    )!;
    expect(splitLabel(g, shared), 'Casa 50/50');

    // Tirou do grupo: não volta.
    api.calls.clear();
    await sc.deleteExpense(sc.state.expense('e1')!);
    expect(fc.data.settings.sharedAutoSkip, contains('tx-hoje'));
    api.current = SharedState(userId: ana, groups: [_group()]);
    await sc.refresh();
    expect(sc.groupCardPlan().expenses.map((x) => x.source.sourceKey), isEmpty);
    sc.dispose();
  });
}

Map<String, Object?> _mercadoJson() => {
  'id': 'e1',
  'groupId': 'g1',
  'ownerId': ana,
  'categoryId': 'c-casa',
  'categoryName': 'Casa',
  'description': 'Mercado',
  'total': 40000,
  'date': '2026-10-10',
  'dueDate': '2026-10-10',
  'source': 'account',
  'sourceKey': 'tx-mercado',
  'allocations': [
    {'userId': ana, 'bp': 5000, 'amount': 20000},
    {'userId': bia, 'bp': 5000, 'amount': 20000},
  ],
};
