import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/other_entries_engine.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/simulations/other_entries.dart';
import 'package:financas_app/ui/screens/simulations/simulations_screen.dart';
import 'package:financas_app/ui/screens/transactions/transaction_details_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart' hide Simulation;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

final _m = YearMonth.now().add(1);

Future<FinanceController> _setup() async {
  final fc = FinanceController(MemoryRepo());
  await fc.load();
  await fc.saveAccount(
    Account(id: 'a', name: 'Conta', initialBalance: const Money(100000)),
  );
  await fc.savePeople(const [
    Person(id: 'ivo', name: 'Ivo', isMe: true),
    Person(id: 'pai', name: 'Pai'),
    Person(id: 'mae', name: 'Mãe'),
  ]);
  // A tela abre no mês atual; os testes usam lançamentos de vários meses.
  await fc.saveGridFilter('other-expense', {'period': 'all'});
  return fc;
}

List<FinTransaction> _derived(FinanceController fc) =>
    fc.data.transactions.where((t) => OtherSync.isDerived(t.id)).toList();

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  test('divisão por % e valor fixo, sem perder centavos', () {
    final e = OtherEntry(
      id: 'x',
      type: TransactionType.expense,
      description: 'Plano de saúde',
      amount: 100001,
      month: _m,
      allocations: const [
        Allocation('pai', AllocMode.percent, 50),
        Allocation('mae', AllocMode.percent, 25),
        Allocation('ivo', AllocMode.fixed, 10000),
      ],
    );
    final owed = e.owedByPerson();
    expect(owed['ivo'], 10000);
    expect(owed['pai']! + owed['mae']!, 75001);
    expect(e.unallocated, 100001 - 10000 - 75001);
    final back = OtherEntry.fromJson(e.toJson());
    expect(back.owedByPerson(), owed);
  });

  test('despesa não vinculada não gera receita de reembolso; parte sem '
      'divisão fica com o responsável', () async {
    final fc = await _setup();
    await fc.saveOtherEntry(
      OtherEntry(
        id: 'apto',
        type: TransactionType.expense,
        description: 'Apartamento',
        amount: 320000,
        month: _m,
        linked: false,
        allocations: const [
          Allocation('pai', AllocMode.percent, 30),
          Allocation('mae', AllocMode.percent, 20),
        ],
      ),
    );
    await fc.saveOtherPayment(
      fc.otherEntryById('apto')!,
      OtherPayment(
        id: 'pp',
        personId: 'pai',
        amount: 96000,
        date: Dates.today(),
      ),
    );
    expect(_derived(fc), isEmpty);
    final e = fc.otherEntryById('apto')!;
    expect(e.unallocated, 160000);
    final shares = e.sharesWithOwner('ivo');
    expect(shares.firstWhere((s) => s.personId == 'ivo').owed, 160000);
    expect(shares.fold(0, (a, s) => a + s.owed), 320000);
    // Vincular passa a gerar a linha do mês e o reembolso; desvincular tira.
    await fc.saveOtherEntry(e.copyWith(linked: true));
    expect(_derived(fc).length, 2);
    await fc.saveOtherEntry(fc.otherEntryById('apto')!.copyWith(linked: false));
    expect(_derived(fc), isEmpty);
  });

  test('ao abrir, apaga receitas antigas de despesas não vinculadas', () async {
    final repo = MemoryRepo();
    final fc = FinanceController(repo);
    await fc.load();
    await fc.saveAccount(Account(id: 'a', name: 'Conta'));
    await fc.savePeople(const [Person(id: 'pai', name: 'Pai')]);
    await fc.saveOtherEntry(
      OtherEntry(
        id: 'x',
        type: TransactionType.expense,
        description: 'Apto',
        amount: 1000,
        month: _m,
        linked: false,
        allocations: const [Allocation('pai', AllocMode.percent, 100)],
      ),
    );
    // Receita gravada pela versão anterior.
    await fc.saveTransaction(
      FinTransaction(
        id: 'oe_pay_old',
        type: TransactionType.income,
        amount: const Money(1000),
        description: 'Reembolso Pai – Apto',
        date: Dates.today(),
        accountId: 'a',
      ),
    );
    expect(_derived(fc).length, 1);
    final again = FinanceController(repo);
    await again.load();
    expect(_derived(again), isEmpty);
  });

  test('vinculados viram uma linha por mês; reembolsos viram receita; '
      'editar e excluir não duplicam', () async {
    final fc = await _setup();
    final a = await fc.saveOtherEntry(
      OtherEntry(
        id: 'oe1',
        type: TransactionType.expense,
        description: 'Plano de saúde',
        amount: 120000,
        month: _m,
        dueDate: Dates.clampedDate(_m.year, _m.month, 10),
        allocations: const [
          Allocation('ivo', AllocMode.percent, 25),
          Allocation('pai', AllocMode.percent, 50),
          Allocation('mae', AllocMode.percent, 25),
        ],
      ),
    );
    await fc.saveOtherEntry(
      OtherEntry(
        id: 'oe2',
        type: TransactionType.expense,
        description: 'Farmácia',
        amount: 30000,
        month: _m,
      ),
    );
    await fc.saveOtherEntry(
      OtherEntry(
        id: 'oe3',
        type: TransactionType.expense,
        description: 'Fora do orçamento',
        amount: 99900,
        month: _m,
        linked: false,
      ),
    );
    var d = _derived(fc);
    expect(d.length, 1);
    expect(d.single.id, OtherSync.monthTxId(TransactionType.expense, _m));
    expect(d.single.amount, const Money(150000));
    expect(d.single.date.day, 10);
    expect(
      fc.engine.monthTotals(ProjectionFilter.none, _m).expenses,
      const Money(150000),
    );
    expect(
      fc.data.categories.any((c) => c.id == OtherSync.expenseCategoryId),
      isTrue,
    );

    // Pagamento parcial do pai e um segundo pagamento.
    final today = Dates.today();
    await fc.saveOtherPayment(
      fc.otherEntryById('oe1')!,
      OtherPayment(id: 'p1', personId: 'pai', amount: 20000, date: today),
    );
    var e = fc.otherEntryById('oe1')!;
    expect(
      e.shares().firstWhere((s) => s.personId == 'pai').status,
      PayStatus.partial,
    );
    expect(e.reimbursementStatus(fc.meIds), PayStatus.partial);
    await fc.saveOtherPayment(
      e,
      OtherPayment(id: 'p2', personId: 'pai', amount: 40000, date: today),
    );
    e = fc.otherEntryById('oe1')!;
    expect(
      e.shares().firstWhere((s) => s.personId == 'pai').status,
      PayStatus.paid,
    );
    d = _derived(fc);
    expect(d.where((t) => t.type == TransactionType.income).length, 2);
    final r1 = d.firstWhere((t) => t.id == 'oe_pay_p1');
    expect(r1.amount, const Money(20000));
    expect(r1.date, today);
    expect(r1.description, contains('Pai'));

    // Editar o pagamento atualiza a receita (mesmo id, sem duplicar).
    await fc.saveOtherPayment(e, e.payments.first.copyWith(amount: 25000));
    d = _derived(fc);
    expect(
      d.where((t) => t.id == 'oe_pay_p1').single.amount,
      const Money(25000),
    );
    expect(d.length, 3);

    // Excluir o pagamento remove a receita.
    e = fc.otherEntryById('oe1')!;
    await fc.deleteOtherPayment(e, e.payments.firstWhere((p) => p.id == 'p2'));
    expect(_derived(fc).any((t) => t.id == 'oe_pay_p2'), isFalse);

    // Alterar o valor recalcula a linha do mês.
    await fc.saveOtherEntry(fc.otherEntryById('oe2')!.copyWith(amount: 50000));
    expect(
      _derived(fc).firstWhere((t) => t.type == TransactionType.expense).amount,
      const Money(170000),
    );

    // Exclusão lógica: sai da linha, mantém pagamentos e histórico.
    await fc.deleteOtherEntry(fc.otherEntryById('oe1')!);
    e = fc.otherEntryById('oe1')!;
    expect(e.isDeleted, isTrue);
    expect(e.payments, isNotEmpty);
    expect(e.history.map((h) => h.text), contains('Excluído'));
    expect(
      _derived(fc).firstWhere((t) => t.type == TransactionType.expense).amount,
      const Money(50000),
    );
    await fc.restoreOtherEntry(e);
    expect(
      _derived(fc).firstWhere((t) => t.type == TransactionType.expense).amount,
      const Money(170000),
    );

    // Sem nada vinculado no mês, a linha some.
    for (final x in fc.otherEntries.toList()) {
      if (x.linked) await fc.deleteOtherEntry(x);
    }
    expect(
      _derived(fc).where((t) => t.type == TransactionType.expense),
      isEmpty,
    );
    expect(a.id, 'oe1');
  });

  test('parcelamento e recorrência criam séries; editar e excluir '
      '"este e os próximos"', () async {
    final fc = await _setup();
    final first = await fc.createOtherSeries(
      OtherEntry(
        id: 'x',
        type: TransactionType.expense,
        description: 'Geladeira',
        amount: 100000,
        month: _m,
        dueDate: Dates.clampedDate(_m.year, _m.month, 31),
        allocations: const [
          Allocation('pai', AllocMode.fixed, 30000),
          Allocation('mae', AllocMode.percent, 50),
        ],
      ),
      kind: OtherSeriesKind.installment,
      count: 3,
    );
    expect(first.length, 3);
    expect(first.map((e) => e.amount).fold(0, (a, v) => a + v), 100000);
    expect(first.map((e) => e.month).toList(), [_m, _m.add(1), _m.add(2)]);
    expect(first[1].seriesLabel, '2/3');
    expect(
      first.map((e) => e.owedByPerson()['pai']!).fold(0, (a, v) => a + v),
      30000,
    );
    expect(first.every((e) => e.dueDate!.month == e.month.month), isTrue);
    // Cada parcela entra na linha do seu mês.
    for (final e in first) {
      expect(
        fc.data.transactions
            .where((t) => t.id == OtherSync.monthTxId(e.type, e.month))
            .single
            .amount,
        Money(e.amount),
      );
    }

    final rec = await fc.createOtherSeries(
      OtherEntry(
        id: 'y',
        type: TransactionType.expense,
        description: 'Condomínio',
        amount: 50000,
        month: _m,
      ),
      kind: OtherSeriesKind.recurring,
      count: 4,
      intervalMonths: 3,
    );
    expect(rec.map((e) => e.month).toList(), [
      _m,
      _m.add(3),
      _m.add(6),
      _m.add(9),
    ]);
    expect(rec.every((e) => e.amount == 50000), isTrue);

    // Editar a 2ª e as próximas: a 1ª não muda.
    await fc.saveOtherEntry(
      fc.otherEntryById(rec[1].id)!.copyWith(amount: 55000),
      following: true,
    );
    final series =
        fc.otherEntries.where((e) => e.seriesId == rec[0].seriesId).toList()
          ..sort((a, b) => a.seriesIndex.compareTo(b.seriesIndex));
    expect(series.map((e) => e.amount).toList(), [50000, 55000, 55000, 55000]);

    // Excluir a 3ª e as próximas.
    await fc.deleteOtherEntry(series[2], following: true);
    expect(
      fc.otherEntries
          .where((e) => e.seriesId == rec[0].seriesId && !e.isDeleted)
          .length,
      2,
    );
    final back = OtherEntry.fromJson(series[1].toJson());
    expect(back.seriesKind, OtherSeriesKind.recurring);
    expect(back.seriesIndex, 2);
  });

  test('receitas: previsto, recebido e a receber', () async {
    final fc = await _setup();
    await fc.saveOtherEntry(
      OtherEntry(
        id: 'r1',
        type: TransactionType.income,
        description: 'Aluguel da sala',
        amount: 80000,
        month: _m,
        allocations: const [Allocation('pai', AllocMode.percent, 100)],
      ),
    );
    await fc.saveOtherPayment(
      fc.otherEntryById('r1')!,
      OtherPayment(
        id: 'rp',
        personId: 'pai',
        amount: 30000,
        date: Dates.today(),
      ),
    );
    final s = OtherSummary.of(fc.otherEntries, fc.meIds);
    expect(s.total, 80000);
    expect(s.received, 30000);
    expect(s.outstanding, 50000);
    expect(s.partial, 1);
    // Receita não gera reembolso extra (sem contagem dupla).
    final d = _derived(fc);
    expect(d.length, 1);
    expect(d.single.amount, const Money(80000));
  });

  testWidgets('tela: nova despesa dividida, pagamento e resumo', (
    tester,
  ) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async => fc = await _setup());

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-new-expense')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('oe-desc')), 'Mercado');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('oe-amount')),
        matching: find.byType(TextField),
      ),
      '300',
    );
    await tester.tap(find.byKey(const ValueKey('oe-equal')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tudo distribuído'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-save')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    final e = fc.otherEntries.single;
    expect(e.amount, 30000);
    expect(e.owedByPerson().values.fold(0, (a, v) => a + v), 30000);
    expect(find.text('Mercado'), findsOneWidget);

    await tester.tap(find.text('Mercado'));
    await tester.pumpAndSettle();
    expect(find.text('Partes por pessoa'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oe-pay-pai')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-pay-save')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(fc.otherEntries.single.payments.single.amount, 10000);
    expect(find.textContaining('Pagamento registrado'), findsOneWidget);
    expect(_derived(fc).length, 2);

    // A linha consolidada do orçamento abre o detalhamento do mês.
    final line = _derived(fc)
        .firstWhere((t) => t.type == TransactionType.expense);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.light(),
          home: TransactionDetailsScreen(tx: line),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('lançamento consolidado'), findsOneWidget);
    expect(find.text('Mercado'), findsOneWidget);
  });

  testWidgets('tela: despesa parcelada e planilha agrupada', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async => fc = await _setup());
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-new-expense')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('oe-desc')), 'Sofá');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('oe-amount')),
        matching: find.byType(TextField),
      ),
      '1000',
    );
    await tester.tap(find.text('Parcelada'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('oe-installments')),
        matching: find.byType(TextField),
      ),
      '4',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('4× de '), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-save')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(fc.otherEntries.length, 4);
    expect(find.textContaining('Parcelado 1/4'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    expect(find.text('Sofá'), findsOneWidget);
    final total = tester.widget<Text>(
      find.byKey(const ValueKey('oe-sheet-total')),
    );
    expect(total.data, contains('1.000,00'));
  });

  testWidgets('grade com ordenação, totais e filtros recolhíveis', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      for (final (id, desc, cents) in [
        ('a', 'Água', 5000),
        ('b', 'Bolo', 20000),
      ]) {
        await fc.saveOtherEntry(
          OtherEntry(
            id: id,
            type: TransactionType.expense,
            description: desc,
            amount: cents,
            month: _m,
            allocations: const [Allocation('pai', AllocMode.percent, 50)],
          ),
        );
      }
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-row-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('oe-row-b')), findsOneWidget);
    final footer = find.byKey(const ValueKey('oe-footer'));
    expect(
      find.descendant(of: footer, matching: find.textContaining('250,00')),
      findsOneWidget,
    );

    // Valor decrescente: Bolo antes de Água.
    await tester.tap(find.byKey(const ValueKey('oe-sort-amount')));
    await tester.pumpAndSettle();
    double y(String id) =>
        tester.getTopLeft(find.byKey(ValueKey('oe-row-$id'))).dy;
    expect(y('b'), lessThan(y('a')));
    await tester.tap(find.byKey(const ValueKey('oe-sort-amount')));
    await tester.pumpAndSettle();
    expect(y('a'), lessThan(y('b')));

    // Busca filtra, "Limpar tudo" volta tudo e "Pronto" fecha o painel.
    expect(find.byKey(const ValueKey('oe-search')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('oe-filters')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('oe-search')), 'bolo');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-row-a')), findsNothing);
    expect(find.text('1 ativo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oe-filters-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-row-a')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oe-filters-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-search')), findsNothing);

    // No celular o painel sobe de baixo.
    tester.view.physicalSize = const Size(400, 900);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-search')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('oe-filters')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-search')), findsOneWidget);
  });

  test('despesa avulsa vira recorrente sem perder pagamentos', () async {
    final fc = await _setup();
    final apto = await fc.saveOtherEntry(
      OtherEntry(
        id: 'apto',
        type: TransactionType.expense,
        description: 'Apartamento',
        amount: 320000,
        month: _m,
        allocations: const [
          Allocation('pai', AllocMode.percent, 35),
          Allocation('mae', AllocMode.percent, 35),
        ],
      ),
    );
    await fc.saveOtherPayment(
      apto,
      OtherPayment(
        id: 'p1',
        personId: 'pai',
        amount: 112000,
        date: _m.firstDay,
      ),
    );
    final series = await fc.createOtherSeries(
      fc.otherEntryById('apto')!,
      kind: OtherSeriesKind.recurring,
      count: 12,
    );
    expect(series.length, 12);
    expect(series.first.id, 'apto');
    final first = fc.otherEntryById('apto')!;
    expect(first.seriesIndex, 1);
    expect(first.seriesKind, OtherSeriesKind.recurring);
    expect(first.payments.single.amount, 112000);
    expect(first.history.last.text, contains('recorrente'));
    final rest = fc.otherEntries.where(
      (e) => e.seriesId == first.seriesId && e.id != 'apto',
    );
    expect(rest.length, 11);
    expect(rest.every((e) => e.payments.isEmpty && e.amount == 320000), isTrue);
    expect(rest.map((e) => e.month).toSet().length, 11);
    // Já em série: não pode virar outra série.
    expect(
      () => fc.createOtherSeries(
        first,
        kind: OtherSeriesKind.recurring,
        count: 3,
      ),
      throwsArgumentError,
    );
  });

  testWidgets('grade abre os valores por pessoa; mês a mês abre por pessoa', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      await fc.createOtherSeries(
        OtherEntry(
          id: 'apto',
          type: TransactionType.expense,
          description: 'Apartamento',
          amount: 300000,
          month: _m,
          allocations: const [
            Allocation('pai', AllocMode.percent, 40),
            Allocation('mae', AllocMode.percent, 30),
          ],
        ),
        kind: OtherSeriesKind.recurring,
        count: 3,
      );
    });
    final firstId = fc.otherEntries.firstWhere((e) => e.seriesIndex == 1).id;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('oe-shares-$firstId')), findsNothing);
    await tester.tap(find.byKey(ValueKey('oe-expand-$firstId')));
    await tester.pumpAndSettle();
    final panel = find.byKey(ValueKey('oe-shares-$firstId'));
    expect(panel, findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.textContaining('1.200,00')),
      findsWidgets,
    );
    // A parte sem divisão (30%) fica com "eu".
    expect(find.byKey(ValueKey('oe-share-$firstId-ivo')), findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.textContaining('900,00')),
      findsWidgets,
    );

    // Mês a mês: uma linha da série, 3 meses; abre por pessoa.
    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    final seriesId = fc.otherEntryById(firstId)!.seriesId!;
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('oe-sheet-total'))).data,
      contains('9.000,00'),
    );
    final paiCell = find.byKey(
      ValueKey('oe-sheet-cell-sub-$seriesId/pai-${_m.add(1).key}'),
    );
    expect(paiCell, findsNothing);
    await tester.tap(find.byKey(ValueKey('oe-sheet-row-$seriesId')));
    await tester.pumpAndSettle();
    expect(paiCell, findsOneWidget);
    expect(
      find.descendant(of: paiCell, matching: find.textContaining('1.200,00')),
      findsOneWidget,
    );
  });

  testWidgets('mês a mês por pessoa: cadastros vinculados numa linha só', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      await fc.savePeople(const [
        Person(id: 'ivo', name: 'Ivo', isMe: true),
        Person(id: 'eu2', name: 'Eu de novo', userId: 'u-ivo'),
        Person(id: 'pai', name: 'Pai', userId: 'u-pai'),
        Person(id: 'seu', name: 'Seu Pai', userId: 'u-pai'),
        Person(id: 'mae', name: 'Mãe'),
      ]);
      await fc.saveOtherEntry(
        OtherEntry(
          id: 'luz',
          type: TransactionType.expense,
          description: 'Luz',
          amount: 100000,
          month: _m,
          allocations: const [
            Allocation('pai', AllocMode.percent, 30),
            Allocation('seu', AllocMode.percent, 20),
            Allocation('mae', AllocMode.percent, 10),
          ],
        ),
      );
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group-person')));
    await tester.pumpAndSettle();
    // "Pai" e "Seu Pai" (mesmo usuário) somam numa linha só.
    expect(find.byKey(const ValueKey('oe-sheet-row-pai')), findsOneWidget);
    expect(find.byKey(const ValueKey('oe-sheet-row-seu')), findsNothing);
    expect(find.text('Seu Pai'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('oe-sheet-cell-pai-${_m.key}')),
        matching: find.textContaining('500,00'),
      ),
      findsWidgets,
    );
    expect(find.byKey(const ValueKey('oe-sheet-row-mae')), findsOneWidget);
  });
  testWidgets('mês a mês por pessoa: nomes iguais numa linha, com subnível', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      await fc.savePeople(const [
        Person(id: 'ivo', name: 'Ivo', isMe: true),
        Person(id: 'mae', name: 'Mãe'),
      ]);
      for (final (i, (desc, cents)) in const [
        ('casa do queijo', 1194),
        ('Casa do Queijo ', 4106),
        ('casa do queijo', 2214),
        ('Luz', 10000),
      ].indexed) {
        await fc.saveOtherEntry(
          OtherEntry(
            id: 'q$i',
            type: TransactionType.expense,
            description: desc,
            amount: cents,
            month: _m,
            dueDate: DateTime(_m.year, _m.month, 5 + i),
            allocations: const [Allocation('mae', AllocMode.percent, 100)],
          ),
        );
      }
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group-person')));
    await tester.pumpAndSettle();
    // Abrir a pessoa abre todos os níveis; o 1º item de cada um fica na
    // linha da pessoa (como numa tabela dinâmica).
    await tester.tap(find.byKey(const ValueKey('oe-sheet-row-mae')));
    await tester.pumpAndSettle();
    const group = 'mae/a:-/c:outras despesas/d:casa do queijo';
    // Uma linha só para "casa do queijo" (3 compras), na linha da Mãe.
    final mae = find.byKey(const ValueKey('oe-sheet-row-mae'));
    final grp = find.byKey(const ValueKey('oe-sheet-row-$group'));
    expect(grp, findsOneWidget);
    expect(tester.getTopLeft(grp).dy, tester.getTopLeft(mae).dy);
    expect(find.textContaining('3 compras'), findsOneWidget);
    expect(find.text('DESPESA'), findsOneWidget);
    // Pessoa em várias linhas: linha "Total Mãe" no fim.
    expect(find.byKey(const ValueKey('oe-sheet-subtotal-mae')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('oe-sheet-row-$group/q1')),
      findsOneWidget,
    );
    expect(
      find.text('Vence ${Dates.format(DateTime(_m.year, _m.month, 6))}'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey('oe-sheet-cell-sub-$group/q1-${_m.key}')),
        matching: find.textContaining('41,06'),
      ),
      findsOneWidget,
    );
    // Recolher a despesa: some o subnível e a linha mostra a soma.
    await tester.tap(grp);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('oe-sheet-row-$group/q1')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('oe-sheet-cell-$group-${_m.key}')),
        matching: find.textContaining('75,14'),
      ),
      findsOneWidget,
    );
    // Botão direito na linha: excluir a linha inteira (os 3).
    await tester.tap(
      find.byKey(const ValueKey('oe-sheet-row-$group')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('oe-sheet-menu-delete-row')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('oe-sheet-menu-delete-row')));
    await tester.pumpAndSettle();
    expect(find.text('Excluir a linha inteira?'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Excluir').last);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    final left = fc.otherEntries.where((e) => !e.isDeleted).toList();
    expect(left.map((e) => e.id), ['q3']);
  });

  testWidgets(
    'mês a mês por pessoa: coluna DESPESA e excluir linha pelo menu',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late FinanceController fc;
      await tester.runAsync(() async {
        fc = await _setup();
        for (final (i, (desc, cents)) in const [
          ('casa do queijo', 1194),
          ('Casa do Queijo ', 4106),
          ('Luz', 10000),
        ].indexed) {
          await fc.saveOtherEntry(
            OtherEntry(
              id: 'q$i',
              type: TransactionType.expense,
              description: desc,
              amount: cents,
              month: _m,
              dueDate: DateTime(_m.year, _m.month, 5 + i),
              allocations: const [Allocation('mae', AllocMode.percent, 100)],
            ),
          );
        }
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fc,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const SimulationsScreen(initialTab: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-sheet-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-sheet-group-person')));
      await tester.pumpAndSettle();
      // Fechada: só a coluna PESSOA; cada nível aberto ganha uma coluna.
      expect(find.byKey(const ValueKey('oe-sheet-col-header-1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('oe-sheet-row-mae')));
      await tester.pumpAndSettle();
      expect(find.text('CARTÃO/CONTA'), findsOneWidget);
      expect(find.text('Sem cartão/conta'), findsOneWidget);
      // Cartão/conta e categoria com um item só: mesma linha da pessoa.
      expect(find.text('CATEGORIA'), findsOneWidget);
      expect(find.textContaining('2 despesas'), findsOneWidget);
      // "Luz" tem uma compra só: a compra fica ao lado, sem abrir.
      expect(find.text('COMPRA'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('oe-sheet-row-mae/a:-/c:outras despesas/d:luz/q2'),
        ),
        findsOneWidget,
      );
      // Botão direito > Abrir todos os níveis: categoria, despesa e compra.
      await tester.tap(
        find.byKey(const ValueKey('oe-sheet-row-mae')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-sheet-menu-expand-deep')));
      await tester.pumpAndSettle();
      expect(find.text('CATEGORIA'), findsOneWidget);
      expect(find.text('DESPESA'), findsOneWidget);
      expect(find.text('COMPRA'), findsOneWidget);
      expect(find.textContaining('2 despesas'), findsOneWidget);

      // Botão direito na linha "casa do queijo" > Excluir a linha inteira.
      const group = 'mae/a:-/c:outras despesas/d:casa do queijo';
      await tester.tap(
        find.byKey(const ValueKey('oe-sheet-row-$group')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('oe-sheet-menu-toggle')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('oe-sheet-menu-delete-row')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('oe-sheet-delete-dialog')), findsOne);
      expect(find.textContaining('2 lançamentos'), findsWidgets);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('oe-sheet-delete-confirm')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect(fc.otherEntryById('q0')!.isDeleted, isTrue);
      expect(fc.otherEntryById('q1')!.isDeleted, isTrue);
      expect(fc.otherEntryById('q2')!.isDeleted, isFalse);
      expect(find.byKey(const ValueKey('oe-sheet-row-$group')), findsNothing);
    },
  );

  testWidgets('mês a mês: toque longo exclui a série de um mês em diante', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      await fc.createOtherSeries(
        OtherEntry(
          id: 'apto',
          type: TransactionType.expense,
          description: 'Apartamento',
          amount: 300000,
          month: _m,
          allocations: const [Allocation('pai', AllocMode.percent, 40)],
        ),
        kind: OtherSeriesKind.recurring,
        count: 4,
      );
    });
    final seriesId = fc.otherEntries.first.seriesId!;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    final third = _m.add(2);
    await tester.longPress(
      find.byKey(ValueKey('oe-sheet-cell-$seriesId-${third.key}')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('oe-sheet-menu-delete-month')),
      findsOneWidget,
    );
    expect(find.text('Excluir de ${third.shortLabel} em diante'), findsOne);
    await tester.tap(find.byKey(const ValueKey('oe-sheet-menu-delete-next')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-sheet-delete-confirm')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    final live =
        fc.otherEntries
            .where((e) => e.seriesId == seriesId && !e.isDeleted)
            .map((e) => e.seriesIndex)
            .toList()
          ..sort();
    expect(live, [1, 2]);
  });

  testWidgets(
    'mês a mês por pessoa: recorrente numa linha só, com o vencimento',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late FinanceController fc;
      await tester.runAsync(() async {
        fc = await _setup();
        await fc.createOtherSeries(
          OtherEntry(
            id: 'luz',
            type: TransactionType.expense,
            description: 'Celesc',
            amount: 16080,
            month: _m,
            dueDate: DateTime(_m.year, _m.month, 3),
            allocations: const [Allocation('mae', AllocMode.percent, 100)],
          ),
          kind: OtherSeriesKind.recurring,
          count: 3,
        );
      });
      final seriesId = fc.otherEntries.first.seriesId!;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fc,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const SimulationsScreen(initialTab: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-sheet-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-sheet-group-person')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('oe-sheet-row-mae')));
      await tester.pumpAndSettle();
      // Tudo numa linha: Mãe | Sem cartão/conta | Outras despesas | Celesc |
      // Vence dia 3, com os 3 meses.
      const base = 'mae/a:-/c:outras despesas/d:celesc';
      final leaf = find.byKey(ValueKey('oe-sheet-row-$base/$seriesId'));
      expect(leaf, findsOneWidget);
      expect(find.text('Vence dia 3'), findsOneWidget);
      expect(find.textContaining('Compra '), findsNothing);
      for (var i = 0; i < 3; i++) {
        expect(
          find.byKey(
            ValueKey('oe-sheet-cell-$base/$seriesId-${_m.add(i).key}'),
          ),
          findsOneWidget,
        );
      }
      expect(find.byKey(const ValueKey('oe-sheet-row-mae')), findsOneWidget);
      // Uma linha de dados só (mais o cabeçalho e o total).
      expect(
        tester.getTopLeft(leaf).dy,
        tester.getTopLeft(find.byKey(const ValueKey('oe-sheet-row-mae'))).dy,
      );
    },
  );

  testWidgets('mês a mês: aparência da grade salva no usuário', (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      await fc.saveOtherEntry(
        OtherEntry(
          id: 'x1',
          type: TransactionType.expense,
          description: 'Mercado',
          amount: 5000,
          month: _m,
          allocations: const [Allocation('mae', AllocMode.percent, 100)],
        ),
      );
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('oe-sheet-row-x1'));
    final before = tester.getSize(row).height;
    await tester.tap(find.byKey(const ValueKey('oe-sheet-look')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confortável'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GG'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('sheet-look-header')),
        matching: find.text('Claro'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sheet-look-zebra')));
    await tester.tap(find.byKey(const ValueKey('sheet-look-zebra')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sheet-look-vlines')));
    await tester.tap(find.byKey(const ValueKey('sheet-look-vlines')));
    await tester.pumpAndSettle();
    final saved = fc.gridFilter('oe-sheet-look')!;
    expect(saved['density'], 'comfortable');
    expect(saved['fontScale'], 1.25);
    expect(saved['header'], 'light');
    expect(saved['zebra'], false);
    expect(saved['vlines'], true);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // Linhas mais altas com a densidade e o texto maiores.
    expect(tester.getSize(row).height, greaterThan(before));
  });

  testWidgets('mês a mês: troca cartão/conta e categoria na própria grade', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      await fc.saveCard(
        CreditCard(
          id: 'casa',
          name: 'Cartão da casa',
          closingDay: 25,
          dueDay: 5,
          lastFour: '1234',
          limit: const Money(500000),
        ),
      );
      await fc.saveCategory(
        FinCategory(id: 'merc', name: 'Mercado', kind: CategoryKind.expense),
      );
      await fc.saveOtherEntry(
        OtherEntry(
          id: 'luz',
          type: TransactionType.expense,
          description: 'Luz',
          amount: 10000,
          month: _m,
          dueDate: DateTime(_m.year, _m.month, 10),
          linked: true,
          allocations: const [Allocation('mae', AllocMode.percent, 100)],
        ),
      );
    });
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SimulationsScreen(initialTab: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-view-sheet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-group-person')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-row-mae')));
    await tester.pumpAndSettle();
    expect(find.text('Sem cartão/conta'), findsOneWidget);
    // Botão na célula "Sem cartão/conta": escolhe o cartão da casa.
    await tester.tap(find.byKey(const ValueKey('oe-sheet-edit-mae/a:-')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-pick-pay-k:casa')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(fc.otherEntryById('luz')!.cardId, 'casa');
    // No orçamento, a parte vinculada vai para a fatura do cartão.
    expect(
      _derived(fc).where((t) => t.cardId == 'casa' && t.amount.cents == 10000),
      hasLength(1),
    );
    expect(find.text('Cartão da casa'), findsOneWidget);
    // Menu do botão direito: trocar a categoria.
    await tester.tap(
      find.byKey(const ValueKey('oe-sheet-row-mae/a:k:casa')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-menu-category')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-pick-cat-merc')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(fc.otherEntryById('luz')!.categoryId, 'merc');
    expect(
      _derived(fc).where((t) => t.categoryId == 'merc' && t.cardId == 'casa'),
      hasLength(1),
    );
    expect(find.text('Mercado'), findsWidgets);
    // Ajuste rápido do valor pela linha da despesa.
    await tester.tap(
      find.byKey(const ValueKey('oe-sheet-row-mae/a:k:casa/c:mercado/d:luz')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-sheet-menu-quick')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('oe-quick-amount')),
      '123,45',
    );
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-quick-save')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(fc.otherEntryById('luz')!.amount, 12345);
    expect(fc.otherEntryById('luz')!.cardId, 'casa');
  });

  testWidgets('editar lançamento: troca a conta vinculada (Pago com) e a '
      'categoria, também nos próximos da série', (tester) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late FinanceController fc;
    await tester.runAsync(() async {
      fc = await _setup();
      await fc.saveCard(
        CreditCard(
          id: 'casa',
          name: 'Cartão da casa',
          closingDay: 25,
          dueDay: 5,
          lastFour: '1234',
          limit: const Money(500000),
        ),
      );
      await fc.saveCategory(
        FinCategory(id: 'casa-cat', name: 'Casa', kind: CategoryKind.expense),
      );
      await fc.createOtherSeries(
        OtherEntry(
          id: 'net',
          type: TransactionType.expense,
          description: 'Internet',
          amount: 10000,
          month: _m,
          linked: true,
          allocations: const [Allocation('ivo', AllocMode.percent, 100)],
        ),
        kind: OtherSeriesKind.recurring,
        count: 3,
      );
    });
    final first = fc.otherEntries.firstWhere((e) => e.seriesIndex == 1);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => editOtherEntry(context, entry: first),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('oe-pay-expense')), findsOneWidget);
    expect(
      find.textContaining('Conta padrão de Outras despesas'),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('oe-pay-expense')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cartão da casa •••• 1234').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Entra na fatura do cartão'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oe-category-expense')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Casa').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('oe-save')));
    await tester.tap(find.byKey(const ValueKey('oe-save')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-scope-following')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    final series = fc.otherEntries.where((e) => e.seriesId == first.seriesId);
    expect(series, hasLength(3));
    expect(series.map((e) => e.cardId), everyElement('casa'));
    expect(series.map((e) => e.categoryId), everyElement('casa-cat'));
    // No orçamento, cada mês vai para a fatura do cartão (uma vez só).
    final lines = _derived(fc)
        .where((t) => t.type == TransactionType.expense)
        .toList();
    expect(lines, hasLength(3));
    expect(lines.map((t) => t.cardId), everyElement('casa'));
    expect(lines.map((t) => t.accountId), everyElement(isNull));

    // E volta para a conta padrão só nesta.
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oe-pay-expense')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Conta padrão de Outras').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('oe-save')));
    await tester.tap(find.byKey(const ValueKey('oe-save')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('oe-scope-one')));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(fc.otherEntryById(first.id)!.cardId, isNull);
    expect(
      fc.otherEntries
          .where((e) => e.seriesId == first.seriesId && e.id != first.id)
          .map((e) => e.cardId),
      everyElement('casa'),
    );
  });
}
