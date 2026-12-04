import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/other_entry.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/tx_grid.dart';
import 'other_entries.dart' show OtherEntryScreen, payStatusColor;
import 'other_sheet_actions.dart';
import 'other_shared.dart';

/// Visão mês a mês (como a Projeção): linhas = lançamento/série ou pessoa,
/// colunas = meses, com total por linha e por mês. Cada linha abre ali
/// mesmo os valores por pessoa (ou, na visão por pessoa, os lançamentos),
/// sem precisar abrir o lançamento.
class OtherSheet extends StatefulWidget {
  final List<OtherEntry> entries;
  final List<YearMonth> months;
  final bool byPerson;

  /// Linhas por categoria (as compartilhadas usam a categoria do grupo;
  /// as outras despesas ficam em "Outras despesas").
  final bool byCategory;

  /// Despesas compartilhadas misturadas (nomes, situação e como abrir).
  final OtherExtras extras;

  /// Abre um lançamento; padrão: a tela da outra despesa.
  final ValueChanged<OtherEntry>? onOpen;
  const OtherSheet({
    super.key,
    required this.entries,
    required this.months,
    required this.byPerson,
    this.byCategory = false,
    this.extras = OtherExtras.none,
    this.onOpen,
  });

  @override
  State<OtherSheet> createState() => _OtherSheetState();
}

class _OtherSheetState extends State<OtherSheet> {
  final expanded = <String>{};
  final hScroll = ScrollController();

  static const _headerH = 44.0, _rowH = 48.0, _subH = 40.0;
  static const _minCellW = 92.0, _totalW = 124.0;

  @override
  void dispose() {
    hScroll.dispose();
    super.dispose();
  }

  List<SheetRow> _rows(FinanceController fc) {
    final live = widget.entries.where((e) => !e.isDeleted).toList();
    final meId = fc.meIds.firstOrNull;
    final x = widget.extras;
    final meIds = {...fc.meIds, ...x.meIds};
    String name(String id) => x.name(id) ?? fc.personById(id)?.name ?? '?';
    // Cadastros vinculados ao mesmo usuário (ou "eu") viram uma pessoa só.
    final who = PersonUnifier.of(fc.people, x);
    // Linha de cada pessoa real: o id do primeiro cadastro dela que aparece.
    final keyIds = <String, String>{};
    String rowKey(String personId) => personId == '~'
        ? '~'
        : keyIds.putIfAbsent(who.keyOf(personId), () => personId);
    final rows = <String, SheetRow>{};
    if (widget.byCategory) {
      for (final e in live) {
        final meta = x.meta(e);
        final cat = meta?.expense.categoryName ?? 'Outras despesas';
        final r = rows['cat:$cat'] ??= SheetRow('cat:$cat', cat, mine: true);
        r.add(e.month, e.amount, null, e);
        _addLeaf(r, e, x, e.amount, null);
      }
    } else if (widget.byPerson) {
      for (final e in live) {
        for (final s in _shares(e, x.isShared(e) ? null : meId)) {
          final k = rowKey(s.personId);
          final r = rows[k] ??= SheetRow(
            k,
            k == '~'
                ? 'Sem divisão'
                : who.labelOf(who.keyOf(k)) ?? name(s.personId),
            color:
                who.colorOf(who.keyOf(k)) ?? fc.personById(s.personId)?.color,
            mine: who.isMe(k) || meIds.contains(s.personId) || k == '~',
          );
          r.add(e.month, s.owed, s.paid, e);
          _addLeaf(r, e, x, s.owed, s.paid);
        }
      }
    } else {
      for (final e in live) {
        final meta = x.meta(e);
        final key = x.rowKeyOf(e);
        final r = rows[key] ??= SheetRow(
          key,
          e.description,
          detail: meta != null
              ? ['Compartilhada', ?meta.seriesLabel, meta.groupName].join(' · ')
              : e.inSeries
              ? '${e.seriesKind!.label} · ${e.seriesCount}×'
              : null,
          mine: true,
        );
        r.add(e.month, e.amount, null, e);
        r.status[e.month] = x.meta(e)?.status ?? e.status(fc.meIds);
        for (final s in _shares(e, x.isShared(e) ? null : meId)) {
          final k = rowKey(s.personId);
          final c = r.child(
            k,
            k == '~'
                ? 'Sem divisão'
                : who.labelOf(who.keyOf(k)) ?? name(s.personId),
            color:
                who.colorOf(who.keyOf(k)) ?? fc.personById(s.personId)?.color,
            mine: who.isMe(k) || meIds.contains(s.personId) || k == '~',
          );
          c.add(e.month, s.owed, s.paid, e);
        }
      }
    }
    final list = rows.values.toList();
    if (widget.byCategory || widget.byPerson) {
      for (final r in list) {
        for (final g in r.children.values) {
          _finishGroup(g, x);
        }
      }
    }
    if (widget.byCategory) {
      list.sort((a, b) => a.label.compareTo(b.label));
    } else if (widget.byPerson) {
      // Quem é "eu" e "Sem divisão" ficam por último.
      list.sort((a, b) {
        final c = (a.mine ? 1 : 0).compareTo(b.mine ? 1 : 0);
        return c != 0 ? c : a.label.compareTo(b.label);
      });
    }
    return list;
  }

  /// Linha do lançamento [e] dentro de [parent] (pessoa ou categoria):
  /// lançamentos com o mesmo nome ficam numa linha só, que abre um
  /// subnível com cada lançamento (data da compra, série, grupo...).
  static void _addLeaf(
    SheetRow parent,
    OtherEntry e,
    OtherExtras x,
    int value,
    int? paid,
  ) {
    final g = parent.child(
      'd:${SharedBudgetSync.foldName(e.description)}',
      e.description.trim(),
      mine: parent.mine,
    );
    g.add(e.month, value, paid, e);
    // Cada compra (lançamento) numa linha própria, com a data e a origem.
    g
        .child(
          e.id,
          '',
          mine: parent.mine,
          color: parent.color,
          detail: _leafDetail(e, x),
        )
        .add(e.month, value, paid, e);
  }

  /// Data da compra (compartilhada), o vencimento ou quando foi lançado.
  static (DateTime, String) _dateOf(OtherEntry e, OtherExtras x) {
    final meta = x.meta(e);
    if (meta != null) return (meta.expense.date, 'Compra');
    if (e.dueDate != null) return (e.dueDate!, 'Vence');
    return (e.createdAt, 'Lançado');
  }

  static String? _leafDetail(OtherEntry e, OtherExtras x) {
    final meta = x.meta(e);
    final parts = <String>[
      if (meta != null) ...[
        'Compartilhada',
        ?meta.seriesLabel,
        meta.groupName,
        'pago por ${meta.payerName}',
      ] else ...[
        if (e.inSeries) '${e.seriesKind!.label} · ${e.seriesCount}×',
        if (e.notes.trim().isNotEmpty) e.notes.trim(),
      ],
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Rótulos dos lançamentos (data) e resumo da linha agrupada.
  static void _finishGroup(SheetRow g, OtherExtras x) {
    for (final l in g.children.values) {
      final dates = l.entries.values.map((e) => _dateOf(e, x)).toList()
        ..sort((a, b) => a.$1.compareTo(b.$1));
      final (d, kind) = dates.first;
      l.when = d;
      l.label = dates.length > 1
          ? '$kind ${Dates.format(d)} a ${Dates.format(dates.last.$1)}'
          : '$kind ${Dates.format(d)}';
    }
    final n = g.children.length;
    g.detail = n > 1 ? '$n compras' : g.children.values.first.detail;
  }

  /// Partes por pessoa; o que ninguém assumiu fica com o responsável
  /// (despesa) ou "Sem divisão" (receita ou sem divisão nenhuma).
  static List<PersonShare> _shares(OtherEntry e, String? meId) {
    if (e.allocations.isEmpty) {
      return [PersonShare('~', null, e.amount, 0)];
    }
    final list = meId == null ? e.shares() : e.sharesWithOwner(meId);
    final out = list.where((s) => s.owed > 0 || s.paid > 0).toList();
    final rest = e.amount - out.fold<int>(0, (a, s) => a + s.owed);
    if (rest > 0) out.add(PersonShare('~', null, rest, 0));
    return out;
  }

  /// Menu do botão direito (ou toque longo) numa linha ou célula: abrir e
  /// as opções de excluir, inclusive a linha inteira.
  Future<void> _menu(
    BuildContext context,
    Offset? at,
    SheetRow r,
    int depth,
    OtherEntry? cell,
  ) async {
    final x = widget.extras;
    final live = r.all.values.where((e) => !e.isDeleted).toList();
    final anchor = cell ?? (live.length == 1 ? live.single : null);
    // Linha de uma pessoa ou categoria inteira: só abrir/fechar.
    final groupRow = depth == 0 && (widget.byPerson || widget.byCategory);
    final canRow = !groupRow && live.isNotEmpty;
    if (anchor == null && !canRow) return;
    final size = MediaQuery.sizeOf(context);
    final pos = at ?? Offset(size.width / 2, size.height / 2);
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx,
        pos.dy,
        size.width - pos.dx,
        size.height - pos.dy,
      ),
      items: [
        if (anchor != null) ...[
          const PopupMenuItem(
            key: ValueKey('oe-sheet-menu-open'),
            value: 'open',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.open_in_new),
              title: Text('Abrir lançamento'),
            ),
          ),
          const PopupMenuItem(
            key: ValueKey('oe-sheet-menu-one'),
            value: 'one',
            child: ListTile(
              dense: true,
              leading: Icon(Icons.delete_outline),
              title: Text('Excluir este lançamento'),
            ),
          ),
          if (sheetEntryRepeats(anchor, x))
            const PopupMenuItem(
              key: ValueKey('oe-sheet-menu-next'),
              value: 'next',
              child: ListTile(
                dense: true,
                leading: Icon(Icons.delete_sweep_outlined),
                title: Text('Excluir este e os próximos'),
              ),
            ),
        ],
        if (canRow)
          PopupMenuItem(
            key: const ValueKey('oe-sheet-menu-row'),
            value: 'row',
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.delete_forever_outlined),
              title: const Text('Excluir a linha inteira'),
              subtitle: Text(
                live.length == 1
                    ? '1 lançamento'
                    : '${live.length} lançamentos',
              ),
            ),
          ),
      ],
    );
    if (v == null || !context.mounted) return;
    switch (v) {
      case 'open':
        widget.onOpen != null
            ? widget.onOpen!(anchor!)
            : push(context, OtherEntryScreen(entryId: anchor!.id));
      case 'one' || 'next':
        await deleteFromSheet(
          context,
          mode: v == 'one' ? SheetDelete.one : SheetDelete.next,
          extras: x,
          anchor: anchor,
        );
      case 'row':
        await deleteFromSheet(
          context,
          mode: SheetDelete.row,
          extras: x,
          list: live,
          rowLabel: r.label.isEmpty ? null : r.label,
        );
    }
  }

  void _toggle(String key) => setState(
    () => expanded.contains(key) ? expanded.remove(key) : expanded.add(key),
  );

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final months = widget.months;
    if (months.isEmpty) return const SizedBox.shrink();
    final rows = _rows(fc);
    final p = GridPalette.of(context);
    final now = YearMonth.now();
    final totals = <YearMonth, int>{};
    for (final r in rows) {
      for (final v in r.values.entries) {
        totals[v.key] = (totals[v.key] ?? 0) + v.value;
      }
    }
    final grand = months.fold(0, (a, m) => a + (totals[m] ?? 0));
    final allOpen =
        rows.isNotEmpty &&
        rows.every((r) => r.children.isEmpty || expanded.contains(r.key));
    // Linhas visíveis (principal + abertas, em até 3 níveis), na ordem.
    final visible = <(SheetRow, int)>[];
    void addRows(Iterable<SheetRow> list, int depth) {
      for (final r in list) {
        visible.add((r, depth));
        if (r.children.isNotEmpty && expanded.contains(r.key)) {
          var kids = r.children.values.toList();
          // Compras: só as que caem nos meses mostrados.
          if (depth >= 1) {
            kids = kids.where((k) => months.any(k.values.containsKey)).toList();
          }
          if (kids.every((k) => k.when != null)) {
            kids.sort((a, b) => a.when!.compareTo(b.when!));
          }
          addRows(kids, depth + 1);
        }
      }
    }

    addRows(rows, 0);
    final headerStyle = context.text.labelSmall?.copyWith(
      color: p.headerText,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.2,
    );
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final tab = const [FontFeature.tabularFigures()];

    return GridPanel(
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 640;
          // Pessoa/categoria aberta: coluna "Despesa" com os nomes e as
          // compras, ao lado da coluna da pessoa.
          final twoCols =
              (widget.byPerson || widget.byCategory) &&
              rows.any((r) => expanded.contains(r.key));
          final personW = twoCols
              ? (narrow ? 96.0 : 170.0)
              : (narrow ? 150.0 : 240.0);
          final despW = twoCols ? (narrow ? 150.0 : 240.0) : 0.0;
          final labelW = personW + despW;
          final cellW = ((box.maxWidth - labelW - _totalW) / months.length)
              .clamp(_minCellW, double.infinity)
              .toDouble();

          Widget rowBg(int i, int depth, Widget child) => Container(
            height: depth > 0 ? _subH : _rowH,
            decoration: BoxDecoration(
              color: depth > 0
                  ? p.neon.withValues(alpha: depth > 1 ? 0.08 : 0.04)
                  : i.isOdd
                  ? p.zebra
                  : null,
              border: Border(bottom: BorderSide(color: p.line, width: 0.6)),
            ),
            child: child,
          );

          Widget labelCell(SheetRow r, int depth, {int shift = 0}) {
            final sub = depth > 0;
            final open = expanded.contains(r.key);
            final leafEntry = depth > 1 && r.children.isEmpty
                ? r.entries.values.firstOrNull
                : null;
            final accent = sub ? Color(r.color ?? p.neon2.toARGB32()) : p.neon;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: GridLayout.stripeW,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: sub ? 0.5 : 0.85),
                    boxShadow: [
                      if (!sub)
                        BoxShadow(
                          color: accent.withValues(alpha: 0.55),
                          blurRadius: 6,
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: InkWell(
                    key: ValueKey('oe-sheet-row-${r.key}'),
                    onSecondaryTapDown: (d) =>
                        _menu(context, d.globalPosition, r, depth, null),
                    onLongPress: () => _menu(context, null, r, depth, null),
                    onTap: r.children.isNotEmpty
                        ? () => _toggle(r.key)
                        : leafEntry == null
                        ? null
                        : () => widget.onOpen != null
                              ? widget.onOpen!(leafEntry)
                              : push(
                                  context,
                                  OtherEntryScreen(entryId: leafEntry.id),
                                ),
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: (depth - shift) <= 0
                            ? 6
                            : (depth - shift == 1 ? 18 : 34),
                        right: 4,
                      ),
                      child: Row(
                        children: [
                          if (depth < 2)
                            Icon(
                              r.children.isEmpty
                                  ? Icons.remove
                                  : open
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              size: sub ? 16 : 18,
                              color: r.children.isEmpty
                                  ? Colors.transparent
                                  : sub
                                  ? accent
                                  : p.neon,
                            ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: depth > 1
                                      ? context.text.bodySmall?.copyWith(
                                          fontSize: 11.5,
                                        )
                                      : sub
                                      ? context.text.bodySmall
                                      : context.text.bodyMedium?.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                ),
                                if (r.detail != null)
                                  Text(
                                    r.detail!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: subtle?.copyWith(fontSize: 11),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          Widget valueCell(SheetRow r, int depth, YearMonth m) {
            final sub = depth > 0;
            final v = r.values[m];
            final e = r.entries[m];
            final paid = r.paid[m];
            final current = m == now;
            Widget? note;
            if (v != null && paid != null && !r.mine && v > 0) {
              final rest = v - paid;
              note = rest <= 0
                  ? Text(
                      'pago',
                      style: subtle?.copyWith(
                        color: context.fin.positive,
                        fontSize: 11,
                      ),
                    )
                  : paid > 0
                  ? Text(
                      'falta ${_plain(rest)}',
                      style: subtle?.copyWith(
                        color: payStatusColor(context, PayStatus.partial),
                        fontSize: 11,
                      ),
                    )
                  : Text(
                      'a receber',
                      style: subtle?.copyWith(
                        color: context.fin.negative,
                        fontSize: 11,
                      ),
                    );
            } else if (!sub && r.status[m] != null && v != null) {
              final s = r.status[m]!;
              note = Text(
                s.label.toLowerCase(),
                style: subtle?.copyWith(
                  color: payStatusColor(context, s),
                  fontSize: 11,
                ),
              );
            }
            return SizedBox(
              width: cellW,
              child: Material(
                color: current
                    ? p.neon.withValues(alpha: 0.06)
                    : Colors.transparent,
                child: InkWell(
                  key: ValueKey(
                    'oe-sheet-cell-${sub ? 'sub-' : ''}${r.key}-${m.key}',
                  ),
                  hoverColor: p.hover,
                  onSecondaryTapDown: (d) =>
                      _menu(context, d.globalPosition, r, depth, e),
                  onLongPress: () => _menu(context, null, r, depth, e),
                  onTap: e == null
                      ? null
                      : () => widget.onOpen != null
                            ? widget.onOpen!(e)
                            : push(context, OtherEntryScreen(entryId: e.id)),
                  child: GridCell(
                    right: true,
                    child: v == null
                        ? Text('—', style: subtle)
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  _plain(v),
                                  maxLines: 1,
                                  style:
                                      (sub
                                              ? context.text.bodySmall
                                              : context.text.bodyMedium)
                                          ?.copyWith(
                                            fontWeight: sub
                                                ? FontWeight.w500
                                                : FontWeight.w600,
                                            fontFeatures: tab,
                                          ),
                                ),
                                ?note,
                              ],
                            ),
                          ),
                  ),
                ),
              ),
            );
          }

          Widget totalCell(int v, {bool strong = false, Key? key}) => SizedBox(
            width: _totalW,
            child: Container(
              color: p.valueBg,
              child: GridCell(
                right: true,
                child: Text(
                  _plain(v),
                  key: key,
                  maxLines: 1,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: strong ? FontWeight.w800 : FontWeight.w700,
                    color: strong ? p.neon : null,
                    fontFeatures: tab,
                  ),
                ),
              ),
            ),
          );

          final footerDeco = BoxDecoration(
            color: p.neon.withValues(alpha: 0.06),
            border: Border(
              top: BorderSide(color: p.neon.withValues(alpha: 0.5)),
            ),
          );

          Widget twoColCell(SheetRow r, int depth) {
            if (!twoCols) return labelCell(r, depth);
            final kids = r.children.length;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: personW,
                  child: depth == 0
                      ? labelCell(r, depth)
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            width: GridLayout.stripeW,
                            color: p.neon.withValues(alpha: 0.25),
                          ),
                        ),
                ),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: p.line)),
                    ),
                    child: depth == 0
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Text(
                                kids == 1 ? '1 despesa' : '$kids despesas',
                                style: subtle,
                              ),
                            ),
                          )
                        : labelCell(r, depth, shift: 1),
                  ),
                ),
              ],
            );
          }

          final labels = Container(
            width: labelW,
            decoration: BoxDecoration(
              border: Border(right: BorderSide(color: p.line)),
            ),
            child: Column(
              children: [
                SizedBox(
                  height: _headerH,
                  child: Row(
                    children: [
                      const SizedBox(width: 13),
                      if (twoCols) ...[
                        SizedBox(
                          width: personW - 13 - 40,
                          child: Text(
                            widget.byPerson ? 'PESSOA' : 'CATEGORIA',
                            style: headerStyle,
                          ),
                        ),
                        const SizedBox(width: 40),
                        Expanded(
                          child: Text(
                            'DESPESA',
                            key: const ValueKey('oe-sheet-col-expense'),
                            style: headerStyle,
                          ),
                        ),
                      ] else
                        Expanded(
                          child: Text(
                            widget.byPerson
                                ? 'PESSOA'
                                : widget.byCategory
                                ? 'CATEGORIA'
                                : 'LANÇAMENTO',
                            style: headerStyle,
                          ),
                        ),
                      IconButton(
                        key: const ValueKey('oe-sheet-expand-all'),
                        tooltip: allOpen
                            ? 'Recolher todos'
                            : widget.byPerson
                            ? 'Abrir lançamentos de todos'
                            : 'Abrir valores por pessoa de todos',
                        visualDensity: VisualDensity.compact,
                        iconSize: 18,
                        color: p.neon,
                        icon: Icon(
                          allOpen ? Icons.unfold_less : Icons.unfold_more,
                        ),
                        onPressed: () => setState(() {
                          if (allOpen) {
                            expanded.clear();
                          } else {
                            expanded.addAll(rows.map((r) => r.key));
                          }
                        }),
                      ),
                    ],
                  ),
                ),
                for (final (i, (r, depth)) in visible.indexed)
                  rowBg(i, depth, twoColCell(r, depth)),
                Container(
                  height: _rowH,
                  decoration: footerDeco,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.only(left: 13),
                  child: Text(
                    'Total',
                    style: context.text.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          );

          final scrolling = Scrollbar(
            controller: hScroll,
            thumbVisibility:
                cellW * months.length + _totalW > box.maxWidth - labelW,
            child: SingleChildScrollView(
              controller: hScroll,
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      for (final m in months)
                        Container(
                          width: cellW,
                          height: _headerH,
                          color: m == now
                              ? p.neon.withValues(alpha: 0.10)
                              : null,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  m.shortLabel.toUpperCase(),
                                  style: headerStyle?.copyWith(
                                    color: m == now ? p.neon : null,
                                  ),
                                ),
                                if (m == now)
                                  Text(
                                    'atual',
                                    style: context.text.labelSmall?.copyWith(
                                      color: p.headerText.withValues(
                                        alpha: 0.6,
                                      ),
                                      fontSize: 9,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      Container(
                        width: _totalW,
                        height: _headerH,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text('TOTAL', style: headerStyle),
                      ),
                    ],
                  ),
                  for (final (i, (r, depth)) in visible.indexed)
                    rowBg(
                      i,
                      depth,
                      Row(
                        children: [
                          for (final m in months) valueCell(r, depth, m),
                          totalCell(
                            months.fold(0, (a, m) => a + (r.values[m] ?? 0)),
                          ),
                        ],
                      ),
                    ),
                  Container(
                    height: _rowH,
                    decoration: footerDeco,
                    child: Row(
                      children: [
                        for (final m in months)
                          SizedBox(
                            width: cellW,
                            child: GridCell(
                              right: true,
                              child: Text(
                                _plain(totals[m] ?? 0),
                                maxLines: 1,
                                style: context.text.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: tab,
                                ),
                              ),
                            ),
                          ),
                        totalCell(
                          grand,
                          strong: true,
                          key: const ValueKey('oe-sheet-total'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );

          return Stack(
            children: [
              // Faixa do cabeçalho com a linha neon, atrás da coluna fixa e
              // da parte que rola, como na Projeção.
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: _headerH,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: p.header),
                    ),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Container(
                        height: 2,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              p.neon,
                              p.neon2,
                              p.neon.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  labels,
                  Expanded(child: scrolling),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Uma linha da visão mês a mês, com as linhas que ela abre.
class SheetRow {
  final String key;
  String label;
  String? detail;

  /// Data do lançamento (subnível de lançamentos), para ordenar.
  DateTime? when;
  final int? color;

  /// Parte do próprio usuário (ou sem divisão): não mostra "a receber".
  final bool mine;
  final values = <YearMonth, int>{};
  final paid = <YearMonth, int>{};
  final status = <YearMonth, PayStatus?>{};
  final entries = <YearMonth, OtherEntry>{};

  /// Todos os lançamentos da linha (todos os meses), para excluir a linha.
  final all = <String, OtherEntry>{};
  final children = <String, SheetRow>{};
  SheetRow(this.key, this.label, {this.detail, this.color, this.mine = false});

  void add(YearMonth m, int value, int? paidValue, OtherEntry e) {
    values[m] = (values[m] ?? 0) + value;
    if (paidValue != null) paid[m] = (paid[m] ?? 0) + paidValue;
    entries[m] ??= e;
    all[e.id] = e;
  }

  SheetRow child(
    String key,
    String label, {
    int? color,
    bool mine = false,
    String? detail,
  }) => children[key] ??= SheetRow(
    '${this.key}/$key',
    label,
    color: color,
    mine: mine,
    detail: detail,
  );
}

/// Valores sem "R$", como na Projeção.
String _plain(int cents) => Money(cents).formatPlain();
