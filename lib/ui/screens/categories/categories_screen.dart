import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/ids.dart';
import '../../../data/default_categories.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/category_icons.dart';
import '../../widgets/common.dart';
import '../../widgets/remembered_filters.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import '../../widgets/view_mode.dart';
import '../../app_shell.dart';

/// Ajuste das categorias: renomear, trocar ícone/cor, mover, excluir e
/// adicionar subcategorias.
class CategoriesScreen extends StatefulWidget {
  final CategoryKind initialKind;

  /// Embutida como aba de uma central: sem Scaffold/AppBar/FAB próprios.
  final bool embedded;
  const CategoriesScreen({
    super.key,
    this.initialKind = CategoryKind.expense,
    this.embedded = false,
  });
  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen>
    with RememberedFilters {
  late CategoryKind kind = widget.initialKind;
  String query = '';
  ViewMode view = ViewMode.cards;

  @override
  String get filterKey => 'categories';

  @override
  Map<String, Object?> filtersToJson() => {'view': view.name};

  @override
  void restoreFilters(Map<String, Object?> saved, FinanceController fc) =>
      view = FilterJson.enumOrNull(ViewMode.values, saved['view']) ?? view;

  Future<void> _edit(
    FinanceController fc, {
    FinCategory? category,
    String? parentId,
  }) async {
    if (category != null && !fc.canEditCategory(category)) {
      showMessage(
        context,
        '“${category.name}” é de todos os usuários: só o administrador altera',
      );
      return;
    }
    final c = await showModalBottomSheet<FinCategory>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CategorySheet(
        fc: fc,
        kind: kind,
        category: category,
        parentId: parentId,
      ),
    );
    if (c != null && mounted) {
      await runAction(
        context,
        () => fc.saveCategory(c),
        success: 'Categoria salva',
      );
    }
  }

  Future<void> _delete(FinanceController fc, FinCategory c) async {
    final ok = await confirmDialog(
      context,
      title: 'Excluir “${c.name}”?',
      message: c.global
          ? 'Ela deixa de aparecer para todos os usuários. Quem já usou '
                'continua com ela; nos seus lançamentos, passa para a '
                'categoria principal (ou fica sem categoria).'
          : c.parentId == null
          ? 'Subcategorias passam a ser categorias principais e os lançamentos ficam sem categoria.'
          : 'Os lançamentos passam para a categoria principal.',
      confirm: 'Excluir',
      destructive: true,
    );
    if (ok && mounted) {
      await runAction(
        context,
        () => fc.deleteCategory(c),
        success: 'Categoria excluída',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final q = query.trim().toLowerCase();
    // Uso de cada categoria (lançamentos + recorrências).
    final uses = <String, int>{};
    for (final t in fc.data.transactions) {
      final id = t.categoryId;
      if (id != null) uses[id] = (uses[id] ?? 0) + 1;
    }
    for (final r in fc.data.recurringRules) {
      final id = r.categoryId;
      if (id != null) uses[id] = (uses[id] ?? 0) + 1;
    }
    int byName(FinCategory a, FinCategory b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());
    List<FinCategory> subsOf(FinCategory r) =>
        fc.data.categories.where((c) => c.parentId == r.id).toList()
          ..sort(byName);
    bool hit(FinCategory c) => q.isEmpty || c.name.toLowerCase().contains(q);
    final roots =
        fc.data.categories
            .where((c) => c.kind == kind && c.parentId == null)
            .where((r) => hit(r) || subsOf(r).any(hit))
            .toList()
          ..sort(byName);

    String usage(FinCategory c) {
      final n = uses[c.id] ?? 0;
      return n == 0
          ? 'sem lançamentos'
          : '$n ${n == 1 ? 'lançamento' : 'lançamentos'}';
    }

    // A de todos os usuários só o administrador altera.
    Widget actions(FinCategory c, String what, double size) =>
        fc.canEditCategory(c)
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Editar$what',
                icon: Icon(Icons.edit_outlined, size: size),
                onPressed: () => _edit(fc, category: c),
              ),
              IconButton(
                tooltip: 'Excluir$what',
                icon: Icon(Icons.delete_outline, size: size),
                onPressed: () => _delete(fc, c),
              ),
            ],
          )
        : const SizedBox.shrink();

    Widget subTile(FinCategory s) => ListTile(
      key: ValueKey('cat-${s.id}'),
      dense: true,
      contentPadding: const EdgeInsets.only(left: 28, right: 4),
      leading: Icon(categoryIcon(s.icon), size: 18, color: Color(s.color)),
      title: Text(s.name),
      subtitle: Text([if (s.global) 'para todos', usage(s)].join(' · ')),
      onTap: () => _edit(fc, category: s),
      trailing: actions(s, '', 18),
    );

    Widget rootCard(FinCategory r) {
      final subs = subsOf(r).where((s) => hit(s) || hit(r)).toList();
      return Card(
        key: ValueKey('cat-${r.id}'),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                contentPadding: const EdgeInsets.only(left: 16, right: 4),
                leading: CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(r.color).withValues(alpha: 0.12),
                  child: Icon(
                    categoryIcon(r.icon),
                    color: Color(r.color),
                    size: 20,
                  ),
                ),
                title: Text(
                  r.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${subsOf(r).length} '
                  '${subsOf(r).length == 1 ? 'subcategoria' : 'subcategorias'}'
                  ' · ${usage(r)}${r.global ? ' · para todos' : ''}',
                ),
                onTap: () => _edit(fc, category: r),
                trailing: actions(r, ' categoria', 20),
              ),
              for (final s in subs) subTile(s),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 20, bottom: 4),
                  child: TextButton.icon(
                    key: ValueKey('add-sub-${r.id}'),
                    onPressed: () => _edit(fc, parentId: r.id),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Adicionar subcategoria'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final viewToggle = ViewModeToggle(
      keyPrefix: 'categories',
      mode: view,
      onChanged: (v) => setFilters(() => view = v),
    );
    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              leading: ShellMenuButton.maybe(context),
              title: const Text('Categorias'),
              actions: [viewToggle],
            ),
      floatingActionButton: FloatingActionButton.extended(
        isExtended: !isPhone(context),
        heroTag: 'fab-cat',
        onPressed: () => _edit(fc),
        icon: const Icon(Icons.add),
        label: const Text('Nova categoria'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            children: [
              if (widget.embedded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: viewToggle,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: SegmentedButton<CategoryKind>(
                  segments: const [
                    ButtonSegment(
                      value: CategoryKind.expense,
                      label: Text('Despesas'),
                    ),
                    ButtonSegment(
                      value: CategoryKind.income,
                      label: Text('Receitas'),
                    ),
                  ],
                  selected: {kind},
                  onSelectionChanged: (s) => setState(() => kind = s.first),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Buscar categoria ou subcategoria',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
              Expanded(
                child: roots.isEmpty
                    ? EmptyState(
                        icon: Icons.category_outlined,
                        title: q.isEmpty
                            ? 'Nenhuma categoria'
                            : 'Nenhuma categoria encontrada',
                      )
                    : view == ViewMode.grid
                    ? ListView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                        children: [
                          _grid(fc, [
                            for (final r in roots) ...[
                              r,
                              ...subsOf(r).where((s) => hit(s) || hit(r)),
                            ],
                          ], uses),
                        ],
                      )
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 96),
                        children: [for (final r in roots) rootCard(r)],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Categorias e subcategorias em grade ordenável; a subcategoria fica
  /// logo abaixo da principal na ordem padrão.
  Widget _grid(
    FinanceController fc,
    List<FinCategory> rows,
    Map<String, int> uses,
  ) {
    final byId = fc.data.categoryById;
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final strong = context.text.bodyMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    String parentName(FinCategory c) => byId[c.parentId]?.name ?? '';
    // Caminho "Principal / Sub": mantém a hierarquia na ordem por nome.
    String path(FinCategory c) =>
        c.parentId == null ? c.name : '${parentName(c)}\u0000${c.name}';
    final subCount = <String, int>{};
    for (final c in fc.data.categories) {
      final p = c.parentId;
      if (p != null) subCount[p] = (subCount[p] ?? 0) + 1;
    }
    int used(FinCategory c) => uses[c.id] ?? 0;
    int total(List<FinCategory> l) => l.fold(0, (t, c) => t + used(c));
    String usage(int n) => '$n ${n == 1 ? 'lançamento' : 'lançamentos'}';
    Widget icon(FinCategory c, double size) =>
        Icon(categoryIcon(c.icon), size: size, color: Color(c.color));

    return SortGrid<FinCategory>(
      keyPrefix: 'categories',
      noun: ('categoria', 'categorias'),
      rows: rows,
      rowId: (c) => c.id,
      accent: (context, c) => Color(c.color),
      onOpen: (c) => _edit(fc, category: c),
      initialSort: 'name',
      tieBreak: (a, b) => text(path(a), path(b)),
      columns: [
        SortCol(
          id: 'name',
          label: 'Categoria',
          width: 220,
          minWidth: 150,
          flexible: true,
          fill: true,
          text: (a) => path(a),
          compare: (a, b) => text(path(a), path(b)),
          cell: (context, c) => GridCell(
            child: Row(
              children: [
                if (c.parentId != null) const SizedBox(width: 18),
                icon(c, 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: c.parentId == null
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SortCol(
          id: 'kind',
          label: 'Tipo',
          width: 110,
          compare: (a, b) => a.kind.index.compareTo(b.kind.index),
          cell: (context, c) => GridCell(
            child: Text(
              c.kind == CategoryKind.expense ? 'Despesa' : 'Receita',
              style: context.text.bodySmall,
            ),
          ),
        ),
        SortCol(
          id: 'parent',
          label: 'Categoria pai',
          width: 170,
          minWidth: 110,
          flexible: true,
          text: (a) => parentName(a),
          compare: (a, b) => text(parentName(a), parentName(b)),
          cell: (context, c) => GridCell(
            child: Text(
              c.parentId == null ? '—' : parentName(c),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtle,
            ),
          ),
        ),
        SortCol(
          id: 'who',
          label: 'Disponível para',
          width: 140,
          text: (a) => a.global ? 'Todos' : 'Minha conta',
          compare: (a, b) => (a.global ? 0 : 1).compareTo(b.global ? 0 : 1),
          cell: (context, c) => GridCell(
            child: Text(c.global ? 'Todos' : 'Minha conta', style: subtle),
          ),
        ),
        SortCol(
          id: 'subs',
          label: 'Subcategorias',
          width: 130,
          right: true,
          compare: (a, b) =>
              (subCount[a.id] ?? 0).compareTo(subCount[b.id] ?? 0),
          cell: (context, c) => GridCell(
            right: true,
            child: Text(
              c.parentId == null ? '${subCount[c.id] ?? 0}' : '—',
              style: context.text.bodySmall,
            ),
          ),
        ),
        SortCol(
          id: 'uses',
          label: 'Lançamentos',
          width: 124,
          right: true,
          highlight: true,
          compare: (a, b) => used(a).compareTo(used(b)),
          cell: (context, c) =>
              GridCell(right: true, child: Text('${used(c)}', style: strong)),
          footer: (context, l) => Text('${total(l)}', style: strong),
        ),
        SortCol(
          id: 'actions',
          label: '',
          width: 48,
          cell: (context, c) => !fc.canEditCategory(c)
              ? const SizedBox.shrink()
              : Center(
                  child: IconButton(
                    key: ValueKey('categories-delete-${c.id}'),
                    tooltip: 'Excluir',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: () => _delete(fc, c),
                  ),
                ),
        ),
      ],
      compactRow: (context, c) => Row(
        children: [
          if (c.parentId != null) const SizedBox(width: 16),
          icon(c, 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [
                    if (c.parentId != null)
                      'em ${parentName(c)}'
                    else
                      '${subCount[c.id] ?? 0} '
                          '${(subCount[c.id] ?? 0) == 1 ? 'subcategoria' : 'subcategorias'}',
                    usage(used(c)),
                    if (c.global) 'para todos',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtle,
                ),
              ],
            ),
          ),
        ],
      ),
      footerLabel: (context, l) => Text(
        'Total · ${l.length} ${l.length == 1 ? 'categoria' : 'categorias'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gridFooterLabelStyle(context),
      ),
      compactFooter: (context, l) => Text(usage(total(l)), style: strong),
    );
  }
}

class _CategorySheet extends StatefulWidget {
  final FinanceController fc;
  final CategoryKind kind;
  final FinCategory? category;
  final String? parentId;
  const _CategorySheet({
    required this.fc,
    required this.kind,
    this.category,
    this.parentId,
  });
  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  late final name = TextEditingController(text: widget.category?.name ?? '');
  late String icon = widget.category?.icon ?? 'other';
  late int color =
      widget.category?.color ??
      widget.fc.data.categoryById[widget.parentId]?.color ??
      palette.first;
  late String? parentId = widget.category?.parentId ?? widget.parentId;
  late bool global = widget.category?.global ?? false;

  /// Só o administrador escolhe, e só para categoria criada por alguém (as
  /// padrão todos já têm).
  bool get canShare =>
      widget.fc.globalCategories != null &&
      (widget.category == null || !isDefaultCategory(widget.category!.id));

  @override
  Widget build(BuildContext context) {
    final kind = widget.category?.kind ?? widget.kind;
    final parents = widget.fc.data.categories
        .where(
          (c) =>
              c.kind == kind &&
              c.parentId == null &&
              c.id != widget.category?.id,
        )
        .toList();
    final hasChildren =
        widget.category != null &&
        widget.fc.data.categories.any((c) => c.parentId == widget.category!.id);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.category != null
                  ? 'Editar categoria'
                  : widget.parentId != null
                  ? 'Nova subcategoria'
                  : 'Nova categoria',
              style: context.text.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Nome'),
            ),
            const SizedBox(height: 12),
            if (!hasChildren)
              DropdownButtonFormField<String?>(
                initialValue: parentId,
                decoration: const InputDecoration(
                  labelText: 'Categoria principal',
                ),
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('Nenhuma (principal)'),
                  ),
                  for (final p in parents)
                    DropdownMenuItem(value: p.id, child: Text(p.name)),
                ],
                onChanged: (v) => setState(() => parentId = v),
              ),
            if (canShare) ...[
              const SizedBox(height: 16),
              Text('Disponível para', style: context.text.labelLarge),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                key: const ValueKey('category-audience'),
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.person_outline),
                    label: Text('Minha conta'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.public),
                    label: Text('Todos os usuários'),
                  ),
                ],
                selected: {global},
                onSelectionChanged: (s) => setState(() => global = s.first),
              ),
              const SizedBox(height: 6),
              Text(
                global
                    ? 'Aparece para todos os usuários do app. Só o '
                          'administrador altera.'
                    : 'Só você e quem divide a conta com você veem.',
                style: context.text.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text('Ícone', style: context.text.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in categoryIcons.entries)
                  ChoiceChip(
                    label: Icon(e.value, size: 18),
                    selected: icon == e.key,
                    onSelected: (_) => setState(() => icon = e.key),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Cor', style: context.text.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in palette)
                  GestureDetector(
                    onTap: () => setState(() => color = c),
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: Color(c),
                      child: color == c
                          ? const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 16,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () {
                if (name.text.trim().isEmpty) return;
                final base =
                    widget.category ??
                    FinCategory(id: newId('cat_'), name: '', kind: kind);
                Navigator.pop(
                  context,
                  base.copyWith(
                    name: name.text.trim(),
                    icon: icon,
                    color: color,
                    parentId: parentId,
                    global: global,
                  ),
                );
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
  }
}
