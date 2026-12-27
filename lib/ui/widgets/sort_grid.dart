import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/finance_controller.dart';
import '../theme.dart';
import 'tx_grid.dart';

/// Uma coluna da [SortGrid].
class SortCol<T> {
  final String id;
  final String label;
  final double width;
  final double minWidth;
  final bool right;

  /// Encolhe até [minWidth] antes de a grade rolar na horizontal.
  final bool flexible;

  /// Recebe a sobra de largura (normalmente a descrição).
  final bool fill;

  /// Fundo destacado (coluna de valor).
  final bool highlight;

  /// Não pode ser ocultada em "Colunas visíveis" (a coluna [fill] também
  /// nunca é ocultada).
  final bool locked;

  /// Começa visível (o usuário pode mostrar depois em "Colunas visíveis").
  final bool defaultVisible;
  final Widget Function(BuildContext context, T row) cell;
  final int Function(T a, T b)? compare;
  final Widget Function(BuildContext context, List<T> rows)? footer;

  /// Texto da célula, usado no "Filtrar por coluna". Sem ele a coluna não
  /// tem campo de filtro.
  final String Function(T row)? text;

  const SortCol({
    required this.id,
    required this.label,
    required this.width,
    required this.cell,
    double? minWidth,
    this.right = false,
    this.flexible = false,
    this.fill = false,
    this.highlight = false,
    this.locked = false,
    this.defaultVisible = true,
    this.compare,
    this.footer,
    this.text,
  }) : minWidth = minWidth ?? width;

  bool get alwaysVisible => locked || fill || label.isEmpty;
}

class _Layout<T> {
  final List<(SortCol<T>, double)> cells;
  final double totalWidth;
  const _Layout(this.cells, this.totalWidth);

  static const stripeW = GridLayout.stripeW;
  static const actionW = 40.0;

  /// A sobra vai para a coluna [SortCol.fill]; faltando espaço, as colunas
  /// flexíveis encolhem até o mínimo e depois a grade rola na horizontal.
  factory _Layout.of(double width, List<SortCol<T>> cols) {
    var sum = stripeW + actionW;
    var slack = 0.0;
    for (final c in cols) {
      sum += c.width;
      if (c.flexible) slack += c.width - c.minWidth;
    }
    final extra = width > sum ? width - sum : 0.0;
    final shrink = width < sum && slack > 0
        ? ((sum - width) / slack).clamp(0.0, 1.0)
        : 0.0;
    double sized(SortCol<T> c) {
      if (c.fill && extra > 0) return c.width + extra;
      if (!c.flexible) return c.width;
      return c.width - (c.width - c.minWidth) * shrink;
    }

    return _Layout([
      for (final c in cols) (c, sized(c)),
    ], sum + extra - slack * shrink);
  }
}

/// Minúsculas e sem acentos, para comparar filtros.
String gridNormalize(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString().trim();
}

/// Grade única do app, no mesmo padrão das grades dos outros sistemas do
/// usuário (Gestão de Projetos e Cadastros de logística/Agenda):
///  - moldura neon, cabeçalho escuro ordenável, listra de status e zebra;
///  - barra acima com a contagem ("12 registros" / "3 de 12 registros"),
///    "Filtrar por coluna" e "Por página";
///  - "Colunas visíveis" no canto do cabeçalho (lembradas por grade);
///  - rodapé "Total · N itens" sobre todas as linhas filtradas;
///  - paginação (25/50/100) e linhas compactas (duas linhas) no celular.
class SortGrid<T> extends StatefulWidget {
  /// Prefixo das chaves (`<prefix>-sort-<col>`, `<prefix>-row-<id>`,
  /// `<prefix>-footer`, `<prefix>-columns`, `<prefix>-filter-<col>`,
  /// `<prefix>-page-next`) e nome das colunas salvas.
  final String keyPrefix;
  final List<T> rows;
  final List<SortCol<T>> columns;
  final String Function(T row) rowId;
  final Color Function(BuildContext context, T row) accent;
  final bool Function(T row)? dimmed;
  final ValueChanged<T> onOpen;

  /// Conteúdo da linha no celular (dentro da moldura da grade).
  final Widget Function(BuildContext context, T row) compactRow;

  /// Rótulo do rodapé (vai na coluna [SortCol.fill]).
  final Widget Function(BuildContext context, List<T> rows) footerLabel;

  /// Lado direito do rodapé no celular.
  final Widget Function(BuildContext context, List<T> rows) compactFooter;

  /// Critério de desempate da ordenação.
  final int Function(T a, T b) tieBreak;
  final String initialSort;
  final bool initialAscending;
  final double compactBelow;

  /// Singular e plural do que a grade lista ("conta", "contas").
  final (String, String) noun;

  /// Mostra a barra com contagem, filtros por coluna e "Por página".
  final bool toolbar;

  /// Linhas por página (a primeira é o padrão).
  final List<int> pageSizes;

  const SortGrid({
    super.key,
    required this.keyPrefix,
    required this.rows,
    required this.columns,
    required this.rowId,
    required this.accent,
    required this.onOpen,
    required this.compactRow,
    required this.footerLabel,
    required this.compactFooter,
    required this.tieBreak,
    required this.initialSort,
    this.initialAscending = true,
    this.dimmed,
    this.compactBelow = 760,
    this.noun = ('registro', 'registros'),
    this.toolbar = true,
    this.pageSizes = const [25, 50, 100],
  });

  @override
  State<SortGrid<T>> createState() => _SortGridState<T>();
}

class _SortGridState<T> extends State<SortGrid<T>> {
  late String sort = widget.initialSort;
  late bool ascending = widget.initialAscending;
  late int pageSize = widget.pageSizes.first;
  int page = 0;
  Set<String> hidden = {};
  final Map<String, String> colFilters = {};
  bool showColFilters = false;

  String get _colsKey => '${widget.keyPrefix}-cols';

  FinanceController? get _fc {
    try {
      return Provider.of<FinanceController>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    hidden = {
      for (final c in widget.columns)
        if (!c.defaultVisible && !c.alwaysVisible) c.id,
    };
    final saved = _fc?.gridFilter(_colsKey);
    final list = saved?['hidden'];
    if (list is List) {
      final ids = {for (final c in widget.columns) c.id};
      hidden = {
        for (final v in list)
          if (v is String && ids.contains(v)) v,
      };
    }
  }

  @override
  void didUpdateWidget(covariant SortGrid<T> old) {
    super.didUpdateWidget(old);
    if (old.rows.length != widget.rows.length) page = 0;
  }

  void _setHidden(Set<String> next) {
    setState(() => hidden = next);
    final fc = _fc;
    if (fc == null) return;
    // Mantém a escolha das colunas que não existem nesta visão da grade
    // (ex.: "Tipo" ao agrupar por categoria).
    final ids = {for (final c in widget.columns) c.id};
    final saved = fc.gridFilter(_colsKey)?['hidden'];
    fc.saveGridFilter(_colsKey, {
      'hidden': [
        ...next,
        if (saved is List)
          for (final v in saved)
            if (v is String && !ids.contains(v)) v,
      ],
    });
  }

  void _onSort(SortCol<T> c) => setState(() {
    if (c.id == sort) {
      ascending = !ascending;
    } else {
      sort = c.id;
      ascending = !c.right;
    }
  });

  List<SortCol<T>> get _visibleCols => [
    for (final c in widget.columns)
      if (c.alwaysVisible || !hidden.contains(c.id)) c,
  ];

  Iterable<(SortCol<T>, String)> get _activeFilters sync* {
    for (final c in widget.columns) {
      final term = colFilters[c.id]?.trim() ?? '';
      if (term.isNotEmpty && c.text != null) yield (c, term);
    }
  }

  List<T> get _filtered {
    final active = _activeFilters.toList();
    if (active.isEmpty) return widget.rows;
    return [
      for (final r in widget.rows)
        if (active.every((f) {
          final v = f.$1.text!(r).trim();
          final empty = v.isEmpty || v == '—';
          if (gridNormalize(f.$2) == '(vazio)') return empty;
          return gridNormalize(v).contains(gridNormalize(f.$2));
        }))
          r,
    ];
  }

  List<T> _sorted(List<T> rows) {
    final col = widget.columns.where((c) => c.id == sort).firstOrNull;
    final cmp = col?.compare;
    return [...rows]..sort((a, b) {
      if (cmp != null) {
        final c = cmp(a, b);
        if (c != 0) return ascending ? c : -c;
      }
      return widget.tieBreak(a, b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = _sorted(_filtered);
    final pageCount = rows.isEmpty ? 1 : (rows.length / pageSize).ceil();
    if (page >= pageCount) page = pageCount - 1;
    final pageRows = rows.skip(page * pageSize).take(pageSize).toList();
    final cols = _visibleCols;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - 2;
        final layout = width < widget.compactBelow
            ? null
            : _Layout<T>.of(width, cols);
        final body = <Widget>[
          if (pageRows.isEmpty)
            Padding(
              key: ValueKey('${widget.keyPrefix}-empty'),
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
              child: Text(
                'Nenhum registro corresponde aos filtros.',
                textAlign: TextAlign.center,
                style: context.text.bodySmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ),
          for (final (i, r) in pageRows.indexed)
            GridRowShell(
              key: ValueKey('${widget.keyPrefix}-row-${widget.rowId(r)}'),
              accent: widget.accent(context, r),
              zebra: i.isOdd,
              dimmed: widget.dimmed?.call(r) ?? false,
              height: layout == null ? null : 40,
              onTap: () => widget.onOpen(r),
              child: layout == null
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                      child: Row(
                        children: [
                          Expanded(child: widget.compactRow(context, r)),
                          const Icon(Icons.chevron_right, size: 20),
                        ],
                      ),
                    )
                  : _cells(context, layout, (c) => c.cell(context, r)),
            ),
          if (rows.isNotEmpty) _footer(context, rows, layout),
        ];
        final grid = GridPanel(
          child: layout == null
              ? Column(children: body)
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: layout.totalWidth,
                    child: Column(
                      children: [
                        _header(context, layout),
                        if (showColFilters) _filterRow(context, layout),
                        ...body,
                      ],
                    ),
                  ),
                ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.toolbar) _toolbar(context, rows.length, layout != null),
            grid,
            if (pageCount > 1) _pager(context, pageCount),
          ],
        );
      },
    );
  }

  Widget _toolbar(BuildContext context, int shown, bool wide) {
    final total = widget.rows.length;
    final (one, many) = widget.noun;
    final muted = context.text.bodySmall?.copyWith(
      color: context.colors.onSurfaceVariant,
    );
    final active = _activeFilters.length;
    final canFilter = wide && widget.columns.any((c) => c.text != null);
    final link = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      textStyle: context.text.bodySmall?.copyWith(fontWeight: FontWeight.w600),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        runSpacing: 2,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, right: 6),
            child: Text(
              shown == total
                  ? '$total ${total == 1 ? one : many}'
                  : '$shown de $total $many',
              key: ValueKey('${widget.keyPrefix}-count'),
              style: muted,
            ),
          ),
          if (canFilter)
            TextButton.icon(
              key: ValueKey('${widget.keyPrefix}-col-filters'),
              style: link,
              onPressed: () => setState(() => showColFilters = !showColFilters),
              icon: Icon(
                showColFilters ? Icons.filter_alt_off : Icons.filter_alt,
                size: 16,
              ),
              label: Text(
                (showColFilters
                        ? 'Ocultar filtros por coluna'
                        : 'Filtrar por coluna') +
                    (active > 0 ? ' ($active)' : ''),
              ),
            ),
          if (wide) _columnChooser(context),
          if (active > 0)
            TextButton(
              key: ValueKey('${widget.keyPrefix}-clear-col-filters'),
              style: link,
              onPressed: () => setState(() {
                colFilters.clear();
                page = 0;
              }),
              child: const Text('Limpar filtros das colunas'),
            ),
          if (total > widget.pageSizes.first)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 8),
                Text('Por página', style: muted),
                const SizedBox(width: 6),
                DropdownButton<int>(
                  key: ValueKey('${widget.keyPrefix}-page-size'),
                  value: pageSize,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  style: context.text.bodySmall,
                  items: [
                    for (final n in widget.pageSizes)
                      DropdownMenuItem(value: n, child: Text('$n')),
                  ],
                  onChanged: (n) => setState(() {
                    pageSize = n ?? pageSize;
                    page = 0;
                  }),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _pager(BuildContext context, int pageCount) {
    Widget btn(String key, IconData icon, String tip, int? to) => IconButton(
      key: ValueKey('${widget.keyPrefix}-page-$key'),
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 20),
      onPressed: to == null ? null : () => setState(() => page = to),
    );
    final first = page == 0;
    final last = page >= pageCount - 1;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Página ${page + 1} de $pageCount',
              style: context.text.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ),
          btn('first', Icons.first_page, 'Primeira página', first ? null : 0),
          btn(
            'prev',
            Icons.chevron_left,
            'Página anterior',
            first ? null : page - 1,
          ),
          btn(
            'next',
            Icons.chevron_right,
            'Próxima página',
            last ? null : page + 1,
          ),
          btn(
            'last',
            Icons.last_page,
            'Última página',
            last ? null : pageCount - 1,
          ),
        ],
      ),
    );
  }

  Widget _cells(
    BuildContext context,
    _Layout<T> layout,
    Widget Function(SortCol<T>) cell,
  ) {
    final p = GridPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (c, w) in layout.cells)
          SizedBox(
            width: w,
            child: c.highlight
                ? ColoredBox(color: p.valueBg, child: cell(c))
                : cell(c),
          ),
        SizedBox(
          width: _Layout.actionW,
          child: Icon(Icons.chevron_right, size: 20, color: p.neon),
        ),
      ],
    );
  }

  Widget _header(BuildContext context, _Layout<T> layout) {
    final p = GridPalette.of(context);
    Widget cell(SortCol<T> c) {
      final active = c.id == sort;
      final sortable = c.compare != null;
      return InkWell(
        key: ValueKey('${widget.keyPrefix}-sort-${c.id}'),
        onTap: sortable ? () => _onSort(c) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: c.right
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  c.label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelSmall?.copyWith(
                    color: active ? p.neon : p.headerText,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              if (sortable) ...[
                const SizedBox(width: 2),
                Icon(
                  active
                      ? (ascending
                            ? Icons.arrow_drop_up
                            : Icons.arrow_drop_down)
                      : Icons.unfold_more,
                  size: active ? 18 : 13,
                  color: active ? p.neon : p.headerText.withValues(alpha: 0.45),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Container(
      height: 38,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: p.header),
        border: Border(bottom: BorderSide(color: p.neon, width: 2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: _Layout.stripeW),
          for (final (c, w) in layout.cells) SizedBox(width: w, child: cell(c)),
          const SizedBox(width: _Layout.actionW),
        ],
      ),
    );
  }

  /// Botão "Colunas" (colunas visíveis) na barra acima da grade, sempre à
  /// vista mesmo quando a grade rola na horizontal.
  Widget _columnChooser(BuildContext context) {
    final p = GridPalette.of(context);
    final optional = widget.columns.where((c) => !c.alwaysVisible).toList();
    if (optional.isEmpty) return const SizedBox.shrink();
    return MenuAnchor(
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: Text(
            'Colunas visíveis',
            style: context.text.labelSmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ),
        for (final c in widget.columns)
          CheckboxMenuButton(
            key: ValueKey('${widget.keyPrefix}-col-${c.id}'),
            value: c.alwaysVisible || !hidden.contains(c.id),
            closeOnActivate: false,
            onChanged: c.alwaysVisible
                ? null
                : (v) => _setHidden(
                    v == true ? ({...hidden}..remove(c.id)) : {...hidden, c.id},
                  ),
            child: Text(c.label),
          ),
        const Divider(height: 8),
        MenuItemButton(
          key: ValueKey('${widget.keyPrefix}-cols-all'),
          onPressed: hidden.isEmpty ? null : () => _setHidden({}),
          child: Text(
            'Mostrar todas',
            style: TextStyle(color: p.neon, fontWeight: FontWeight.w600),
          ),
        ),
      ],
      builder: (context, controller, _) => TextButton.icon(
        key: ValueKey('${widget.keyPrefix}-columns'),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: context.text.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        icon: const Icon(Icons.view_column_outlined, size: 16),
        label: Text(
          hidden.isEmpty ? 'Colunas' : 'Colunas (${hidden.length} ocultas)',
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  /// Linha de campos "Filtrar…" logo abaixo do cabeçalho.
  Widget _filterRow(BuildContext context, _Layout<T> layout) {
    final p = GridPalette.of(context);
    Widget cell(SortCol<T> c) {
      if (c.text == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        child: TextFormField(
          key: ValueKey('${widget.keyPrefix}-filter-${c.id}'),
          initialValue: colFilters[c.id] ?? '',
          onChanged: (v) => setState(() {
            colFilters[c.id] = v;
            page = 0;
          }),
          style: context.text.bodySmall?.copyWith(color: Colors.white),
          cursorColor: p.neon,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Filtrar…',
            hintStyle: context.text.bodySmall?.copyWith(
              color: p.headerText.withValues(alpha: 0.45),
            ),
            filled: true,
            fillColor: p.header.first,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 8,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF334155)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF334155)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: BorderSide(color: p.neon),
            ),
          ),
        ),
      );
    }

    return Container(
      key: ValueKey('${widget.keyPrefix}-filter-row'),
      color: p.header.last,
      child: Row(
        children: [
          const SizedBox(width: _Layout.stripeW),
          for (final (c, w) in layout.cells) SizedBox(width: w, child: cell(c)),
          const SizedBox(width: _Layout.actionW),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context, List<T> rows, _Layout<T>? layout) {
    final p = GridPalette.of(context);
    final decoration = BoxDecoration(
      color: p.neon.withValues(alpha: 0.06),
      border: Border(
        top: BorderSide(color: p.neon.withValues(alpha: 0.5), width: 1),
      ),
    );
    final key = ValueKey('${widget.keyPrefix}-footer');
    if (layout == null) {
      return Container(
        key: key,
        decoration: decoration,
        padding: const EdgeInsets.fromLTRB(13, 10, 16, 10),
        child: Row(
          children: [
            Expanded(child: widget.footerLabel(context, rows)),
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: widget.compactFooter(context, rows),
              ),
            ),
          ],
        ),
      );
    }
    // O rótulo ocupa a coluna de descrição e as vizinhas sem total.
    final cells = <Widget>[];
    final list = layout.cells;
    for (var i = 0; i < list.length; i++) {
      final (c, w) = list[i];
      if (c.fill) {
        var width = w;
        while (i + 1 < list.length &&
            list[i + 1].$1.footer == null &&
            !list[i + 1].$1.highlight) {
          width += list[++i].$2;
        }
        cells.add(
          SizedBox(
            width: width,
            child: GridCell(child: widget.footerLabel(context, rows)),
          ),
        );
        continue;
      }
      final f = c.footer;
      final cell = f == null
          ? const SizedBox.shrink()
          : GridCell(right: c.right, child: f(context, rows));
      cells.add(
        SizedBox(
          width: w,
          child: c.highlight ? ColoredBox(color: p.valueBg, child: cell) : cell,
        ),
      );
    }
    return Container(
      key: key,
      height: 42,
      decoration: decoration,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: _Layout.stripeW),
          ...cells,
          const SizedBox(width: _Layout.actionW),
        ],
      ),
    );
  }
}

/// Estilo do rótulo do rodapé ("Total · 3 itens").
TextStyle? gridFooterLabelStyle(BuildContext context) =>
    context.text.labelLarge?.copyWith(fontWeight: FontWeight.w700);

/// Indicadores no topo da tela: dois por linha em telas estreitas (pela
/// largura realmente disponível, descontando o menu lateral).
class KpiWrap extends StatelessWidget {
  final List<Widget> Function(double width) children;
  final double width;
  const KpiWrap({super.key, required this.children, this.width = 200});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Wrap(
      spacing: 10,
      runSpacing: 10,
      children: children(
        box.maxWidth < 760 ? ((box.maxWidth - 10) / 2).floorToDouble() : width,
      ),
    ),
  );
}
