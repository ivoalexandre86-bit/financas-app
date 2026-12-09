import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' hide Simulation;
import 'package:flutter/services.dart' show BrowserContextMenu;
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/other_entry.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../appearance.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/tx_grid.dart';
import 'other_entries.dart' show OtherEntryScreen, payStatusColor;
import 'other_shared.dart';
import 'other_sheet_menu.dart';
import 'other_sheet_edit.dart';
import 'sheet_look.dart';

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

  /// Níveis escolhidos em "Agrupar por" (tabela dinâmica). Sozinhos, o 1º
  /// vira a linha e os outros as colunas seguintes; por pessoa ou por
  /// categoria, entram depois da pessoa/categoria.
  final List<OtherGroupBy> groupBy;
  const OtherSheet({
    super.key,
    required this.entries,
    required this.months,
    required this.byPerson,
    this.byCategory = false,
    this.extras = OtherExtras.none,
    this.onOpen,
    this.groupBy = const [],
  });

  @override
  State<OtherSheet> createState() => _OtherSheetState();
}

class _OtherSheetState extends State<OtherSheet> {
  final expanded = <String>{};
  final hScroll = ScrollController();

  static const _headerH = 44.0;

  /// Aparência da grade escolhida pelo usuário (altura, fonte, cores...).
  SheetLook _look = const SheetLook();
  double get _rowH => _look.rowHeight(48);
  double get _subH => _look.rowHeight(40);
  static const _minCellW = 92.0, _totalW = 124.0;

  @override
  void initState() {
    super.initState();
    // No navegador, o botão direito abre o nosso menu (e não o do browser).
    if (kIsWeb) BrowserContextMenu.disableContextMenu();
    // Fonte escolhida para a grade: carrega e redesenha.
    final look = SheetLook.of(context.read<FinanceController>());
    if (!sheetFontReady(look.font)) {
      loadSheetFont(look.font).then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    if (kIsWeb) BrowserContextMenu.enableContextMenu();
    hScroll.dispose();
    super.dispose();
  }

  void _open(OtherEntry e) => widget.onOpen != null
      ? widget.onOpen!(e)
      : push(context, OtherEntryScreen(entryId: e.id));

  /// Menu do botão direito / toque longo na linha [r] (no mês [m], se foi
  /// numa célula de valor).
  void _menu(Offset at, SheetRow r, int depth, [YearMonth? m]) =>
      showSheetRowMenu(
        context,
        position: at,
        row: r,
        depth: depth,
        month: m,
        extras: widget.extras,
        byPerson: widget.byPerson,
        expanded: expanded.contains(r.key),
        onToggle: () => _toggleRow(r),
        onExpandDeep: () => setState(() {
          void open(SheetRow x) {
            if (x.children.isEmpty) return;
            expanded.add(x.key);
            x.children.values.forEach(open);
          }

          open(r);
        }),
        onOpen: _open,
      );

  /// Botão direito (mouse) e toque longo (celular) abrem o menu da linha.
  Widget _withMenu(SheetRow r, int depth, Widget child, [YearMonth? m]) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: (d) => _menu(d.globalPosition, r, depth, m),
        onLongPressStart: (d) => _menu(d.globalPosition, r, depth, m),
        child: child,
      );

  /// Cartão ou conta de onde saiu o dinheiro: nas compartilhadas que eu
  /// paguei, o cartão/conta do lançamento de origem; pagas por outra
  /// pessoa, "Pago por ..."; sem nada, o cartão do grupo, se houver.
  (String, String) _accountOf(
    OtherEntry e,
    FinanceController fc,
    SharedController? sc,
  ) => otherPayWithOf(e, widget.extras, fc, sc);

  /// Categoria: a do grupo nas compartilhadas; as outras ficam em "Outras
  /// despesas" (ou "Outras receitas").
  String _categoryOf(OtherEntry e, FinanceController fc) =>
      otherCategoryOf(e, widget.extras, fc);

  /// Visão em níveis (cada nível aberto numa coluna própria).
  bool get _multi =>
      widget.byPerson || widget.byCategory || widget.groupBy.isNotEmpty;

  /// Níveis abaixo da pessoa/categoria (ou abaixo do 1º nível escolhido).
  List<OtherGroupBy> get _path {
    final g = widget.groupBy;
    if (widget.byCategory) {
      final rest = g.where((x) => x != OtherGroupBy.category).toList();
      return g.isEmpty ? const [OtherGroupBy.payWith] : rest;
    }
    if (widget.byPerson) {
      return g.isEmpty
          ? const [OtherGroupBy.payWith, OtherGroupBy.category]
          : g;
    }
    return g.length > 1 ? g.sublist(1) : const [];
  }

  /// Chave e nome de [e] num nível. Cartão/conta e categoria mantêm as
  /// chaves "a:" e "c:" (dão o botão de trocar ali mesmo na grade).
  (String, String) _levelOf(
    OtherGroupBy by,
    OtherEntry e,
    FinanceController fc,
    SharedController? sc,
  ) {
    switch (by) {
      case OtherGroupBy.payWith:
        final (ak, al) = _accountOf(e, fc, sc);
        return ('a:$ak', al);
      case OtherGroupBy.category:
        final cat = _categoryOf(e, fc);
        return ('c:${SharedBudgetSync.foldName(cat)}', cat);
      default:
        final status = widget.extras.meta(e)?.status ?? e.status(fc.meIds);
        final (k, label) = otherGroupKeyOf(
          by,
          e,
          widget.extras,
          fc,
          sc,
          status,
        );
        return ('g${by.name}:$k', label);
    }
  }

  List<SheetRow> _rows(FinanceController fc, SharedController? sc) {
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
    // Ordem das linhas do 1º nível escolhido (mês, tipo, situação...).
    final order = <String, String>{};
    List<(String, String)> path(OtherEntry e) => [
      for (final by in _path) _levelOf(by, e, fc, sc),
    ];
    if (widget.byCategory) {
      // Categoria > níveis escolhidos (padrão: cartão/conta) > Despesa >
      // Compra.
      for (final e in live) {
        final cat = _categoryOf(e, fc);
        final r = rows['cat:$cat'] ??= SheetRow('cat:$cat', cat, mine: true);
        r.add(e.month, e.amount, null, e);
        _addPath(r, path(e), e, x, e.amount, null);
      }
    } else if (!widget.byPerson && widget.groupBy.isNotEmpty) {
      // 1º nível escolhido > os demais > Despesa > Compra.
      final top = widget.groupBy.first;
      for (final e in live) {
        final (k, label) = _levelOf(top, e, fc, sc);
        final r = rows[k] ??= SheetRow(k, label, mine: true);
        r.add(e.month, e.amount, null, e);
        if (top != OtherGroupBy.payWith && top != OtherGroupBy.category) {
          order[k] = k;
        } else {
          order[k] = label.toLowerCase();
        }
        _addPath(r, path(e), e, x, e.amount, null);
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
          // Pessoa > níveis escolhidos (padrão: cartão/conta > categoria)
          // > Despesa > Compra.
          _addPath(r, path(e), e, x, s.owed, s.paid);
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
    if (_multi) {
      for (final r in list) {
        _finish(r, x);
      }
    }
    if (widget.byCategory) {
      list.sort((a, b) => a.label.compareTo(b.label));
    } else if (order.isNotEmpty) {
      // Sem cartão/conta, sem grupo... (chave "~") por último.
      list.sort((a, b) => order[a.key]!.compareTo(order[b.key]!));
    } else if (widget.byPerson) {
      // Quem é "eu" e "Sem divisão" ficam por último.
      list.sort((a, b) {
        final c = (a.mine ? 1 : 0).compareTo(b.mine ? 1 : 0);
        return c != 0 ? c : a.label.compareTo(b.label);
      });
    }
    return list;
  }

  /// Níveis de [e] dentro de [parent] (pessoa ou categoria): cada nível de
  /// [levels] (cartão/conta, categoria), depois a despesa (lançamentos com
  /// o mesmo nome ficam numa linha só) e, no último nível, cada compra
  /// (data da compra, série, grupo...).
  static void _addPath(
    SheetRow parent,
    List<(String, String)> levels,
    OtherEntry e,
    OtherExtras x,
    int value,
    int? paid,
  ) {
    for (final (k, label) in levels) {
      parent = parent.child(k, label, mine: parent.mine, color: parent.color)
        ..add(e.month, value, paid, e);
    }
    final g = parent.child(
      'd:${SharedBudgetSync.foldName(e.description)}',
      e.description.trim(),
      mine: parent.mine,
      color: parent.color,
    );
    g.add(e.month, value, paid, e);
    // Cada compra numa linha própria; recorrente/parcelada fica numa linha
    // só (todos os meses), mostrando o dia do vencimento.
    g.child(
        x.rowKeyOf(e),
        '',
        mine: parent.mine,
        color: parent.color,
        detail: _leafDetail(e, x),
      )
      ..leaf = true
      ..add(e.month, value, paid, e);
  }

  /// Rótulos e resumos de cada nível, de baixo para cima.
  static void _finish(SheetRow r, OtherExtras x) {
    for (final c in r.children.values) {
      _finish(c, x);
    }
    if (r.children.isEmpty) return;
    if (r.children.values.every((c) => c.leaf)) {
      _finishGroup(r, x);
      return;
    }
    final n = r.children.length;
    final seg = r.children.values.first.key.split('/').last;
    final (one, many) = switch (seg) {
      _ when seg.startsWith('a:') => ('cartão/conta', 'cartões/contas'),
      _ when seg.startsWith('c:') => ('categoria', 'categorias'),
      _ when seg.startsWith('gsource:') => ('tipo', 'tipos'),
      _ when seg.startsWith('ggroup:') => ('grupo', 'grupos'),
      _ when seg.startsWith('gmonth:') => ('mês', 'meses'),
      _ when seg.startsWith('gstatus:') => ('situação', 'situações'),
      _ => ('despesa', 'despesas'),
    };
    r.detail ??= '$n ${n == 1 ? one : many}';
  }

  /// Data da compra (compartilhada), o vencimento ou quando foi lançado.
  static (DateTime, String) _dateOf(OtherEntry e, OtherExtras x) {
    final meta = x.meta(e);
    if (meta != null) return (meta.expense.date, 'Compra');
    if (e.dueDate != null) return (e.dueDate!, 'Vence');
    return (e.createdAt, 'Lançado');
  }

  /// Dia do vencimento (o mesmo em todos os meses de uma série).
  static int? _dueDay(OtherEntry e, OtherExtras x) {
    final meta = x.meta(e);
    if (meta != null)
      return (meta.expense.dueDate ?? meta.expense.cashDate).day;
    return e.dueDate?.day;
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
      final first = l.entries.values.first;
      final series = x.meta(first)?.seriesLabel ?? first.seriesKind?.label;
      final due = _dueDay(first, x);
      l.label = series != null && l.all.length > 1
          ? (due == null ? series : 'Vence dia $due')
          : dates.length > 1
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

  void _toggle(String key) => setState(
    () => expanded.contains(key) ? expanded.remove(key) : expanded.add(key),
  );

  /// Abre/fecha [r]. Ao abrir (por pessoa/categoria), já abre todos os
  /// níveis de baixo (o 1º item de cada um fica na mesma linha).
  void _toggleRow(SheetRow r) {
    final multi = _multi;
    if (expanded.contains(r.key) || !multi) return _toggle(r.key);
    setState(() {
      void open(SheetRow x) {
        if (x.children.isEmpty) return;
        expanded.add(x.key);
        x.children.values.forEach(open);
      }

      open(r);
    });
  }

  /// Depois de trocar cartão/conta ou categoria, o caminho das linhas muda
  /// e os níveis abertos sumiriam: reabre tudo de quem estava aberto.
  void _keepOpen(List<SheetRow> rows) {
    if (!_multi || expanded.isEmpty) return;
    final present = <String>{};
    void walk(SheetRow x) {
      present.add(x.key);
      x.children.values.forEach(walk);
    }

    rows.forEach(walk);
    final stale = expanded.where((k) => !present.contains(k)).toList();
    if (stale.isEmpty) return;
    expanded.removeAll(stale);
    final tops = {for (final k in stale) k.split('/').first};
    void open(SheetRow x) {
      if (x.children.isEmpty) return;
      expanded.add(x.key);
      x.children.values.forEach(open);
    }

    for (final r in rows) {
      if (tops.contains(r.key) && expanded.contains(r.key)) open(r);
    }
  }

  /// Despesa com uma compra só (ou uma série): a compra fica ao lado.
  static bool _inlineLeaf(SheetRow r) =>
      r.children.length == 1 && r.children.values.single.leaf;

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    if (widget.months.isEmpty) return const SizedBox.shrink();
    _look = SheetLook.of(fc);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            IconButton(
              key: const ValueKey('oe-sheet-theme-toggle'),
              tooltip: dark ? 'Modo claro' : 'Modo escuro',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
              onPressed: () {
                final s = fc.data.settings.copyWith(
                  themeMode: dark ? 'light' : 'dark',
                );
                appearance.value = Appearance.fromSettings(s);
                fc.saveSettings(s);
              },
            ),
            TextButton.icon(
              key: const ValueKey('oe-sheet-look'),
              onPressed: () =>
                  showSheetLook(context, onChanged: () => setState(() {})),
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Aparência da grade'),
            ),
          ],
        ),
        SheetLookScope(
          look: _look,
          child: Builder(builder: _sheet),
        ),
      ],
    );
  }

  Widget _sheet(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final months = widget.months;
    final rows = _rows(fc, sharedControllerOf(context));
    _keepOpen(rows);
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
    final multi = _multi;
    List<SheetRow> kidsOf(SheetRow r, int depth) {
      var kids = r.children.values.toList();
      // Níveis abertos: só o que cai nos meses mostrados.
      if (depth >= 1) {
        kids = kids.where((k) => months.any(k.values.containsKey)).toList();
      }
      if (kids.every((k) => k.when != null)) {
        kids.sort((a, b) => a.when!.compareTo(b.when!));
      }
      return kids;
    }

    // Linhas visíveis, na ordem. Por pessoa/categoria, um nível aberto com
    // um item só fica na mesma linha (na coluna ao lado), e a despesa com
    // uma compra (ou série) só mostra a compra ao lado: [chain] são os
    // níveis de uma linha, a partir da coluna [depth].
    // Como numa tabela dinâmica: o 1º item de cada nível aberto ocupa a
    // linha do pai (na coluna ao lado) e só os seguintes descem. Uma linha
    // é [chain] (os níveis dela, a partir da coluna [depth]); os valores
    // são os do último. A pessoa (ou categoria) aberta em mais de uma
    // linha ganha no fim a linha "Total <nome>" ([total]).
    final visible = <(List<SheetRow>, int, bool)>[];
    void emit(SheetRow r, int depth) {
      final before = visible.length;
      final chain = [r];
      final rest = <(int, List<SheetRow>)>[];
      var cur = r;
      while (multi) {
        final open = expanded.contains(cur.key) || _inlineLeaf(cur);
        if (!open || cur.children.isEmpty) break;
        final kids = kidsOf(cur, depth + chain.length - 1);
        if (kids.isEmpty) break;
        if (kids.length > 1) rest.add((depth + chain.length, kids.sublist(1)));
        cur = kids.first;
        chain.add(cur);
      }
      visible.add((chain, depth, false));
      for (final (d, sibs) in rest.reversed) {
        for (final k in sibs) {
          emit(k, d);
        }
      }
      if (!multi && r.children.isNotEmpty && expanded.contains(r.key)) {
        for (final k in kidsOf(r, depth)) {
          emit(k, depth + 1);
        }
      }
      if (multi && depth == 0 && visible.length - before > 1) {
        visible.add(([r], 0, true));
      }
    }

    void addRows(Iterable<SheetRow> list, int depth) {
      for (final r in list) {
        emit(r, depth);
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
          // Por pessoa/categoria: cada nível aberto ganha uma coluna própria
          // (pessoa > cartão/conta > categoria > despesa > compra).
          final multi = _multi;
          final titles = !multi
              ? const ['LANÇAMENTO']
              : [
                  if (widget.byPerson)
                    'PESSOA'
                  else if (widget.byCategory)
                    'CATEGORIA'
                  else
                    widget.groupBy.first.label.toUpperCase(),
                  for (final g in _path) g.label.toUpperCase(),
                  'DESPESA',
                  'COMPRA',
                ];
          final maxDepth = visible.fold(0, (a, v) {
            final d = v.$2 + v.$1.length - 1;
            return d > a ? d : a;
          });
          final cols = multi ? (maxDepth + 1).clamp(1, titles.length) : 1;
          double colW(int c) => c == 0
              ? (cols > 1 ? (narrow ? 112.0 : 170.0) : (narrow ? 150.0 : 240.0))
              : c == titles.length - 1
              ? (narrow ? 170.0 : 210.0)
              : (narrow ? 140.0 : 170.0);
          var allW = 0.0;
          for (var c = 0; c < cols; c++) {
            allW += colW(c);
          }
          // Todas as colunas ficam fixas quando cabem; senão só a 1ª fica
          // e as outras rolam junto com os meses (ex.: no celular).
          final fixedCols =
              cols == 1 || (!narrow && allW <= box.maxWidth * 0.55) ? cols : 1;
          var fixedW = 0.0;
          for (var c = 0; c < fixedCols; c++) {
            fixedW += colW(c);
          }
          final scrollExtra = allW - fixedW;
          final cellW =
              ((box.maxWidth - fixedW - scrollExtra - _totalW) / months.length)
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

          Widget labelCell(SheetRow r, int depth) {
            final sub = depth > 0;
            final open = expanded.contains(r.key);
            final leafEntry = r.leaf ? r.entries.values.firstOrNull : null;
            final accent = sub ? Color(r.color ?? p.neon2.toARGB32()) : p.neon;
            // Nível cartão/conta ou categoria: botão para trocar ali mesmo.
            final seg = r.key.split('/').last;
            final field = seg.startsWith('a:')
                ? SheetField.pay
                : seg.startsWith('c:') || seg.startsWith('cat:')
                ? SheetField.category
                : null;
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
                  child: _withMenu(
                    r,
                    depth,
                    InkWell(
                      key: ValueKey('oe-sheet-row-${r.key}'),
                      onTap: r.children.isNotEmpty && !(multi && _inlineLeaf(r))
                          ? () => _toggleRow(r)
                          : leafEntry == null
                          ? null
                          : () => _open(leafEntry),
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: depth == 0 || multi
                              ? 6
                              : (depth == 1 ? 10 : 34),
                          right: 4,
                        ),
                        child: Row(
                          children: [
                            if (depth < 2 || (multi && !r.leaf))
                              Icon(
                                r.children.isEmpty || (multi && _inlineLeaf(r))
                                    ? Icons.remove
                                    : open
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: sub ? 16 : 18,
                                color:
                                    r.children.isEmpty ||
                                        (multi && _inlineLeaf(r))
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
                                      multi &&
                                              r.children.length > 1 &&
                                              expanded.contains(r.key)
                                          ? '${r.detail} · ${_plain(months.fold(0, (a, m) => a + (r.values[m] ?? 0)))}'
                                          : r.detail!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: subtle?.copyWith(fontSize: 11),
                                    ),
                                ],
                              ),
                            ),
                            if (field != null)
                              Tooltip(
                                message: field == SheetField.pay
                                    ? 'Trocar cartão/conta'
                                    : 'Trocar categoria',
                                child: InkWell(
                                  key: ValueKey('oe-sheet-edit-${r.key}'),
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => editSheetRowField(
                                    context,
                                    row: r,
                                    extras: widget.extras,
                                    field: field,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.arrow_drop_down_circle_outlined,
                                      size: 15,
                                      color: accent.withValues(alpha: 0.8),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          // Célula da coluna [c] na linha [r]: o nome fica na coluna do
          // nível dela; antes, só a faixa da cor; depois, vazio.
          Widget cellFor(List<SheetRow> chain, int depth, int c) {
            if (!multi) return labelCell(chain.first, depth);
            final at = c - depth;
            if (at >= 0 && at < chain.length) return labelCell(chain[at], c);
            final r = chain.last;
            final accent = Color(r.color ?? p.neon2.toARGB32());
            return _withMenu(
              r,
              depth,
              InkWell(
                onTap: r.children.isNotEmpty && !_inlineLeaf(r)
                    ? () => _toggleRow(r)
                    : null,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (c < depth)
                      Container(
                        width: GridLayout.stripeW,
                        color: accent.withValues(alpha: 0.3),
                      ),
                    const Spacer(),
                  ],
                ),
              ),
            );
          }

          Widget sized(int c, Widget child, {bool expand = false}) {
            final box = Container(
              width: expand ? null : colW(c),
              decoration: c == 0
                  ? null
                  : BoxDecoration(
                      border: Border(
                        left: BorderSide(color: p.line, width: 0.6),
                      ),
                    ),
              child: child,
            );
            return expand ? Expanded(child: box) : box;
          }

          Widget colHeader(int c) => Container(
            key: ValueKey('oe-sheet-col-header-$c'),
            width: colW(c),
            height: _headerH,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 12),
            child: Text(
              titles[c],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: headerStyle,
            ),
          );

          Widget fixedRow(List<SheetRow> r, int depth) => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var c = 0; c < fixedCols; c++)
                sized(c, cellFor(r, depth, c), expand: c == 0),
            ],
          );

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
            return Container(
              width: cellW,
              decoration: _look.vlines
                  ? BoxDecoration(
                      border: Border(
                        left: BorderSide(color: p.line, width: 0.6),
                      ),
                    )
                  : null,
              child: Material(
                color: current
                    ? p.neon.withValues(alpha: 0.06)
                    : Colors.transparent,
                child: _withMenu(
                  r,
                  depth,
                  InkWell(
                    key: ValueKey(
                      'oe-sheet-cell-${sub ? 'sub-' : ''}${r.key}-${m.key}',
                    ),
                    hoverColor: p.hover,
                    onTap: e == null ? null : () => _open(e),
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
                  m,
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

          final subDeco = BoxDecoration(
            color: p.neon.withValues(alpha: 0.05),
            border: Border(
              bottom: BorderSide(color: p.neon.withValues(alpha: 0.35)),
            ),
          );

          // "Total Eder": soma da pessoa aberta em várias linhas.
          Widget subtotalLabel(SheetRow r) => Container(
            key: ValueKey('oe-sheet-subtotal-${r.key}'),
            height: _subH,
            decoration: subDeco,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 13),
            child: Text(
              'Total ${r.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          );

          Widget subtotalValues(SheetRow r) => Container(
            height: _subH,
            decoration: subDeco,
            child: Row(
              children: [
                if (scrollExtra > 0) SizedBox(width: scrollExtra),
                for (final m in months)
                  SizedBox(
                    width: cellW,
                    child: GridCell(
                      right: true,
                      child: Text(
                        r.values[m] == null ? '—' : _plain(r.values[m]!),
                        key: ValueKey('oe-sheet-subtotal-${r.key}-${m.key}'),
                        maxLines: 1,
                        style: context.text.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: tab,
                        ),
                      ),
                    ),
                  ),
                totalCell(months.fold(0, (a, m) => a + (r.values[m] ?? 0))),
              ],
            ),
          );

          final labels = Container(
            width: fixedW,
            decoration: BoxDecoration(
              border: Border(right: BorderSide(color: p.line)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: _headerH,
                        child: Row(
                          children: [
                            const SizedBox(width: 13),
                            Expanded(
                              child: Text(
                                titles[0],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                                  for (final r in rows) {
                                    if (multi) {
                                      void open(SheetRow x) {
                                        if (x.children.isEmpty) return;
                                        expanded.add(x.key);
                                        x.children.values.forEach(open);
                                      }

                                      open(r);
                                    } else {
                                      expanded.add(r.key);
                                    }
                                  }
                                }
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                    for (var c = 1; c < fixedCols; c++) colHeader(c),
                  ],
                ),
                for (final (i, (chain, depth, total)) in visible.indexed)
                  total
                      ? subtotalLabel(chain.single)
                      : rowBg(i, depth, fixedRow(chain, depth)),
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
                cellW * months.length + _totalW + scrollExtra >
                box.maxWidth - fixedW,
            child: SingleChildScrollView(
              controller: hScroll,
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      for (var c = fixedCols; c < cols; c++) colHeader(c),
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
                  for (final (i, (chain, depth, total)) in visible.indexed)
                    if (total)
                      subtotalValues(chain.single)
                    else
                      rowBg(
                        i,
                        depth,
                        Row(
                          children: [
                            for (var c = fixedCols; c < cols; c++)
                              sized(c, cellFor(chain, depth, c)),
                            for (final m in months)
                              valueCell(chain.last, depth, m),
                            totalCell(
                              months.fold(
                                0,
                                (a, m) => a + (chain.last.values[m] ?? 0),
                              ),
                            ),
                          ],
                        ),
                      ),
                  Container(
                    height: _rowH,
                    decoration: footerDeco,
                    child: Row(
                      children: [
                        if (scrollExtra > 0) SizedBox(width: scrollExtra),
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

  /// Último nível: uma compra (ou série) só.
  bool leaf = false;
  final int? color;

  /// Parte do próprio usuário (ou sem divisão): não mostra "a receber".
  final bool mine;
  final values = <YearMonth, int>{};
  final paid = <YearMonth, int>{};
  final status = <YearMonth, PayStatus?>{};
  final entries = <YearMonth, OtherEntry>{};

  /// Todos os lançamentos da linha (vários podem cair no mesmo mês).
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
