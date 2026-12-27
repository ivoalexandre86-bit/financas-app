import 'dart:io';

import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/data/cloud/ai_api.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:financas_app/ui/help/help_catalog.dart';
import 'package:financas_app/ui/screens/transactions/transaction_form_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'ai_test.dart' show FakeAi;
import 'controller_test.dart' show MemoryRepo;

/// Telas que dependem do servidor: sem ele, os botões não aparecem.
const _online = {'whatsapp', 'account-members', 'receipt-capture'};

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    // Letra de verdade: a dos testes é bem mais larga e faz telas que cabem
    // no celular parecerem estouradas.
    final dir = Directory(
      '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts',
    );
    // O nome do arquivo muda entre maiúsculas e minúsculas conforme o SDK.
    final file = dir.existsSync()
        ? dir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.toLowerCase().endsWith('roboto-regular.ttf'))
              .firstOrNull
        : null;
    if (file != null) {
      final bytes = ByteData.sublistView(file.readAsBytesSync());
      await (FontLoader('Roboto')..addFont(Future.value(bytes))).load();
    }
  });

  Future<FinanceController> pumpShell(
    WidgetTester tester,
    Size size, [
    AiService? ai,
  ]) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(Account(id: 'a', name: 'Conta A'));
      await fc.saveAccount(Account(id: 'b', name: 'Conta B'));
      await fc.saveCard(
        CreditCard(
          id: 'c',
          name: 'Cartão',
          closingDay: 25,
          dueDay: 28,
          limit: const Money(500000),
          paymentAccountId: 'a',
        ),
      );
      await fc.saveTransaction(
        FinTransaction(
          id: 'm',
          type: TransactionType.expense,
          amount: const Money(30000),
          description: 'Mercado',
          date: Dates.today(),
          cardId: 'c',
          status: TransactionStatus.pending,
        ),
      );
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(
            create: (_) => AuthController(LocalAuthService()),
          ),
          ChangeNotifierProvider.value(value: fc),
          Provider<AiService?>.value(value: ai),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const AppShell()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    return fc;
  }

  /// Deixa o cursor andar, tocar e digitar.
  Future<void> play(WidgetTester tester) async {
    for (final ms in const [
      340,
      125,
      125,
      125,
      125,
      125,
      125,
      125,
      125,
      300,
      300,
    ]) {
      await tester.pump(Duration(milliseconds: ms));
    }
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  Future<void> start(WidgetTester tester, String topic) async {
    await tester.tap(find.byKey(const ValueKey('help-button')));
    await play(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Escreva sua dúvida…'),
      helpTopicById(topic)!.title,
    );
    await tester.tap(find.byKey(const ValueKey('assistant-ask')));
    await play(tester);
    await tester.ensureVisible(find.text('Mostrar na tela'));
    await play(tester);
    await tester.tap(find.text('Mostrar na tela'));
    await play(tester);
  }

  // A apresentação inicial abre o tour de boas-vindas, sem cursor (ver
  // welcome_tour_test.dart).
  final howTo = helpTopics.where((t) => !t.opensWelcome);

  test('todo tópico tem passos detalhados, exemplo e "Mostrar na tela"', () {
    for (final t in howTo) {
      expect(t.hasTour, isTrue, reason: t.id);
      expect(t.example, isNotNull, reason: t.id);
      expect(t.steps.length, greaterThanOrEqualTo(4), reason: t.id);
      expect(bestHelpTopic(t.title)?.id, t.id, reason: t.title);
      for (final s in t.tour) {
        // Só digita em tela de demonstração.
        if (s.type != null) expect(s.open, isNotNull, reason: s.text);
      }
    }
  });

  testWidgets('botão fica aberto com "Como fazer?"', (tester) async {
    await pumpShell(tester, const Size(390, 800));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('help-button')),
        matching: find.text('Como fazer?'),
      ),
      findsOneWidget,
    );
  });

  for (final (name, size) in const [
    ('computador', Size(1400, 900)),
    ('celular', Size(390, 800)),
  ]) {
    for (final topic in howTo) {
      testWidgets('$name: cursor acha os alvos de "${topic.title}"', (
        tester,
      ) async {
        final fc = await pumpShell(tester, size);
        final before = fc.data;
        await start(tester, topic.id);
        for (var i = 0; i < topic.tour.length; i++) {
          final step = topic.tour[i];
          expect(find.text(step.text), findsOneWidget);
          final screen = topic.tour
              .take(i + 1)
              .lastWhere((s) => s.goto != null)
              .goto;
          if (!_online.contains(screen) || i == 0) {
            expect(
              find.byKey(const ValueKey('coach-cursor')),
              step.targets.isEmpty ? findsNothing : findsOneWidget,
              reason: '${topic.id} passo ${i + 1}: ${step.targets}',
            );
          }
          if (step.type case final typed?) {
            expect(
              find.widgetWithText(TextField, typed),
              findsWidgets,
              reason: '${topic.id} passo ${i + 1}: digitar $typed',
            );
          }
          // O balão cabe na tela, com os botões ao alcance.
          final next = find.byKey(const ValueKey('coach-next'));
          expect(next.hitTestable(), findsOneWidget, reason: step.text);
          expect(tester.takeException(), isNull, reason: step.text);
          await tester.tap(next);
          await play(tester);
        }
        expect(find.byKey(const ValueKey('coach-next')), findsNothing);
        expect(find.byType(TransactionFormScreen), findsNothing);
        expect(find.byType(AppShell), findsOneWidget);
        expect(identical(fc.data, before), isTrue, reason: 'nada é salvo');
      });
    }
  }

  for (final (name, size) in const [
    ('computador', Size(1400, 900)),
    ('celular', Size(390, 800)),
  ]) {
    testWidgets('$name: mostra na tela a resposta sem passo a passo pronto', (
      tester,
    ) async {
      const answer = 'Abra Dívidas e contratos e toque em Novo contrato.';
      final ai = FakeAi()
        ..answer = const IvoAnswer(
          answer,
          sources: [('Dívidas', 'dividas')],
          screenId: 'debts',
          buttons: ['Novo contrato', 'Botão que não está à mostra'],
        );
      await pumpShell(tester, size, ai);
      await tester.tap(find.byKey(const ValueKey('help-button')));
      await play(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Escreva sua dúvida…'),
        'Como cadastro uma dívida?',
      );
      await tester.tap(find.byKey(const ValueKey('assistant-ask')));
      await play(tester);
      await tester.tap(find.text('Mostrar na tela'));
      await play(tester);
      final cursor = find.byKey(const ValueKey('coach-cursor'));
      final next = find.byKey(const ValueKey('coach-next'));
      for (final (text, pointed) in [
        ('No menu, abra Patrimônio › Patrimônio › Dívidas e contratos', true),
        ('Toque em "Novo contrato"', true),
        ('Toque em "Botão que não está à mostra"', false),
        (answer, false),
      ]) {
        expect(find.textContaining(text), findsOneWidget);
        expect(cursor, pointed ? findsOneWidget : findsNothing, reason: text);
        expect(tester.takeException(), isNull);
        await tester.tap(next);
        await play(tester);
      }
      expect(next, findsNothing);
    });
  }

  testWidgets('voltar e sair no meio fecham o formulário de demonstração', (
    tester,
  ) async {
    await pumpShell(tester, const Size(1400, 900));
    await start(tester, 'lancamento');
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('coach-next')));
      await play(tester);
    }
    expect(find.byType(TransactionFormScreen), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('coach-back')));
    await play(tester);
    expect(find.byType(TransactionFormScreen), findsNothing);
    await tester.tap(find.byKey(const ValueKey('coach-next')));
    await play(tester);
    await tester.tap(find.byKey(const ValueKey('coach-exit')));
    await play(tester);
    expect(find.byType(TransactionFormScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
