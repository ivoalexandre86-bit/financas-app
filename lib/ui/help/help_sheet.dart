import 'package:flutter/material.dart';

import '../../core/legal_links.dart';
import 'help_content.dart';
import 'welcome_tour.dart';

/// Abre o passo a passo ("Como fazer?") da tela [id].
Future<void> showHelpSheet(BuildContext context, String id) {
  final guide = helpFor(id);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final c = Theme.of(ctx).colorScheme;
      final text = Theme.of(ctx).textTheme;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(Icons.help_outline, color: c.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('Como fazer?', style: text.labelLarge?.copyWith(color: c.primary)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(guide.title, style: text.headlineSmall),
                if (guide.intro.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(guide.intro, style: text.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
                ],
                const SizedBox(height: 16),
                for (var i = 0; i < guide.steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: c.secondaryContainer,
                          child: Icon(guide.steps[i].icon, size: 18, color: c.onSecondaryContainer),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(guide.steps[i].text, style: text.bodyMedium),
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 24),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.slideshow_outlined, size: 18),
                      label: const Text('Rever o tour'),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        showWelcomeTour(context, markSeen: false);
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.menu_book_outlined, size: 18),
                      label: const Text('Manual completo'),
                      onPressed: () => LegalLinks.open(LegalLinks.manual),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Coloca o botão "Como fazer?" (um "?" discreto) sobre a área de conteúdo,
/// presente em todas as telas. Ao tocar, abre o passo a passo da tela [selectedId].
class HelpButton extends StatelessWidget {
  final String selectedId;
  final Widget child;
  const HelpButton({super.key, required this.selectedId, required this.child});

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
              message: 'Como fazer?',
              child: Material(
                color: c.secondaryContainer,
                elevation: 3,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('help-button'),
                  onTap: () => showHelpSheet(context, selectedId),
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
