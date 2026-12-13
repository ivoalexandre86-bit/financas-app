import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/models/shared.dart';
import '../../../state/shared_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/plan_upsell.dart';
import 'card_link.dart';
import 'payment_dialogs.dart';
import 'shared_simulation_screen.dart';
import 'group_grids.dart';
import 'shared_widgets.dart';

const _groupUpsell =
    'O plano Grátis tem 1 grupo de despesas compartilhadas. Assine o Básico '
    'para criar mais.';

/// Cria um grupo (do zero ou replicando outro, com a opção de copiar
/// participantes e categorias com os percentuais) e abre a tela dele para
/// ajustar. Devolve o id do grupo criado, ou null.
Future<String?> createGroupFlow(
  BuildContext context, {
  String? copyFromId,
  bool open = true,
}) async {
  final sc = context.read<SharedController>();
  // Grátis: 1 grupo como dono (o servidor confere; aqui evita o formulário).
  if (isGratisPlan(context, listen: false) &&
      sc.state.groups.any((g) => g.ownerId == sc.me)) {
    await showPlanUpsell(context, feature: _groupUpsell);
    return null;
  }
  final sources = sc.managedGroups.where((g) => !g.archived).toList();
  ShareGroup? from = sources.where((g) => g.id == copyFromId).firstOrNull;
  final name = TextEditingController(
    text: from == null ? '' : '${from.name} (cópia)',
  );
  var kind = from?.kind ?? GroupKind.household;
  var copyMembers = true;
  var copyCategories = true;
  var upsell = false;
  var busy = false;
  List<String> skipped = const [];
  final id = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(from == null ? 'Novo grupo' : 'Replicar grupo'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('new-group-name'),
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Nome (ex.: Casa, Apartamento 302)',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<GroupKind>(
                  key: ValueKey('new-group-kind-$kind'),
                  initialValue: kind,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: [
                    for (final k in GroupKind.values)
                      DropdownMenuItem(value: k, child: Text(k.label)),
                  ],
                  onChanged: (k) => set(() => kind = k!),
                ),
                if (sources.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    key: const ValueKey('new-group-copy'),
                    initialValue: from?.id,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Replicar de outro grupo',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Não, começar do zero'),
                      ),
                      for (final g in sources)
                        DropdownMenuItem<String?>(
                          value: g.id,
                          child: Text(g.name),
                        ),
                    ],
                    onChanged: (v) => set(() {
                      final prev = from;
                      from = sources.where((g) => g.id == v).firstOrNull;
                      if (from != null) {
                        kind = from!.kind;
                        if (name.text.trim().isEmpty ||
                            (prev != null &&
                                name.text == '${prev.name} (cópia)')) {
                          name.text = '${from!.name} (cópia)';
                        }
                      }
                    }),
                  ),
                ],
                if (from != null) ...[
                  CheckboxListTile(
                    key: const ValueKey('new-group-copy-members'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: copyMembers,
                    title: const Text('Copiar participantes'),
                    subtitle: Text(_peopleOf(from!, sc.me)),
                    onChanged: (v) => set(() => copyMembers = v!),
                  ),
                  CheckboxListTile(
                    key: const ValueKey('new-group-copy-cats'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: copyCategories,
                    title: Text(
                      copyMembers
                          ? 'Copiar categorias e percentuais'
                          : 'Copiar categorias',
                    ),
                    subtitle: Text(
                      from!.activeCategories.map((c) => c.name).join(', '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onChanged: (v) => set(() => copyCategories = v!),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  from == null
                      ? 'O grupo começa com categorias padrão (moradia, luz e '
                            'água, internet, mercado…). Depois você convida as '
                            'pessoas e define os percentuais.'
                      : 'Quem usa o app recebe um convite para o grupo novo; '
                            'quem não tem login entra igual. Depois de criar, '
                            'a tela do grupo abre para você ajustar pessoas, '
                            'categorias e percentuais. As despesas não são '
                            'copiadas.',
                  style: ctx.text.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const ValueKey('new-group-create'),
            onPressed: busy
                ? null
                : () async {
                    if (name.text.trim().isEmpty) return;
                    set(() => busy = true);
                    try {
                      final String id;
                      if (from == null) {
                        id = await sc.createGroup(name.text.trim(), kind);
                      } else {
                        final r = await sc.replicateGroup(
                          from!,
                          name: name.text.trim(),
                          kind: kind,
                          members: copyMembers,
                          categories: copyCategories,
                        );
                        id = r.id;
                        skipped = r.skipped;
                      }
                      if (ctx.mounted) Navigator.pop(ctx, id);
                    } catch (e) {
                      if (!ctx.mounted) return;
                      set(() => busy = false);
                      // Limite do plano (402 do servidor): explica e oferece assinar.
                      if ('$e'.contains('plano Grátis')) {
                        upsell = true;
                        Navigator.pop(ctx);
                      } else {
                        showMessage(ctx, '$e', error: true);
                      }
                    }
                  },
            child: Text(from == null ? 'Criar' : 'Replicar'),
          ),
        ],
      ),
    ),
  );
  if (upsell && context.mounted) {
    await showPlanUpsell(context, feature: _groupUpsell);
    return null;
  }
  if (id != null && context.mounted) {
    if (skipped.isNotEmpty) {
      showMessage(
        context,
        'Convide depois pela tela do grupo: ${skipped.join(', ')}',
      );
    }
    if (open) await push(context, GroupScreen(groupId: id));
  }
  return id;
}

/// "Ana, Bia (sem login)" — participantes de [g] além de mim.
String _peopleOf(ShareGroup g, String me) {
  final names = [
    for (final m in g.members)
      if (m.userId != me && (m.isActive || m.isInvited))
        m.guest ? '${m.name} (sem login)' : m.name,
  ];
  return names.isEmpty ? 'Só você' : names.join(', ');
}

/// Grupo: participantes, percentuais por categoria, recorrências, acertos.
class GroupScreen extends StatelessWidget {
  final String groupId;
  const GroupScreen({super.key, required this.groupId});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final g = sc.group(groupId);
    if (g == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Grupo')),
        body: const EmptyState(
          icon: Icons.group_off_outlined,
          title: 'Grupo indisponível',
          message: 'Você não participa mais deste grupo.',
        ),
      );
    }
    final owner = g.myRole == ShareRole.owner;
    final manage = g.myRole.canManage;
    return Scaffold(
      appBar: AppBar(
        title: Text(g.name),
        actions: [
          IconButton(
            tooltip: 'Simular',
            icon: const Icon(Icons.science_outlined),
            onPressed: () =>
                push(context, SharedSimulationScreen(groupId: g.id)),
          ),
          IconButton(
            tooltip: 'Histórico',
            icon: const Icon(Icons.history),
            onPressed: () => push(context, ShareHistoryScreen(groupId: g.id)),
          ),
          PopupMenuButton<String>(
            onSelected: (v) => _menu(context, g, v),
            itemBuilder: (_) => [
              if (g.myRole.canManage)
                const PopupMenuItem(
                  key: ValueKey('group-replicate'),
                  value: 'replicate',
                  child: Text('Replicar grupo'),
                ),
              if (owner)
                const PopupMenuItem(value: 'rename', child: Text('Renomear')),
              if (owner && !g.archived)
                const PopupMenuItem(
                  key: ValueKey('group-merge'),
                  value: 'merge',
                  child: Text('Juntar com outro grupo'),
                ),
              if (owner)
                PopupMenuItem(
                  value: 'archive',
                  child: Text(g.archived ? 'Reativar grupo' : 'Arquivar grupo'),
                ),
              if (!owner)
                const PopupMenuItem(
                  value: 'leave',
                  child: Text('Sair do grupo'),
                ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: sc.refresh,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              '${g.kind.label} · você é ${g.myRole.label.toLowerCase()}',
              style: context.text.bodySmall,
            ),
            const SizedBox(height: 8),
            SectionCard(
              title: 'Participantes',
              trailing: owner
                  ? Wrap(
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.person_add_alt_1_outlined),
                          label: const Text('Sem login'),
                          onPressed: () => addGuestDialog(context, g),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.person_add_alt),
                          label: const Text('Convidar'),
                          onPressed: () => inviteToGroup(context, g),
                        ),
                      ],
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MembersGrid(group: g, owner: owner),
                  const SizedBox(height: 8),
                  Text(
                    'Gestores lançam despesas e ajustam percentuais; '
                    'participantes veem as despesas do grupo e registram o '
                    'pagamento da própria parte. Ninguém vê o seu orçamento '
                    'particular (contas, cartões, receitas).',
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
            if (manage || g.cards.isNotEmpty) GroupCardSection(group: g),
            SectionCard(
              title: 'Percentuais por categoria',
              trailing: manage
                  ? TextButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Categoria'),
                      onPressed: () => showCategoryDialog(context, g),
                    )
                  : null,
              child: PercentGrid(group: g, editable: manage),
            ),
            if (g.recurrences.isNotEmpty)
              SectionCard(
                title: 'Recorrências compartilhadas',
                child: Column(
                  children: [
                    for (final r in g.recurrences)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.autorenew),
                        title: Text(r.description),
                        subtitle: Text(
                          [
                            g.category(r.categoryId)?.name ?? 'Sem categoria',
                            if (r.override != null)
                              'divisão própria: ${r.override!.entries.map((e) => '${g.nameOf(e.key)} ${bpLabel(e.value)}').join(', ')}',
                            'por ${g.nameOf(r.ownerId)}',
                            if (r.paused) 'pausada',
                          ].join(' · '),
                        ),
                        trailing: r.ownerId == sc.me || owner
                            ? PopupMenuButton<String>(
                                onSelected: (v) => _recurrence(context, r, v),
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'pause',
                                    child: Text(
                                      r.paused ? 'Retomar' : 'Pausar',
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'cancel',
                                    child: Text('Encerrar compartilhamento'),
                                  ),
                                ],
                              )
                            : null,
                      ),
                  ],
                ),
              ),
            SectionCard(
              title: 'Acertos',
              trailing: TextButton.icon(
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Acertar contas'),
                onPressed: () => showSettlementDialog(context, g),
              ),
              child: g.settlements.isEmpty
                  ? Text(
                      'Nenhum acerto registrado.',
                      style: context.text.bodySmall,
                    )
                  : Column(
                      children: [
                        for (final s in g.settlements.reversed)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.swap_horiz),
                            title: Text(
                              '${g.nameOf(s.fromUserId)} → ${g.nameOf(s.toUserId)}',
                            ),
                            subtitle: Text(
                              [
                                Dates.format(s.date),
                                if (s.note.isNotEmpty) s.note,
                              ].join(' · '),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                MoneyText(Money(s.amount)),
                                if (manage ||
                                    s.fromUserId == sc.me ||
                                    s.toUserId == sc.me)
                                  IconButton(
                                    tooltip: 'Desfazer acerto',
                                    icon: const Icon(Icons.undo),
                                    onPressed: () async {
                                      if (await confirmDialog(
                                        context,
                                        title: 'Desfazer acerto?',
                                        message: 'As partes quitadas por ele voltam a ficar em aberto.',
                                        confirm: 'Desfazer',
                                        destructive: true,
                                      )) {
                                        if (context.mounted) {
                                          await runAction(
                                            context,
                                            () => sc.deleteSettlement(s),
                                          );
                                        }
                                      }
                                    },
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _menu(BuildContext context, ShareGroup g, String v) async {
    final sc = context.read<SharedController>();
    switch (v) {
      case 'replicate':
        await createGroupFlow(context, copyFromId: g.id);
      case 'rename':
        final name = await _askText(context, 'Renomear grupo', g.name);
        if (name != null && context.mounted) {
          await runAction(context, () => sc.updateGroup(g, name: name));
        }
      case 'merge':
        await _merge(context, g);
      case 'archive':
        await runAction(
          context,
          () => sc.updateGroup(g, archived: !g.archived),
        );
      case 'leave':
        if (await confirmDialog(
              context,
              title: 'Sair do grupo?',
              message: 'Você deixa de ver as despesas do grupo. Pagamentos já feitos continuam no seu orçamento.',
              confirm: 'Sair',
              destructive: true,
            ) &&
            context.mounted) {
          final ok = await runAction(context, () => sc.removeMember(g, sc.me));
          if (ok && context.mounted) Navigator.pop(context);
        }
    }
  }

  /// Junta este grupo em outro grupo meu: tudo passa para o escolhido,
  /// sem repetir, e este fica arquivado.
  Future<void> _merge(BuildContext context, ShareGroup g) async {
    final sc = context.read<SharedController>();
    final options = [
      for (final o in sc.groups)
        if (o.id != g.id && !o.archived && o.myRole == ShareRole.owner) o,
    ];
    if (options.isEmpty) {
      showMessage(context, 'Você não tem outro grupo para juntar este.');
      return;
    }
    final into = await showDialog<ShareGroup>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Juntar com qual grupo?'),
        children: [
          for (final o in options)
            SimpleDialogOption(
              key: ValueKey('merge-into-${o.id}'),
              onPressed: () => Navigator.pop(ctx, o),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(o.name),
                subtitle: Text(
                  '${o.expenses.where((e) => !e.isDeleted).length} despesa(s)'
                  ' · ${o.activeMembers.length} participante(s)',
                ),
              ),
            ),
        ],
      ),
    );
    if (into == null || !context.mounted) return;
    final ok = await confirmDialog(
      context,
      title: 'Juntar "${g.name}" em "${into.name}"?',
      message:
          'Despesas, divisões, pagamentos, contas fixas, acertos, cartões e '
          'participantes passam para "${into.name}". A mesma despesa nos dois '
          'grupos fica uma só (vale a que já tem pagamento). "${g.name}" fica '
          'arquivado. Não dá para desfazer.',
      confirm: 'Juntar',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    Map<String, Object?>? out;
    final done = await runAction(context, () async {
      out = await sc.mergeGroup(g, into);
    });
    if (!done || !context.mounted) return;
    final moved = out?['moved'] ?? 0;
    final merged = out?['merged'] ?? 0;
    showMessage(
      context,
      'Grupos juntos: $moved despesa(s) passaram e $merged repetida(s) ficaram uma só.',
    );
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => GroupScreen(groupId: into.id)),
    );
  }

  Future<void> _recurrence(
    BuildContext context,
    ShareRecurrence r,
    String v,
  ) async {
    final sc = context.read<SharedController>();
    if (v == 'pause') {
      await runAction(context, () => sc.setRecurrencePaused(r, !r.paused));
      return;
    }
    if (await confirmDialog(
          context,
          title: 'Encerrar compartilhamento?',
          message: 'As próximas ocorrências sem pagamento saem do grupo. As já lançadas e pagas ficam no histórico. A recorrência continua no seu orçamento.',
          confirm: 'Encerrar',
          destructive: true,
        ) &&
        context.mounted) {
      await runAction(context, () => sc.cancelRecurrence(r));
    }
  }
}

Future<String?> _askText(BuildContext context, String title, String initial) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(ctx, c.text.trim().isEmpty ? null : c.text.trim()),
          child: const Text('Salvar'),
        ),
      ],
    ),
  );
}

/// Cria ou edita uma categoria do grupo e os percentuais dela.
/// Convida alguém (pela conta no app) para o grupo [g].
Future<bool> inviteToGroup(BuildContext context, ShareGroup g) async {
  final email = TextEditingController();
  var role = ShareRole.member;
  final sc = context.read<SharedController>();
  final sent = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Convidar participante'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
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
                items: const [
                  DropdownMenuItem(
                    value: ShareRole.member,
                    child: Text('Participante'),
                  ),
                  DropdownMenuItem(
                    value: ShareRole.manager,
                    child: Text('Gestor'),
                  ),
                ],
                onChanged: (r) => set(() => role = r!),
              ),
              const SizedBox(height: 12),
              Text(
                'A pessoa precisa ter conta no app. Ela vê o convite em '
                'Despesas compartilhadas e decide se aceita.',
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
              final ok = await runAction(
                ctx,
                () => sc.invite(g, email.text, role),
                success: 'Convite enviado',
              );
              if (ok && ctx.mounted) Navigator.pop(ctx, true);
            },
            child: const Text('Convidar'),
          ),
        ],
      ),
    ),
  );
  return sent == true;
}

Future<void> showCategoryDialog(
  BuildContext context,
  ShareGroup g, {
  ShareCategory? category,
}) async {
  final sc = context.read<SharedController>();
  final name = TextEditingController(text: category?.name ?? '');
  var value = Map.of(category?.percentages ?? {sc.me: fullBp});
  String? error;
  // Atualizado quando alguém é convidado daqui.
  var cur = g;
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(category == null ? 'Nova categoria' : 'Editar categoria'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Nome'),
                ),
                const SizedBox(height: 16),
                Text('Quanto cada um paga', style: ctx.text.labelLarge),
                const SizedBox(height: 8),
                PercentEditor(
                  ids: cur.splitIds,
                  nameOf: cur.splitLabel,
                  initial: value,
                  onInvite: cur.myRole == ShareRole.owner
                      ? () async {
                          if (await inviteToGroup(ctx, cur)) {
                            set(() => cur = sc.group(g.id) ?? cur);
                          }
                        }
                      : null,
                  onAddGuest: cur.myRole == ShareRole.owner
                      ? () async {
                          await addGuestDialog(ctx, cur);
                          set(() => cur = sc.group(g.id) ?? cur);
                        }
                      : null,
                  onChanged: (v, e) {
                    value = v;
                    set(() => error = e);
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (category != null)
            TextButton(
              onPressed: () async {
                final ok = await runAction(
                  ctx,
                  () => sc.archiveCategory(category, true),
                );
                if (ok && ctx.mounted) Navigator.pop(ctx, false);
              },
              child: const Text('Arquivar'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: error != null || ShareMathCheck.invalid(value, cur)
                ? null
                : () async {
                    if (name.text.trim().isEmpty) {
                      showMessage(ctx, 'Informe o nome', error: true);
                      return;
                    }
                    final ok = await runAction(
                      ctx,
                      () => sc.saveCategory(
                        cur,
                        category: category,
                        name: name.text.trim(),
                        percentages: value,
                      ),
                    );
                    if (ok && ctx.mounted) Navigator.pop(ctx, true);
                  },
            child: const Text('Salvar'),
          ),
        ],
      ),
    ),
  );
  if (saved != true || category == null || !context.mounted) return;
  await offerRecalculate(context, g, category);
}

/// Despesas ainda sem pagamento podem passar para os novos percentuais.
Future<void> offerRecalculate(
  BuildContext context,
  ShareGroup g,
  ShareCategory category,
) async {
  final sc = context.read<SharedController>();
  final pending = g.liveExpenses.where(
    (e) => e.categoryId == category.id && !e.overridden && e.payments.isEmpty,
  );
  if (pending.isEmpty) return;
  final again = await confirmDialog(
    context,
    title: 'Recalcular despesas em aberto?',
    message:
        '${pending.length} despesa(s) de ${category.name} ainda não têm '
        'pagamento. Aplicar os novos percentuais a elas? As já pagas não '
        'mudam.',
    confirm: 'Recalcular',
  );
  if (again && context.mounted) {
    await runAction(context, () async {
      final n = await sc.recalculate(g, categoryId: category.id);
      if (context.mounted) showMessage(context, '$n despesa(s) recalculada(s)');
    });
  }
}

/// Validação rápida para habilitar o botão Salvar.
class ShareMathCheck {
  static bool invalid(Map<String, int> v, ShareGroup g) =>
      v.values.fold(0, (a, b) => a + b) != fullBp ||
      v.keys.any((id) => !g.splitIds.contains(id));
}

/// Histórico (auditoria) do grupo.
class ShareHistoryScreen extends StatelessWidget {
  final String groupId;
  const ShareHistoryScreen({super.key, required this.groupId});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final g = sc.group(groupId);
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico do grupo')),
      body: g == null
          ? const SizedBox.shrink()
          : FutureBuilder<List<ShareAuditEntry>>(
              future: sc.history(g),
              builder: (context, snap) {
                if (snap.hasError) return ErrorState(message: '${snap.error}');
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final list = snap.data!;
                if (list.isEmpty) {
                  return const EmptyState(
                    icon: Icons.history,
                    title: 'Sem histórico',
                  );
                }
                return ListView.separated(
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final h = list[i];
                    return ListTile(
                      leading: Icon(_icon(h.action)),
                      title: Text(describeAudit(h, g)),
                      subtitle: Text(
                        '${h.actorName ?? 'Ex-usuário'} · '
                        '${Dates.format(h.at)} ${h.at.hour.toString().padLeft(2, '0')}:${h.at.minute.toString().padLeft(2, '0')}',
                      ),
                    );
                  },
                );
              },
            ),
    );
  }

  static IconData _icon(String a) => switch (a.split('.').first) {
    'member' => Icons.person_outline,
    'category' => Icons.percent,
    'allocation' || 'allocations' => Icons.call_split,
    'payment' => Icons.payments_outlined,
    'settlement' => Icons.swap_horiz,
    'recurrence' => Icons.autorenew,
    'expense' => Icons.receipt_long_outlined,
    _ => Icons.group_outlined,
  };
}

/// Frase legível para uma entrada do histórico.
String describeAudit(ShareAuditEntry h, ShareGroup g) {
  final d = h.details;
  String who(Object? id) => id is String ? g.nameOf(id) : '';
  String money(Object? c) => c is num ? Money(c.toInt()).format() : '';
  String pct(Object? m) => m is Map
      ? m.entries
            .map((e) => '${who(e.key)} ${bpLabel((e.value as num).toInt())}')
            .join(', ')
      : '';
  return switch (h.action) {
    'group.created' => 'Criou o grupo "${d['name']}"',
    'group.updated' => 'Alterou o grupo',
    'member.invited' => 'Convidou ${d['name']}',
    'member.accepted' => '${d['name']} aceitou o convite',
    'member.rejected' => '${d['name']} recusou o convite',
    'member.role' => 'Mudou o papel de ${who(d['userId'])}',
    'member.revoked' => 'Removeu ${who(d['userId'])}',
    'member.left' => '${who(d['userId'])} saiu do grupo',
    'category.created' =>
      'Criou a categoria ${d['name']} (${pct(d['percentages'])})',
    'category.updated' =>
      '${d['name']}: ${pct(d['before'])} → ${pct(d['after'])}'
          '${d['archived'] == true ? ' (arquivada)' : ''}',
    'allocations.recalculated' =>
      'Recalculou ${d['updated']} despesa(s) em aberto',
    'allocation.override' => 'Divisão manual em "${d['description']}"',
    'expense.created' =>
      'Compartilhou "${d['description']}" (${money(d['total'])}, ${d['category']})',
    'expense.updated' => 'Alterou "${d['description']}"',
    'expense.deleted' => 'Excluiu "${d['description']}" (${money(d['total'])})',
    'payment.recorded' =>
      'Pagamento de ${who(d['userId'])}: ${money(d['amount'])} em "${d['description']}"',
    'payment.deleted' =>
      'Excluiu pagamento de ${who(d['userId'])} (${money(d['amount'])})',
    'settlement.recorded' =>
      'Acerto: ${who(d['fromUserId'])} → ${who(d['toUserId'])} ${money(d['amount'])}',
    'settlement.deleted' =>
      'Desfez acerto ${who(d['fromUserId'])} → ${who(d['toUserId'])} ${money(d['amount'])}',
    'recurrence.created' => 'Compartilhou a recorrência "${d['description']}"',
    'recurrence.updated' => 'Alterou a recorrência "${d['description']}"',
    'recurrence.paused' => 'Pausou a recorrência "${d['description']}"',
    'recurrence.resumed' => 'Retomou a recorrência "${d['description']}"',
    'recurrence.canceled' =>
      'Encerrou a recorrência "${d['description']}" (${d['removedFuture']} futura(s) removida(s))',
    _ => h.action,
  };
}
