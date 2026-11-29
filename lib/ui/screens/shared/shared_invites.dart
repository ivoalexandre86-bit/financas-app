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
    if (!sc.available || sc.state.invites.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: padding,
      child: Column(
        children: [
          for (final i in sc.state.invites)
            Card(
              key: ValueKey('share-invite-${i.groupId}'),
              color: context.colors.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.group_add_outlined),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '${i.invitedBy ?? i.ownerName} convidou você '
                            'para o grupo ${i.groupName}',
                            style: context.text.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(_inviteText, style: context.text.bodySmall),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: () => _respond(context, i, false),
                            child: const Text('Recusar'),
                          ),
                          FilledButton(
                            onPressed: () => _respond(context, i, true),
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

  Future<void> _ask(ShareInvite i) async {
    _open = true;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.group_add_outlined),
        title: Text('Convite: ${i.groupName}'),
        content: Text(
          '${i.invitedBy ?? i.ownerName} quer dividir despesas com você no '
          'grupo ${i.groupName}. $_inviteText',
        ),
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
    if (go != null && mounted) await _respond(context, i, go);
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
      for (final i in sc.state.invites) {
        if (_asked.add('${sc.me}:${i.groupId}')) {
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
