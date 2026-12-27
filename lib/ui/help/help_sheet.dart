import 'package:flutter/material.dart';

import 'help_assistant.dart';

/// Coloca o botão "Como fazer?", sempre aberto com a pergunta escrita, sobre a
/// área de conteúdo de todas as telas. Ao tocar, abre o Ivo: pergunte com suas
/// palavras, ele responde e mostra na tela. [selectedId] é a tela atual (define as
/// primeiras dicas) e [onNavigate] troca de tela para o "Mostrar na tela".
class HelpButton extends StatelessWidget {
  final String selectedId;
  final void Function(String id) onNavigate;
  final Widget child;
  const HelpButton({
    super.key,
    required this.selectedId,
    required this.onNavigate,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // A tela do Ivo já é a conversa; o botão cobriria o campo de texto.
    if (selectedId == 'assistant') return child;
    final c = Theme.of(context).colorScheme;
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          left: 12,
          bottom: 12,
          child: SafeArea(
            child: Material(
              color: c.secondaryContainer,
              elevation: 3,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('help-button'),
                onTap: () => showAssistant(context, selectedId, onNavigate),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.help_outline, color: c.onSecondaryContainer),
                      const SizedBox(width: 8),
                      Text(
                        'Como fazer?',
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(color: c.onSecondaryContainer),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
