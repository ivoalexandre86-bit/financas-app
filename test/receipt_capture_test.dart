import 'dart:typed_data';

import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/cloud/ai_api.dart';
import 'package:financas_app/data/media_capture.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/establishment.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/receipts/establishments_screen.dart';
import 'package:financas_app/ui/screens/receipts/receipt_capture_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'ai_test.dart' show FakeAi;
import 'controller_test.dart' show MemoryRepo;

const cnpj = '11222333000181';
const key = '42261111222333000181650010000123451123456785';

/// Gravador falso: devolve um áudio fixo.
class FakeRecorder extends AudioRecorder {
  bool started = false;
  @override
  bool get supported => true;
  @override
  Future<bool> start() async => started = true;
  @override
  Future<(Uint8List, String)?> stop() async =>
      (Uint8List.fromList([1, 2, 3]), 'audio/webm');
  @override
  void cancel() {}
}

AiReceipt receipt({
  String? establishmentId,
  String? categoryId = 'cat_food',
  String description = 'Mercado Boa Vista',
  String? receiptKey = key,
  Map<String, Object?>? duplicate,
}) => AiReceipt.fromResponse({
  'draft': {
    'type': 'expense',
    'amount': 8740,
    'description': description,
    'date': '2026-11-19',
    'categoryId': categoryId,
    'accountId': 'acc_1',
    'cardId': null,
    'installments': 1,
    'notes': '',
    'merchant': {
      'name': 'Mercado Boa Vista',
      'cnpj': cnpj,
      'establishmentId': establishmentId,
      'matchedBy': establishmentId == null ? null : 'cnpj',
    },
    'receiptKey': ?receiptKey,
    'lineItems': [
      {'description': 'Arroz 5kg', 'quantity': 1, 'total': 3290},
      {'description': 'Feijão', 'quantity': 2, 'total': 1800},
    ],
  },
  'transcript': null,
  'duplicate': duplicate,
});

Future<FinanceController> newController() async {
  final fc = FinanceController(MemoryRepo());
  await fc.load();
  await fc.saveAccount(Account(id: 'acc_1', name: 'Itaú'));
  return fc;
}

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  test('CNPJ, chave da NFC-e e busca no cadastro', () {
    expect(Cnpj.valid('11.222.333/0001-81'), cnpj);
    expect(Cnpj.valid('11.222.333/0001-82'), isNull);
    expect(Cnpj.format(cnpj), '11.222.333/0001-81');
    expect(Cnpj.validKey(key), isTrue);
    expect(Cnpj.fromKey(key), cnpj);
    expect(Cnpj.validKey('${key.substring(0, 43)}0'), isFalse);
    final list = [
      Establishment(
        id: 'e1',
        name: 'Mercado Boa Vista',
        cnpj: cnpj,
        aliases: const ['BOA VISTA SUPERMERCADOS'],
      ),
    ];
    expect(Establishment.match(list, cnpj: cnpj)!.by, MatchBy.cnpj);
    expect(Establishment.match(list, cnpj: '11222333000262')!.by, MatchBy.root);
    expect(
      Establishment.match(list, name: 'Boa Vista Supermercados Ltda.')!.by,
      MatchBy.name,
    );
    expect(Establishment.match(list, name: 'Padaria'), isNull);
    expect(Establishment.titleCase('PADARIA PÃO QUENTE'), 'Padaria Pão Quente');
    final json = list.first.toJson();
    expect(Establishment.fromJson(json).aliases, list.first.aliases);
  });

  test('aprende, atualiza e classifica pelo cadastro', () async {
    final fc = await newController();
    final e = await fc.learnEstablishment(
      name: 'SUPERMERCADO BOA VISTA',
      cnpj: cnpj,
      categoryId: 'cat_groceries',
    );
    expect(e!.name, 'Supermercado Boa Vista');
    expect(fc.establishments, hasLength(1));
    // Sem categoria ou sem nome útil: não cadastra.
    expect(
      await fc.learnEstablishment(name: 'X', categoryId: 'cat_food'),
      isNull,
    );
    expect(await fc.learnEstablishment(name: 'Padaria Sol'), isNull);

    // Outra filial com outro nome: vira apelido e a categoria nova vale.
    final again = await fc.learnEstablishment(
      name: 'BOA VISTA FILIAL CENTRO',
      cnpj: '11222333000262',
      categoryId: 'cat_food',
    );
    expect(again!.id, e.id);
    expect(again.aliases, ['Boa Vista Filial Centro']);
    expect(again.categoryId, 'cat_food');
    expect(again.cnpj, cnpj, reason: 'fica o CNPJ da primeira loja');

    // A descrição digitada já puxa a categoria do cadastro.
    expect(
      fc.ruleCategoryFor('Supermercado Boa Vista', CategoryKind.expense),
      'cat_food',
    );
    expect(
      fc.ruleCategoryFor('Supermercado Boa Vista', CategoryKind.income),
      isNull,
    );

    // Compras antigas com o mesmo nome passam para a categoria e ficam
    // ligadas ao estabelecimento.
    await fc.saveTransaction(
      FinTransaction(
        id: 'tx_old',
        type: TransactionType.expense,
        amount: const Money(1000),
        description: 'Boa Vista Filial Centro',
        categoryId: 'cat_housing',
        date: DateTime(2026, 11, 1),
        accountId: 'acc_1',
      ),
    );
    final est = fc.establishments.single;
    expect(fc.establishmentCandidates(est), hasLength(1));
    expect(await fc.applyEstablishmentCategory(est), 1);
    final tx = fc.data.transactions.single;
    expect(tx.categoryId, 'cat_food');
    expect(tx.establishmentId, est.id);
    expect(fc.establishmentTransactions(est.id), hasLength(1));

    // Repetido: mesmo valor em até 3 dias.
    expect(
      fc.possibleDuplicates(
        amount: const Money(1000),
        date: DateTime(2026, 11, 3),
      ),
      hasLength(1),
    );
    expect(
      fc.possibleDuplicates(
        amount: const Money(1000),
        date: DateTime(2026, 11, 9),
      ),
      isEmpty,
    );

    // Juntar e excluir.
    final other = Establishment(
      id: 'e2',
      name: 'BV Express',
      categoryId: 'cat_food',
    );
    await fc.saveEstablishment(other);
    await fc.mergeEstablishments(other, est);
    expect(fc.establishments.single.aliases, contains('BV Express'));
    await fc.deleteEstablishment(fc.establishments.single);
    expect(fc.establishments, isEmpty);
    expect(fc.data.transactions.single.establishmentId, isNull);
    // CNPJ inválido é recusado.
    expect(
      () => fc.saveEstablishment(
        Establishment(id: 'e3', name: 'Loja', cnpj: '11222333000182'),
      ),
      throwsArgumentError,
    );
  });

  Future<FinanceController> pump(
    WidgetTester tester,
    FakeAi ai, {
    AudioRecorder? recorder,
  }) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = (await tester.runAsync(newController))!;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          Provider<AiService?>.value(value: ai),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: ReceiptCaptureScreen(recorder: recorder),
        ),
      ),
    );
    await tester.pump();
    return fc;
  }

  testWidgets('link da NFC-e: confere, salva e a loja entra no cadastro', (
    tester,
  ) async {
    final ai = FakeAi()..receipt = receipt();
    final fc = await pump(tester, ai);
    await tester.enterText(
      find.byKey(const ValueKey('capture-text')),
      'https://sat.sef.sc.gov.br/nfce/consulta?p=$key|2|1|1|abc',
    );
    await tester.tap(find.byKey(const ValueKey('capture-read-text')));
    await tester.pumpAndSettle();
    expect(ai.lastText, contains(key));
    expect(find.text('Novo: entra no cadastro'), findsOneWidget);
    expect(find.text('CNPJ 11.222.333/0001-81'), findsOneWidget);
    expect(find.text('2 itens do cupom'), findsOneWidget);
    // Itens somam 50,90 e o total é 87,40: aviso de diferença.
    expect(find.textContaining('Itens somam'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('capture-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('merchant')), findsOneWidget);
    expect(find.textContaining('Estabelecimento novo'), findsOneWidget);
    await tester.tap(find.text('Salvar'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.text('Lançado!'), findsOneWidget);
    final est = fc.establishments.single;
    expect(est.cnpj, cnpj);
    expect(est.categoryId, 'cat_food');
    final tx = fc.data.transactions.single;
    expect(tx.establishmentId, est.id);
    expect(tx.receiptKey, key);
    expect(tx.description, 'Mercado Boa Vista');

    // A mesma nota de novo: aviso de repetida e loja já no cadastro.
    ai.receipt = receipt(establishmentId: est.id);
    await tester.tap(find.byKey(const ValueKey('capture-again')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('capture-text')), key);
    await tester.tap(find.byKey(const ValueKey('capture-read-text')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('capture-duplicate')), findsOneWidget);
    expect(find.text('Esta nota já foi lançada'), findsOneWidget);
    expect(find.textContaining('No cadastro'), findsOneWidget);
  });

  testWidgets('áudio: grava, manda para a IA e mostra o que entendeu', (
    tester,
  ) async {
    final recorder = FakeRecorder();
    final ai = FakeAi()
      ..receipt = AiReceipt.fromResponse({
        'draft': {
          'type': 'expense',
          'amount': 3800,
          'description': 'Restaurante Sabor',
          'date': '2026-11-19',
          'categoryId': 'cat_food',
          'accountId': 'acc_1',
          'installments': 1,
          'notes': '',
          'merchant': {'name': 'Restaurante Sabor', 'cnpj': null},
        },
        'transcript': 'almoço 38 reais no restaurante sabor',
      });
    await pump(tester, ai, recorder: recorder);
    await tester.tap(find.byKey(const ValueKey('capture-audio')));
    await tester.pump();
    expect(recorder.started, isTrue);
    expect(find.textContaining('Gravando'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('capture-stop')));
    await tester.pumpAndSettle();
    expect(ai.lastAudio, [1, 2, 3]);
    expect(find.text('"almoço 38 reais no restaurante sabor"'), findsOneWidget);
    expect(find.text('Novo: entra no cadastro'), findsOneWidget);
  });

  testWidgets('cadastro de estabelecimentos: lista e edita', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fc = (await tester.runAsync(() async {
      final fc = await newController();
      await fc.saveEstablishment(
        Establishment(
          id: 'e1',
          name: 'Mercado Boa Vista',
          cnpj: cnpj,
          categoryId: 'cat_groceries',
        ),
      );
      return fc;
    }))!;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const EstablishmentsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mercado Boa Vista'), findsOneWidget);
    expect(find.text('11.222.333/0001-81'), findsOneWidget);
    await tester.tap(find.text('Mercado Boa Vista'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('est-name')), 'Boa Vista');
    await tester.enterText(
      find.byKey(const ValueKey('est-aliases')),
      'BV SUPERMERCADOS\nBOA VISTA LTDA',
    );
    await tester.tap(find.byKey(const ValueKey('est-save')));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final e = fc.establishments.single;
    expect(e.name, 'Boa Vista');
    expect(e.aliases, ['BV SUPERMERCADOS', 'BOA VISTA LTDA']);
    expect(
      fc.matchEstablishment(name: 'bv supermercados')?.establishment.id,
      'e1',
    );
  });
}
