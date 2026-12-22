import 'package:flutter/material.dart';

import 'help_assistant.dart';

/// Coloca o botão de ajuda (um "?" discreto) sobre a área de conteúdo, presente
/// em todas as telas. Ao tocar, abre o Assistente: pergunte com suas palavras,
/// ele interpreta e mostra na tela. [selectedId] é a tela atual (define as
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
    final c = Theme.of(context).colorScheme;
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          left: 12,
          bottom: 12,
          child: SafeArea(
            child: Tooltip(
              message: 'Ajuda / Como fazer?',
              child: Material(
                color: c.secondaryContainer,
                elevation: 3,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('help-button'),
                  onTap: () => showAssistant(context, selectedId, onNavigate),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(Icons.help_outline, color: c.onSecondaryContainer),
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
