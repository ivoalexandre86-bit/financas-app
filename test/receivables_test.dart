import 'package:financas_app/core/dates.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/simulations/other_receivables.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

class _PayApi extends FakeSharedApi {
  _PayApi(super.current);
  final paid = <String>[];
  @override
  Future<void> addPayment(
    String expenseId, {
    required String userId,
    required int amount,
    required DateTime date,
    String note = '',
  }) async => paid.add('$expenseId $userId $amount');
}

SharedExpense _exp(String id, int bia$, DateTime d) => SharedExpense(
  id: id,
  groupId: 'g1',
  ownerId: ana,
  categoryId: 'c1',
  categoryName: 'Casa',
  description: 'Despesa $id',
  total: bia$ * 2,
  date: d,
  dueDate: d,
  allocations: [
    ShareAllocation(ana, 5000, bia$),
    ShareAllocation(bia, 5000, bia$),
  ],
);

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  testWidgets('baixa no a receber: grade, filtro por pessoa e valor parcial '
      'abatendo do mais antigo', (tester) async {
    tester.view.physicalSize = const Size(1500, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    final now = Dates.today();
    final last = DateTime(now.year, now.month - 1, 10);
    await tester.runAsync(() async {
      await fc.load();
      await fc.savePeople(const [
        Person(id: 'p-eu', name: 'Eu', isMe: true),
        Person(id: 'p-caio', name: 'Caio'),
      ]);
      await fc.saveOtherEntry(
        OtherEntry(
          id: 'o1',
          type: TransactionType.expense,
          description: 'Presente',
          amount: 10000,
          month: YearMonth.of(now),
          allocations: const [
            Allocation('p-eu', AllocMode.fixed, 6000),
            Allocation('p-caio', AllocMode.fixed, 4000),
          ],
        ),
      );
    });
    final api = _PayApi(
      SharedState(
        userId: ana,
        groups: [
          ShareGroup(
            id: 'g1',
            name: 'Casa',
            ownerId: ana,
            myRole: ShareRole.owner,
            members: const [
              ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
              ShareMember(userId: bia, name: 'Bia'),
            ],
            expenses: [_exp('e-old', 3000, last), _exp('e-new', 5000, now)],
          ),
        ],
      ),
    );
    final sc = SharedController(api, fc);
    await tester.runAsync(sc.refresh);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const ReceivablesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Bia nas duas compartilhadas e Caio na avulsa.
    expect(find.text('Despesa e-old'), findsOneWidget);
    expect(find.text('Despesa e-new'), findsOneWidget);
    expect(find.text('Presente'), findsOneWidget);

    // Só a Bia; seleciona tudo e recebe R$ 40,00 (menos que os R$ 80,00).
    await tester.tap(find.textContaining('Bia ·'));
    await tester.pumpAndSettle();
    expect(find.text('Presente'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('rcv-select-all')));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 selecionados'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('rcv-amount')),
        matching: find.byType(TextField),
      ),
      '40',
    );
    await tester.tap(find.byKey(const ValueKey('rcv-confirm')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    // Abate a mais antiga inteira (30) e 10 da seguinte.
    expect(api.paid, ['e-old $bia 3000', 'e-new $bia 1000']);

    // Espera o aviso de baixa sumir.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    // Avulsa: Caio paga a parte dele.
    await tester.tap(find.byKey(const ValueKey('rcv-person-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Caio ·'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rcv-select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rcv-confirm')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final o1 = fc.otherEntries.firstWhere((e) => e.id == 'o1');
    expect(o1.payments.single.personId, 'p-caio');
    expect(o1.payments.single.amount, 4000);
    expect(find.text('Presente'), findsNothing);
    sc.dispose();
  });

  test('plano: não passa do que está em aberto', () {
    final e = OtherEntry(
      id: 'x',
      type: TransactionType.expense,
      description: 'X',
      amount: 100,
      month: YearMonth(2026, 1),
    );
    Receivable r(int open, int day) => Receivable(
      entry: e,
      personId: 'p$day',
      personKey: 'k',
      personName: 'P',
      origin: '',
      owed: open,
      paid: 0,
      due: DateTime(2026, 1, day),
    );
    final p = Receivable.plan([r(50, 20), r(30, 5)], 1000);
    expect(p.map((x) => x.$2), [30, 50]);
  });
}
