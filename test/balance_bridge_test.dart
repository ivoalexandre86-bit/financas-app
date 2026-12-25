import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/engine/dashboard_engine.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/engine/projection_filter.dart';
import 'package:financas_app/domain/models/dashboard.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/month_closing.dart';
import 'package:financas_app/ui/screens/home/home_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

// Início × Projeção × gráficos: os números têm de fechar entre si.

const _inc = TransactionType.income, _exp = TransactionType.expense;

FinTransaction _tx(
  String id,
  TransactionType type,
  int cents,
  DateTime date, {
  String? card,
  String description = 'x',
  TransactionStatus status = TransactionStatus.completed,
}) => FinTransaction(
  id: id,
  type: type,
  amount: Money(cents),
  description: description,
  date: date,
  accountId: card == null ? 'a' : null,
  cardId: card,
  status: status,
);

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));
  final nov = YearMonth(2026, 11), dez = YearMonth(2026, 12);

  // Novembro fechado com ajuste e conta zerada por "Ajuste de saldo"; em
  // dezembro, fatura paga inteira com parte de outras pessoas, uma receita a
  // receber e um cartão inativo com fatura em aberto.
  FinancialEngine engine({List<FinTransaction> extra = const []}) =>
      FinancialEngine(
        FinanceData(
          accounts: [Account(id: 'a', name: 'Conta')],
          cards: [
            CreditCard(id: 'c', name: 'Casa', closingDay: 28, dueDay: 3),
            CreditCard(
              id: 'old',
              name: 'Antigo',
              closingDay: 25,
              dueDay: 1,
              active: false,
            ),
          ],
          transactions: [
            _tx('n1', _inc, 100000, DateTime(2026, 11, 1)),
            _tx('n2', _exp, 150000, DateTime(2026, 11, 5)),
            _tx(
              'adj',
              _inc,
              50000,
              DateTime(2026, 11, 25),
              description: FinTransaction.balanceAdjustDescription,
            ),
            _tx('d1', _inc, 200000, DateTime(2026, 12, 1)),
            _tx('d2', _exp, 60000, DateTime(2026, 12, 5)),
            _tx('c1', _exp, 80000, DateTime(2026, 11, 10), card: 'c'),
            _tx('o1', _exp, 30000, DateTime(2026, 11, 10), card: 'old'),
            _tx(
              'd3',
              _inc,
              10000,
              DateTime(2026, 12, 28),
              status: TransactionStatus.planned,
            ),
            ...extra,
          ],
          invoicePayments: [
            InvoicePayment(
              id: 'p',
              cardId: 'c',
              invoiceKey: nov.key,
              accountId: 'a',
              amount: const Money(80000),
              date: DateTime(2026, 12, 3),
            ),
          ],
          monthClosings: [
            MonthClosing(
              month: nov,
              income: const Money(150003),
              expenses: const Money(150000),
              computedIncome: const Money(100000),
              computedExpenses: const Money(150000),
            ),
          ],
        ),
        today: DateTime(2026, 12, 20),
        budgetShares: {FinancialEngine.txKey('c1'): (20000, 80000)},
      );

  test('Disponível não desconta fatura de cartão inativo', () {
    final e = engine();
    expect(e.currentBalance, const Money(60000));
    expect(e.monthPendings(dez).invoices.count, 0);
    expect(e.availableBalance, e.currentBalance);
  });

  test('cada parcela da diferença, e a soma fecha com a Projeção', () {
    for (final extra in [
      <FinTransaction>[],
      [
        _tx(
          'd4',
          _exp,
          7000,
          DateTime(2026, 12, 29),
          status: TransactionStatus.pending,
        ),
      ],
    ]) {
      final b = engine(extra: extra).balanceBridge;
      expect(b.toReceive, const Money(10000));
      expect(b.toPay, Money(extra.isEmpty ? 0 : 7000));
      expect(b.othersShare, const Money(60000));
      expect(b.earlier, const Money(3)); // o ajuste do fechamento
      expect(
        b.current + b.toReceive - b.toPay + b.othersShare + b.earlier,
        b.projected,
      );
    }
  });

  test('gráficos: mês fechado igual à Projeção', () {
    final e = engine();
    final cols = e.projection(MonthRange(nov, dez)).columns;
    const panel = PanelFilter(period: PeriodSpec.relative(-1, 0));
    ChartDataset chart(DataSource s, Dimension x) => DashboardEngine(e).build(
      ChartConfig(
        id: 'c',
        type: ChartType.bar,
        title: 't',
        source: s,
        xAxis: x,
        usePanelPeriod: true,
      ),
      panel: panel,
      reference: dez,
    );
    final both = chart(DataSource.both, Dimension.month);
    List<int> of(String k) => both.series.firstWhere((s) => s.key == k).values;
    expect(of('income'), [for (final c in cols) c.income.cents]);
    expect(of('expense'), [for (final c in cols) c.expenses.cents]);
    expect(chart(DataSource.net, Dimension.month).series.single.values, [
      for (final c in cols) c.net.cents,
    ]);
    // Por categoria: sem o "Ajuste de saldo" do mês fechado.
    expect(
      chart(DataSource.income, Dimension.category).grandTotal,
      100000 + 210000,
    );
  });

  testWidgets('a conta aparece com todas as parcelas', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => showBalanceBridge(c, engine()),
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Parte dos outros nas despesas do mês'), findsOneWidget);
    expect(find.text('Meses anteriores e ajustes'), findsOneWidget);
    expect(find.text('Despesas e faturas do mês a pagar'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
