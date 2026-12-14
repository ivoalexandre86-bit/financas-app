// Conta do casal no servidor: aparece no orçamento dos dois (conta virtual
// sha_), as gravações dela vão para o servidor, transferências deixam um
// espelho lá, e a Projeção mostra o saldo do titular ou do casal.
// Dados fictícios.

import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/cloud/shared_api.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/joint_accounts.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/accounts/accounts_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

class _Writer implements JointWriter {
  final calls = <String>[];
  final bodies = <Map<String, Object?>>[];
  var next = 0;

  @override
  Future<String> addJointEntry(String accountId, Map<String, Object?> body) {
    calls.add('add:$accountId');
    bodies.add(body);
    return Future.value('e${next++}');
  }

  @override
  Future<void> updateJointEntry(String entryId, Map<String, Object?> body) {
    calls.add('update:$entryId');
    bodies.add(body);
    return Future.value();
  }

  @override
  Future<void> deleteJointEntry(String entryId) {
    calls.add('delete:$entryId');
    return Future.value();
  }

  @override
  Future<void> updateJointAccount(
    String accountId, {
    String? name,
    int? initialBalance,
    int? color,
    bool? archived,
  }) {
    calls.add('account:$accountId:$name:$initialBalance:$archived');
    return Future.value();
  }

  @override
  Future<void> refreshJoint() => Future.value();
}

JointAccount casa({List<JointEntry> entries = const []}) => JointAccount(
  id: 'j1',
  ownerId: 'me',
  ownerName: 'Ana',
  name: 'Casa',
  initialBalance: 100000,
  role: 'owner',
  members: const [
    JointMember(userId: 'me', name: 'Ana', role: 'owner'),
    JointMember(userId: 'p', name: 'Bia'),
  ],
  entries: entries,
);

JointEntry entry(
  String id,
  int cents, {
  bool income = false,
  String author = 'p',
  String? sourceKey,
}) => JointEntry(
  id: id,
  authorId: author,
  authorName: author == 'me' ? 'Ana' : 'Bia',
  income: income,
  amount: cents,
  date: DateTime(2026, 12, 2),
  description: 'Mercado $id',
  sourceKey: sourceKey,
);

SharedState stateWith(JointAccount a) =>
    SharedState(userId: 'me', accounts: [a]);

void main() {
  group('sobreposição', () {
    test('conta e lançamentos do casal entram em memória', () {
      final d = FinanceData(
        accounts: [Account(id: 'eu', name: 'Minha')],
      );
      final s = stateWith(
        casa(entries: [entry('a', 3000), entry('b', 500, income: true)]),
      );
      final out = JointOverlay.apply(d, s);
      final acc = out.accounts.singleWhere((a) => a.id == 'sha_j1');
      expect(acc.joint, isTrue);
      expect(acc.initialBalance, const Money(100000));
      final txs = out.transactions.where((t) => t.accountId == 'sha_j1');
      expect(txs.map((t) => t.id), ['sha_tx_a', 'sha_tx_b']);
      expect(txs.first.notes, 'Lançado por Bia');
      // Aplicar de novo não duplica.
      expect(JointOverlay.apply(out, s).transactions.length, 2);
      // Sem contas do casal, some.
      expect(
        JointOverlay.apply(out, const SharedState(userId: 'me')).accounts,
        hasLength(1),
      );
    });

    test('meu espelho de transferência não conta em dobro', () {
      final transfer = FinTransaction(
        id: 'tx_t',
        type: TransactionType.transfer,
        amount: const Money(20000),
        description: 'Para a casa',
        date: DateTime(2026, 12, 1),
        accountId: 'eu',
        destinationAccountId: 'sha_j1',
      );
      final d = FinanceData(
        accounts: [Account(id: 'eu', name: 'Minha')],
        transactions: [transfer],
      );
      final s = stateWith(
        casa(
          entries: [
            entry('m', 20000, income: true, author: 'me', sourceKey: 'tx:tx_t'),
          ],
        ),
      );
      final out = JointOverlay.apply(d, s);
      expect(out.transactions.where((t) => JointOverlay.isTx(t.id)), isEmpty);
      // Para a parceira (outro usuário), o espelho aparece.
      final dela = JointOverlay.apply(
        FinanceData(),
        SharedState(
          userId: 'p',
          accounts: [casa(entries: s.accounts.single.entries)],
        ),
      );
      expect(dela.transactions.single.id, 'sha_tx_m');
    });
  });

  group('gravações', () {
    late FinanceController fc;
    late _Writer w;

    setUp(() async {
      fc = FinanceController(MemoryRepo());
      await fc.load();
      await fc.saveAccount(
        Account(id: 'eu', name: 'Minha', initialBalance: const Money(50000)),
      );
      w = _Writer();
      fc.jointWriter = w;
      await fc.applyShared(stateWith(casa(entries: [entry('a', 3000)])));
    });

    test('saldo da conta do casal vem do servidor', () {
      expect(fc.serverJointAccounts.single.id, 'sha_j1');
      expect(fc.engine.accountBalance('sha_j1'), const Money(97000));
      expect(fc.jointBalance, const Money(97000));
    });

    test('lançamento novo na conta do casal vai só para o servidor', () async {
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx_new',
          type: TransactionType.expense,
          amount: const Money(4500),
          description: 'Farmácia',
          date: DateTime(2026, 12, 3),
          accountId: 'sha_j1',
        ),
      );
      expect(w.calls, ['add:j1']);
      expect(w.bodies.single['type'], 'expense');
      expect(w.bodies.single['amount'], 4500);
      expect(w.bodies.single['sourceKey'], 'new:tx_new');
      expect(
        (await fc.repo.load()).transactions.any((t) => t.id == 'tx_new'),
        isFalse,
      );
    });

    test('editar, dar baixa e excluir lançamento do casal', () async {
      final t = fc.data.transactions.singleWhere((t) => t.id == 'sha_tx_a');
      await fc.saveTransaction(t.copyWith(amount: const Money(3500)));
      expect(w.calls.last, 'update:a');
      expect(w.bodies.last['amount'], 3500);
      await fc.saveInline(t.copyWith(status: TransactionStatus.pending));
      expect(w.calls.last, 'update:a');
      expect(w.bodies.last['status'], 'pending');
      await fc.deleteTransaction(t);
      expect(w.calls.last, 'delete:a');
    });

    test('tirar da conta do casal volta a ser meu', () async {
      final t = fc.data.transactions.singleWhere((t) => t.id == 'sha_tx_a');
      await fc.saveTransaction(t.copyWith(accountId: 'eu'));
      expect(w.calls, ['delete:a']);
      final mine = (await fc.repo.load()).transactions.single;
      expect(mine.accountId, 'eu');
      expect(mine.id.startsWith('tx_'), isTrue);
    });

    test('transferência para a conta do casal deixa espelho lá', () async {
      await fc.saveTransaction(
        FinTransaction(
          id: 'tx_t',
          type: TransactionType.transfer,
          amount: const Money(20000),
          description: 'Para a casa',
          date: DateTime(2026, 12, 1),
          accountId: 'eu',
          destinationAccountId: 'sha_j1',
        ),
      );
      expect(w.calls, ['add:j1']);
      expect(w.bodies.single['type'], 'income');
      expect(w.bodies.single['sourceKey'], 'tx:tx_t');
      expect((await fc.repo.load()).transactions.single.id, 'tx_t');
      // O servidor devolve o espelho: o saldo do casal não dobra.
      await fc.applyShared(
        stateWith(
          casa(
            entries: [
              entry('a', 3000),
              entry(
                'm',
                20000,
                income: true,
                author: 'me',
                sourceKey: 'tx:tx_t',
              ),
            ],
          ),
        ),
      );
      expect(fc.engine.accountBalance('sha_j1'), const Money(117000));
      expect(fc.engine.accountBalance('eu'), const Money(30000));
      // Excluir a transferência apaga o espelho.
      await fc.deleteTransaction(
        fc.data.transactions.singleWhere((t) => t.id == 'tx_t'),
      );
      expect(w.calls.last, 'delete:m');
    });

    test('cancelar tira da conta do casal; categoria não é apagada', () async {
      final t = fc.data.transactions.singleWhere((t) => t.id == 'sha_tx_a');
      await fc.saveInline(t.copyWith(status: TransactionStatus.pending));
      expect(w.bodies.last.containsKey('category'), isFalse);
      await fc.setStatusInline(t, TransactionStatus.cancelled);
      expect(w.calls.last, 'delete:a');
    });

    test('recorrência e parcelas não usam a conta do casal', () async {
      await expectLater(
        fc.createRule(
          RecurringRule(
            id: 'r1',
            type: TransactionType.expense,
            amount: const Money(200000),
            description: 'Aluguel',
            frequency: RecurrenceFrequency.monthly,
            startDate: DateTime(2026, 12, 5),
            accountId: 'sha_j1',
          ),
        ),
        throwsArgumentError,
      );
      await expectLater(
        fc.saveTransaction(
          FinTransaction(
            id: 'tx_occ',
            type: TransactionType.expense,
            amount: const Money(200000),
            description: 'Aluguel',
            date: DateTime(2026, 12, 5),
            accountId: 'sha_j1',
            recurringId: 'r0',
            occurrenceDate: DateTime(2026, 12, 5),
          ),
        ),
        throwsArgumentError,
      );
      expect(w.calls, isEmpty);
      expect((await fc.repo.load()).recurringRules, isEmpty);
    });
    test('editar a conta do casal vai para o servidor', () async {
      final a = fc.data.accounts.singleWhere((a) => a.id == 'sha_j1');
      await fc.saveAccount(a.copyWith(name: 'Nossa casa'));
      expect(w.calls.single, 'account:j1:Nossa casa:100000:false');
    });
  });

  test('visão de saldo restringe as contas da projeção', () {
    const f = ProjectionFilter.none;
    final mine = BalanceView.mine.applyTo(
      f,
      personal: {'eu'},
      joint: {'sha_j1'},
      cards: {'c1'},
    );
    expect(mine.accountIds, {'eu'});
    expect(mine.cardIds, {'c1'});
    final couple = BalanceView.couple.applyTo(
      f,
      personal: {'eu'},
      joint: {'sha_j1'},
      cards: {'c1'},
    );
    expect(couple.accountIds, {'sha_j1'});
    expect(couple.cardIds, isEmpty);
    expect(BalanceView.all.applyTo(f, personal: {}, joint: {}, cards: {}), f);
    // Filtro do usuário só com contas do titular + visão do casal: nada.
    final none = BalanceView.couple.applyTo(
      const ProjectionFilter(accountIds: {'eu'}),
      personal: {'eu'},
      joint: {'sha_j1'},
      cards: const {},
    );
    expect(none.hasLocationFilter, isTrue);
    expect(none.accountIds.contains('eu'), isFalse);
  });

  testWidgets('criar conta do casal já convida a pessoa', (tester) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final api = _Api();
    final sc = SharedController(api, fc);
    addTearDown(sc.dispose);
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const AccountFormScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('acc-partner-email')), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nome da conta'),
      'Casa',
    );
    await tester.tap(find.byKey(const ValueKey('acc-joint')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('acc-partner-email')),
      'Bia@Exemplo.com ',
    );
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(api.created, ['Casa|0|bia@exemplo.com']);
    // Nada é gravado como conta local.
    expect(fc.data.accounts, isEmpty);
  });
}

class _Api implements SharedApi {
  final created = <String>[];

  @override
  Future<SharedState> state() async => const SharedState(userId: 'me');

  @override
  Future<({String id, String? partnerName})> createJointAccount(
    String name,
    int initialBalance, {
    int? color,
    String? partnerEmail,
  }) async {
    created.add('$name|$initialBalance|$partnerEmail');
    return (id: 'j1', partnerName: 'Bia');
  }

  @override
  dynamic noSuchMethod(Invocation i) => Future.value();
}
