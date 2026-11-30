import 'package:financas_app/ui/widgets/sort_grid.dart';
import 'package:financas_app/ui/widgets/tx_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Row {
  final String id;
  final String name;
  final String city;
  const _Row(this.id, this.name, this.city);
}

Widget _app(List<_Row> rows) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: SortGrid<_Row>(
        keyPrefix: 't',
        rows: rows,
        rowId: (r) => r.id,
        accent: (_, _) => Colors.cyan,
        onOpen: (_) {},
        noun: ('pessoa', 'pessoas'),
        initialSort: 'name',
        tieBreak: (a, b) => a.id.compareTo(b.id),
        compactRow: (_, r) => Text(r.name),
        footerLabel: (_, l) => Text('Total · ${l.length}'),
        compactFooter: (_, _) => const SizedBox.shrink(),
        columns: [
          SortCol(
            id: 'name',
            label: 'Nome',
            width: 200,
            fill: true,
            text: (r) => r.name,
            compare: (a, b) => a.name.compareTo(b.name),
            cell: (_, r) => GridCell(child: Text(r.name)),
          ),
          SortCol(
            id: 'city',
            label: 'Cidade',
            width: 160,
            text: (r) => r.city,
            compare: (a, b) => a.city.compareTo(b.city),
            cell: (_, r) => GridCell(child: Text(r.city)),
          ),
        ],
      ),
    ),
  ),
);

void main() {
  final rows = [
    for (var i = 0; i < 30; i++)
      _Row(
        '$i',
        'Pessoa ${i.toString().padLeft(2, '0')}',
        i.isEven ? 'São Paulo' : 'Joinville',
      ),
  ];

  testWidgets('conta, pagina, filtra por coluna e oculta colunas', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(rows));

    expect(find.text('30 pessoas'), findsOneWidget);
    // 25 por página: a linha 26 só aparece na página 2.
    expect(find.byKey(const ValueKey('t-row-25')), findsNothing);
    expect(find.text('Página 1 de 2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('t-page-next')));
    await tester.pump();
    expect(find.byKey(const ValueKey('t-row-25')), findsOneWidget);
    expect(find.text('Página 2 de 2'), findsOneWidget);
    // Rodapé soma todas as linhas filtradas, não só a página.
    expect(find.text('Total · 30'), findsOneWidget);

    // Filtrar por coluna, sem acento.
    await tester.tap(find.byKey(const ValueKey('t-col-filters')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('t-filter-city')), 'sao');
    await tester.pump();
    expect(find.text('15 de 30 pessoas'), findsOneWidget);
    expect(find.text('Total · 15'), findsOneWidget);
    expect(find.text('Joinville'), findsNothing);

    // Colunas visíveis: a coluna Cidade some; Nome (principal) fica.
    await tester.tap(find.byKey(const ValueKey('t-columns')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('t-col-city')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('t-sort-city')), findsNothing);
    expect(find.byKey(const ValueKey('t-sort-name')), findsOneWidget);
  });
}
