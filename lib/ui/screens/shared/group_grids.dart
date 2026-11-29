import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/shared.dart';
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
      owner && m.role != ShareRole.owner && (m.isActive || m.isInvited);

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
    final color = m.isActive
        ? context.fin.positive
        : m.isInvited
        ? context.fin.warning
        : context.fin.subtle;
    return Text(m.statusLabel, style: TextStyle(color: color));
  }

  Widget _actions(BuildContext context, ShareMember m) {
    if (m.role == ShareRole.owner) return const SizedBox.shrink();
    final sc = context.read<SharedController>();
    if (m.isActive || m.isInvited) {
      return IconButton(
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
    final ids = g.splitIds;
    final cats = g.activeCategories;
    final archived = g.categories.where((c) => c.archived).toList();
    final editable = widget.editable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: const ValueKey('percent-grid'),
            columnSpacing: 18,
            headingRowHeight: 40,
            dataRowMinHeight: 40,
            dataRowMaxHeight: 48,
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
                    DataCell(Text(c.name)),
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
