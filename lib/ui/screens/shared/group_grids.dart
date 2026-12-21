import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'group_screen.dart';

// Grades da tela do grupo: participantes (papel editável na própria linha)
// e percentuais por categoria (cada célula editável, grava quando a linha
// soma 100%).

/// "60" → 6000; "33,33" → 3333. Nulo se não for um percentual entre 0 e 100.
int? parsePercentBp(String text) {
  final t = text.replaceAll('%', '').replaceAll(',', '.').trim();
  if (t.isEmpty) return 0;
  final v = double.tryParse(t);
  if (v == null || v < 0 || v > 100) return null;
  return (v * 100).round();
}

/// Ajusta a linha depois que [edited] passou a valer [value]: com duas
/// pessoas, a outra fica com o resto; com mais, o dono (primeiro de [ids])
/// absorve a diferença quando der. Devolve só quem está na divisão.
Map<String, int> rebalancePercentages(
  Map<String, int> current,
  List<String> ids,
  String edited,
  int value,
) {
  final out = {for (final id in ids) id: current[id] ?? 0};
  out[edited] = value;
  String? balancer;
  if (ids.length == 2) {
    balancer = ids.firstWhere((id) => id != edited);
  } else if (ids.length > 2 && edited != ids.first) {
    balancer = ids.first;
  }
  if (balancer != null) {
    final others = out.entries
        .where((e) => e.key != balancer)
        .fold(0, (a, e) => a + e.value);
    final rest = fullBp - others;
    if (rest >= 0) out[balancer] = rest;
  }
  return out;
}

int _sum(Map<String, int> p, List<String> ids) =>
    ids.fold(0, (a, id) => a + (p[id] ?? 0));

/// Participantes em grade: o dono troca o papel (Gestor/Participante) direto
/// na linha, remove ou convida de novo quem recusou ou saiu.
class MembersGrid extends StatelessWidget {
  final ShareGroup group;
  final bool owner;
  const MembersGrid({super.key, required this.group, required this.owner});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final g = group;
    final members = g.members
        .where((m) => owner || m.isActive || m.isInvited)
        .toList();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        key: const ValueKey('members-grid'),
        columnSpacing: 20,
        headingRowHeight: 36,
        dataRowMinHeight: 40,
        dataRowMaxHeight: 48,
        columns: [
          const DataColumn(label: Text('Pessoa')),
          const DataColumn(label: Text('Papel')),
          const DataColumn(label: Text('Situação')),
          const DataColumn(label: Text('E-mail')),
          if (owner) const DataColumn(label: Text('')),
        ],
        rows: [
          for (final m in members)
            DataRow(
              cells: [
                DataCell(Text(m.userId == sc.me ? '${m.name} (você)' : m.name)),
                DataCell(_roleCell(context, m)),
                DataCell(_status(context, m)),
                DataCell(Text(m.email ?? '')),
                if (owner) DataCell(_actions(context, m)),
              ],
            ),
        ],
      ),
    );
  }

  bool _canEdit(ShareMember m) =>
      owner &&
      !m.guest &&
      m.role != ShareRole.owner &&
      (m.isActive || m.isInvited);

  Widget _roleCell(BuildContext context, ShareMember m) {
    if (!_canEdit(m)) return Text(m.role.label);
    return DropdownButtonHideUnderline(
      child: DropdownButton<ShareRole>(
        key: ValueKey('role-${m.userId}'),
        value: m.role,
        isDense: true,
        items: [
          for (final r in [ShareRole.manager, ShareRole.member])
            DropdownMenuItem(value: r, child: Text(r.label)),
        ],
        onChanged: (r) {
          if (r == null || r == m.role) return;
          runAction(
            context,
            () => context.read<SharedController>().setRole(group, m.userId, r),
            success: '${m.name} agora é ${r.label.toLowerCase()}',
          );
        },
      ),
    );
  }

  Widget _status(BuildContext context, ShareMember m) {
    final color = m.guest && m.isActive
        ? context.fin.subtle
        : m.isActive
        ? context.fin.positive
        : m.isInvited
        ? context.fin.warning
        : context.fin.subtle;
    return Text(m.statusLabel, style: TextStyle(color: color));
  }

  Widget _actions(BuildContext context, ShareMember m) {
    if (m.role == ShareRole.owner) return const SizedBox.shrink();
    final sc = context.read<SharedController>();
    final link = m.guest && m.isActive
        ? IconButton(
            key: ValueKey('link-${m.userId}'),
            tooltip: 'Vincular a um usuário do app',
            icon: const Icon(Icons.link, size: 20),
            onPressed: () => linkGuestDialog(context, group, m),
          )
        : null;
    if (m.isActive || m.isInvited) {
      final remove = IconButton(
        tooltip: m.isInvited ? 'Cancelar convite' : 'Remover do grupo',
        icon: const Icon(Icons.person_remove_outlined, size: 20),
        onPressed: () async {
          if (await confirmDialog(
                context,
                title: m.isInvited
                    ? 'Cancelar o convite de ${m.name}?'
                    : 'Remover ${m.name}?',
                message:
                    'O percentual dela nas categorias passa para você. As '
                    'divisões já lançadas e os pagamentos continuam no '
                    'histórico.',
                confirm: m.isInvited ? 'Cancelar convite' : 'Remover',
                destructive: true,
              ) &&
              context.mounted) {
            await runAction(context, () => sc.removeMember(group, m.userId));
          }
        },
      );
      if (link == null) return remove;
      return Row(mainAxisSize: MainAxisSize.min, children: [link, remove]);
    }
    final email = m.email;
    if (email == null || email.isEmpty) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'Convidar de novo',
      icon: const Icon(Icons.forward_to_inbox_outlined, size: 20),
      onPressed: () => runAction(
        context,
        () => sc.invite(
          group,
          email,
          m.role == ShareRole.manager ? ShareRole.manager : ShareRole.member,
        ),
        success: 'Convite enviado de novo para ${m.name}',
      ),
    );
  }
}

/// Categoria × pessoa com os percentuais editáveis na própria célula.
class PercentGrid extends StatefulWidget {
  final ShareGroup group;
  final bool editable;
  const PercentGrid({super.key, required this.group, required this.editable});

  @override
  State<PercentGrid> createState() => _PercentGridState();
}

class _PercentGridState extends State<PercentGrid> {
  /// Linhas que ainda não somam 100% (não gravadas).
  final _drafts = <String, Map<String, int>>{};
  final _saving = <String>{};

  ShareGroup get g => widget.group;

  Map<String, int> _row(ShareCategory c) => _drafts[c.id] ?? c.percentages;

  Future<void> _commit(ShareCategory c, String id, String text) async {
    final bp = parsePercentBp(text);
    if (bp == null) {
      showMessage(context, 'Percentual inválido (use 0 a 100)', error: true);
      setState(() {});
      return;
    }
    final ids = g.splitIds;
    final cur = _row(c);
    if ((cur[id] ?? 0) == bp) return;
    final next = rebalancePercentages(cur, ids, id, bp);
    await _apply(c, next);
  }

  Future<void> _apply(ShareCategory c, Map<String, int> next) async {
    final ids = g.splitIds;
    if (_sum(next, ids) != fullBp) {
      setState(() => _drafts[c.id] = next);
      return;
    }
    final clean = {
      for (final e in next.entries)
        if (e.value > 0) e.key: e.value,
    };
    setState(() {
      _drafts[c.id] = next;
      _saving.add(c.id);
    });
    final ok = await runAction(
      context,
      () => context.read<SharedController>().saveCategory(
        g,
        category: c,
        name: c.name,
        percentages: clean,
      ),
    );
    if (!mounted) return;
    setState(() {
      _saving.remove(c.id);
      if (ok) _drafts.remove(c.id);
    });
    if (ok) await offerRecalculate(context, g, c);
  }

  Future<void> _rowMenu(ShareCategory c, String v) async {
    switch (v) {
      case 'equal':
        await _apply(c, ShareMath.equal(g.splitIds));
      case 'undo':
        setState(() => _drafts.remove(c.id));
      case 'edit':
        await showCategoryDialog(context, g, category: c);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final ids = g.splitIds;
    final cats = g.activeCategories;
    final archived = g.categories.where((c) => c.archived).toList();
    final editable = widget.editable;
    // Categoria do grupo → categorias/subcategorias do meu orçamento que caem
    // nela (g.categoryMap guarda orçamento → grupo). Serve para eu identificar
    // "qual categoria/subcategoria" cada linha do grupo representa.
    final mapped = <String, List<String>>{};
    for (final e in g.categoryMap.entries) {
      if (fc.data.categoryById[e.key] == null) continue;
      mapped.putIfAbsent(e.value, () => []).add(e.key);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: const ValueKey('percent-grid'),
            columnSpacing: 18,
            headingRowHeight: 40,
            dataRowMinHeight: 44,
            dataRowMaxHeight: 64,
            columns: [
              const DataColumn(label: Text('Categoria')),
              for (final id in ids)
                DataColumn(numeric: true, label: Text(g.splitLabel(id))),
              const DataColumn(numeric: true, label: Text('Total')),
              if (editable) const DataColumn(label: Text('')),
            ],
            rows: [
              for (final c in cats)
                DataRow(
                  cells: [
                    DataCell(_catCell(context, fc, c, mapped[c.id])),
                    for (final id in ids)
                      DataCell(
                        editable
                            ? _PercentCell(
                                key: ValueKey('pct-${c.id}-$id'),
                                value: _row(c)[id] ?? 0,
                                enabled: !_saving.contains(c.id),
                                onCommit: (t) => _commit(c, id, t),
                              )
                            : Text(bpLabel(c.percentages[id] ?? 0)),
                      ),
                    DataCell(_total(c, ids)),
                    if (editable)
                      DataCell(
                        PopupMenuButton<String>(
                          tooltip: 'Mais opções',
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (v) => _rowMenu(c, v),
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'equal',
                              child: Text('Dividir igualmente'),
                            ),
                            if (_drafts.containsKey(c.id))
                              const PopupMenuItem(
                                value: 'undo',
                                child: Text('Desfazer alterações'),
                              ),
                            const PopupMenuItem(
                              value: 'edit',
                              child: Text('Renomear ou arquivar'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        if (editable)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Digite o percentual de cada pessoa direto na grade. Com duas '
              'pessoas, a outra fica com o resto; com mais, o dono absorve a '
              'diferença. A linha é gravada quando soma 100%. Mudanças valem '
              'para as próximas despesas; as já lançadas sem pagamento podem '
              'ser recalculadas.',
              style: context.text.bodySmall,
            ),
          ),
        if (archived.isNotEmpty && editable)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Arquivadas (${archived.length})'),
            children: [
              for (final c in archived)
                ListTile(
                  title: Text(c.name),
                  trailing: TextButton(
                    onPressed: () => runAction(
                      context,
                      () => context.read<SharedController>().archiveCategory(
                        c,
                        false,
                      ),
                    ),
                    child: const Text('Reativar'),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  /// Nome da categoria do grupo e, abaixo, as categorias/subcategorias do
  /// orçamento vinculadas a ela (quando houver), para identificar o que cai em
  /// cada linha.
  Widget _catCell(
    BuildContext context,
    FinanceController fc,
    ShareCategory c,
    List<String>? budgetIds,
  ) {
    if (budgetIds == null || budgetIds.isEmpty) return Text(c.name);
    final labels = budgetIds.map(fc.engine.categoryLabel).toList()..sort();
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(c.name),
        Tooltip(
          message: labels.join('\n'),
          child: Text(
            labels.join(', '),
            key: ValueKey('cat-budget-${c.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
        ),
      ],
    );
  }

  Widget _total(ShareCategory c, List<String> ids) {
    if (_saving.contains(c.id)) {
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final sum = _sum(_row(c), ids);
    final ok = sum == fullBp;
    final label = Text(
      bpLabel(sum),
      key: ValueKey('total-${c.id}'),
      style: TextStyle(
        fontWeight: FontWeight.w600,
        color: ok ? null : context.fin.negative,
      ),
    );
    if (ok) return label;
    return Tooltip(
      message: sum < fullBp
          ? 'Faltam ${bpLabel(fullBp - sum)} para 100%'
          : 'Passou ${bpLabel(sum - fullBp)} de 100%',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.warning_amber, size: 16, color: context.fin.negative),
          const SizedBox(width: 4),
          label,
        ],
      ),
    );
  }
}

/// Célula de percentual: grava ao sair do campo ou com Enter.
class _PercentCell extends StatefulWidget {
  final int value;
  final bool enabled;
  final ValueChanged<String> onCommit;
  const _PercentCell({
    super.key,
    required this.value,
    required this.enabled,
    required this.onCommit,
  });

  @override
  State<_PercentCell> createState() => _PercentCellState();
}

class _PercentCellState extends State<_PercentCell> {
  late final _ctl = TextEditingController(text: _text(widget.value));
  final _focus = FocusNode();

  static String _text(int bp) => bpLabel(bp).replaceAll('%', '');

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_PercentCell old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && _ctl.text != _text(widget.value)) {
      _ctl.text = _text(widget.value);
    }
  }

  void _commit() {
    if (_ctl.text.trim() == _text(widget.value)) return;
    widget.onCommit(_ctl.text);
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 72,
    child: TextField(
      controller: _ctl,
      focusNode: _focus,
      enabled: widget.enabled,
      textAlign: TextAlign.right,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: const InputDecoration(
        isDense: true,
        suffixText: '%',
        border: InputBorder.none,
        contentPadding: EdgeInsets.symmetric(vertical: 8),
      ),
      onSubmitted: (_) => _commit(),
    ),
  );
}

/// Participante sem login: o dono informa só o nome e quanto ele paga (o
/// mesmo percentual em todas as categorias; os demais diminuem na mesma
/// proporção).
Future<void> addGuestDialog(BuildContext context, ShareGroup g) async {
  final sc = context.read<SharedController>();
  final name = TextEditingController();
  final n = g.splitIds.length + 1;
  // Pessoas de Outras despesas que ainda não estão no grupo (ex.: Elida).
  final inGroup = {
    for (final m in g.members)
      if (m.isActive || m.isInvited) SharedBudgetSync.foldName(m.name),
  };
  final suggestions = [
    for (final p in context.read<FinanceController>().people)
      if (!p.isMe &&
          p.userId == null &&
          p.name.trim().isNotEmpty &&
          !inGroup.contains(SharedBudgetSync.foldName(p.name)))
        p.name.trim(),
  ];
  final pct = TextEditingController(
    text: bpLabel(fullBp ~/ n).replaceAll('%', ''),
  );
  String? error;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Participante sem login'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('guest-name'),
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Nome'),
              ),
              if (suggestions.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Das suas Pessoas', style: ctx.text.labelMedium),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final s in suggestions)
                      ActionChip(
                        key: ValueKey('guest-suggest-$s'),
                        avatar: const Icon(Icons.person_outline, size: 16),
                        label: Text(s),
                        onPressed: () => set(() => name.text = s),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('guest-pct'),
                controller: pct,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Percentual',
                  suffixText: '%',
                  errorText: error,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'A pessoa entra na divisão de todas as categorias com este '
                'percentual; a parte dos demais diminui na mesma proporção '
                '(dá para ajustar depois na grade). Ela não precisa ter conta '
                'no app: você registra os pagamentos dela. Quando ela tiver '
                'conta, use Vincular para passar tudo para o login dela.',
                style: ctx.text.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () async {
              final bp = parsePercentBp(pct.text);
              if (name.text.trim().isEmpty) {
                set(() => error = null);
                showMessage(ctx, 'Informe o nome', error: true);
                return;
              }
              if (bp == null) {
                set(() => error = 'Use um percentual de 0 a 100');
                return;
              }
              final ok = await runAction(
                ctx,
                () => sc.addGuest(g, name.text, bp),
                success: '${name.text.trim()} entrou no grupo',
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Adicionar'),
          ),
        ],
      ),
    ),
  );
}

/// Vincula o participante sem login [m] a um usuário do app pelo e-mail: os
/// percentuais, as partes e os pagamentos passam para ele, que recebe o
/// convite para aceitar.
Future<void> linkGuestDialog(
  BuildContext context,
  ShareGroup g,
  ShareMember m,
) async {
  final sc = context.read<SharedController>();
  final email = TextEditingController();
  var role = ShareRole.member;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text('Vincular ${m.name} a um usuário'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('link-email'),
                controller: email,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'E-mail da conta no app',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ShareRole>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Papel'),
                items: [
                  for (final r in [ShareRole.member, ShareRole.manager])
                    DropdownMenuItem(value: r, child: Text(r.label)),
                ],
                onChanged: (r) => set(() => role = r!),
              ),
              const SizedBox(height: 12),
              Text(
                'Os percentuais, as partes e os pagamentos de ${m.name} '
                'passam para este usuário, que recebe um convite para '
                'aceitar o compartilhamento. Se recusar, a parte dele volta '
                'para você.',
                style: ctx.text.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () async {
              if (!email.text.contains('@')) {
                showMessage(ctx, 'Informe o e-mail', error: true);
                return;
              }
              final ok = await runAction(
                ctx,
                () => sc.linkGuest(g, m.userId, email.text, role),
                success: 'Convite enviado. Avise a pessoa para aceitar.',
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Vincular'),
          ),
        ],
      ),
    ),
  );
}
