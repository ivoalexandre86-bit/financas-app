import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../shared/group_screen.dart' show ShareMathCheck;
import '../shared/shared_widgets.dart' show PercentEditor;

/// O WhatsApp mostra até 10 opções numa lista.
const maxWhatsCategories = 10;

/// Grupo de despesas compartilhadas ao qual o cartão está vinculado (ex.:
/// "Cartão casa" → grupo Casa), se houver.
ShareGroup? linkedGroupOf(BuildContext context, CreditCard card) {
  final fc = context.read<FinanceController>();
  final sc = context.read<SharedController>();
  for (final id in fc.sharedGroupsOfCard(card.id)) {
    final g = sc.group(id);
    if (g != null && g.myRole.canManage && !g.archived) return g;
  }
  return null;
}

/// "Casa › Mercado · Você 50% · Ana 50%" ou "Só minha (sem dividir)".
String whatsSplitLabel(
  CardWhatsCategory c,
  SharedController sc, {
  bool withGroup = true,
}) {
  if (!c.isShared) return 'Só minha (sem dividir)';
  final g = sc.group(c.groupId);
  final cat = g?.category(c.shareCategoryId);
  if (g == null || cat == null || cat.archived) {
    return 'Categoria do grupo não existe mais: escolha de novo';
  }
  final p = c.percentages ?? cat.percentages;
  final people = [
    for (final id in g.splitIds)
      if ((p[id] ?? 0) > 0)
        '${id == sc.me ? 'Você' : g.nameOf(id).split(' ').first} ${bpLabel(p[id]!)}',
  ];
  final head = withGroup ? '${g.name} › ${cat.name}' : cat.name;
  return '$head · ${people.join(' · ')}'
      '${c.percentages == null ? '' : ' (só neste cartão)'}';
}

/// Seção do cartão: categorias oferecidas no WhatsApp e a divisão de cada.
class CardWhatsappSection extends StatelessWidget {
  final CreditCard card;
  const CardWhatsappSection({super.key, required this.card});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final sc = context.watch<SharedController>();
    final list = card.whatsappCategories;
    final group = linkedGroupOf(context, card);
    final full = list.length >= maxWhatsCategories;

    Future<void> save(List<CardWhatsCategory> next, String msg) => runAction(
      context,
      () => fc.saveCard(card.copyWith(whatsappCategories: next)),
      success: msg,
    );

    return SectionCard(
      key: const ValueKey('card-whatsapp'),
      title: 'Categorias no WhatsApp',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            list.isEmpty
                ? 'Hoje todas as categorias valem para este cartão. Escolha '
                      'só as que você usa nele e como cada uma é dividida: '
                      'ao lançar no app ou pelo WhatsApp, aparecem só essas, '
                      'já com a divisão.'
                : 'Ao lançar no ${card.name} (no app ou pelo WhatsApp), '
                      'aparecem só estas categorias, já com a divisão de cada uma.',
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
          const SizedBox(height: 8),
          for (final (i, c) in list.indexed)
            ListTile(
              key: ValueKey('card-wa-row-${c.categoryId}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                c.isShared ? Icons.call_split : Icons.person_outline,
                color: context.colors.primary,
              ),
              title: Text(fc.engine.categoryLabel(c.categoryId)),
              subtitle: Text(whatsSplitLabel(c, sc)),
              onTap: () => editCardWhatsCategory(context, card, index: i),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (i > 0)
                    IconButton(
                      tooltip: 'Subir',
                      icon: const Icon(Icons.arrow_upward, size: 18),
                      onPressed: () {
                        final next = [...list];
                        next.insert(i - 1, next.removeAt(i));
                        save(next, 'Ordem salva');
                      },
                    ),
                  IconButton(
                    key: ValueKey('card-wa-edit-${c.categoryId}'),
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () =>
                        editCardWhatsCategory(context, card, index: i),
                  ),
                  IconButton(
                    key: ValueKey('card-wa-del-${c.categoryId}'),
                    tooltip: 'Tirar',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () =>
                        save([...list]..removeAt(i), 'Categoria retirada'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('card-wa-add'),
                icon: const Icon(Icons.add),
                label: const Text('Adicionar categoria'),
                onPressed: full
                    ? null
                    : () => editCardWhatsCategory(context, card),
              ),
              if (group != null && !full)
                OutlinedButton.icon(
                  key: const ValueKey('card-wa-fill'),
                  icon: const Icon(Icons.playlist_add),
                  label: Text('Trazer as categorias de ${group.name}'),
                  onPressed: () async {
                    final next = fillFromGroup(list, group, fc.data.categories);
                    if (next.length == list.length) {
                      showMessage(
                        context,
                        'Todas as categorias de ${group.name} já estão aqui '
                        '(ou não têm categoria com o mesmo nome no orçamento).',
                      );
                      return;
                    }
                    await save(
                      next,
                      '${next.length - list.length} categorias adicionadas',
                    );
                  },
                ),
            ],
          ),
          if (full)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'O WhatsApp mostra até $maxWhatsCategories opções numa lista.',
                style: context.text.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Acrescenta as categorias ativas do [group] que têm uma categoria do
/// orçamento correspondente (última escolha ou mesmo nome), cada uma com
/// os percentuais do grupo. Para em [maxWhatsCategories].
List<CardWhatsCategory> fillFromGroup(
  List<CardWhatsCategory> current,
  ShareGroup group,
  List<FinCategory> categories,
) {
  final next = [...current];
  final used = {for (final c in current) c.categoryId};
  final reverse = {for (final e in group.categoryMap.entries) e.value: e.key};
  for (final gc in group.activeCategories) {
    if (next.length >= maxWhatsCategories) break;
    final mapped = reverse[gc.id];
    final expense = categories.where((c) => c.kind == CategoryKind.expense);
    final budget =
        expense.where((c) => c.id == mapped).firstOrNull ??
        expense
            .where((c) => SharedBudgetSync.sameName(c.name, gc.name))
            .firstOrNull;
    if (budget == null || used.contains(budget.id)) continue;
    used.add(budget.id);
    next.add(
      CardWhatsCategory(
        categoryId: budget.id,
        groupId: group.id,
        shareCategoryId: gc.id,
      ),
    );
  }
  return next;
}

/// Cria ([index] nulo) ou edita a categoria do cartão no WhatsApp.
Future<void> editCardWhatsCategory(
  BuildContext context,
  CreditCard card, {
  int? index,
}) async {
  final fc = context.read<FinanceController>();
  final sc = context.read<SharedController>();
  final list = card.whatsappCategories;
  final cur = index == null ? null : list[index];
  final used = {
    for (final (i, c) in list.indexed)
      if (i != index) c.categoryId,
  };
  final cats =
      fc.data.categories
          .where((c) => c.kind == CategoryKind.expense && !used.contains(c.id))
          .toList()
        ..sort(
          (a, b) => fc.engine
              .categoryLabel(a.id)
              .toLowerCase()
              .compareTo(fc.engine.categoryLabel(b.id).toLowerCase()),
        );
  if (cats.isEmpty) {
    showMessage(context, 'Todas as categorias de despesa já estão na lista.');
    return;
  }
  final groups = sc.available
      ? sc.managedGroups.where((g) => !g.archived).toList()
      : <ShareGroup>[];
  final linked = linkedGroupOf(context, card);

  String? categoryId = cur?.categoryId ?? cats.first.id;
  // "grupo|categoria do grupo" ou null (só minha).
  String? split = cur != null && cur.isShared
      ? '${cur.groupId}|${cur.shareCategoryId}'
      : null;
  var splitTouched = cur != null;
  var custom = cur?.percentages != null;
  Map<String, int> value = Map.of(cur?.percentages ?? const {});
  String? error;

  String? suggest(String? budgetId) {
    final g = linked;
    if (g == null) return null;
    final c = sc.suggestCategory(g, budgetId);
    return c == null ? null : '${g.id}|${c.id}';
  }

  if (cur == null) split = suggest(categoryId);

  (ShareGroup, ShareCategory)? parts(String? s) {
    if (s == null) return null;
    final [gid, cid] = s.split('|');
    final g = sc.group(gid);
    final c = g?.category(cid);
    return g == null || c == null ? null : (g, c);
  }

  await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final p = parts(split);
        return AlertDialog(
          title: Text(
            cur == null ? 'Categoria no WhatsApp' : 'Editar categoria',
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    key: const ValueKey('card-wa-cat'),
                    initialValue: categoryId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Categoria'),
                    items: [
                      for (final c in cats)
                        DropdownMenuItem(
                          value: c.id,
                          child: Text(fc.engine.categoryLabel(c.id)),
                        ),
                    ],
                    onChanged: (v) => set(() {
                      categoryId = v;
                      if (!splitTouched) split = suggest(v);
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    key: ValueKey('card-wa-split-$categoryId'),
                    initialValue: split,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Divisão'),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Só minha (sem dividir)'),
                      ),
                      for (final g in groups)
                        for (final c in g.activeCategories)
                          DropdownMenuItem(
                            value: '${g.id}|${c.id}',
                            child: Text(
                              '${g.name} › ${c.name}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                    ],
                    onChanged: (v) => set(() {
                      split = v;
                      splitTouched = true;
                      custom = false;
                      value = {};
                      error = null;
                    }),
                  ),
                  if (groups.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Para dividir, crie um grupo em Despesas compartilhadas.',
                        style: ctx.text.bodySmall,
                      ),
                    ),
                  if (p != null) ...[
                    SwitchListTile(
                      key: const ValueKey('card-wa-custom'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Percentuais só para este cartão'),
                      subtitle: Text(
                        custom
                            ? 'A categoria do grupo continua com os dela.'
                            : 'Usa os da categoria: ${whatsSplitLabel(CardWhatsCategory(categoryId: '', groupId: p.$1.id, shareCategoryId: p.$2.id), sc, withGroup: false)}',
                      ),
                      value: custom,
                      onChanged: (v) => set(() {
                        custom = v;
                        value = Map.of(p.$2.percentages);
                        error = null;
                      }),
                    ),
                    if (custom)
                      PercentEditor(
                        key: ValueKey('card-wa-pct-$split'),
                        ids: p.$1.splitIds,
                        nameOf: p.$1.splitLabel,
                        initial: value.isEmpty ? p.$2.percentages : value,
                        onChanged: (v, e) {
                          value = v;
                          set(() => error = e);
                        },
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              key: const ValueKey('card-wa-save'),
              onPressed:
                  categoryId == null ||
                      (custom &&
                          p != null &&
                          (error != null ||
                              ShareMathCheck.invalid(value, p.$1)))
                  ? null
                  : () async {
                      final entry = CardWhatsCategory(
                        categoryId: categoryId!,
                        groupId: p?.$1.id,
                        shareCategoryId: p?.$2.id,
                        percentages: p != null && custom ? value : null,
                      );
                      final next = [...list];
                      if (index == null) {
                        next.add(entry);
                      } else {
                        next[index] = entry;
                      }
                      final ok = await runAction(
                        ctx,
                        () => fc.saveCard(
                          card.copyWith(whatsappCategories: next),
                        ),
                        success: 'Categoria salva',
                      );
                      if (ok && ctx.mounted) Navigator.pop(ctx, true);
                    },
              child: const Text('Salvar'),
            ),
          ],
        );
      },
    ),
  );
}
