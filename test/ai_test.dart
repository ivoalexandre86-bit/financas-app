import 'dart:typed_data';

import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/ai_snapshot.dart';
import 'package:financas_app/data/cloud/ai_api.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/assistant/assistant_screen.dart';
import 'package:financas_app/ui/screens/transactions/transaction_form_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

class FakeAi implements AiService {
  String? question;
  String? snapshot;
  int historyLength = -1;

  @override
  Future<IvoAnswer> ask(
    String q,
    String snap,
    List<AiTurn> history, {
    Map<String, String> topics = const {},
    Map<String, String> screens = const {},
  }) async {
    question = q;
    this.topics = topics;
    this.screens = screens;
    snapshot = snap;
    historyLength = history.length;
    if (error != null) throw error!;
    return answer;
  }

  IvoAnswer answer = const IvoAnswer('Seu mês está no azul.');
  Object? error;
  Map<String, String> topics = const {};
  Map<String, String> screens = const {};
  List<IvoDoubt> doubts = [];
  final seen = <String>[];

  @override
  Future<List<IvoDoubt>> answeredDoubts() async => doubts;

  @override
  Future<void> markDoubtsSeen(List<String> ids) async => seen.addAll(ids);

  /// Leitura devolvida por [readReceipt] (nula = não implementado).
  AiReceipt? receipt;
  Uint8List? lastAudio;
  String? lastText;
  final files = <String, (Uint8List, String)>{};
  bool audio = true;

  @override
  Future<AiReceipt> readReceipt({
    Uint8List? bytes,
    String? mimeType,
    String? text,
    Uint8List? audio,
    String? audioType,
  }) async {
    lastAudio = audio;
    lastText = text;
    return receipt ?? (throw UnimplementedError());
  }

  @override
  Future<bool> audioEnabled() async => audio;

  @override
  Future<void> saveReceiptFile(
    String id,
    Uint8List bytes,
    String mimeType,
  ) async => files[id] = (bytes, mimeType);

  @override
  Future<(Uint8List, String)> receiptFile(String id) async => files[id]!;

  Map<String, Object?>? contract;

  @override
  Future<Map<String, Object?>> readContract({
    Uint8List? bytes,
    String? mimeType,
    String? text,
  }) async => contract ?? (throw UnimplementedError());
}

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  test('recibo da IA vira lançamento', () {
    final r = AiReceipt.fromJson({
      'type': 'expense',
      'amount': 4590,
      'description': 'Mercado',
      'date': '2026-10-05',
      'categoryId': 'cat_groceries',
      'accountId': null,
      'cardId': 'c1',
      'installments': 3,
      'notes': '',
    });
    expect(r.amount, const Money(4590));
    expect(r.date, DateTime(2026, 10, 5));
    expect(r.type, TransactionType.expense);
    expect(r.installments, 3);
    expect(const AiTurn(false, 'oi').toJson(), {
      'role': 'assistant',
      'text': 'oi',
    });
  });

  test('retrato traz saldos e meses sem ocultar valores', () async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    Money.hidden = true;
    addTearDown(() => Money.hidden = false);
    final s = buildAiSnapshot(fc.engine);
    expect(s, contains('Saldo total'));
    expect(s, contains(fc.engine.currentMonth.longLabel));
    expect(s, isNot(contains('••••')));
    expect(s, contains(Dates.format(fc.engine.today)));
  });

  Future<FinanceController> pump(
    WidgetTester tester,
    Widget home,
    AiService? ai,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          Provider<AiService?>.value(value: ai),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: home),
      ),
    );
    await tester.pump();
    return fc;
  }

  testWidgets('assistente manda pergunta com o retrato e mostra resposta', (
    tester,
  ) async {
    final ai = FakeAi();
    await pump(tester, const AssistantScreen(), ai);
    await tester.tap(find.text('Como está meu mês?'));
    await tester.pump();
    await tester.pump();
    expect(ai.question, 'Como está meu mês?');
    expect(ai.snapshot, contains('Saldo total'));
    expect(ai.historyLength, 0);
    expect(find.text('Seu mês está no azul.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('assistant-input')),
      'E o mês que vem?',
    );
    await tester.tap(find.byKey(const ValueKey('assistant-ask')));
    await tester.pump();
    await tester.pump();
    expect(ai.historyLength, 2);
    expect(ai.topics['projeto'], isNotNull);
    expect(ai.screens['debts'], 'Patrimônio › Patrimônio › Dívidas e contratos');
    expect(ai.screens['users'], isNull, reason: 'só de administrador');
  });

  Future<void> askIvo(WidgetTester tester, String q) async {
    await tester.enterText(find.byKey(const ValueKey('assistant-input')), q);
    await tester.tap(find.byKey(const ValueKey('assistant-ask')));
    await tester.pumpAndSettle();
  }

  test('resposta do Ivo: situação, fontes e texto sem Markdown', () {
    final a = IvoAnswer.fromJson(const {
      'status': 'nao_sei',
      'answer': 'Toque em **Salvar**.',
      'sources': [
        {'title': 'Projetos', 'anchor': 'projetos'},
      ],
      'topic': 'projeto',
      'screen': 'projects',
      'buttons': ['Novo projeto'],
    });
    expect(a.status, IvoStatus.naoSei);
    expect(a.text, 'Toque em Salvar.');
    expect(a.sources, [('Projetos', 'projetos')]);
    expect(a.topicId, 'projeto');
    expect(a.screenId, 'projects');
    expect(a.buttons, ['Novo projeto']);
    // Servidor ainda na versão anterior: só o texto.
    expect(
      IvoAnswer.fromJson(const {'answer': 'Oi'}).status,
      IvoStatus.responde,
    );
  });

  testWidgets('dúvida de uso vai para a IA, que mostra a fonte e o passo', (
    tester,
  ) async {
    final ai = FakeAi()
      ..answer = const IvoAnswer(
        'Abra o projeto e toque em Investir no projeto.',
        sources: [('Projetos', 'projetos')],
        topicId: 'projeto',
      );
    await pump(tester, const AssistantScreen(), ai);
    await askIvo(tester, 'Como lanço um investimento no projeto?');
    expect(ai.question, 'Como lanço um investimento no projeto?');
    expect(find.text('Manual: Projetos'), findsOneWidget);
    expect(find.text('Mostrar na tela'), findsOneWidget);
    // Falha: passo a passo certo, se houver certeza; senão, o erro.
    ai.error = 'limite do mês';
    await askIvo(tester, 'Como cadastro uma dívida?');
    expect(find.textContaining('limite do mês'), findsOneWidget);
    await askIvo(tester, 'como pagar a fatura');
    expect(
      find.text('Ver a fatura do cartão e registrar o pagamento.'),
      findsOneWidget,
    );
    // A falha não entra no histórico da próxima pergunta.
    ai.error = null;
    await askIvo(tester, 'E agora?');
    expect(ai.historyLength, 5);
  });

  testWidgets('mostra uma vez a dúvida que ganhou resposta', (tester) async {
    final ai = FakeAi()
      ..doubts = [const IvoDoubt('d1', 'Como mudo a cor?', 'Ainda não dá.')];
    await pump(tester, const AssistantScreen(), ai);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Agora tenho a resposta: Ainda não dá.'),
      findsOneWidget,
    );
    expect(ai.seen, ['d1']);
  });

  testWidgets('sem nuvem: Ivo só com passos prontos e sem ler comprovante', (
    tester,
  ) async {
    await pump(tester, const AssistantScreen(), null);
    expect(find.textContaining('Sem a conta na nuvem'), findsOneWidget);
    expect(find.text('Como está meu mês?'), findsNothing);
    await askIvo(tester, 'Como saco o FGTS?');
    expect(find.textContaining('Não tenho essa resposta'), findsOneWidget);
    await pump(tester, const TransactionFormScreen(), null);
    expect(find.byKey(const ValueKey('read-receipt')), findsNothing);
    await pump(tester, const TransactionFormScreen(), FakeAi());
    expect(find.byKey(const ValueKey('read-receipt')), findsOneWidget);
  });
}
