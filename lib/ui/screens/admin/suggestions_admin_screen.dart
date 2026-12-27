import 'package:flutter/material.dart';

import '../../../data/cloud/suggestion_api.dart';
import '../../app_shell.dart';
import '../../widgets/common.dart';
import '../suggestions/suggestions_screen.dart';

/// Sugestões recebidas (somente administradores): lista todas, filtra pela
/// situação, muda a situação e responde a quem enviou.
class SuggestionsAdminScreen extends StatefulWidget {
  final SuggestionApi? api;
  const SuggestionsAdminScreen({super.key, this.api});

  @override
  State<SuggestionsAdminScreen> createState() => _SuggestionsAdminScreenState();
}

class _SuggestionsAdminScreenState extends State<SuggestionsAdminScreen> {
  late final SuggestionApi? _api = widget.api ?? suggestionApiOf(context);

  /// Filtro da situação (nulo = todas).
  SuggestionStatus? _filter;
  Future<List<Suggestion>>? _list;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final api = _api;
    if (api == null) return;
    final next = api.all(status: _filter);
    setState(() {
      _list = next;
    });
  }

  Future<void> _open(Suggestion s) async {
    final saved = await showDialog<Suggestion>(
      context: context,
      builder: (_) => _AnswerDialog(api: _api!, suggestion: s),
    );
    if (saved != null && mounted) {
      showMessage(context, 'Sugestão atualizada');
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Sugestões recebidas'),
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
              icon: Icons.cloud_off_outlined,
              title: 'Disponível com a conta na nuvem',
              message: 'As sugestões dos usuários ficam no servidor.',
            )
          : Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(
                    children: [
                      for (final f in <SuggestionStatus?>[
                        null,
                        ...SuggestionStatus.values,
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            key: ValueKey(
                              'suggestion-filter-${f?.code ?? 'todas'}',
                            ),
                            label: Text(f?.label ?? 'Todas'),
                            selected: _filter == f,
                            onSelected: (_) {
                              _filter = f;
                              _reload();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(child: _body()),
              ],
            ),
    );
  }

  Widget _body() => FutureBuilder<List<Suggestion>>(
    future: _list,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snap.hasError) {
        return ErrorState(message: '${snap.error}', onRetry: _reload);
      }
      final items = snap.data ?? const [];
      if (items.isEmpty) {
        return const EmptyState(
          icon: Icons.forum_outlined,
          title: 'Nenhuma sugestão',
          message: 'As mensagens dos usuários aparecem aqui.',
        );
      }
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final s in items)
            SuggestionTile(
              suggestion: s,
              showUser: true,
              onTap: () => _open(s),
            ),
        ],
      );
    },
  );
}

/// Situação e resposta de uma sugestão.
class _AnswerDialog extends StatefulWidget {
  final SuggestionApi api;
  final Suggestion suggestion;
  const _AnswerDialog({required this.api, required this.suggestion});

  @override
  State<_AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<_AnswerDialog> {
  late SuggestionStatus _status = widget.suggestion.status;
  late final _reply = TextEditingController(
    text: widget.suggestion.reply ?? '',
  );
  // Só nas dúvidas do Ivo: a resposta passa a valer para todos.
  late bool _teach = widget.suggestion.teach;
  late final _teachQuestion = TextEditingController(
    text: widget.suggestion.teachQuestion ?? widget.suggestion.message,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reply.dispose();
    _teachQuestion.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final s = await widget.api.update(
        widget.suggestion.id,
        status: _status,
        reply: _reply.text.trim(),
        teach: widget.suggestion.fromIvo ? _teach : null,
        teachQuestion: widget.suggestion.fromIvo && _teach
            ? _teachQuestion.text.trim()
            : null,
      );
      if (mounted) Navigator.pop(context, s);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.suggestion;
    return AlertDialog(
      title: Text(
        s.userName == null ? 'Sugestão' : 'Sugestão de ${s.userName}',
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  s.kind?.label ?? 'Sem tipo',
                  ?s.userEmail,
                  suggestionDate(s.createdAt),
                ].where((e) => e.isNotEmpty).join(' · '),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              SelectableText(s.message),
              const SizedBox(height: 16),
              DropdownButtonFormField<SuggestionStatus>(
                key: const ValueKey('suggestion-status'),
                initialValue: _status,
                decoration: const InputDecoration(labelText: 'Situação'),
                items: [
                  for (final st in SuggestionStatus.values)
                    DropdownMenuItem(value: st, child: Text(st.label)),
                ],
                onChanged: (v) => setState(() => _status = v ?? _status),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('suggestion-reply'),
                controller: _reply,
                minLines: 3,
                maxLines: 8,
                maxLength: 2000,
                decoration: const InputDecoration(
                  labelText: 'Resposta (o usuário vê)',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
              ),
              if (s.fromIvo) ...[
                CheckboxListTile(
                  key: const ValueKey('suggestion-teach'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _teach,
                  onChanged: (v) => setState(() => _teach = v ?? false),
                  title: const Text('Ensinar esta resposta ao Ivo'),
                  subtitle: const Text(
                    'Ele passa a usá-la com todos os usuários. Quem fez a '
                    'mesma pergunta também recebe.',
                  ),
                ),
                if (_teach)
                  TextField(
                    key: const ValueKey('suggestion-teach-question'),
                    controller: _teachQuestion,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 500,
                    decoration: const InputDecoration(
                      labelText: 'Pergunta que ele aprende',
                      helperText: 'Tire nomes, valores e outros dados pessoais.',
                    ),
                  ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('suggestion-save'),
          onPressed: _saving ? null : _save,
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}
