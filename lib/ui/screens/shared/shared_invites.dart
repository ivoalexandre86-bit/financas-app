import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/models/shared.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

const _inviteText =
    'Ao aceitar, você vê as despesas do grupo e a sua parte entra no seu '
    'orçamento. Seu orçamento particular (contas, cartões, receitas) '
    'continua só seu.';

Future<void> _respond(BuildContext context, ShareInvite i, bool accept) =>
    runAction(
      context,
      () => context.read<SharedController>().respondInvite(i, accept),
      success: accept
          ? 'Você entrou no grupo ${i.groupName}'
          : 'Convite de ${i.groupName} recusado',
    );

const _jointText =
    'Ao aceitar, a conta aparece no seu orçamento com o mesmo saldo para os '
    'dois: o que cada um lança nela o outro vê. O resto do seu orçamento '
    'continua só seu.';

/// Um convite pendente (grupo ou conta do casal), do jeito que a tela mostra.
class _Invite {
  final String key;
  final IconData icon;
  final String card;
  final String title;
  final String body;
  final Future<void> Function(BuildContext context, bool accept) respond;
  const _Invite(
    this.key,
    this.icon,
    this.card,
    this.title,
    this.body,
    this.respond,
  );
}

List<_Invite> _pending(SharedController sc) => [
  for (final i in sc.state.invites)
    _Invite(
      'share-invite-${i.groupId}',
      Icons.group_add_outlined,
      '${i.invitedBy ?? i.ownerName} convidou você para o grupo ${i.groupName}',
      'Convite: ${i.groupName}',
      '${i.invitedBy ?? i.ownerName} quer dividir despesas com você no '
          'grupo ${i.groupName}. $_inviteText',
      (context, accept) => _respond(context, i, accept),
    ),
  for (final i in sc.jointInvites)
    _Invite(
      'joint-invite-${i.accountId}',
      Icons.favorite_border,
      '${i.invitedBy ?? i.ownerName} convidou você para a conta do casal '
          '${i.accountName}',
      'Convite: conta do casal ${i.accountName}',
      '${i.invitedBy ?? i.ownerName} quer dividir com você a conta '
          '${i.accountName}. $_jointText',
      (context, accept) => runAction(
        context,
        () => context.read<SharedController>().respondJointInvite(i, accept),
        success: accept
            ? 'A conta ${i.accountName} entrou no seu orçamento'
            : 'Convite da conta ${i.accountName} recusado',
      ),
    ),
];

/// Avisos de convite para grupos de despesas compartilhadas, com Aceitar e
/// Recusar. Aparece no Início e em Compartilhadas; some quando não há
/// convite.
class SharedInvitesCard extends StatelessWidget {
  final EdgeInsetsGeometry padding;
  const SharedInvitesCard({super.key, this.padding = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) {
    SharedController? sc;
    try {
      sc = context.watch<SharedController>();
    } on ProviderNotFoundException {
      return const SizedBox.shrink();
    }
    final pending = sc.available ? _pending(sc) : const <_Invite>[];
    if (pending.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: Column(
        children: [
          for (final i in pending)
            Card(
              key: ValueKey(i.key),
              color: context.colors.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(i.icon),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(i.card, style: context.text.titleSmall),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      i.key.startsWith('joint') ? _jointText : _inviteText,
                      style: context.text.bodySmall,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: () => i.respond(context, false),
                            child: const Text('Recusar'),
                          ),
                          FilledButton(
                            onPressed: () => i.respond(context, true),
                            child: const Text('Aceitar'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Quando chega um convite para um grupo, pergunta (uma vez por convite a
/// cada abertura do app) se a pessoa aceita o compartilhamento.
class SharedInvitePrompt extends StatefulWidget {
  final Widget child;
  const SharedInvitePrompt({super.key, required this.child});

  @override
  State<SharedInvitePrompt> createState() => _SharedInvitePromptState();
}

class _SharedInvitePromptState extends State<SharedInvitePrompt> {
  static final _asked = <String>{};
  bool _open = false;

  Future<void> _ask(_Invite i) async {
    _open = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(i.icon),
        title: Text(i.title),
        content: Text(i.body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Agora não'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Recusar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Aceitar'),
          ),
        ],
      ),
    );
    _open = false;
    if (go != null && mounted) await i.respond(context, go);
  }

  @override
  Widget build(BuildContext context) {
    SharedController? sc;
    try {
      sc = context.watch<SharedController>();
    } on ProviderNotFoundException {
      return widget.child;
    }
    if (sc.available && !_open) {
      for (final i in _pending(sc)) {
        if (_asked.add('${sc.me}:${i.key}')) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _ask(i);
          });
          break;
        }
      }
    }
    return widget.child;
  }
}
