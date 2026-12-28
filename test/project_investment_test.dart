import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/finance_repository.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/projects/project_details_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  late MemoryRepo repo;
  late FinanceController fc;
  final today = Dates.today();
  const k = 100000; // R$ 1.000,00

  Future<void> start() async {
    repo = MemoryRepo();
    fc = FinanceController(repo);
    await fc.load();
    await fc.saveAccount(
      Account(id: 'a', name: 'Conta', initialBalance: const Money(10 * k)),
    );
    await fc.saveAccount(Account(id: 'inv', name: 'Corretora'));
    await fc.saveProject(
      Project(id: 'p', name: 'Reforma', budget: const Money(8 * k)),
    );
  }

  Project project() => fc.data.projectById['p']!;
  ProjectSummary sum() => fc.engine.projectSummary(project());
  Money balance(String id) => fc.engine.accountBalance(id);
  FinTransaction tx(
    String id,
    int cents, {
    TransactionType type = TransactionType.expense,
    String account = 'a',
    String? to,
    TransactionStatus status = TransactionStatus.completed,
  }) => FinTransaction(
    id: id,
    type: type,
    amount: Money(cents),
    description: id,
    date: status == TransactionStatus.completed
        ? today
        : Dates.addDays(today, 10),
    accountId: account,
    destinationAccountId: to,
    status: status,
  );
  Future<void> reserve(int cents, {String account = 'a'}) =>
      fc.reserveForProject(
        'p',
        amount: Money(cents),
        accountId: account,
        date: today,
      );

  group('regras', () {
    setUp(start);

    test('tirar da conta baixa o saldo e conta como pago', () async {
      await fc.investInProject('p', tx('piso', 2 * k));
      expect(balance('a'), const Money(8 * k));
      expect(sum().actual, const Money(2 * k));
      expect(sum().dedicated, const Money(2 * k));
      expect(sum().remaining, const Money(6 * k));
    });

    test('reservar não mexe no saldo nem vira despesa', () async {
      await reserve(3 * k);
      expect(balance('a'), const Money(10 * k));
      expect(fc.data.transactions, isEmpty);
      expect(sum().actual, Money.zero);
      expect(sum().dedicated, const Money(3 * k));
      expect(fc.engine.reservedInAccount('a'), const Money(3 * k));
      // Gravado no projeto: continua depois de reabrir o app.
      final again = FinanceController(repo);
      await again.load();
      expect(again.engine.reservedInAccount('a'), const Money(3 * k));
    });

    test('gasto com a reserva não conta duas vezes; excluir devolve', () async {
      await reserve(3 * k);
      await fc.investInProject(
        'p',
        tx('piso', 2 * k),
        fromReserve: const Money(2 * k),
      );
      expect(sum().actual, const Money(2 * k));
      expect(sum().reserved, const Money(k));
      expect(sum().dedicated, const Money(3 * k));

      // Valor corrigido para menos: a diferença volta para a reserva.
      final t = fc.data.transactions.single;
      await fc.saveTransaction(t.copyWith(amount: const Money(k)));
      expect(sum().dedicated, const Money(3 * k));
      expect(sum().reserved, const Money(2 * k));

      await fc.deleteTransaction(fc.data.transactions.single);
      expect(sum().reserved, const Money(3 * k));
      expect(sum().actual, Money.zero);
    });

    test('gasto previsto segura a reserva até ser pago', () async {
      await reserve(3 * k);
      await fc.investInProject(
        'p',
        tx('piso', 2 * k, status: TransactionStatus.planned),
        fromReserve: const Money(2 * k),
      );
      expect(sum().reserved, const Money(3 * k));
      expect(sum().planned, const Money(2 * k));
      expect(sum().forecastDedicated, const Money(3 * k));
      expect(fc.availableReserve(project(), 'a'), const Money(k));
      await expectLater(reserve(-2 * k), throwsArgumentError);
      await fc.setStatus(
        fc.data.transactions.single,
        TransactionStatus.completed,
      );
      expect(sum().reserved, const Money(k));
      expect(sum().dedicated, const Money(3 * k));
    });

    test('liberar devolve ao saldo livre, até o que está reservado', () async {
      await reserve(3 * k);
      await expectLater(reserve(-4 * k), throwsArgumentError);
      await expectLater(reserve(-k, account: 'inv'), throwsArgumentError);
      await reserve(-k);
      expect(fc.engine.reservedInAccount('a'), const Money(2 * k));
      expect(balance('a'), const Money(10 * k));
    });

    test('transferência conta como guardada até ser gasta ou voltar', () async {
      await fc.investInProject(
        'p',
        tx('aporte', 4 * k, type: TransactionType.transfer, to: 'inv'),
      );
      expect(balance('inv'), const Money(4 * k));
      expect(sum().transferred, const Money(4 * k));
      expect(sum().dedicated, const Money(4 * k));

      await fc.investInProject('p', tx('piso', k, account: 'inv'));
      expect(sum().actual, const Money(k));
      expect(sum().transferred, const Money(3 * k));
      expect(sum().dedicated, const Money(4 * k));

      await fc.investInProject(
        'p',
        tx('volta', k, type: TransactionType.transfer, account: 'inv', to: 'a'),
      );
      expect(sum().dedicated, const Money(3 * k));
    });

    test('reserva e transferência na mesma conta não se misturam', () async {
      await fc.investInProject(
        'p',
        tx('aporte', k, type: TransactionType.transfer, to: 'inv'),
      );
      await reserve(k, account: 'inv');
      await fc.investInProject(
        'p',
        tx('piso', k, account: 'inv'),
        fromReserve: const Money(k),
      );
      expect(sum().reserved, Money.zero);
      expect(sum().transferred, const Money(k));
      expect(sum().dedicated, const Money(2 * k));
    });

    test('sem orçamento não aparece como excedido', () async {
      await fc.saveProject(Project(id: 'q', name: 'Livre'));
      await fc.investInProject('q', tx('x', k));
      final s = fc.engine.projectSummary(fc.data.projectById['q']!);
      expect(s.isOver, isFalse);
      expect(s.progress, 0);
    });

    test('quanto dedicar por mês até a data final', () async {
      await fc.saveProject(
        project().copyWith(endDate: YearMonth.of(today).add(3).lastDay),
      );
      await reserve(4 * k);
      expect(sum().monthlyNeeded(today), const Money(k));
    });

    test('excluir ou arquivar o projeto deixa a reserva livre', () async {
      await reserve(3 * k);
      await fc.saveProject(project().copyWith(archived: true));
      expect(fc.engine.reservedInAccount('a'), Money.zero);
      await fc.saveProject(project().copyWith(archived: false));
      expect(fc.engine.reservedInAccount('a'), const Money(3 * k));
      await fc.deleteProject(project());
      expect(fc.engine.reservedInAccount('a'), Money.zero);
    });

    test('projeto antigo, sem reservas, continua abrindo', () {
      final p = Project.fromJson({'id': 'z', 'name': 'Antigo', 'budget': 5});
      expect(p.reserves, isEmpty);
      expect(repo.stores[Coll.projects]!['p']!.containsKey('reserves'), false);
    });
  });

  testWidgets('reservar e depois gastar usando a reserva pela tela', (
    tester,
  ) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(start);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('pt', 'BR')],
          home: const ProjectDetailsScreen(projectId: 'p'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> entry(String mode, String amount) async {
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('project-entry-$mode')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Valor'),
        amount,
      );
      await tester.tap(find.byKey(const ValueKey('project-entry-account')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Conta').last);
      await tester.pumpAndSettle();
    }

    Future<void> save() async {
      await tester.tap(find.byKey(const ValueKey('project-entry-save')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }

    await entry('reserve', '3000');
    await save();
    expect(find.text('Reservas'), findsOneWidget);
    expect(sum().reserved, const Money(3 * k));

    await entry('spend', '1000');
    expect(
      find.byKey(const ValueKey('project-entry-use-reserve')),
      findsOneWidget,
    );
    await save();
    expect(sum().actual, const Money(k));
    expect(sum().reserved, const Money(2 * k));
    expect(find.text('Usado em Reforma'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
