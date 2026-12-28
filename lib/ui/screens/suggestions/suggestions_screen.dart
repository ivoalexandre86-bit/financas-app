import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/cloud/cloud_auth_service.dart';
import '../../../data/cloud/suggestion_api.dart';
import '../../../state/auth_controller.dart';
import '../../app_shell.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// API das sugestões (nula sem a nuvem ou na demonstração).
SuggestionApi? suggestionApiOf(BuildContext context) {
  final auth = context.read<AuthController>();
  final s = auth.service;
  if (s is! CloudAuthService || auth.user == null || auth.user!.isDemo) {
    return null;
  }
  return HttpSuggestionApi(s.api);
}

/// Data curta (dd/mm/aaaa) sem depender da localização carregada.
String suggestionDate(DateTime? d) => d == null
    ? ''
    : '${d.day.toString().padLeft(2, '0')}/'
          '${d.month.toString().padLeft(2, '0')}/${d.year}';

/// Cor de cada situação.
Color suggestionStatusColor(BuildContext context, SuggestionStatus s) =>
    switch (s) {
      SuggestionStatus.nova => Theme.of(context).colorScheme.primary,
      SuggestionStatus.emAnalise => context.fin.warning,
      SuggestionStatus.feita => context.fin.positive,
      SuggestionStatus.recusada => context.fin.subtle,
    };

IconData suggestionKindIcon(SuggestionKind? k) => switch (k) {
  SuggestionKind.melhoria => Icons.lightbulb_outline,
  SuggestionKind.problema => Icons.bug_report_outlined,
  SuggestionKind.duvida => Icons.help_outline,
  null => Icons.chat_bubble_outline,
};

/// Sugerir melhoria: o usuário escreve ao administrador (melhoria, problema
/// ou dúvida) e acompanha a situação e a resposta de cada envio.
class SuggestionsScreen extends StatefulWidget {
  /// Para testes; sem ela, a API da nuvem (nula no modo local/demonstração).
  final SuggestionApi? api;
  const SuggestionsScreen({super.key, this.api});

  @override
  State<SuggestionsScreen> createState() => _SuggestionsScreenState();
}

class _SuggestionsScreenState extends State<SuggestionsScreen> {
  late final SuggestionApi? _api = widget.api ?? suggestionApiOf(context);
  final _text = TextEditingController();
  SuggestionKind? _kind;
  bool _sending = false;
  Future<List<Suggestion>>? _list;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _reload() {
    final api = _api;
    if (api == null) return;
    final next = api.mine();
    setState(() {
      _list = next;
    });
  }

  Future<void> _send() async {
    final message = _text.text.trim();
    if (message.isEmpty) {
      showMessage(context, 'Escreva a sua sugestão', error: true);
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'Enviar sugestão?',
      message:
          'A mensagem vai para o administrador do app. Você acompanha a '
          'situação e a resposta aqui mesmo.',
      confirm: 'Enviar',
    );
    if (!ok || !mounted) return;
    setState(() => _sending = true);
    final sent = await runAction(
      context,
      () => _api!.send(message, kind: _kind),
      success: 'Sugestão enviada. Obrigado!',
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (sent) {
      _text.clear();
      setState(() => _kind = null);
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Sugerir melhoria'),
        actions: [
          IconButton(
            tooltip: 'Atualizar',
            onPressed: _api == null ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _api == null
          ? const EmptyState(
              key: ValueKey('suggestions-local'),
              icon: Icons.cloud_off_outlined,
              title: 'Envio exige conta na nuvem',
              message:
                  'Para mandar sugestões ao administrador, entre com uma '
                  'conta na nuvem. No modo local ou de demonstração as '
                  'mensagens não saem do aparelho.',
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _form(context),
                const SizedBox(height: 24),
                Text('Minhas sugestões', style: context.text.titleMedium),
                const SizedBox(height: 8),
                _mine(),
              ],
            ),
    );
  }

  Widget _form(BuildContext context) => SectionCard(
    title: 'Nova sugestão',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Conte o que pode melhorar, um problema que encontrou ou uma dúvida.',
          style: context.text.bodyMedium?.copyWith(color: context.fin.subtle),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final k in SuggestionKind.values)
              ChoiceChip(
                key: ValueKey('suggestion-kind-${k.name}'),
                avatar: Icon(suggestionKindIcon(k), size: 18),
                label: Text(k.label),
                selected: _kind == k,
                // Tocar de novo desmarca: o tipo é opcional.
                onSelected: (v) => setState(() => _kind = v ? k : null),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('suggestion-text'),
          controller: _text,
          minLines: 4,
          maxLines: 10,
          maxLength: 2000,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Sua mensagem',
            alignLabelWithHint: true,
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            key: const ValueKey('suggestion-send'),
            onPressed: _sending ? null : _send,
            icon: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send),
            label: const Text('Enviar'),
          ),
        ),
      ],
    ),
  );

  Widget _mine() => FutureBuilder<List<Suggestion>>(
    future: _list,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      if (snap.hasError) {
        return ErrorState(message: '${snap.error}', onRetry: _reload);
      }
      final items = snap.data ?? const [];
      if (items.isEmpty) {
        return const EmptyState(
          icon: Icons.forum_outlined,
          title: 'Nenhuma sugestão enviada',
          message: 'As que você enviar aparecem aqui, com a situação.',
        );
      }
      return Column(
        children: [for (final s in items) SuggestionTile(suggestion: s)],
      );
    },
  );
}

/// Cartão de uma sugestão: tipo, situação, mensagem e resposta.
class SuggestionTile extends StatelessWidget {
  final Suggestion suggestion;

  /// Mostra quem enviou (lista do administrador).
  final bool showUser;
  final VoidCallback? onTap;
  const SuggestionTile({
    super.key,
    required this.suggestion,
    this.showUser = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = suggestion;
    final color = suggestionStatusColor(context, s.status);
    return Card(
      key: ValueKey('suggestion-${s.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    suggestionKindIcon(s.kind),
                    size: 18,
                    color: context.fin.subtle,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      [
                        s.kind?.label ?? 'Sugestão',
                        if (s.fromIvo) 'pelo Ivo',
                        if (showUser && s.asks > 1)
                          'perguntada ${s.asks} vezes',
                        if (showUser && s.userName != null) s.userName!,
                        suggestionDate(s.createdAt),
                      ].where((e) => e.isNotEmpty).join(' · '),
                      style: context.text.labelMedium?.copyWith(
                        color: context.fin.subtle,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Pill(s.status.label, color: color),
                ],
              ),
              const SizedBox(height: 8),
              Text(s.message),
              if (s.hasReply) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Resposta do administrador'
                        '${s.repliedAt == null ? '' : ' · ${suggestionDate(s.repliedAt)}'}',
                        style: context.text.labelSmall?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(s.reply!),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
