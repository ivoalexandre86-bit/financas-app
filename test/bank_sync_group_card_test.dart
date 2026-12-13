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

import 'bank_sync_test.dart' show FakeBank;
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

  ProviderTransaction bank(
    String id,
    int day,
    int cents,
    String desc, {
    bool pending = false,
    bool deleted = false,
  }) => ProviderTransaction(
    externalId: 'pluggy:$id',
    date: DateTime(2026, 11, day),
    signedAmount: Money(-cents),
    description: desc,
    pending: pending,
    deleted: deleted,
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
          cards: const [
            ShareCard(id: 'sc0', ownerId: 'titular', name: 'Casa'),
            ShareCard(id: 'sc1', ownerId: 'dependente', name: 'Casa adicional'),
            ShareCard(id: 'sc2', ownerId: 'conjuge', name: 'Cartão próprio'),
          ],
          expenses: [
            exp('dep', 'dependente', card: 'sc1'),
            exp('proprio', 'conjuge', card: 'sc2'),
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
    // Sem escolha: todos os cartões dos outros contam como adicionais.
    expect(
      fc.groupPurchasesFor(conn, s).map((g) => g.expenseId),
      unorderedEquals(['dep', 'proprio']),
    );
    expect(
      fc.dependentCardOptions('card_casa', s).map((k) => k.id),
      unorderedEquals(['sc1', 'sc2']),
    );
    // O cartão próprio do cônjuge não é adicional do meu (a escolha parte
    // das compartilhadas já recebidas).
    await fc.applyShared(s);
    await fc.setDependentShareCard('card_casa', 'sc2', false);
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

  ExternalTransaction extOf(BankSyncResult r, String id) =>
      r.externals.lastWhere((e) => e.externalId == 'pluggy:$id');

  test('previsto no grupo confirmado com outro ID continua no grupo', () {
    final first = plan(
      [bank('p1', 10, 4500, 'PADARIA', pending: true)],
      group: [dependent('e1', 10, 4500)],
    );
    expect(extOf(first, 'p1').status, ExternalTxStatus.inGroup);

    // Remoção do previsto e confirmação chegam juntas.
    final both = plan(
      [
        bank('p1', 10, 4500, 'PADARIA', pending: true, deleted: true),
        bank('c1', 10, 4500, 'PADARIA'),
      ],
      existing: first.externals,
      group: [dependent('e1', 10, 4500)],
    );
    expect(both.transactions, isEmpty);
    expect(extOf(both, 'c1').status, ExternalTxStatus.inGroup);
    expect(extOf(both, 'p1').status, ExternalTxStatus.removed);

    // Confirmação chega antes da remoção do previsto.
    final early = plan(
      [bank('c1', 10, 4500, 'PADARIA')],
      existing: first.externals,
      group: [dependent('e1', 10, 4500)],
    );
    expect(early.transactions, isEmpty);
    expect(extOf(early, 'c1').status, ExternalTxStatus.inGroup);
    expect(extOf(early, 'p1').status, ExternalTxStatus.superseded);
  });

  GroupCardReconcileResult reconcile(
    List<ExternalTransaction> externals,
    List<FinTransaction> transactions,
    List<GroupPurchase> group, {
    OpenFinanceConnection? connection,
  }) => GroupCardReconcile.plan(
    connections: [connection ?? conn],
    externals: externals,
    transactions: transactions,
    purchasesFor: (_) => group,
    categoryFor: (_, _) => null,
  );

  test('compra lançada no grupo depois do banco sai do orçamento', () {
    // O banco chegou primeiro: virou lançamento no cartão.
    final r = plan([bank('dep', 11, 12000, 'MERCADO')]);
    expect(r.imported, 1);

    // O dependente lança no grupo: o lançamento do banco sai.
    final g = reconcile(r.externals, r.transactions, [
      dependent('e1', 10, 12000),
    ]);
    expect(g.claimed, 1);
    expect(g.deletedTransactionIds, [r.transactions.single.id]);
    expect(g.externals.single.status, ExternalTxStatus.inGroup);
    expect(g.externals.single.matchedTransactionId, 'sh_pr_e1');

    // Rodar de novo não muda nada.
    expect(
      reconcile(g.externals, const [], [dependent('e1', 10, 12000)]).isEmpty,
      isTrue,
    );

    // A compra sai do grupo: o item volta ao orçamento.
    final back = reconcile(g.externals, const [], const []);
    expect(back.released, 1);
    expect(back.transactions.single.id, r.transactions.single.id);
    expect(back.transactions.single.amount, Money(12000));
    expect(back.externals.single.status, ExternalTxStatus.imported);

    // Sem "lançar sozinho", volta para revisar.
    final manual = reconcile(
      g.externals,
      const [],
      const [],
      connection: conn.copyWith(autoImport: false),
    );
    expect(manual.transactions, isEmpty);
    expect(manual.externals.single.status, ExternalTxStatus.pending);
  });

  test('compra minha já enviada ao grupo não é tomada pelo dependente', () {
    final r = plan([bank('minha', 11, 10000, 'POSTO')]);
    final t = r.transactions.single;
    final g = GroupCardReconcile.plan(
      connections: [conn],
      externals: r.externals,
      transactions: r.transactions,
      purchasesFor: (_) => [dependent('e1', 12, 10000)],
      categoryFor: (_, _) => null,
      protectedTxIds: {t.id},
    );
    expect(g.isEmpty, isTrue);
  });

  test('item à espera de revisão também reconhece a compra do grupo', () {
    final manual = conn.copyWith(autoImport: false);
    final r = BankSync.plan(
      connection: manual,
      fetched: [bank('dep', 11, 7000, 'FARMACIA')],
      existing: const [],
      candidates: const [],
      categoryFor: (_, _) => null,
    );
    expect(r.externals.single.status, ExternalTxStatus.pending);
    final g = reconcile(r.externals, const [], [
      dependent('e1', 10, 7000),
    ], connection: manual);
    expect(g.claimed, 1);
    expect(g.externals.single.status, ExternalTxStatus.inGroup);
    expect(g.deletedTransactionIds, isEmpty);
  });
  test('lançamento conciliado ou feito à mão não sai', () {
    final mine = FinTransaction(
      id: 'tx_minha',
      type: TransactionType.expense,
      amount: Money(12000),
      description: 'Mercado',
      categoryId: 'cat_other_expense',
      date: d,
      cardId: 'card_casa',
    );
    final r = plan([bank('x', 10, 12000, 'MERCADO')], candidates: [mine]);
    expect(r.matched, 1);
    final g = reconcile(
      r.externals,
      [...r.transactions],
      [dependent('e1', 10, 12000)],
    );
    expect(g.isEmpty, isTrue);
  });

  test('banco lido antes do grupo: o grupo corrige ao chegar', () async {
    final repo = MemoryRepo();
    final bankApi = FakeBank();
    final fc = FinanceController(
      repo,
      openFinance: bankApi,
      autoSyncOnLoad: false,
    );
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
      WriteOp.put(Coll.openFinanceConnections, conn.id, conn.toJson()),
    ]);
    await fc.load();
    await fc.saveSharedGroupCard('g1', 'card_casa');
    bankApi.put('dep', d, -12000, 'MERCADO');
    await fc.syncConnection(fc.connections.single);
    bool fromBank() => fc.data.transactions.any((t) => t.externalId != null);
    expect(fromBank(), isTrue, reason: 'sem o grupo, entra como lançamento');

    SharedState stateWith(List<SharedExpense> expenses) => SharedState(
      userId: 'titular',
      groups: [
        ShareGroup(
          id: 'g1',
          name: 'Casa',
          ownerId: 'titular',
          cards: const [
            ShareCard(id: 'sc1', ownerId: 'dependente', name: 'Adicional'),
          ],
          expenses: expenses,
        ),
      ],
    );
    final dep = SharedExpense(
      id: 'e1',
      groupId: 'g1',
      ownerId: 'dependente',
      categoryName: 'Mercado',
      description: 'Mercado',
      total: 12000,
      date: d,
      groupCardId: 'sc1',
    );
    await fc.applyShared(stateWith([dep]));
    expect(fromBank(), isFalse);
    expect(fc.externalTransactions.single.status, ExternalTxStatus.inGroup);

    // Sincronizar de novo não traz de volta.
    await fc.syncConnection(fc.connections.single);
    expect(fromBank(), isFalse);

    // O dependente exclui a compra do grupo: volta ao orçamento.
    await fc.applyShared(stateWith(const []));
    expect(fromBank(), isTrue);
    expect(fc.externalTransactions.single.status, ExternalTxStatus.imported);
  });
}
