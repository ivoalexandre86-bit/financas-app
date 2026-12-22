// Escopo de conta global (seletor no topo, ao lado do mês): filtra as telas
// de leitura por uma conta. Dados fictícios.

import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  late FinanceController fc;

  setUp(() async {
    fc = FinanceController(MemoryRepo());
    await fc.load();
    await fc.saveAccount(
      Account(id: 'eu', name: 'Minha conta', initialBalance: const Money(50000)),
    );
    await fc.saveAccount(
      Account(
        id: 'casal',
        name: 'Conta do casal',
        initialBalance: const Money(30000),
        joint: true,
      ),
    );
    // Receita na minha conta, despesa na conta do casal e uma transferência
    // da minha conta para a do casal — todas concluídas.
    await fc.saveTransaction(
      FinTransaction(
        id: 't1',
        type: TransactionType.income,
        amount: const Money(10000),
        description: 'Salário',
        date: DateTime(2026, 12, 2),
        accountId: 'eu',
        status: TransactionStatus.completed,
      ),
    );
    await fc.saveTransaction(
      FinTransaction(
        id: 't2',
        type: TransactionType.expense,
        amount: const Money(4000),
        description: 'Mercado',
        date: DateTime(2026, 12, 3),
        accountId: 'casal',
        status: TransactionStatus.completed,
      ),
    );
    await fc.saveTransaction(
      FinTransaction(
        id: 't3',
        type: TransactionType.transfer,
        amount: const Money(5000),
        description: 'Aporte',
        date: DateTime(2026, 12, 4),
        accountId: 'eu',
        destinationAccountId: 'casal',
        status: TransactionStatus.completed,
      ),
    );
  });

  test('sem escopo: dados e saldo completos', () {
    expect(fc.hasAccountScope, isFalse);
    expect(fc.viewData.accounts.length, 2);
    // 50000 + 30000 + 10000 − 4000 (a transferência não muda o total).
    expect(fc.viewEngine.currentBalance, const Money(86000));
  });

  test('escopo na conta do casal filtra dados e saldo', () {
    fc.setAccountScope('casal');
    expect(fc.hasAccountScope, isTrue);
    expect(fc.viewData.accounts.single.id, 'casal');
    // Só o que toca a conta do casal: a despesa e a entrada da transferência.
    expect(fc.viewData.transactions.map((t) => t.id).toSet(), {'t2', 't3'});
    // 30000 − 4000 + 5000 = 31000, igual ao saldo da conta no motor completo.
    expect(fc.viewEngine.currentBalance, const Money(31000));
    expect(fc.engine.accountBalance('casal'), const Money(31000));
  });

  test('escopo na minha conta', () {
    fc.setAccountScope('eu');
    expect(fc.viewData.transactions.map((t) => t.id).toSet(), {'t1', 't3'});
    // 50000 + 10000 − 5000 = 55000.
    expect(fc.viewEngine.currentBalance, const Money(55000));
  });

  test('projeção filtrada por conta inclui as transferências dela', () {
    // A tela de Projeção, com escopo numa conta, projeta pelo filtro de conta
    // nativo (accountIds). O motor então conta a transferência no acumulado,
    // e o saldo projetado bate com o saldo real da conta (não o infla).
    final mes = YearMonth(2026, 12);
    final r = fc.engine.projection(
      MonthRange(mes, mes),
      filter: const ProjectionFilter(accountIds: {'eu'}),
    );
    final col = r.columns.single;
    expect(col.transfersNet, const Money(-5000));
    expect(col.accumulated, const Money(55000));
    expect(col.accumulated, fc.engine.accountBalance('eu'));
  });

  test('escopo na conta inclui as faturas dos cartões vinculados a ela', () async {
    // Cartão cuja fatura é paga pela "minha conta" e uma compra nesse cartão.
    await fc.saveCard(
      CreditCard(
        id: 'cartao',
        name: 'Meu cartão',
        closingDay: 10,
        dueDay: 20,
        paymentAccountId: 'eu',
      ),
    );
    await fc.saveTransaction(
      FinTransaction(
        id: 't4',
        type: TransactionType.expense,
        amount: const Money(7000),
        description: 'Compra no cartão',
        date: DateTime(2026, 12, 5),
        cardId: 'cartao',
        status: TransactionStatus.completed,
      ),
    );

    // Escopo na minha conta: o cartão e a compra dele entram (fatura aparece).
    fc.setAccountScope('eu');
    expect(fc.viewData.cards.map((c) => c.id).toSet(), {'cartao'});
    expect(fc.viewData.transactions.map((t) => t.id), contains('t4'));
    // O saldo da conta não muda com a compra no cartão (só a fatura paga muda).
    expect(fc.viewEngine.currentBalance, const Money(55000));

    // Escopo na conta do casal: o cartão vinculado à minha conta não entra.
    fc.setAccountScope('casal');
    expect(fc.viewData.cards, isEmpty);
    expect(fc.viewData.transactions.map((t) => t.id), isNot(contains('t4')));
  });

  test('escopo é lembrado e restaurado ao recarregar', () async {
    fc.setAccountScope('casal');
    expect(fc.gridFilter('account-scope')?['id'], 'casal');
    final fc2 = FinanceController(fc.repo);
    await fc2.load();
    expect(fc2.accountScope, 'casal');
  });

  test('escopo inválido vira null', () {
    fc.setAccountScope('inexistente');
    expect(fc.accountScope, isNull);
    expect(fc.viewData.accounts.length, 2);
  });
}
