import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/projection/drilldown_screen.dart';
import 'package:financas_app/ui/screens/shared/split_inline.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const me = 'u-ana';

class _SplitApi extends FakeSharedApi {
  final overrides = <String, Object?>{};
  _SplitApi(super.current);

  @override
  Future<void> updateExpense(String id, Map<String, Object?> body) async {
    overrides[id] = body['override'];
  }
}

SharedExpense _expense(
  String id,
  int total,
  int anaBp,
  int ana, {
  String? sourceKey,
}) => SharedExpense(
  id: id,
  groupId: 'g1',
  ownerId: me,
  categoryId: 'c',
  categoryName: 'Casa',
  description: 'Compra $id',
  total: total,
  date: DateTime(2026, 1, 1),
  source: 'card',
  sourceKey: sourceKey ?? id,
  allocations: [
    ShareAllocation(me, anaBp, ana),
    ShareAllocation('u-bia', 10000 - anaBp, total - ana),
  ],
);

ShareGroup _group(List<SharedExpense> expenses) => ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: me,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: me, name: 'Ana Souza', role: ShareRole.owner),
    ShareMember(userId: 'u-bia', name: 'Bia'),
  ],
  categories: const [
    ShareCategory(
      id: 'c',
      name: 'Casa',
      percentages: {me: 6000, 'u-bia': 4000},
    ),
  ],
  expenses: expenses,
);

String? _text(WidgetTester t, String key) =>
    t.widget<Text>(find.byKey(ValueKey(key))).data;

Finder _field(String key) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: find.byType(TextField),
);

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  testWidgets('quadro do grupo: % médio, valor ao lado e ajuste em todas', (
    tester,
  ) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final g = _group([
      _expense('e1', 30000, 6000, 18000),
      _expense('e2', 10000, 5000, 5000),
    ]);
    final api = _SplitApi(SharedState(userId: me, groups: [g]));
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Column(
              children: [
                SplitSummary(
                  group: sc.group('g1')!,
                  expenses: sc.group('g1')!.expenses,
                  title: 'Cartão casa',
                ),
                SplitInline(
                  group: sc.group('g1')!,
                  expense: sc.group('g1')!.expenses.first,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // R$ 230 de R$ 400 = 57,5%; R$ 170 = 42,5%.
    expect(_text(tester, 'split-summary-amt-g1-$me'), Money(23000).format());
    expect(_text(tester, 'split-summary-amt-g1-u-bia'), Money(17000).format());
    expect(
      tester
          .widget<TextField>(_field('split-summary-pct-g1-$me'))
          .controller!
          .text,
      '57,50',
    );
    // Linha: nome curto, % e valor de cada um.
    expect(find.text('Ana'), findsOneWidget);
    expect(_text(tester, 'split-amt-e1-u-bia'), Money(12000).format());

    // Bia passa a 50%: Ana fica com o resto e vale para as duas compras.
    await tester.enterText(_field('split-summary-pct-g1-u-bia'), '50');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Aplicar a todas?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('split-summary-apply')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(api.overrides, {
      'e1': {me: 5000, 'u-bia': 5000},
      'e2': {me: 5000, 'u-bia': 5000},
    });
    sc.dispose();
  });

  testWidgets('quadro recolhível: começa aberto e fecha/abre pelo cabeçalho', (
    tester,
  ) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final g = _group([_expense('e1', 30000, 6000, 18000)]);
    final sc = SharedController(
      _SplitApi(SharedState(userId: me, groups: [g])),
      fc,
    );
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: SplitSummary(
              group: sc.group('g1')!,
              expenses: sc.group('g1')!.expenses,
              title: 'Compartilhadas · Dez/26',
              collapsible: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // Começa aberto: % editáveis à vista e o aviso junto.
    expect(find.textContaining('Compartilhadas · Dez/26'), findsOneWidget);
    expect(_field('split-summary-pct-g1-$me'), findsOneWidget);
    expect(find.textContaining('aplica a todas'), findsOneWidget);
    final toggle = find.byKey(const ValueKey('split-summary-toggle-g1'));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Recolher divisão de Casa'), findsOneWidget);
    // Fecha: fica só nome, período e total.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(_field('split-summary-pct-g1-$me'), findsNothing);
    expect(find.text(Money(30000).format()), findsOneWidget);
    expect(find.bySemanticsLabel('Abrir divisão de Casa'), findsOneWidget);
    semantics.dispose();
    // Abre de novo.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(_field('split-summary-pct-g1-$me'), findsOneWidget);
    sc.dispose();
  });

  testWidgets('detalhe do cartão: quadro e coluna Divisão com % editável', (
    tester,
  ) async {
    final fc = FinanceController(MemoryRepo());
    late YearMonth cashMonth;
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      await fc.saveCard(
        CreditCard(id: 'casa', name: 'CARTÃO CASA', closingDay: 25, dueDay: 5),
      );
      final cat = fc.data.categories.firstWhere(
        (c) => c.kind == CategoryKind.expense && c.parentId == null,
      );
      await fc.saveTransaction(
        FinTransaction(
          id: 'fort',
          type: TransactionType.expense,
          amount: const Money(3492),
          description: 'fort',
          date: Dates.today(),
          cardId: 'casa',
          categoryId: cat.id,
          status: TransactionStatus.pending,
        ),
      );
    });
    // Mês em que a compra conta (pagamento da fatura).
    final now = YearMonth.now();
    cashMonth = [for (var i = 0; i < 4; i++) now.add(i)].firstWhere(
      (m) => fc.engine
          .monthEvents(ProjectionFilter.none, m)
          .any((e) => e.tx.id == 'fort'),
    );
    final g = _group([_expense('e1', 3492, 5000, 1746, sourceKey: 'fort')]);
    final api = _SplitApi(SharedState(userId: me, groups: [g]));
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(1800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: DrilldownScreen(
            month: cashMonth,
            row: DrillRow.expenses,
            locationKey: 'c:casa',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('split-summary-g1')), findsOneWidget);
    expect(find.byKey(const ValueKey('grid-sort-split')), findsOneWidget);
    expect(_text(tester, 'split-amt-e1-$me'), Money(1746).format());
    await tester.enterText(_field('split-pct-e1-$me'), '70');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(api.overrides, {
      'e1': {me: 7000, 'u-bia': 3000},
    });
    expect(tester.takeException(), isNull);
    sc.dispose();
  });
}
