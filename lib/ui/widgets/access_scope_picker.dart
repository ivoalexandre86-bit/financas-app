import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/cloud/account_api.dart';
import '../../domain/models/entities.dart';
import '../../domain/models/shared.dart';
import '../../state/finance_controller.dart';
import '../../state/shared_controller.dart';
import '../theme.dart';

/// Grupo de despesas compartilhadas e as compras dele (id, rótulo).
class ScopeGroup {
  final String id;
  final String name;
  final List<(String, String)> expenses;
  const ScopeGroup(this.id, this.name, [this.expenses = const []]);
}

/// O que pode ser liberado do meu orçamento, como pares (id, nome): cartões e
/// contas ativos, categorias, dependentes e despesas compartilhadas.
class ScopeOptions {
  final List<(String, String)> cards;
  final List<(String, String)> accounts;

  /// Categorias (id, nome, id da categoria-pai).
  final List<(String, String, String?)> categories;

  /// Dependentes (id, "Nome · Cartão X").
  final List<(String, String)> holders;
  final List<ScopeGroup> sharedGroups;
  const ScopeOptions({
    this.cards = const [],
    this.accounts = const [],
    this.categories = const [],
    this.holders = const [],
    this.sharedGroups = const [],
  });

  /// Lê do orçamento aberto; sem ele (ex.: testes), listas vazias.
  factory ScopeOptions.of(BuildContext context) {
    final fc = context.read<FinanceController?>();
    if (fc == null) return const ScopeOptions();
    SharedController? sc;
    try {
      sc = context.read<SharedController?>();
    } catch (_) {
      sc = null;
    }
    final d = fc.data;
    final byId = {for (final c in d.categories) c.id: c};
    String catName(FinCategory c) {
      final parent = c.parentId == null ? null : byId[c.parentId];
      return parent == null ? c.name : '${parent.name} › ${c.name}';
    }

    final cats = [for (final c in d.categories) (c.id, catName(c), c.parentId)]
      ..sort((x, y) => x.$2.toLowerCase().compareTo(y.$2.toLowerCase()));
    return ScopeOptions(
      cards: [for (final c in fc.activeCards) (c.id, c.name)],
      accounts: [for (final a in fc.activeAccounts) (a.id, a.name)],
      categories: cats,
      holders: [
        for (final c in fc.activeCards)
          for (final h in c.dependents) (h.id, '${h.name} · Cartão ${c.name}'),
        for (final a in fc.activeAccounts)
          for (final h in a.dependents) (h.id, '${h.name} · Conta ${a.name}'),
      ],
      sharedGroups: [
        for (final g in sc?.groups ?? const <ShareGroup>[])
          ScopeGroup(g.id, g.name, [
            for (final e
                in g.expenses.where((e) => !e.isDeleted).toList()
                  ..sort((x, y) => y.date.compareTo(x.date)))
              (
                e.id,
                '${Dates.format(e.date)} · ${e.description} · '
                    '${Money(e.total).formatVisible()}',
              ),
          ]),
      ],
    );
  }

  /// "Todo o orçamento" ou "Cartão Nubank, Conta Itaú, Categoria Pet".
  String label(AccessScope? scope) {
    if (scope == null) return 'Todo o orçamento';
    String name(Iterable<(String, String)> l, String id) =>
        l.where((e) => e.$1 == id).firstOrNull?.$2 ?? '(removido)';
    final catPairs = [for (final c in categories) (c.$1, c.$2)];
    final groupPairs = [for (final g in sharedGroups) (g.id, g.name)];
    final parts = [
      for (final id in scope.cards) 'Cartão ${name(cards, id)}',
      for (final id in scope.accounts) 'Conta ${name(accounts, id)}',
      for (final id in scope.categories) 'Categoria ${name(catPairs, id)}',
      for (final id in scope.holders)
        'Dependente ${name(holders, id).split(' · ').first}',
      if (scope.sharedAll) 'Todas as despesas compartilhadas',
      for (final id in scope.sharedGroups)
        'Compartilhadas: ${name(groupPairs, id)}',
      if (scope.sharedExpenses.isNotEmpty)
        scope.sharedExpenses.length == 1
            ? '1 compra compartilhada'
            : '${scope.sharedExpenses.length} compras compartilhadas',
    ];
    return parts.isEmpty ? 'Nada liberado' : parts.join(', ');
  }
}

/// Escolha em andamento (convite ou edição do acesso).
class ScopeDraft {
  bool limited;
  final Set<String> cards;
  final Set<String> accounts;
  final Set<String> categories;
  final Set<String> holders;
  bool sharedAll;
  final Set<String> sharedGroups;
  final Set<String> sharedExpenses;

  ScopeDraft(AccessScope? s, {bool? limited})
    : limited = limited ?? s != null,
      cards = {...?s?.cards},
      accounts = {...?s?.accounts},
      categories = {...?s?.categories},
      holders = {...?s?.holders},
      sharedAll = s?.sharedAll ?? false,
      sharedGroups = {...?s?.sharedGroups},
      sharedExpenses = {...?s?.sharedExpenses};

  AccessScope get _scope => AccessScope(
    cards: cards.toList(),
    accounts: accounts.toList(),
    categories: categories.toList(),
    holders: holders.toList(),
    sharedAll: sharedAll,
    sharedGroups: sharedAll ? const [] : sharedGroups.toList(),
    sharedExpenses: sharedAll ? const [] : sharedExpenses.toList(),
  );

  /// Limitado sem nada marcado.
  bool get isEmpty => limited && _scope.isEmpty;

  /// null = todo o orçamento.
  AccessScope? build() => limited ? _scope : null;

  static const emptyError = 'Marque ao menos uma opção do que a pessoa vê.';
}

/// Escolha do acesso: todo o orçamento ou só o que for marcado (cartões,
/// contas, categorias, dependentes, despesas compartilhadas).
/// Usado no convite (dentro do formulário) e na edição do acesso.
class AccessScopeFields extends StatelessWidget {
  final ScopeOptions options;
  final ScopeDraft draft;
  final VoidCallback onChanged;

  /// Mensagem de erro (ex.: nada marcado).
  final String? error;

  const AccessScopeFields({
    super.key,
    required this.options,
    required this.draft,
    required this.onChanged,
    this.error,
  });

  @override
  Widget build(BuildContext context) {
    Widget box(
      String key,
      String id,
      String label,
      Set<String> set, {
      bool enabled = true,
      ValueChanged<bool>? also,
    }) => CheckboxListTile(
      key: ValueKey(key),
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: set.contains(id),
      title: Text(label),
      onChanged: enabled
          ? (v) {
              v == true ? set.add(id) : set.remove(id);
              also?.call(v == true);
              onChanged();
            }
          : null,
    );
    Widget header(String text, [String? hint]) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: context.text.labelLarge),
          if (hint != null) Text(hint, style: context.text.bodySmall),
        ],
      ),
    );
    Widget section(
      String key,
      String title,
      int marked,
      List<Widget> children, {
      String? hint,
    }) => Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: ValueKey(key),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(left: 8),
        initiallyExpanded: marked > 0,
        title: Text(
          marked > 0 ? '$title ($marked)' : title,
          style: context.text.labelLarge,
        ),
        subtitle: hint == null
            ? null
            : Text(hint, style: context.text.bodySmall),
        children: children,
      ),
    );
    final d = draft;
    final children = <String, List<String>>{};
    for (final c in options.categories) {
      if (c.$3 != null) (children[c.$3!] ??= []).add(c.$1);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        RadioGroup<bool>(
          groupValue: d.limited,
          onChanged: (v) {
            d.limited = v ?? false;
            onChanged();
          },
          child: const Column(
            children: [
              RadioListTile<bool>(
                key: ValueKey('scope-limited'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: true,
                title: Text('Só o que eu escolher'),
                subtitle: Text(
                  'Vê e lança apenas no que você marcar: cartões, contas, '
                  'categorias, dependentes ou despesas compartilhadas.',
                ),
              ),
              RadioListTile<bool>(
                key: ValueKey('scope-all'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: false,
                title: Text('Todo o orçamento'),
              ),
            ],
          ),
        ),
        if (d.limited) ...[
          if (options.cards.isNotEmpty)
            header('Cartões', 'Tudo o que é lançado no cartão.'),
          for (final (id, name) in options.cards)
            box('scope-$id', id, name, d.cards),
          if (options.accounts.isNotEmpty)
            header('Contas', 'Tudo o que é lançado na conta.'),
          for (final (id, name) in options.accounts)
            box('scope-$id', id, name, d.accounts),
          if (options.categories.isNotEmpty)
            section(
              'scope-section-categories',
              'Categorias',
              d.categories.length,
              hint:
                  'Só os lançamentos destas categorias, em qualquer '
                  'cartão ou conta.',
              [
                for (final (id, name, _) in options.categories)
                  box(
                    'scope-cat-$id',
                    id,
                    name,
                    d.categories,
                    // Marcar a categoria-pai leva as subcategorias junto.
                    also: (v) {
                      for (final sub in children[id] ?? const <String>[]) {
                        v ? d.categories.add(sub) : d.categories.remove(sub);
                      }
                    },
                  ),
              ],
            ),
          if (options.holders.isNotEmpty)
            section(
              'scope-section-holders',
              'Dependentes (Quem usou)',
              d.holders.length,
              hint: 'Só o que cada dependente gastou no cartão ou conta.',
              [
                for (final (id, name) in options.holders)
                  box('scope-holder-$id', id, name, d.holders),
              ],
            ),
          section(
            'scope-section-shared',
            'Despesas compartilhadas',
            d.sharedAll ? 1 : d.sharedGroups.length + d.sharedExpenses.length,
            hint: 'Todas, as de um grupo ou só as compras que você marcar.',
            [
              CheckboxListTile(
                key: const ValueKey('scope-shared-all'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: d.sharedAll,
                title: const Text('Todas as despesas compartilhadas'),
                subtitle: const Text('Inclui as que forem criadas depois.'),
                onChanged: (v) {
                  d.sharedAll = v == true;
                  onChanged();
                },
              ),
              if (options.sharedGroups.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Você ainda não participa de nenhum grupo de despesas '
                    'compartilhadas.',
                    style: context.text.bodySmall,
                  ),
                ),
              if (!d.sharedAll)
                for (final g in options.sharedGroups) ...[
                  box(
                    'scope-group-${g.id}',
                    g.id,
                    'Grupo ${g.name} (todas as compras dele)',
                    d.sharedGroups,
                  ),
                  if (g.expenses.isNotEmpty && !d.sharedGroups.contains(g.id))
                    Padding(
                      padding: const EdgeInsets.only(left: 24),
                      child: section(
                        'scope-section-group-${g.id}',
                        'Escolher compras de ${g.name}',
                        g.expenses
                            .where((e) => d.sharedExpenses.contains(e.$1))
                            .length,
                        [
                          for (final (id, label) in g.expenses)
                            box('scope-exp-$id', id, label, d.sharedExpenses),
                        ],
                      ),
                    ),
                ],
            ],
          ),
          if (error != null)
            Text(error!, style: TextStyle(color: context.colors.error)),
        ],
      ],
    );
  }
}

/// Diálogo para editar o acesso de uma pessoa. Devolve null se cancelou;
/// `(null,)` = todo o orçamento; `(scope,)` = só o escolhido.
Future<(AccessScope?,)?> pickAccessScope(
  BuildContext context, {
  required String who,
  AccessScope? initial,
  ScopeOptions? options,
}) => showDialog<(AccessScope?,)>(
  context: context,
  builder: (_) => _ScopeDialog(
    who: who,
    initial: initial,
    options: options ?? ScopeOptions.of(context),
  ),
);

class _ScopeDialog extends StatefulWidget {
  final String who;
  final AccessScope? initial;
  final ScopeOptions options;
  const _ScopeDialog({
    required this.who,
    required this.initial,
    required this.options,
  });
  @override
  State<_ScopeDialog> createState() => _ScopeDialogState();
}

class _ScopeDialogState extends State<_ScopeDialog> {
  late final draft = ScopeDraft(widget.initial);
  String? error;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Acesso de ${widget.who}'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: AccessScopeFields(
          options: widget.options,
          draft: draft,
          error: error,
          onChanged: () => setState(() => error = null),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        key: const ValueKey('scope-save'),
        onPressed: () {
          if (draft.isEmpty) {
            setState(() => error = ScopeDraft.emptyError);
            return;
          }
          Navigator.pop(context, (draft.build(),));
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}
