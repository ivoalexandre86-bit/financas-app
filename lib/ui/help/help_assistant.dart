import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/legal_links.dart';
import '../../data/cloud/ai_api.dart';
import 'coach_tour.dart';
import 'help_catalog.dart';
import 'welcome_tour.dart';

/// Tela atual -> tópico de ajuda sugerido primeiro no assistente.
const Map<String, String> _screenTopic = {
  'transactions': 'lancamento',
  'invoices': 'fatura',
  'wallet-manage': 'conta-cartao',
  'budgets': 'orcamento',
  'goals': 'meta',
  'projects': 'projeto',
  'projection': 'projecao',
  'dashboards': 'relatorio',
  'whatsapp': 'whatsapp',
  'receipt-capture': 'foto',
  'account-members': 'compartilhar',
};

/// Abre o Assistente de ajuda: pergunte com suas palavras, ele interpreta,
/// responde em passos e mostra na tela. [onNavigate] troca de tela (para o
/// "Mostrar na tela"); [screenId] é a tela atual (define as primeiras dicas).
Future<void> showAssistant(
  BuildContext context,
  String screenId,
  void Function(String id) onNavigate,
) {
  AiService? ai;
  try {
    ai = context.read<AiService?>();
  } catch (_) {
    ai = null; // sem IA disponível (ex.: modo local ou testes)
  }
  final host = context; // continua montado depois que a folha fecha
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AssistantSheet(
      screenId: screenId,
      ai: ai,
      onNavigate: onNavigate,
      hostContext: host,
    ),
  );
}

class _AssistantSheet extends StatefulWidget {
  final String screenId;
  final AiService? ai;
  final void Function(String id) onNavigate;
  final BuildContext hostContext;
  const _AssistantSheet({
    required this.screenId,
    required this.ai,
    required this.onNavigate,
    required this.hostContext,
  });

  @override
  State<_AssistantSheet> createState() => _AssistantSheetState();
}

class _AssistantSheetState extends State<_AssistantSheet> {
  final _ctrl = TextEditingController();
  String _asked = '';
  HelpTopic? _topic; // resposta do catálogo
  String? _aiAnswer; // resposta da IA (fallback)
  bool _loading = false;
  bool _notFound = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<String> get _suggestions {
    final screen = _screenTopic[widget.screenId];
    return [
      if (screen != null && !helpDefaultSuggestions.contains(screen)) screen,
      ...helpDefaultSuggestions,
    ];
  }

  Future<void> _ask(String q) async {
    q = q.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    final topic = bestHelpTopic(q);
    setState(() {
      _asked = q;
      _topic = topic;
      _aiAnswer = null;
      _notFound = false;
      _loading = topic == null && widget.ai != null;
    });
    if (topic != null) return;
    // Sem tópico no catálogo: tenta a IA do servidor.
    if (widget.ai == null) {
      setState(() => _notFound = true);
      return;
    }
    try {
      final answer = await widget.ai!.ask(
        'Você é o assistente de AJUDA do app Finanças (finanças pessoais). O '
            'usuário quer saber COMO USAR o app. Responda em português, em passos '
            'curtos e práticos, sem inventar telas que não existem. Pergunta: «$q»',
        '',
        const [],
      );
      if (!mounted) return;
      final clean = answer.trim();
      setState(() {
        _loading = false;
        if (clean.isEmpty) {
          _notFound = true;
        } else {
          _aiAnswer = clean;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _notFound = true;
      });
    }
  }

  void _askTopic(String id) {
    final t = helpTopicById(id);
    if (t == null) return;
    setState(() {
      _asked = t.title;
      _topic = t;
      _aiAnswer = null;
      _notFound = false;
      _loading = false;
    });
  }

  void _showOnScreen(HelpTopic t) {
    Navigator.of(context).pop(); // fecha o assistente
    runCoachTour(
      widget.hostContext,
      t.tour,
      onNavigate: widget.onNavigate,
      subtitle: t.title,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.82,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Cabeçalho.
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
                          Text('Assistente', style: text.titleMedium),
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
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: _body(c, text),
                ),
              ),
              // Campo de pergunta.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        textInputAction: TextInputAction.send,
                        onSubmitted: _ask,
                        decoration: InputDecoration(
                          hintText: 'Escreva sua dúvida…',
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const ValueKey('assistant-ask'),
                      onPressed: () => _ask(_ctrl.text),
                      child: const Text('Perguntar'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(ColorScheme c, TextTheme text) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_topic != null) return _answer(_topic!, c, text);
    if (_aiAnswer != null) return _aiBody(_aiAnswer!, c, text);
    if (_notFound) return _notFoundBody(c, text);
    return _greeting(c, text);
  }

  Widget _chip(String topicId) {
    final t = helpTopicById(topicId);
    if (t == null) return const SizedBox.shrink();
    return ActionChip(
      label: Text(t.title),
      onPressed: () => _askTopic(topicId),
    );
  }

  Widget _greeting(ColorScheme c, TextTheme text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            'Olá! Sou o assistente do Finanças. Pode perguntar do seu jeito, por '
            'exemplo "como faço um lançamento?" ou "para que serve o seletor de conta?".',
            style: text.bodyMedium,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Toque numa sugestão:',
          style: text.bodySmall?.copyWith(color: c.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final id in _suggestions) _chip(id)],
        ),
      ],
    );
  }

  Widget _asking(TextTheme text, ColorScheme c) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      margin: const EdgeInsets.only(bottom: 14, left: 40),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        _asked,
        style: text.bodyMedium?.copyWith(color: c.onPrimaryContainer),
      ),
    ),
  );

  Widget _answer(HelpTopic t, ColorScheme c, TextTheme text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _asking(text, c),
        Text(t.title, style: text.titleMedium),
        if (t.intro.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            t.intro,
            style: text.bodySmall?.copyWith(color: c.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 12),
        for (var i = 0; i < t.steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 13,
                  backgroundColor: c.secondaryContainer,
                  child: Text(
                    '${i + 1}',
                    style: text.labelMedium?.copyWith(
                      color: c.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(t.steps[i].text, style: text.bodyMedium),
                  ),
                ),
              ],
            ),
          ),
        if (t.example case final ex?)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text('Exemplo: $ex', style: text.bodyMedium),
          ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (t.opensWelcome)
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow, size: 18),
                label: const Text('Ver apresentação'),
                onPressed: () {
                  Navigator.of(context).pop(); // fecha o assistente
                  showWelcomeTour(widget.hostContext);
                },
              ),
            if (t.hasTour)
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow, size: 18),
                label: const Text('Mostrar na tela'),
                onPressed: () => _showOnScreen(t),
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.menu_book_outlined, size: 18),
              label: const Text('Ler no manual'),
              onPressed: () => LegalLinks.open(LegalLinks.manual),
            ),
          ],
        ),
        if (t.related.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Talvez você queira:',
            style: text.bodySmall?.copyWith(color: c.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final id in t.related) _chip(id)],
          ),
        ],
      ],
    );
  }

  Widget _aiBody(String answer, ColorScheme c, TextTheme text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _asking(text, c),
        Row(
          children: [
            Icon(Icons.auto_awesome, size: 16, color: c.primary),
            const SizedBox(width: 6),
            Text(
              'Resposta da IA',
              style: text.labelMedium?.copyWith(color: c.primary),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(answer, style: text.bodyMedium),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          icon: const Icon(Icons.menu_book_outlined, size: 18),
          label: const Text('Ler no manual'),
          onPressed: () => LegalLinks.open(LegalLinks.manual),
        ),
        const SizedBox(height: 16),
        _moreChips(c, text),
      ],
    );
  }

  Widget _notFoundBody(ColorScheme c, TextTheme text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _asking(text, c),
        Text(
          'Não encontrei um passo a passo para isso. Tente reformular, escolha '
          'uma sugestão abaixo ou veja o manual completo.',
          style: text.bodyMedium,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.menu_book_outlined, size: 18),
          label: const Text('Ler no manual'),
          onPressed: () => LegalLinks.open(LegalLinks.manual),
        ),
        const SizedBox(height: 16),
        _moreChips(c, text),
      ],
    );
  }

  Widget _moreChips(ColorScheme c, TextTheme text) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Veja também:',
        style: text.bodySmall?.copyWith(color: c.onSurfaceVariant),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final id in _suggestions) _chip(id)],
      ),
    ],
  );
}
