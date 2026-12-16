import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/projection/drilldown_screen.dart';
import 'package:financas_app/ui/screens/projection/projection_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  testWidgets(
    'indicadores: expandir Receitas/Despesas mostra recebido×pendente e o '
    'pendente abre as pendências do mês',
    (tester) async {
      Intl.defaultLocale = 'pt_BR';
      await initializeDateFormatting('pt_BR');
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fc = FinanceController(MemoryRepo());
      await tester.runAsync(() async {
        await fc.load();
        await fc.saveAccount(Account(id: 'a', name: 'Conta'));
        final now = DateTime.now();
        // Receitas: R$1.000 recebida + R$400 a receber.
        await fc.saveTransaction(
          FinTransaction(
            id: 'ic',
            type: TransactionType.income,
            amount: const Money(100000),
            description: 'Salário',
            date: now,
            accountId: 'a',
            status: TransactionStatus.completed,
          ),
        );
        await fc.saveTransaction(
          FinTransaction(
            id: 'ip',
            type: TransactionType.income,
            amount: const Money(40000),
            description: 'Freela',
            date: now,
            accountId: 'a',
            status: TransactionStatus.pending,
          ),
        );
        // Despesas: R$600 paga + R$300 a pagar.
        await fc.saveTransaction(
          FinTransaction(
            id: 'ec',
            type: TransactionType.expense,
            amount: const Money(60000),
            description: 'Mercado',
            date: now,
            accountId: 'a',
            status: TransactionStatus.completed,
          ),
        );
        await fc.saveTransaction(
          FinTransaction(
            id: 'ep',
            type: TransactionType.expense,
            amount: const Money(30000),
            description: 'Aluguel',
            date: now,
            accountId: 'a',
            status: TransactionStatus.pending,
          ),
        );
      });

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fc,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const ProjectionScreen(),
          ),
        ),
      );
      await tester.pump();

      // Começa fechado: nenhuma sub-linha, mas os indicadores têm o botão.
      expect(find.text('Recebido'), findsNothing);
      expect(find.text('A receber'), findsNothing);
      expect(
        find.byKey(const ValueKey('proj-expand-Receitas')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('proj-expand-Despesas')),
        findsOneWidget,
      );

      // Expande Receitas: recebido (1.000,00) e a receber (400,00) no mês.
      await tester.tap(find.byKey(const ValueKey('proj-expand-Receitas')));
      await tester.pumpAndSettle();
      expect(find.text('Recebido'), findsOneWidget);
      expect(find.text('A receber'), findsOneWidget);
      expect(find.text('1.000,00'), findsWidgets);
      expect(find.text('400,00'), findsOneWidget);

      // Clicar no "a receber" do mês abre as pendências (DrilldownScreen com
      // status previsto/pendente) de receitas.
      await tester.tap(find.text('400,00'));
      await tester.pumpAndSettle();
      expect(find.byType(DrilldownScreen), findsOneWidget);
      final drill = tester.widget<DrilldownScreen>(
        find.byType(DrilldownScreen),
      );
      expect(drill.row, DrillRow.income);
      expect(drill.month, YearMonth.now());
      expect(
        drill.filter.statuses,
        containsAll(<TransactionStatus>{
          TransactionStatus.planned,
          TransactionStatus.pending,
        }),
      );
      expect(drill.filter.statuses.length, 2);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Expande Despesas: pago (600,00) e a pagar (300,00) no mês.
      await tester.tap(find.byKey(const ValueKey('proj-expand-Despesas')));
      await tester.pumpAndSettle();
      expect(find.text('Pago'), findsOneWidget);
      expect(find.text('A pagar'), findsOneWidget);
      expect(find.text('600,00'), findsOneWidget);
      expect(find.text('300,00'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('indicadores: recebido + a receber batem com o total de Receitas', (
    tester,
  ) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta'));
      final now = DateTime.now();
      await fc.saveTransaction(
        FinTransaction(
          id: 'ic',
          type: TransactionType.income,
          amount: const Money(100000),
          description: 'Recebido',
          date: now,
          accountId: 'a',
          status: TransactionStatus.completed,
        ),
      );
      await fc.saveTransaction(
        FinTransaction(
          id: 'ip',
          type: TransactionType.income,
          amount: const Money(40000),
          description: 'A receber',
          date: now,
          accountId: 'a',
          status: TransactionStatus.pending,
        ),
      );
    });

    final engine = fc.engine;
    final month = YearMonth.now();
    var realized = Money.zero;
    var pending = Money.zero;
    for (final e in engine.monthEvents(ProjectionFilter.none, month)) {
      if (!e.isIncome) continue;
      if (e.tx.status == TransactionStatus.completed) {
        realized += e.signed;
      } else {
        pending += e.signed;
      }
    }
    final total = engine.monthTotals(ProjectionFilter.none, month).income;
    expect(realized, const Money(100000));
    expect(pending, const Money(40000));
    expect(realized + pending, total);
  });
}
