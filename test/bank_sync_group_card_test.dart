// Cartão do grupo ligado ao Open Finance da titular: o banco traz todas as
// compras do cartão, inclusive as dos dependentes, que já entram no grupo
// pelo app de cada um. Essas não podem virar lançamento de novo.
// Dados fictícios.

import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/finance_repository.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/enums.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/domain/open_finance/bank_sync.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  final d = DateTime(2026, 11, 10);
  final conn = OpenFinanceConnection(
    id: 'ofc_casa',
    providerId: 'pluggy',
    institutionName: 'Banco Fictício · Cartão',
    consentStatus: ConsentStatus.active,
    linkedCardId: 'card_casa',
    autoImport: true,
  );

  ProviderTransaction bank(String id, int day, int cents, String desc) =>
      ProviderTransaction(
        externalId: 'pluggy:$id',
        date: DateTime(2026, 11, day),
        signedAmount: Money(-cents),
        description: desc,
      );

  GroupPurchase dependent(String id, int day, int cents) => GroupPurchase(
    expenseId: id,
    budgetTxId: 'sh_pr_$id',
    groupName: 'Casa',
    total: Money(cents),
    date: DateTime(2026, 11, day),
    description: 'Compra do dependente',
  );

  BankSyncResult plan(
    List<ProviderTransaction> fetched, {
    List<ExternalTransaction> existing = const [],
    List<FinTransaction> candidates = const [],
    List<GroupPurchase> group = const [],
  }) => BankSync.plan(
    connection: conn,
    fetched: fetched,
    existing: existing,
    candidates: candidates,
    categoryFor: (_, _) => null,
    groupPurchases: group,
  );

  test('compra do dependente já no grupo não vira lançamento', () {
    final r = plan(
      [bank('dep', 11, 12000, 'MERCADO'), bank('tit', 12, 5000, 'FARMACIA')],
      group: [dependent('e1', 10, 12000)],
    );
    expect(r.inGroup, 1);
    expect(r.imported, 1);
    expect(r.transactions.map((t) => t.description), ['FARMACIA']);
    final ext = r.externals.firstWhere((e) => e.externalId == 'pluggy:dep');
    expect(ext.status, ExternalTxStatus.inGroup);
    expect(ext.matchedTransactionId, 'sh_pr_e1');

    // Ler de novo não muda nada nem duplica.
    final again = plan(
      [bank('dep', 11, 12000, 'MERCADO'), bank('tit', 12, 5000, 'FARMACIA')],
      existing: r.externals,
      candidates: r.transactions,
      group: [dependent('e1', 10, 12000)],
    );
    expect(again.isEmpty, isTrue);
  });

  test('cada compra do grupo cobre um item do banco só', () {
    final r = plan(
      [bank('a', 10, 3000, 'PADARIA'), bank('b', 10, 3000, 'PADARIA')],
      group: [dependent('e1', 10, 3000)],
    );
    expect(r.inGroup, 1);
    expect(r.imported, 1);
    expect(r.transactions, hasLength(1));

    // Numa leitura seguinte, a compra do grupo já usada não cobre outra.
    final later = plan(
      [bank('c', 11, 3000, 'PADARIA')],
      existing: r.externals,
      candidates: r.transactions,
      group: [dependent('e1', 10, 3000)],
    );
    expect(later.inGroup, 0);
    expect(later.imported, 1);
  });

  test('lançamento da própria titular no cartão concilia primeiro', () {
    final mine = FinTransaction(
      id: 'tx_minha',
      type: TransactionType.expense,
      amount: Money(12000),
      description: 'Mercado',
      categoryId: 'cat_other_expense',
      date: d,
      cardId: 'card_casa',
    );
    final r = plan(
      [bank('x', 10, 12000, 'MERCADO')],
      candidates: [mine],
      group: [dependent('e1', 10, 12000)],
    );
    expect(r.matched, 1);
    expect(r.inGroup, 0);
  });

  test('valor ou data diferentes não são a compra do grupo', () {
    final r = plan(
      [bank('x', 10, 12001, 'MERCADO'), bank('y', 20, 12000, 'MERCADO')],
      group: [dependent('e1', 10, 12000)],
    );
    expect(r.inGroup, 0);
    expect(r.imported, 2);
  });

  test('só as compras de outros participantes no cartão do grupo', () async {
    final repo = MemoryRepo();
    final fc = FinanceController(repo, autoSyncOnLoad: false);
    addTearDown(fc.dispose);
    await repo.write([
      WriteOp.put(
        Coll.cards,
        'card_casa',
        CreditCard(
          id: 'card_casa',
          name: 'Casa',
          closingDay: 28,
          dueDay: 3,
        ).toJson(),
      ),
    ]);
    await fc.load();
    await fc.saveSharedGroupCard('g1', 'card_casa');

    SharedExpense exp(String id, String owner, {String? card}) => SharedExpense(
      id: id,
      groupId: 'g1',
      ownerId: owner,
      categoryName: 'Mercado',
      description: 'Compra $id',
      total: 9000,
      date: d,
      groupCardId: card,
    );
    final s = SharedState(
      userId: 'titular',
      groups: [
        ShareGroup(
          id: 'g1',
          name: 'Casa',
          ownerId: 'titular',
          expenses: [
            exp('dep', 'dependente', card: 'sc1'),
            exp('minha', 'titular', card: 'sc1'),
            exp('avulsa', 'dependente'),
          ],
        ),
        ShareGroup(
          id: 'g2',
          name: 'Viagem',
          ownerId: 'outro',
          expenses: [
            SharedExpense(
              id: 'viagem',
              groupId: 'g2',
              ownerId: 'outro',
              categoryName: 'Viagem',
              description: 'Hotel',
              total: 9000,
              date: d,
              groupCardId: 'sc9',
            ),
          ],
        ),
      ],
    );
    final got = fc.groupPurchasesFor(conn, s);
    expect(got.map((g) => g.expenseId), ['dep']);
    expect(got.single.budgetTxId, 'sh_pr_dep');
    expect(
      fc.groupPurchasesFor(
        OpenFinanceConnection(
          id: 'ofc_conta',
          providerId: 'pluggy',
          institutionName: 'Conta',
          linkedAccountId: 'acc',
        ),
        s,
      ),
      isEmpty,
    );
  });
}
