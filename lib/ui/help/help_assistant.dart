import 'package:flutter/material.dart';

import 'ivo_chat.dart';

/// Abre o Ivo sobre a tela atual: pergunte com suas palavras, ele responde e
/// mostra na tela. [onNavigate] troca de tela (para o "Mostrar na tela");
/// [screenId] é a tela atual (define as primeiras sugestões).
Future<void> showAssistant(
  BuildContext context,
  String screenId,
  void Function(String id) onNavigate,
) {
  final host = context; // continua montado depois que a folha fecha
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final c = Theme.of(context).colorScheme;
      final text = Theme.of(context).textTheme;
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.82,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: c.primaryContainer,
                        child: Icon(
                          Icons.auto_awesome,
                          size: 18,
                          color: c.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Ivo, seu assistente',
                              style: text.titleMedium,
                            ),
                            Text(
                              'Pergunte com suas palavras. Eu explico e mostro na tela.',
                              style: text.bodySmall?.copyWith(
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 8),
                Flexible(
                  child: IvoChat(
                    screenId: screenId,
                    onNavigate: onNavigate,
                    hostContext: host,
                    inSheet: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
