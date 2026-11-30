import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:financas_app/core/dates.dart';
import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/default_categories.dart';
import 'package:financas_app/data/spreadsheet_io.dart';
import 'package:financas_app/domain/engine/billing_cycle.dart';
import 'package:financas_app/domain/engine/financial_engine.dart';
import 'package:financas_app/domain/import/expense_import.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:flutter_test/flutter_test.dart';

final _today = DateTime(2026, 11, 30);

FinanceData _data() => FinanceData(
  accounts: [Account(id: 'acc_1', name: 'Ivo')],
  cards: [
    // Fecha dia 1: compra em 01/12 já cai na fatura de janeiro.
    CreditCard(id: 'casa', name: 'CARTÃO CASA', closingDay: 1, dueDay: 10),
    CreditCard(
      id: 'brad',
      name: 'Cartão - Bradesco',
      closingDay: 25,
      dueDay: 5,
    ),
  ],
  categories: defaultCategories(),
);

List<List<Object?>> _example(Uint8List bytes) {
  final book = Excel.decodeBytes(bytes);
  return [
    for (final r in book.tables['Exemplo']!.rows) [for (final c in r) c?.value],
  ].map((r) => [for (final v in r) _plain(v)]).toList();
}

Object? _plain(CellValue? v) => switch (v) {
  null => null,
  TextCellValue t => t.value.text,
  IntCellValue i => i.value,
  DoubleCellValue d => d.value,
  DateCellValue d => DateTime(d.year, d.month, d.day),
  DateTimeCellValue d => DateTime(d.year, d.month, d.day),
  _ => '$v',
};

void main() {
  group('Planilha do usuário (cartão da casa)', () {
    // Mesma estrutura do arquivo enviado: Data = mês, Cartão preenchido,
    // Observações com 0,4.
    final table = <List<Object?>>[
      [
        'Data',
        'Descrição',
        'Valor',
        'Categoria',
        'Conta',
        'Cartão',
        'Parcelas',
        'Projeto',
        'Status',
        'Observações',
      ],
      [
        DateTime(2026, 12, 1),
        'fort',
        116.38,
        'Moradia > Supermercado',
        null,
        'CARTÃO CASA',
        null,
        null,
        'Pendente',
        0.4,
      ],
      [
        DateTime(2027, 1, 1),
        'm.lavar',
        250,
        'Moradia > Utensílios Casa',
        null,
        'CARTÃO CASA',
        null,
        null,
        'Pendente',
        0.4,
      ],
    ];

    test('importa no cartão e mostra a fatura de cada compra', () {
      final parsed = ExpenseSheetParser.parse(table, today: _today);
      final plan = ExpenseImportPlanner.plan(
        parsed.rows,
        _data(),
        const ExpenseImportOptions(),
        today: _today,
      );
      expect(plan.valid, hasLength(2));
      // Sem a opção, 01/12 (dia do fechamento) vai para a fatura de janeiro.
      expect(plan.items[0].cardId, 'casa');
      expect(plan.items[0].invoice, YearMonth(2027, 1));
    });

    test('opção "Data = mês da fatura" coloca na fatura do mês', () {
      final parsed = ExpenseSheetParser.parse(table, today: _today);
      final plan = ExpenseImportPlanner.plan(
        parsed.rows,
        _data(),
        const ExpenseImportOptions(dateIsInvoiceMonth: true),
        today: _today,
      );
      expect(plan.items[0].invoice, YearMonth(2026, 12));
      expect(plan.items[0].date, DateTime(2026, 11, 30));
      expect(plan.items[1].invoice, YearMonth(2027, 1));
      final batch = plan.build(
        today: _today,
        existingCategories: _data().categories,
      );
      final card = _data().cards.first;
      expect(
        batch.transactions.map((t) => BillingCycle.invoiceFor(card, t.date)),
        [YearMonth(2026, 12), YearMonth(2027, 1)],
      );
    });

    test('categoria "Pai > Filho" nova vira subcategoria', () {
      final parsed = ExpenseSheetParser.parse([
        ['Data', 'Descrição', 'Valor', 'Categoria', 'Cartão'],
        ['01/12/2026', 'x', 10, 'Moradia > Utensílios Casa', 'CARTÃO CASA'],
      ], today: _today);
      final data = _data();
      final plan = ExpenseImportPlanner.plan(
        parsed.rows,
        data,
        const ExpenseImportOptions(),
        today: _today,
      );
      final batch = plan.build(existingCategories: data.categories);
      final moradia = data.categories.firstWhere(
        (c) => c.name == 'Moradia' && c.parentId == null,
      );
      final child = batch.categories.single;
      expect(child.name, 'Utensílios Casa');
      expect(child.parentId, moradia.id);
    });
  });

  group('Layouts', () {
    test('todos os modelos são lidos de volta (aba Exemplo)', () {
      final data = _data();
      for (final layout in ImportLayout.values) {
        final bytes = SpreadsheetIO.buildTemplate(
          data,
          today: _today,
          layout: layout,
          cardId: 'casa',
          accountId: 'acc_1',
          year: 2027,
          groupName: 'Casa',
          people: const ['Eu', 'Ana'],
        );
        final empty = ExpenseSheetParser.parse(
          SpreadsheetIO.readTable(bytes, 'm.xlsx'),
        );
        expect(empty.fatalError, isNull, reason: layout.name);
        expect(empty.rows, isEmpty, reason: layout.name);

        final ex = ExpenseSheetParser.parse(_example(bytes), today: _today);
        expect(ex.fatalError, isNull, reason: layout.name);
        expect(ex.rows, isNotEmpty, reason: layout.name);
        for (final r in ex.rows) {
          expect(r.errors, isEmpty, reason: '${layout.name} ${r.lineLabel}');
        }
        switch (layout) {
          case ImportLayout.card:
            expect(ex.meta.card, 'CARTÃO CASA');
            final o = ExpenseImportOptions.fromSheet(ex, data);
            expect(o.defaultCardId, 'casa');
            final plan = ExpenseImportPlanner.plan(
              ex.rows,
              data,
              o,
              today: _today,
            );
            expect(plan.invalid, isEmpty);
            expect(plan.items.every((i) => i.cardId == 'casa'), isTrue);
          case ImportLayout.account:
            final o = ExpenseImportOptions.fromSheet(ex, data);
            expect(o.defaultAccountId, 'acc_1');
            expect(
              ExpenseImportPlanner.plan(
                ex.rows,
                data,
                o,
                today: _today,
              ).invalid,
              isEmpty,
            );
          case ImportLayout.yearly:
            expect(ex.monthly, isTrue);
            expect(ex.meta.year, 2027);
            expect(ex.rows.every((r) => r.date!.year == 2027), isTrue);
          case ImportLayout.other:
            expect(ex.suggestedTarget, ImportTarget.other);
            expect(ex.percentPeople, ['Eu', 'Ana']);
          case ImportLayout.shared:
            expect(ex.suggestedTarget, ImportTarget.shared);
            expect(ex.meta.group, 'Casa');
          case ImportLayout.general || ImportLayout.daily:
            final plan = ExpenseImportPlanner.plan(
              ex.rows,
              data,
              const ExpenseImportOptions(defaultAccountId: 'acc_1'),
              today: _today,
            );
            expect(plan.invalid, isEmpty, reason: layout.name);
        }
      }
    });

    test('ano inteiro: uma despesa por mês preenchido', () {
      final parsed = ExpenseSheetParser.parse([
        ['Ano', 2027],
        [],
        [
          'Descrição',
          'Categoria',
          'Pago com',
          'Dia',
          'Jan',
          'Fev',
          'Mar',
          'Dez',
        ],
        ['Internet', 'Moradia', 'Ivo', 10, 99.9, 99.9, null, '120,00'],
        ['Academia', 'Saúde', 'CARTÃO CASA', null, 150, null, null, null],
      ], today: _today);
      expect(parsed.rows, hasLength(4));
      expect(parsed.rows.map((r) => r.date), [
        DateTime(2027, 1, 10),
        DateTime(2027, 2, 10),
        DateTime(2027, 12, 10),
        DateTime(2027, 1, 1),
      ]);
      expect(parsed.rows[2].amount, const Money(12000));
      final plan = ExpenseImportPlanner.plan(
        parsed.rows,
        _data(),
        const ExpenseImportOptions(),
        today: _today,
      );
      expect(plan.invalid, isEmpty);
      expect(plan.items[0].accountId, 'acc_1');
      expect(plan.items[3].cardId, 'casa');
      // Chaves únicas para a seleção na prévia.
      expect(plan.items.map((i) => i.row.key).toSet(), hasLength(4));
    });

    test('fatura informada escolhe a fatura da compra', () {
      final parsed = ExpenseSheetParser.parse([
        ['Cartão', 'CARTÃO CASA'],
        ['Descrição', 'Valor', 'Fatura'],
        ['Óculos', 479.15, '03/2027'],
      ], today: _today);
      final data = _data();
      final plan = ExpenseImportPlanner.plan(
        parsed.rows,
        data,
        ExpenseImportOptions.fromSheet(parsed, data),
        today: _today,
      );
      expect(plan.items.single.invoice, YearMonth(2027, 3));
      expect(plan.items.single.date, DateTime(2027, 2, 28));
    });

    test('outras despesas: % por pessoa, fração do Excel e pessoa nova', () {
      final parsed = ExpenseSheetParser.parse([
        ['Tipo', 'Outras despesas'],
        ['Mês', 'Descrição', 'Valor', '% Eu', '% Ana', '% Bia'],
        ['12/2026', 'Mercado', 300, 0.4, 0.6, null],
        ['01/2027', 'Luz', 100, 50, 30, '20%'],
        ['01/2027', 'Erro', 100, 80, 30, null],
      ], today: _today);
      expect(parsed.suggestedTarget, ImportTarget.other);
      final people = [
        const Person(id: 'me', name: 'Ivo', isMe: true),
        const Person(id: 'ana', name: 'Ana'),
      ];
      final plan = ExpenseImportPlanner.plan(
        parsed.rows,
        _data(),
        const ExpenseImportOptions(target: ImportTarget.other),
        today: _today,
        people: people,
      );
      expect(plan.items[0].personPercents, {'me': 40.0, 'ana': 60.0});
      expect(plan.items[1].newPeople, ['Bia']);
      expect(
        plan.items[2].errors,
        contains('A soma dos percentuais passa de 100%'),
      );
      final batch = plan.buildOther(existingPeople: people);
      expect(batch.people.single.name, 'Bia');
      final luz = batch.otherEntries[1];
      expect(luz.month, YearMonth(2027, 1));
      expect(luz.owedByPerson(), {
        'me': 5000,
        'ana': 3000,
        batch.people.single.id: 2000,
      });
      expect(batch.otherEntries[0].allocations.first.mode, AllocMode.percent);
    });

    test('compartilhada: % de cada participante vira a divisão do grupo', () {
      const group = ShareGroup(
        id: 'g1',
        name: 'Casa',
        ownerId: 'u-ivo',
        members: [
          ShareMember(userId: 'u-ivo', name: 'Ivo Alexandre'),
          ShareMember(userId: 'u-ana', name: 'Ana Paula', email: 'ana@x.com'),
        ],
        categories: [
          ShareCategory(id: 'sc1', name: 'Mercado', percentages: {}),
        ],
      );
      final parsed = ExpenseSheetParser.parse([
        ['Tipo', 'Compartilhada'],
        ['Grupo', 'Casa'],
        [],
        ['Data', 'Descrição', 'Valor', 'Pago com', '% Eu', '% Ana'],
        ['01/12/2026', 'Mercado', 300, 'CARTÃO CASA', 40, 60],
        ['02/12/2026', 'Padaria', 30, 'Ivo', null, null],
        ['03/12/2026', 'Errado', 30, 'Ivo', 40, 40],
      ], today: _today);
      final data = _data();
      final o = ExpenseImportOptions.fromSheet(parsed, data, groups: [group]);
      expect(o.target, ImportTarget.shared);
      expect(o.defaultGroupId, 'g1');
      final plan = ExpenseImportPlanner.plan(
        parsed.rows,
        data,
        o,
        today: _today,
        groups: [group],
        sharedUserId: 'u-ivo',
      );
      expect(plan.items[0].shareOverride, {'u-ivo': 4000, 'u-ana': 6000});
      expect(plan.items[0].shareCategoryId, 'sc1');
      expect(plan.items[1].shareOverride, isNull);
      expect(plan.items[1].isValid, isTrue);
      expect(plan.items[2].isValid, isFalse);
      final batch = plan.build(existingCategories: data.categories);
      expect(batch.shares, hasLength(2));

      // Edição na prévia: corrigir os % da linha com erro.
      final fixed = parsed.rows[2].copyWith(
        percents: {'Eu': 50, 'Ana Paula': 50},
        errors: const [],
      );
      final again = ExpenseImportPlanner.plan(
        [parsed.rows[0], parsed.rows[1], fixed],
        data,
        o,
        today: _today,
        groups: [group],
        sharedUserId: 'u-ivo',
      );
      expect(again.items[2].isValid, isTrue);
      expect(again.items[2].shareOverride, {'u-ivo': 5000, 'u-ana': 5000});
      expect(again.items[2].row.key, parsed.rows[2].key);
    });
  });
}
