import 'package:financas_app/domain/engine/basic_calculator.dart';
import 'package:financas_app/domain/models/calc_notes.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/calculator/calculator_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

void main() {
  group('evalCalc', () {
    test('contas básicas e precedência', () {
      expect(evalCalc('2+3×4'), 14);
      expect(evalCalc('(2+3)×4'), 20);
      expect(evalCalc('10÷4'), 2.5);
      // Vírgula sem o zero: ,3 = 0,3; 3, = 3.
      expect(evalCalc('30×,3'), closeTo(9, 1e-9));
      expect(evalCalc(',5+3,'), 3.5);
      expect(evalCalc('1.500,50+0,5'), 1501);
      expect(evalCalc('-5+2'), -3);
      expect(evalCalc('7*3'), 21);
    });
    test('porcentagem como calculadora de mesa', () {
      expect(evalCalc('200+10%'), closeTo(220, 1e-9));
      expect(evalCalc('200-10%'), closeTo(180, 1e-9));
      expect(evalCalc('200×10%'), closeTo(20, 1e-9));
      expect(evalCalc('10%'), closeTo(0.1, 1e-9));
    });
    test('incompleta ou inválida', () {
      expect(evalCalc(''), isNull);
      expect(evalCalc('2+'), isNull);
      expect(evalCalc('5÷0'), isNull);
      expect(evalCalc('(2+3'), isNull);
    });
    test('formatCalc tira ruído e usa vírgula', () {
      expect(formatCalc(0.1 + 0.2), '0,3');
      expect(formatCalc(1234.5), '1.234,5');
      expect(formatCalc(1 / 3), '0,3333333333');
      expect(formatCalc(-0.0), '0');
    });
  });

  test('soma dos valores no fim das linhas', () {
    final r = sumNoteLines(
      'Planejamento\nAluguel 1.500,00\nMercado: 800\nReserva -300\n'
      'R\$250,5\nsem valor aqui',
    );
    expect(r.count, 4);
    expect(r.total, closeTo(2250.5, 1e-9));
  });

  test('anotações e histórico ficam nas preferências do usuário', () {
    final s = const AppSettings().copyWith(
      calculatorNotes: [
        CalcNote(
          id: 'n1',
          title: 'Dezembro',
          text: 'Presentes 500',
          updatedAt: DateTime(2026, 11, 30),
        ).toJson(),
      ],
      calculatorHistory: [
        CalcHistoryEntry('2+2', '4', DateTime(2026, 11, 30)).toJson(),
      ],
    );
    final back = AppSettings.fromJson(s.toJson());
    final notes = CalcNote.listFrom(back.calculatorNotes);
    expect(notes.single.title, 'Dezembro');
    expect(notes.single.text, 'Presentes 500');
    expect(
      CalcHistoryEntry.listFrom(back.calculatorHistory).single.result,
      '4',
    );
  });

  group('tela', () {
    late FinanceController fc;
    Future<void> setup(WidgetTester tester, Size size) async {
      Intl.defaultLocale = 'pt_BR';
      await initializeDateFormatting('pt_BR');
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      fc = FinanceController(MemoryRepo());
      await tester.runAsync(fc.load);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: fc,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const CalculatorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> press(WidgetTester tester, String keys) async {
      for (final k in keys.split('')) {
        await tester.tap(find.byKey(ValueKey('bcalc-$k')));
        await tester.pump();
      }
    }

    testWidgets('calcula, guarda no histórico e leva para a anotação', (
      tester,
    ) async {
      await setup(tester, const Size(1300, 900));
      await press(tester, '200+10%');
      expect(find.text('= 220'), findsOneWidget);
      await press(tester, '=');
      await tester.pumpAndSettle();
      expect(find.text('200+10% = 220'), findsOneWidget);
      expect(fc.calculatorHistory.single.result, '220');

      // Continua a conta a partir do resultado.
      await press(tester, '÷4=');
      await tester.pumpAndSettle();
      expect(fc.calculatorHistory.first.expr, '220÷4');
      expect(fc.calculatorHistory.first.result, '55');

      await tester.tap(find.byKey(const ValueKey('bcalc-to-note')));
      await tester.pumpAndSettle();
      final note = fc.calculatorNotes.single;
      expect(note.text, '220÷4 = 55');

      await tester.enterText(
        find.byKey(const ValueKey('note-text')),
        'Aluguel 1.500\nMercado 800',
      );
      await tester.pump();
      expect(find.text('Soma de 2 linhas: 2.300'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(fc.calculatorNotes.single.text, 'Aluguel 1.500\nMercado 800');
    });

    testWidgets('no celular, calculadora e anotações ficam em abas', (
      tester,
    ) async {
      await setup(tester, const Size(400, 800));
      await press(tester, '9×9=');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bcalc-to-note')));
      await tester.pumpAndSettle();
      expect(fc.calculatorNotes.single.text, '9×9 = 81');
      expect(find.byKey(const ValueKey('note-text')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(find.text('9×9 = 81'), findsOneWidget); // título = 1ª linha
      await tester.tap(find.byKey(const ValueKey('note-new')));
      await tester.pumpAndSettle();
      expect(fc.calculatorNotes, hasLength(2));
    });
  });
}
