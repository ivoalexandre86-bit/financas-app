import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/legal_links.dart';
import '../../data/ai_snapshot.dart';
import '../../data/cloud/ai_api.dart';
import '../../state/auth_controller.dart';
import '../../state/finance_controller.dart';
import '../app_shell.dart' show menuIdFor, menuPaths;
import '../widgets/common.dart' show isPhone;
import 'coach_tour.dart';
import 'help_catalog.dart';
import 'welcome_tour.dart';

/// Tela atual -> tópico de ajuda sugerido primeiro.
const Map<String, String> _screenTopic = {
  'transactions': 'lancamento',
  'invoices': 'fatura',
  'wallet-manage': 'conta',
  'budgets': 'orcamento',
  'goals': 'meta',
  'projects': 'projeto',
  'projection': 'projecao',
  'dashboards': 'relatorio',
  'whatsapp': 'whatsapp',
  'receipt-capture': 'foto',
  'account-members': 'compartilhar',
};

/// Perguntas sobre as finanças sugeridas no começo (só com a IA).
const _financeSuggestions = [
  'Como está meu mês?',
  'Onde estou gastando mais que o normal?',
  'Quanto posso guardar por mês?',
  'Vou fechar o mês no azul?',
  'Quais contas vencem esta semana?',
];

/// Uma fala da conversa: texto, passo a passo do catálogo ou resposta da IA.
class _Entry {
  final bool mine;
  final String text;
  final HelpTopic? topic;
  final IvoAnswer? answer;

  /// Passo a passo pronto que mostra na tela o que a [answer] explica.
  final HelpTopic? guide;

  /// Falha (rede, limite do mês): não vai no histórico da conversa.
  final bool failed;
  const _Entry(
    this.text, {
    this.mine = false,
    this.topic,
    this.answer,
    this.guide,
    this.failed = false,
  });
}

/// Conversa com o Ivo, igual no menu e no botão "Como fazer?". Sugestões de
/// uso abrem o passo a passo pronto; o resto vai para a IA do servidor, com o
/// retrato das finanças. O Ivo só responde o que está no manual ou nos dados;
/// o que não sabe, o servidor registra para o administrador.
class IvoChat extends StatefulWidget {
  final String? screenId;

  /// Troca de tela para o "Mostrar na tela" (nulo = sem o botão).
  final void Function(String id)? onNavigate;

  /// Contexto que continua montado quando a folha fecha.
  final BuildContext? hostContext;

  /// Dentro da folha do "Como fazer?": fecha antes de mostrar na tela.
  final bool inSheet;
  const IvoChat({
    super.key,
    this.screenId,
    this.onNavigate,
    this.hostContext,
    this.inSheet = false,
  });

  @override
  State<IvoChat> createState() => IvoChatState();
}

class IvoChatState extends State<IvoChat> {
  final _input = TextEditingController();
  final _entries = <_Entry>[];
  final _lastQuestion = GlobalKey();
  late final AiService? _ai = _read<AiService?>();
  bool _busy = false;

  /// Muda a cada "Nova conversa": resposta atrasada da anterior é descartada.
  int _talk = 0;

  T? _read<T>() {
    try {
      return Provider.of<T>(context, listen: false);
    } on ProviderNotFoundException {
      return null; // testes e modo local
    }
  }

  @override
  void initState() {
    super.initState();
    _loadAnswered();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  /// Começa outra conversa.
  void clear() => setState(() {
    _talk++;
    _busy = false;
    _entries.clear();
  });

  /// Dúvidas antigas que já têm resposta.
  Future<void> _loadAnswered() async {
    final ai = _ai;
    if (ai == null) return;
    try {
      final doubts = await ai.answeredDoubts();
      if (doubts.isEmpty || !mounted) return;
      setState(() {
        _entries.insertAll(0, [
          for (final d in doubts)
            _Entry(
              'Você tinha perguntado: “${d.question}”\n\n'
              'Agora tenho a resposta: ${d.answer}',
            ),
        ]);
      });
      await ai.markDoubtsSeen([for (final d in doubts) d.id]);
    } catch (_) {
      // Sem rede ou servidor antigo: aparece na próxima vez.
    }
  }

  void _showTopic(HelpTopic t) {
    setState(() {
      _entries
        ..add(_Entry(t.title, mine: true))
        ..add(_Entry(t.intro, topic: t));
    });
    _reveal();
  }

  Future<void> _ask(String text) async {
    final q = text.trim();
    if (q.isEmpty || _busy) return;
    FocusScope.of(context).unfocus();
    _input.clear();
    // O título exato de um passo a passo não precisa da IA.
    for (final t in helpTopics) {
      if (foldHelp(t.title) == foldHelp(q)) return _showTopic(t);
    }
    final ai = _ai;
    final history = [
      for (final e in _entries)
        if (!e.failed) AiTurn(e.mine, e.text),
    ];
    setState(() {
      _entries.add(_Entry(q, mine: true));
      _busy = ai != null;
    });
    _reveal();
    if (ai == null) {
      _add(_offline(q));
      return;
    }
    final talk = _talk;
    _Entry reply;
    try {
      final fc = _read<FinanceController>();
      final a = await ai.ask(
        q,
        fc == null
            ? ''
            : buildAiSnapshot(fc.engine, budgets: fc.budgets, goals: fc.goals),
        history,
        topics: {for (final t in helpTopics) t.id: t.title},
        screens: _screens,
      );
      reply = _Entry(a.text, answer: a, guide: _guideFor(q, a));
    } catch (e) {
      final t = bestHelpTopic(q);
      reply = t != null
          ? _Entry(t.intro, topic: t)
          : _Entry('Não consegui responder agora: $e', failed: true);
    }
    if (!mounted || talk != _talk) return;
    _busy = false;
    _add(reply);
  }

  Map<String, String> get _screens => menuPaths(
    isAdmin: _read<AuthController>()?.isAdmin ?? false,
    adminScreens: _read<AuthController>()?.user?.adminScreens ?? const {},
  );

  /// Passo a passo pronto para a resposta: o que a IA indicou ou, se ela
  /// respondeu pelo manual sem indicar, o que casa com certeza com a pergunta.
  HelpTopic? _guideFor(String q, IvoAnswer a) {
    if (a.topicId case final id?) return helpTopicById(id);
    final how = a.status == IvoStatus.responde && a.sources.isNotEmpty;
    return how ? bestHelpTopic(q) : null;
  }

  /// Passo a passo montado da resposta: o menu, os botões e o resumo. Botão
  /// que não está à mostra aparece só no texto.
  List<TourStep> _tourOf(IvoAnswer a) {
    final id = a.screenId;
    final path = id == null ? null : _screens[id];
    if (path == null) return const [];
    return [
      TourStep(
        goto: id,
        targets: [
          'key:side-menu-${menuIdFor(id!)}',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra $path. No celular, o menu abre no botão ☰.',
      ),
      for (final b in a.buttons)
        TourStep(
          goto: id,
          targets: ['button:$b', 'tip:$b', if (_isPlus(b)) 'fab:'],
          text: 'Toque em "$b"${_isPlus(b) ? ' (o botão +)' : ''}.',
        ),
      TourStep(goto: id, text: a.text),
    ];
  }

  /// No celular, o botão "Novo..." da tela mostra só o +.
  bool _isPlus(String button) =>
      isPhone(context) && RegExp(r'^Nov[ao]\b').hasMatch(button);

  _Entry _offline(String q) {
    final t = bestHelpTopic(q);
    return t != null
        ? _Entry(t.intro, topic: t)
        : const _Entry(
            'Não tenho essa resposta. Sem a conta na nuvem, só consigo '
            'mostrar os passos a passo prontos. Veja também o manual completo.',
          );
  }

  void _add(_Entry e) {
    setState(() => _entries.add(e));
    _reveal();
  }

  /// Deixa a última pergunta no alto, para ler a resposta do começo.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final c = _lastQuestion.currentContext;
    if (c != null) {
      Scrollable.ensureVisible(
        c,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  });

  void _leave(void Function(BuildContext host) action) {
    final host = widget.hostContext ?? context;
    if (widget.inSheet) Navigator.of(context).pop();
    action(host);
  }

  void _showOnScreen(List<TourStep> tour, [String? title]) => _leave(
    (host) => runCoachTour(
      host,
      tour,
      onNavigate: widget.onNavigate!,
      subtitle: title,
    ),
  );

  // Interface -----------------------------------------------------------------

  ColorScheme get _c => Theme.of(context).colorScheme;
  TextTheme get _text => Theme.of(context).textTheme;
  TextStyle? get _small =>
      _text.bodySmall?.copyWith(color: _c.onSurfaceVariant);

  @override
  Widget build(BuildContext context) {
    final last = _entries.lastIndexWhere((e) => e.mine);
    return Column(
      mainAxisSize: widget.inSheet ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Flexible(
          fit: widget.inSheet ? FlexFit.loose : FlexFit.tight,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (last < 0) ..._greeting(),
                for (final (i, e) in _entries.indexed)
                  KeyedSubtree(
                    key: i == last ? _lastQuestion : null,
                    child: e.topic != null ? _topicCard(e) : _bubble(e),
                  ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('assistant-input'),
                    controller: _input,
                    minLines: 1,
                    maxLines: 4,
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
                  onPressed: _busy ? null : () => _ask(_input.text),
                  child: const Text('Perguntar'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _greeting() {
    final screen = _screenTopic[widget.screenId];
    return [
      _bubble(
        _Entry(
          _ai == null
              ? 'Olá! Sou o Ivo. Sem a conta na nuvem eu mostro os passos a '
                    'passo prontos; entre com seu e-mail para perguntar sobre '
                    'as suas finanças.'
              : 'Olá! Sou o Ivo, seu assistente. Pergunte como usar o app ou '
                    'sobre as suas finanças. Se eu não souber, eu digo e '
                    'registro a dúvida para a gente analisar.',
        ),
      ),
      const SizedBox(height: 8),
      Text('Como usar o app:', style: _small),
      const SizedBox(height: 8),
      _chips([
        if (screen != null && !helpDefaultSuggestions.contains(screen)) screen,
        ...helpDefaultSuggestions,
      ]),
      if (_ai != null) ...[
        const SizedBox(height: 16),
        Text('Suas finanças:', style: _small),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in _financeSuggestions)
              ActionChip(label: Text(s), onPressed: () => _ask(s)),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Para responder, a pergunta e um resumo das suas finanças são '
          'enviados à Anthropic, que fornece a IA.',
          style: _small,
        ),
      ],
      const SizedBox(height: 8),
    ];
  }

  Widget _chips(List<String> ids) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final id in ids)
        if (helpTopicById(id) case final t?)
          ActionChip(
            label: Text(t.title),
            onPressed: _busy ? null : () => _showTopic(t),
          ),
    ],
  );

  Widget _bubble(_Entry e) {
    final a = e.answer;
    final guide = e.guide;
    final tour = guide != null && guide.hasTour
        ? guide.tour
        : a == null
        ? const <TourStep>[]
        : _tourOf(a);
    return Align(
      alignment: e.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        margin: EdgeInsets.fromLTRB(e.mine ? 40 : 0, 4, 0, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: e.mine ? _c.primaryContainer : _c.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              e.text,
              style: _text.bodyMedium?.copyWith(
                color: e.mine ? _c.onPrimaryContainer : null,
              ),
            ),
            if (tour.isNotEmpty && widget.onNavigate != null) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow, size: 18),
                label: const Text('Mostrar na tela'),
                onPressed: () => _showOnScreen(tour, guide?.title),
              ),
            ],
            for (final (title, anchor)
                in a?.sources ?? const <(String, String)>[])
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  textStyle: _text.bodySmall,
                ),
                icon: const Icon(Icons.menu_book_outlined, size: 16),
                label: Text('Manual: $title'),
                onPressed: () => LegalLinks.open(
                  LegalLinks.manual.replace(fragment: anchor),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Passo a passo pronto do catálogo.
  Widget _topicCard(_Entry e) {
    final t = e.topic!;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (t.intro.isNotEmpty) Text(t.intro, style: _small),
          const SizedBox(height: 12),
          for (final (i, s) in t.steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 13,
                    backgroundColor: _c.secondaryContainer,
                    child: Text(
                      '${i + 1}',
                      style: _text.labelMedium?.copyWith(
                        color: _c.onSecondaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(s.text, style: _text.bodyMedium),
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
                color: _c.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('Exemplo: $ex', style: _text.bodyMedium),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (t.opensWelcome)
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Ver apresentação'),
                  onPressed: () => _leave(showWelcomeTour),
                ),
              if (t.hasTour && widget.onNavigate != null)
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: const Text('Mostrar na tela'),
                  onPressed: () => _showOnScreen(t.tour, t.title),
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
            Text('Talvez você queira:', style: _small),
            const SizedBox(height: 8),
            _chips(t.related),
          ],
        ],
      ),
    );
  }
}
