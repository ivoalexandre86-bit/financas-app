import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../domain/models/other_entry.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/tx_grid.dart';
import '../cards/invoice_purchases.dart' show GlowDot;
import 'other_entries.dart' show payStatusColor;
import '../shared/split_inline.dart';
import 'other_shared.dart';
import 'sim_common.dart';

/// Valores de um lançamento usados nas colunas e no rodapé.
class _Row {
  final OtherEntry e;
  final OtherSource source;
  final int assigned, received, outstanding, iOwe;
  final PayStatus? status;

  /// Despesa compartilhada da linha (nulo nas outras despesas).
  final SharedRowMeta? meta;
  _Row._(this.e, this.source, OtherRowValues v, this.meta)
    : assigned = v.assigned,
      received = v.received,
      outstanding = v.outstanding,
      iOwe = v.iOwe,
      status = v.status;
  factory _Row(OtherEntry e, Set<String> me, OtherExtras x) =>
      _Row._(e, x.sourceOf(e), OtherRowValues.of(e, me, x), x.meta(e));
}

enum OtherCol {
  source('Tipo', 150),
  description('Descrição', 220, minWidth: 140, flexible: true),
  month('Mês', 80),
  due('Vencimento', 104),
  people('Pessoas', 170, minWidth: 110, flexible: true),
  linked('Orçamento', 96),
  amount('Valor', 120, right: true),
  assigned('Outros', 116, right: true),
  received('Recebido', 116, right: true),
  outstanding('A receber', 116, right: true),
  status('Situação', 116);

  final String label;
  final double width;
  final double minWidth;
  final bool right;
  final bool flexible;
  const OtherCol(
    this.label,
    this.width, {
    double? minWidth,
    this.right = false,
    this.flexible = false,
  }) : minWidth = minWidth ?? width;
}

const _splitPeopleW = 340.0;
const _splitPeopleMin = 220.0;

class _Layout {
  final List<(OtherCol, double)> cells;
  final double totalWidth;
  const _Layout(this.cells, this.totalWidth);

  static const stripeW = GridLayout.stripeW;
  static const actionW = 76.0;

  /// A sobra vai para a descrição; faltando espaço, descrição e pessoas
  /// encolhem até o mínimo e depois a grade rola na horizontal.
  factory _Layout.of(double width, List<OtherCol> cols, {bool split = false}) {
    // Com compartilhadas, "Pessoas" mostra % e valor de cada um.
    double base(OtherCol c) =>
        split && c == OtherCol.people ? _splitPeopleW : c.width;
    double min(OtherCol c) =>
        split && c == OtherCol.people ? _splitPeopleMin : c.minWidth;
    var sum = stripeW + actionW;
    var slack = 0.0;
    for (final c in cols) {
      sum += base(c);
      if (c.flexible) slack += base(c) - min(c);
    }
    final extra = width > sum ? width - sum : 0.0;
    final shrink = width < sum && slack > 0
        ? ((sum - width) / slack).clamp(0.0, 1.0)
        : 0.0;
    double sized(OtherCol c) {
      if (c == OtherCol.description && extra > 0) return base(c) + extra;
      if (!c.flexible) return base(c);
      return base(c) - (base(c) - min(c)) * shrink;
    }

    return _Layout([
      for (final c in cols) (c, sized(c)),
    ], sum + extra - slack * shrink);
  }
}

/// Lançamentos de "Outras despesas/receitas" numa grade única, com
/// ordenação por coluna e rodapé com os totais.
class OtherGrid extends StatefulWidget {
  final List<OtherEntry> entries;
  final bool isIncome;
  final ValueChanged<OtherEntry> onOpen;

  /// Despesas compartilhadas misturadas na grade (nomes e valores delas).
  final OtherExtras extras;

  /// Mostra a coluna "Tipo" (Outra despesa / Compartilhada).
  final bool showSource;

  /// Níveis de agrupamento, na ordem (vazio = lista simples). Cada nível
  /// vira uma linha de cabeçalho com subtotais que recolhe ao toque.
  final List<OtherGroupBy> groupBy;
  const OtherGrid({
    super.key,
    required this.entries,
    required this.isIncome,
    required this.onOpen,
    this.extras = OtherExtras.none,
    this.showSource = false,
    this.groupBy = const [],
  });

  @override
  State<OtherGrid> createState() => _OtherGridState();
}

class _OtherGridState extends State<OtherGrid> {
  OtherCol sort = OtherCol.month;
  bool ascending = true;

  /// Lançamentos com os valores por pessoa abertos na própria grade.
  final expanded = <String>{};

  /// Grupos recolhidos (caminho dos níveis, ex.: "k:nubank/1").
  final collapsed = <String>{};

  void _toggleGroup(String path) => setState(
    () => collapsed.contains(path)
        ? collapsed.remove(path)
        : collapsed.add(path),
  );

  void _toggle(String id) => setState(
    () => expanded.contains(id) ? expanded.remove(id) : expanded.add(id),
  );

  List<OtherCol> get _cols => [
    for (final c in OtherCol.values)
      if (!(widget.isIncome && c == OtherCol.assigned) &&
          (widget.showSource || c != OtherCol.source))
        c,
  ];

  void _onSort(OtherCol c) => setState(() {
    if (c == sort) {
      ascending = !ascending;
    } else {
      sort = c;
      ascending = !c.right;
    }
  });

  int _cmp(_Row a, _Row b, String Function(OtherEntry) people) {
    int text(String x, String y) => x.toLowerCase().compareTo(y.toLowerCase());
    final c = switch (sort) {
      OtherCol.source => a.source.index.compareTo(b.source.index),
      OtherCol.description => text(a.e.description, b.e.description),
      OtherCol.month => a.e.month.compareTo(b.e.month),
      OtherCol.due => (a.e.dueDate ?? a.e.month.lastDay).compareTo(
        b.e.dueDate ?? b.e.month.lastDay,
      ),
      OtherCol.people => text(people(a.e), people(b.e)),
      OtherCol.linked => (a.e.linked ? 0 : 1).compareTo(b.e.linked ? 0 : 1),
      OtherCol.amount => a.e.amount.compareTo(b.e.amount),
      OtherCol.assigned => a.assigned.compareTo(b.assigned),
      OtherCol.received => a.received.compareTo(b.received),
      OtherCol.outstanding => (a.outstanding - a.iOwe).compareTo(
        b.outstanding - b.iOwe,
      ),
      OtherCol.status => (a.status?.index ?? 9).compareTo(b.status?.index ?? 9),
    };
    final r = ascending ? c : -c;
    if (r != 0) return r;
    final m = a.e.month.compareTo(b.e.month);
    return m != 0 ? m : text(a.e.description, b.e.description);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final x = widget.extras;
    final me = {...fc.meIds, ...x.meIds};
    // Mesmo nome para os cadastros vinculados ao mesmo usuário.
    final who = PersonUnifier.of(fc.people, x);
    String people(OtherEntry e) => {
      for (final s in e.shares())
        who.labelOf(who.keyOf(s.personId)) ??
            x.name(s.personId) ??
            fc.personById(s.personId)?.name ??
            '?',
    }.join(', ');
    final rows = [for (final e in widget.entries) _Row(e, me, x)]
      ..sort((a, b) => _cmp(a, b, people));
    final sc = widget.groupBy.isEmpty ? null : sharedControllerOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - 2;
        final compact = width < 760;
        final layout = compact
            ? null
            : _Layout.of(width, _cols, split: x.shared.isNotEmpty);
        var zebra = 0;
        List<Widget> lines(_Row r) {
          final i = zebra++;
          return [
            layout == null
                ? _CompactRow(
                    r: r,
                    index: i,
                    people: people(r.e),
                    isIncome: widget.isIncome,
                    showSource: widget.showSource,
                    expanded: expanded.contains(r.e.id),
                    onToggle: () => _toggle(r.e.id),
                    onOpen: () => widget.onOpen(r.e),
                  )
                : _GridRow(
                    r: r,
                    index: i,
                    layout: layout,
                    people: people(r.e),
                    expanded: expanded.contains(r.e.id),
                    onToggle: () => _toggle(r.e.id),
                    onOpen: () => widget.onOpen(r.e),
                  ),
            if (expanded.contains(r.e.id))
              _Shares(
                e: r.e,
                isIncome: widget.isIncome,
                extras: x,
                width: layout?.totalWidth,
                onOpen: () => widget.onOpen(r.e),
              ),
          ];
        }

        // Tabela dinâmica: um cabeçalho com subtotais por grupo, nível a
        // nível; as linhas mantêm a ordenação escolhida dentro do grupo.
        List<Widget> grouped(List<_Row> rs, int depth, String path) {
          if (depth >= widget.groupBy.length) {
            return [for (final r in rs) ...lines(r)];
          }
          final by = widget.groupBy[depth];
          final groups = <String, (String, List<_Row>)>{};
          for (final r in rs) {
            final (k, label) = otherGroupKeyOf(by, r.e, x, fc, sc, r.status);
            (groups[k] ??= (label, <_Row>[])).$2.add(r);
          }
          final keys = groups.keys.toList()..sort();
          return [
            for (final k in keys) ...[
              _GroupHeader(
                path: '$path/$k',
                by: by,
                label: groups[k]!.$1,
                depth: depth,
                rows: groups[k]!.$2,
                layout: layout,
                isIncome: widget.isIncome,
                collapsed: collapsed.contains('$path/$k'),
                onToggle: () => _toggleGroup('$path/$k'),
              ),
              if (!collapsed.contains('$path/$k'))
                ...grouped(groups[k]!.$2, depth + 1, '$path/$k'),
            ],
          ];
        }

        final body = <Widget>[
          ...grouped(rows, 0, ''),
          _Footer(rows: rows, layout: layout, isIncome: widget.isIncome),
        ];
        return GridPanel(
          child: layout == null
              ? Column(children: body)
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: layout.totalWidth,
                    child: Column(
                      children: [
                        _Header(
                          layout: layout,
                          sort: sort,
                          ascending: ascending,
                          isIncome: widget.isIncome,
                          onSort: _onSort,
                        ),
                        ...body,
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}

String _label(OtherCol c, bool isIncome) => switch (c) {
  OtherCol.people when isIncome => 'Quem paga',
  OtherCol.amount when isIncome => 'Previsto',
  _ => c.label,
};

class _Header extends StatelessWidget {
  final _Layout layout;
  final OtherCol sort;
  final bool ascending;
  final bool isIncome;
  final ValueChanged<OtherCol> onSort;
  const _Header({
    required this.layout,
    required this.sort,
    required this.ascending,
    required this.isIncome,
    required this.onSort,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    Widget cell(OtherCol c) {
      final active = c == sort;
      return InkWell(
        key: ValueKey('oe-sort-${c.name}'),
        onTap: () => onSort(c),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: c.right
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  _label(c, isIncome).toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelSmall?.copyWith(
                    color: active ? p.neon : p.headerText,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                active
                    ? (ascending ? Icons.arrow_drop_up : Icons.arrow_drop_down)
                    : Icons.unfold_more,
                size: active ? 18 : 13,
                color: active ? p.neon : p.headerText.withValues(alpha: 0.45),
              ),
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
}

Widget _status(BuildContext context, PayStatus? s) => NeonStatus(
  label: s?.label ?? 'Sem divisão',
  color: payStatusColor(context, s),
  done: s == PayStatus.paid,
);

class _GridRow extends StatelessWidget {
  final _Row r;
  final int index;
  final _Layout layout;
  final String people;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  const _GridRow({
    required this.r,
    required this.index,
    required this.layout,
    required this.people,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final e = r.e;
    final p = GridPalette.of(context);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final tab = context.text.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w600,
    );
    Widget money(int v, {TextStyle? style, Color? color}) => v == 0
        ? Text('—', style: subtle)
        : Text(
            fmtCents(v),
            style: (style ?? context.text.bodySmall)?.copyWith(color: color),
          );
    Widget cell(OtherCol c) => switch (c) {
      OtherCol.source => GridCell(child: SourceTag(r.source)),
      OtherCol.description => GridCell(
        child: Text(
          [
            e.description,
            if (e.inSeries)
              '(${e.seriesKind?.label ?? ''} ${e.seriesLabel})'.replaceAll(
                '( ',
                '(',
              ),
          ].join(' '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.text.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            decoration: e.isDeleted ? TextDecoration.lineThrough : null,
          ),
        ),
      ),
      OtherCol.month => GridCell(
        child: Text(
          e.month.shortLabel,
          style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
      OtherCol.due => GridCell(
        child: Text(
          e.dueDate == null ? '—' : Dates.format(e.dueDate!),
          style: tab,
        ),
      ),
      OtherCol.people when r.meta != null => GridCell(
        child: ExpenseSplitInline(expense: r.meta!.expense),
      ),
      OtherCol.people => GridCell(
        child: Text(
          people.isEmpty ? '—' : people,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: people.isEmpty ? subtle : context.text.bodySmall,
        ),
      ),
      OtherCol.linked => GridCell(
        child: Tooltip(
          message: !e.linked
              ? 'Não vinculado'
              : e.linkMineOnly
              ? 'Vinculado só pela minha parte'
              : 'Vinculado ao orçamento',
          child: Row(
            children: [
              Icon(
                e.linked ? Icons.link : Icons.link_off,
                size: 16,
                color: e.linked ? context.fin.positive : context.fin.subtle,
              ),
              const SizedBox(width: 4),
              Text(
                !e.linked
                    ? 'Não'
                    : e.linkMineOnly
                    ? 'Minha parte'
                    : 'Sim',
                style: subtle,
              ),
            ],
          ),
        ),
      ),
      OtherCol.amount => GridCell(
        right: true,
        background: p.valueBg,
        child: Text(
          fmtCents(e.amount),
          style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
      ),
      OtherCol.assigned => GridCell(right: true, child: money(r.assigned)),
      OtherCol.received => GridCell(
        right: true,
        child: money(r.received, color: context.fin.positive),
      ),
      OtherCol.outstanding when r.iOwe > 0 => GridCell(
        right: true,
        child: Tooltip(
          message: 'Quanto você ainda deve a quem pagou',
          child: Text(
            'devo ${fmtCents(r.iOwe)}',
            style: context.text.bodySmall?.copyWith(
              color: context.fin.negative,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      OtherCol.outstanding => GridCell(
        right: true,
        child: money(
          r.outstanding,
          color: context.fin.negative,
          style: context.text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
      OtherCol.status => GridCell(child: _status(context, r.status)),
    };

    return GridRowShell(
      key: ValueKey('oe-row-${e.id}'),
      accent: payStatusColor(context, r.status),
      zebra: index.isOdd,
      dimmed: e.isDeleted,
      selected: expanded,
      height: 40,
      onTap: onOpen,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (c, w) in layout.cells) SizedBox(width: w, child: cell(c)),
          SizedBox(
            width: _Layout.actionW,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _ExpandButton(id: e.id, expanded: expanded, onTap: onToggle),
                Icon(Icons.chevron_right, size: 20, color: p.neon),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Linha no celular: duas linhas com o resumo.
class _CompactRow extends StatelessWidget {
  final _Row r;
  final int index;
  final String people;
  final bool isIncome;
  final bool showSource;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onOpen;
  const _CompactRow({
    required this.r,
    required this.index,
    required this.people,
    required this.isIncome,
    required this.showSource,
    required this.expanded,
    required this.onToggle,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final e = r.e;
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return GridRowShell(
      key: ValueKey('oe-row-${e.id}'),
      accent: payStatusColor(context, r.status),
      zebra: index.isOdd,
      dimmed: e.isDeleted,
      selected: expanded,
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        child: Row(
          children: [
            if (showSource)
              Tooltip(
                message: r.source.single,
                child: Icon(
                  r.source.icon,
                  size: 16,
                  color: _sourceColor(context, r.source),
                ),
              )
            else
              Icon(
                e.linked ? Icons.link : Icons.link_off,
                size: 16,
                color: e.linked ? context.fin.positive : context.fin.subtle,
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    e.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      decoration: e.isDeleted
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                  Text(
                    [
                      if (showSource) r.source.single,
                      e.month.shortLabel,
                      if (e.inSeries)
                        '${e.seriesKind?.label ?? ''} ${e.seriesLabel}'.trim(),
                      if (e.dueDate != null)
                        'vence ${Dates.format(e.dueDate!)}',
                      if (r.outstanding > 0)
                        '${isIncome ? 'a receber' : 'falta'} '
                            '${fmtCents(r.outstanding)}',
                      if (r.iOwe > 0) 'devo ${fmtCents(r.iOwe)}',
                    ].join(' · '),
                    style: subtle,
                  ),
                  if (r.meta != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: ExpenseSplitInline(expense: r.meta!.expense),
                    )
                  else if (people.isNotEmpty)
                    Text(
                      people,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subtle,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  fmtCents(e.amount),
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                _status(context, r.status),
              ],
            ),
            _ExpandButton(id: e.id, expanded: expanded, onTap: onToggle),
          ],
        ),
      ),
    );
  }
}

/// Totais dos lançamentos exibidos (excluídos não somam).
class _Footer extends StatelessWidget {
  final List<_Row> rows;
  final _Layout? layout;
  final bool isIncome;
  const _Footer({
    required this.rows,
    required this.layout,
    required this.isIncome,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    final live = rows.where((r) => !r.e.isDeleted).toList();
    int sum(int Function(_Row) f) => live.fold(0, (a, r) => a + f(r));
    final total = sum((r) => r.e.amount);
    final outstanding = sum((r) => r.outstanding);
    final small = context.text.bodySmall?.copyWith(fontWeight: FontWeight.w700);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w800,
      color: p.neon,
    );
    final noun = isIncome ? 'receita' : 'despesa';
    final label = Text(
      'Total · ${live.length} ${live.length == 1 ? noun : '${noun}s'}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    );
    final decoration = BoxDecoration(
      color: p.neon.withValues(alpha: 0.06),
      border: Border(
        top: BorderSide(color: p.neon.withValues(alpha: 0.5), width: 1),
      ),
    );
    final l = layout;
    if (l == null) {
      return Container(
        key: const ValueKey('oe-footer'),
        decoration: decoration,
        padding: const EdgeInsets.fromLTRB(13, 10, 16, 10),
        child: Row(
          children: [
            Expanded(child: label),
            if (outstanding > 0) ...[
              Text(
                isIncome ? 'a receber ' : 'falta ',
                style: context.text.bodySmall,
              ),
              Text(fmtCents(outstanding), style: small),
              const SizedBox(width: 10),
            ],
            Text(fmtCents(total), style: strong),
          ],
        ),
      );
    }
    Widget money(int v) =>
        v == 0 ? const SizedBox.shrink() : Text(fmtCents(v), style: small);
    Widget cell(OtherCol c) => switch (c) {
      OtherCol.description => GridCell(child: label),
      OtherCol.amount => GridCell(
        right: true,
        background: p.valueBg,
        child: Text(fmtCents(total), style: strong),
      ),
      OtherCol.assigned => GridCell(
        right: true,
        child: money(sum((r) => r.assigned)),
      ),
      OtherCol.received => GridCell(
        right: true,
        child: money(sum((r) => r.received)),
      ),
      OtherCol.outstanding => GridCell(right: true, child: money(outstanding)),
      _ => const SizedBox.shrink(),
    };
    return Container(
      key: const ValueKey('oe-footer'),
      height: 42,
      decoration: decoration,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: _Layout.stripeW),
          for (final (c, w) in l.cells) SizedBox(width: w, child: cell(c)),
          const SizedBox(width: _Layout.actionW),
        ],
      ),
    );
  }
}

/// Cabeçalho de um grupo da tabela dinâmica: nome, quantidade e subtotais
/// alinhados às colunas de valor; toque recolhe/abre.
class _GroupHeader extends StatelessWidget {
  final String path;
  final OtherGroupBy by;
  final String label;
  final int depth;
  final List<_Row> rows;
  final _Layout? layout;
  final bool isIncome;
  final bool collapsed;
  final VoidCallback onToggle;
  const _GroupHeader({
    required this.path,
    required this.by,
    required this.label,
    required this.depth,
    required this.rows,
    required this.layout,
    required this.isIncome,
    required this.collapsed,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final p = GridPalette.of(context);
    final live = rows.where((r) => !r.e.isDeleted).toList();
    int sum(int Function(_Row) f) => live.fold(0, (a, r) => a + f(r));
    final total = sum((r) => r.e.amount);
    final small = context.text.bodySmall?.copyWith(fontWeight: FontWeight.w700);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w800,
      color: p.neon,
    );
    final title = Row(
      children: [
        SizedBox(width: 6 + depth * 18.0),
        Icon(
          collapsed ? Icons.chevron_right : Icons.expand_more,
          size: 18,
          color: p.neon,
        ),
        const SizedBox(width: 4),
        Icon(by.icon, size: 15, color: context.fin.subtle),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.labelLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${live.length}',
          style: context.text.labelSmall?.copyWith(color: context.fin.subtle),
        ),
      ],
    );
    // Níveis mais externos com fundo mais forte.
    final tint = (0.10 - depth * 0.03).clamp(0.03, 0.10).toDouble();
    final decoration = BoxDecoration(
      color: p.neon.withValues(alpha: tint),
      border: Border(bottom: BorderSide(color: p.line)),
    );
    final l = layout;
    Widget content;
    if (l == null) {
      content = Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 16, 8),
        child: Row(
          children: [
            Expanded(child: title),
            Text(fmtCents(total), style: strong),
          ],
        ),
      );
    } else {
      // O nome ocupa as colunas até "Valor"; os subtotais ficam embaixo das
      // colunas de valor.
      var lead = _Layout.stripeW;
      final rest = <(OtherCol, double)>[];
      for (final (c, w) in l.cells) {
        if (rest.isEmpty && c != OtherCol.amount) {
          lead += w;
        } else {
          rest.add((c, w));
        }
      }
      Widget money(int v) =>
          v == 0 ? const SizedBox.shrink() : Text(fmtCents(v), style: small);
      Widget cell(OtherCol c) => switch (c) {
        OtherCol.amount => GridCell(
          right: true,
          child: Text(fmtCents(total), style: strong),
        ),
        OtherCol.assigned => GridCell(
          right: true,
          child: money(sum((r) => r.assigned)),
        ),
        OtherCol.received => GridCell(
          right: true,
          child: money(sum((r) => r.received)),
        ),
        OtherCol.outstanding => GridCell(
          right: true,
          child: money(sum((r) => r.outstanding)),
        ),
        _ => const SizedBox.shrink(),
      };
      content = SizedBox(
        height: 38,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: lead, child: title),
            for (final (c, w) in rest) SizedBox(width: w, child: cell(c)),
            const SizedBox(width: _Layout.actionW),
          ],
        ),
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: ValueKey('oe-group-$path'),
        onTap: onToggle,
        child: Container(decoration: decoration, child: content),
      ),
    );
  }
}

class _ExpandButton extends StatelessWidget {
  final String id;
  final bool expanded;
  final VoidCallback onTap;
  const _ExpandButton({
    required this.id,
    required this.expanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    key: ValueKey('oe-expand-$id'),
    tooltip: expanded ? 'Recolher' : 'Ver valores por pessoa',
    visualDensity: VisualDensity.compact,
    iconSize: 20,
    color: GridPalette.of(context).neon,
    icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
    onPressed: onTap,
  );
}

/// Valores por pessoa de um lançamento, abertos logo abaixo da linha.
class _Shares extends StatelessWidget {
  final OtherEntry e;
  final bool isIncome;
  final OtherExtras extras;
  final double? width;
  final VoidCallback onOpen;
  const _Shares({
    required this.e,
    required this.isIncome,
    required this.extras,
    required this.width,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final p = GridPalette.of(context);
    final meta = extras.meta(e);
    final me = {...fc.meIds, ...extras.meIds};
    final who = PersonUnifier.of(fc.people, extras);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final tab = context.text.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final meId = fc.meIds.firstOrNull;
    // Compartilhada: a divisão do grupo já soma o total.
    final shares = meta != null || meId == null
        ? e.shares()
        : e.sharesWithOwner(meId);
    final payer = meta == null
        ? null
        : OtherExtras.personId(meta.expense.ownerId);
    final rest = e.amount - shares.fold<int>(0, (a, s) => a + s.owed);
    Widget money(double w, int v, {Color? color, bool bold = false}) =>
        SizedBox(
          width: w,
          child: Text(
            v == 0 ? '—' : fmtCents(v),
            textAlign: TextAlign.right,
            style: (v == 0 ? subtle : tab)?.copyWith(
              color: v == 0 ? null : color,
              fontWeight: bold ? FontWeight.w700 : null,
            ),
          ),
        );
    final panel = Container(
      key: ValueKey('oe-shares-${e.id}'),
      decoration: BoxDecoration(
        color: p.neon.withValues(alpha: 0.04),
        border: Border(
          left: BorderSide(color: p.neon.withValues(alpha: 0.6), width: 3),
          bottom: BorderSide(color: p.line),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 560;
          final w = narrow ? 84.0 : 112.0;
          Widget head(String t) => SizedBox(
            width: w,
            child: Text(t, textAlign: TextAlign.right, style: subtle),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (shares.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    isIncome
                        ? 'Sem pagador definido.'
                        : 'Sem divisão: o valor todo fica com você.',
                    style: subtle,
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text('Pessoa', style: subtle)),
                      head('Parte'),
                      if (!narrow) head(isIncome ? 'Recebido' : 'Pago'),
                      head(isIncome ? 'A receber' : 'Falta'),
                      if (!narrow) const SizedBox(width: 120),
                    ],
                  ),
                ),
                for (final s in shares)
                  Builder(
                    builder: (context) {
                      final person = fc.personById(s.personId);
                      final k = who.keyOf(s.personId);
                      final name =
                          who.labelOf(k) ??
                          extras.name(s.personId) ??
                          person?.name;
                      final mine =
                          me.contains(s.personId) || who.isMe(s.personId);
                      final isPayer = s.personId == payer;
                      final balance = mine || isPayer ? 0 : (s.owed - s.paid);
                      return Padding(
                        key: ValueKey('oe-share-${e.id}-${s.personId}'),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            GlowDot(
                              Color(
                                who.colorOf(k) ?? person?.color ?? 0xFF94A3B8,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                [
                                  name ?? '?',
                                  if (s.percent != null)
                                    '· ${_pct(s.percent!)}',
                                ].join(' '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodyMedium,
                              ),
                            ),
                            money(w, s.owed, bold: true),
                            if (!narrow)
                              money(
                                w,
                                mine || isPayer ? 0 : s.paid,
                                color: context.fin.positive,
                              ),
                            money(
                              w,
                              balance < 0 ? 0 : balance,
                              color: context.fin.negative,
                            ),
                            if (!narrow)
                              SizedBox(
                                width: 120,
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: isPayer
                                      ? Text(
                                          mine ? 'você pagou' : 'pagou a conta',
                                          style: subtle,
                                        )
                                      : mine && meta == null
                                      ? Text('sua parte', style: subtle)
                                      : _status(context, s.status),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                if (rest > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        const SizedBox(width: 16),
                        Expanded(child: Text('Sem divisão', style: subtle)),
                        money(w, rest),
                        if (!narrow) SizedBox(width: w),
                        SizedBox(width: w),
                        if (!narrow) const SizedBox(width: 120),
                      ],
                    ),
                  ),
              ],
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(
                    meta != null
                        ? 'Abrir despesa compartilhada · ${meta.groupName}'
                        : 'Abrir ${isIncome ? 'receita' : 'despesa'} completa',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    return width == null ? panel : SizedBox(width: width, child: panel);
  }
}

String _pct(double v) {
  final r = (v * 10).round() / 10;
  return '${r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(1).replaceAll('.', ',')}%';
}

Color _sourceColor(BuildContext context, OtherSource s) => switch (s) {
  OtherSource.other => context.colors.primary,
  OtherSource.shared => Colors.teal,
};

/// Etiqueta da coluna "Tipo": Outra despesa ou Compartilhada.
class SourceTag extends StatelessWidget {
  final OtherSource source;
  const SourceTag(this.source, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = _sourceColor(context, source);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(source.icon, size: 15, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            source.single,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
