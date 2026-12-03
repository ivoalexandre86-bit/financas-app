import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../domain/engine/basic_calculator.dart';
import '../../../domain/models/calc_notes.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../app_shell.dart';

/// Calculadora comum com histórico e anotações (planejamentos), salvos para
/// cada usuário. Fica no menu (Planejamento) e abre por cima de qualquer
/// tela pelo atalho no rodapé do menu ([showCalculatorDialog]).
class CalculatorScreen extends StatelessWidget {
  const CalculatorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Calculadora e anotações'),
      ),
      body: const CalculatorWorkspace(),
    );
  }
}

/// Abre a calculadora e as anotações por cima da tela atual.
Future<void> showCalculatorDialog(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final full = size.width < 600;
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final body = Scaffold(
        appBar: AppBar(
          leading: ShellMenuButton.maybe(context),
          title: const Text('Calculadora e anotações'),
          automaticallyImplyLeading: false,
          actions: [
            IconButton(
              key: const ValueKey('calc-close'),
              tooltip: 'Fechar',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
        body: const CalculatorWorkspace(),
      );
      if (full) return Dialog.fullscreen(child: body);
      return Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000, maxHeight: 720),
          child: body,
        ),
      );
    },
  );
}

/// Calculadora + anotações: lado a lado na tela larga, em abas no celular.
class CalculatorWorkspace extends StatefulWidget {
  const CalculatorWorkspace({super.key});
  @override
  State<CalculatorWorkspace> createState() => _CalculatorWorkspaceState();
}

class _CalculatorWorkspaceState extends State<CalculatorWorkspace>
    with SingleTickerProviderStateMixin {
  final _notes = GlobalKey<_NotesPanelState>();
  late final _tabs = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// Leva uma conta para a anotação aberta (cria uma se não houver).
  void _toNote(String line) {
    final notes = _notes.currentState;
    if (notes != null && notes.mounted) {
      notes.appendLine(line);
    } else {
      // No celular o painel só existe depois de abrir a aba.
      _deliver(line, 20);
    }
    if (_tabs.index == 0) _tabs.animateTo(1);
    showMessage(context, 'Conta levada para a anotação.');
  }

  void _deliver(String line, int tries) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notes = _notes.currentState;
      if (notes != null) {
        notes.appendLine(line);
      } else if (tries > 0 && mounted) {
        _deliver(line, tries - 1);
        WidgetsBinding.instance.scheduleFrame();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final calc = _CalculatorPanel(onToNote: _toNote);
        final notes = _NotesPanel(key: _notes);
        if (c.maxWidth >= 820) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 400, child: calc),
              const VerticalDivider(width: 1),
              Expanded(child: notes),
            ],
          );
        }
        return Column(
          children: [
            TabBar(
              controller: _tabs,
              tabs: const [
                Tab(
                  key: ValueKey('calc-tab-calc'),
                  icon: Icon(Icons.calculate_outlined),
                  text: 'Calculadora',
                ),
                Tab(
                  key: ValueKey('calc-tab-notes'),
                  icon: Icon(Icons.edit_note),
                  text: 'Anotações',
                ),
              ],
            ),
            Expanded(
              child: TabBarView(controller: _tabs, children: [calc, notes]),
            ),
          ],
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Calculadora

class _CalculatorPanel extends StatefulWidget {
  final ValueChanged<String> onToNote;
  const _CalculatorPanel({required this.onToNote});
  @override
  State<_CalculatorPanel> createState() => _CalculatorPanelState();
}

class _CalculatorPanelState extends State<_CalculatorPanel>
    with AutomaticKeepAliveClientMixin {
  String expr = '';

  /// Depois do "=": o próximo número começa uma conta nova; um operador
  /// continua a partir do resultado.
  bool justEvaluated = false;

  /// Última conta concluída ("200 + 10% = 220"), mostrada acima do visor.
  String? lastLine;

  final _focus = FocusNode(debugLabel: 'calculadora');

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  static const _ops = '+-×÷';

  bool get _endsWithOp =>
      expr.isNotEmpty && _ops.contains(expr[expr.length - 1]);

  void key(String k) {
    setState(() {
      switch (k) {
        case 'C':
          expr = '';
          lastLine = null;
          justEvaluated = false;
        case '⌫':
          if (justEvaluated) {
            justEvaluated = false;
          } else if (expr.isNotEmpty) {
            expr = expr.substring(0, expr.length - 1);
          }
        case '=':
          _equals();
        case '+' || '-' || '×' || '÷':
          justEvaluated = false;
          if (expr.isEmpty) {
            if (k == '-') expr = '-';
          } else if (_endsWithOp) {
            // Troca o operador digitado por engano.
            expr = expr.substring(0, expr.length - 1) + k;
          } else {
            expr += k;
          }
        case '±':
          justEvaluated = false;
          final v = evalCalc(expr);
          if (v != null) expr = formatCalc(-v).replaceAll('.', '');
        default:
          if (justEvaluated) {
            expr = '';
            justEvaluated = false;
          }
          if (k == ',' && RegExp(r'[\d]*,[\d]*$').hasMatch(expr)) return;
          expr += k;
      }
    });
  }

  void _equals() {
    final v = evalCalc(expr);
    if (v == null) return;
    final result = formatCalc(v);
    final shown = expr;
    lastLine = '$shown = $result';
    // Sem separador de milhar no visor, para continuar a conta.
    expr = result.replaceAll('.', '');
    justEvaluated = true;
    final fc = context.read<FinanceController>();
    final history = fc.calculatorHistory;
    if (history.isNotEmpty &&
        history.first.expr == shown &&
        history.first.result == result) {
      return;
    }
    fc.saveCalculatorHistory([
      CalcHistoryEntry(shown, result, DateTime.now()),
      ...history,
    ]).ignore();
  }

  /// Teclado físico: números, operadores, Enter, Backspace e Esc.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final l = e.logicalKey;
    if (l == LogicalKeyboardKey.enter || l == LogicalKeyboardKey.numpadEnter) {
      key('=');
    } else if (l == LogicalKeyboardKey.backspace) {
      key('⌫');
    } else if (l == LogicalKeyboardKey.escape ||
        l == LogicalKeyboardKey.delete) {
      key('C');
    } else {
      final ch = e.character;
      const map = {'*': '×', 'x': '×', 'X': '×', '/': '÷', '.': ',', '=': '='};
      if (ch == null) return KeyEventResult.ignored;
      final k = map[ch] ?? ch;
      if (!RegExp(r'^[0-9,()%+\-×÷=]$').hasMatch(k)) {
        return KeyEventResult.ignored;
      }
      key(k);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final preview = justEvaluated ? null : evalCalc(expr);
    final history = context.watch<FinanceController>().calculatorHistory;
    const rows = [
      ['C', '(', ')', '÷'],
      ['7', '8', '9', '×'],
      ['4', '5', '6', '-'],
      ['1', '2', '3', '+'],
      ['%', '0', ',', '⌫'],
    ];
    Widget pad(String k, {int flex = 1}) {
      final op = '÷×-+='.contains(k);
      final fn = 'C⌫()%±'.contains(k);
      final child = k == '⌫'
          ? const Icon(Icons.backspace_outlined, size: 20)
          : Text(k == '-' ? '−' : k, style: const TextStyle(fontSize: 20));
      void tap() {
        _focus.requestFocus();
        key(k);
      }

      return Expanded(
        flex: flex,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: SizedBox(
            height: 52,
            child: op
                ? FilledButton(
                    key: ValueKey('bcalc-$k'),
                    onPressed: tap,
                    child: child,
                  )
                : fn
                ? FilledButton.tonal(
                    key: ValueKey('bcalc-$k'),
                    onPressed: tap,
                    child: child,
                  )
                : OutlinedButton(
                    key: ValueKey('bcalc-$k'),
                    onPressed: tap,
                    child: child,
                  ),
          ),
        ),
      );
    }

    final result = justEvaluated ? expr : null;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GestureDetector(
            onTap: _focus.requestFocus,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    lastLine ?? ' ',
                    key: const ValueKey('bcalc-last'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                    textAlign: TextAlign.right,
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    expr.isEmpty ? '0' : expr.replaceAll('-', '−'),
                    key: const ValueKey('bcalc-expr'),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: result != null ? FontWeight.w700 : null,
                    ),
                    textAlign: TextAlign.right,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    preview == null || !RegExp(r'[-+×÷%(]').hasMatch(expr)
                        ? ' '
                        : '= ${formatCalc(preview)}',
                    key: const ValueKey('bcalc-preview'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final r in rows) Row(children: [for (final k in r) pad(k)]),
          Row(children: [pad('±'), pad('=', flex: 3)]),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('bcalc-copy'),
                  onPressed: expr.isEmpty
                      ? null
                      : () {
                          Clipboard.setData(
                            ClipboardData(
                              text: justEvaluated
                                  ? expr
                                  : formatCalc(evalCalc(expr) ?? 0),
                            ),
                          );
                          showMessage(context, 'Resultado copiado.');
                        },
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copiar'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  key: const ValueKey('bcalc-to-note'),
                  onPressed: lastLine == null && preview == null
                      ? null
                      : () => widget.onToNote(
                          justEvaluated || preview == null
                              ? lastLine!
                              : '$expr = ${formatCalc(preview)}',
                        ),
                  icon: const Icon(Icons.note_add_outlined, size: 18),
                  label: const Text('Anotar'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text('Histórico', style: theme.textTheme.titleSmall),
              const Spacer(),
              if (history.isNotEmpty)
                TextButton(
                  key: const ValueKey('bcalc-clear-history'),
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'Limpar histórico?',
                      message: 'As contas feitas serão apagadas.',
                      confirm: 'Limpar',
                      destructive: true,
                    );
                    if (ok && context.mounted) {
                      context
                          .read<FinanceController>()
                          .saveCalculatorHistory(const [])
                          .ignore();
                    }
                  },
                  child: const Text('Limpar'),
                ),
            ],
          ),
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'As contas que você fizer aparecem aqui. Toque numa conta '
                'para usar o resultado.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ),
          for (final h in history)
            ListTile(
              key: ValueKey('bcalc-history-${h.at.microsecondsSinceEpoch}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                h.expr.replaceAll('-', '−'),
                style: theme.textTheme.bodySmall,
              ),
              subtitle: Text(
                '= ${h.result}',
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () => setState(() {
                expr = h.result.replaceAll('.', '');
                justEvaluated = true;
                lastLine = '${h.expr} = ${h.result}';
              }),
              trailing: IconButton(
                tooltip: 'Levar para a anotação',
                icon: const Icon(Icons.note_add_outlined, size: 20),
                onPressed: () => widget.onToNote('${h.expr} = ${h.result}'),
              ),
            ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Anotações

class _NotesPanel extends StatefulWidget {
  const _NotesPanel({super.key});
  @override
  State<_NotesPanel> createState() => _NotesPanelState();
}

class _NotesPanelState extends State<_NotesPanel>
    with AutomaticKeepAliveClientMixin {
  String? selectedId;
  final title = TextEditingController();
  final text = TextEditingController();
  final _textFocus = FocusNode();
  Timer? _debounce;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    // Fora da montagem da tela: gravar avisa a árvore de widgets.
    if (_debounce != null) {
      final t = title.text, x = text.text, id = selectedId;
      Future.microtask(() => _save(id, t, x));
    }
    _debounce?.cancel();
    title.dispose();
    text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  late FinanceController _fc;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fc = context.read<FinanceController>();
  }

  void _open(CalcNote? n) {
    _flush();
    setState(() {
      selectedId = n?.id;
      title.text = n?.title ?? '';
      text.text = n?.text ?? '';
    });
  }

  CalcNote _create({String text = ''}) {
    final n = CalcNote(
      id: newId('note_'),
      title: '',
      text: text,
      updatedAt: DateTime.now(),
    );
    _fc.saveCalculatorNotes([n, ..._fc.calculatorNotes]).ignore();
    return n;
  }

  /// Acrescenta [line] ao fim da anotação aberta (ou de uma nova).
  void appendLine(String line) {
    if (selectedId == null ||
        !_fc.calculatorNotes.any((n) => n.id == selectedId)) {
      _open(_create(text: line));
      return;
    }
    final t = text.text;
    text.text = t.isEmpty || t.endsWith('\n') ? '$t$line' : '$t\n$line';
    _changed();
    _flush();
  }

  void _changed() {
    setState(() {}); // soma das linhas
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), _flush);
  }

  /// Grava a anotação aberta agora.
  void _flush() {
    _debounce?.cancel();
    _debounce = null;
    _save(selectedId, title.text, text.text);
  }

  void _save(String? id, String newTitle, String newText) {
    if (id == null) return;
    final notes = _fc.calculatorNotes;
    final i = notes.indexWhere((n) => n.id == id);
    if (i < 0) return;
    if (notes[i].title == newTitle && notes[i].text == newText) return;
    notes[i] = notes[i].copyWith(
      title: newTitle,
      text: newText,
      updatedAt: DateTime.now(),
    );
    _fc.saveCalculatorNotes(notes).ignore();
  }

  Future<void> _delete(CalcNote n) async {
    final ok = await confirmDialog(
      context,
      title: 'Excluir anotação?',
      message: '"${n.displayTitle}" será apagada.',
      confirm: 'Excluir',
      destructive: true,
    );
    if (!ok || !mounted) return;
    _debounce?.cancel();
    if (selectedId == n.id) {
      setState(() {
        selectedId = null;
        title.clear();
        text.clear();
      });
    }
    _fc.saveCalculatorNotes([
      for (final x in _fc.calculatorNotes)
        if (x.id != n.id) x,
    ]).ignore();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final notes = context.watch<FinanceController>().calculatorNotes;
    // Anotação apagada em outro lugar (outra janela/aparelho).
    if (selectedId != null && !notes.any((n) => n.id == selectedId)) {
      selectedId = null;
    }
    final open = selectedId == null;
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 640;
        final list = _NotesList(
          notes: notes,
          selectedId: selectedId,
          onOpen: _open,
          onNew: () => _open(_create()),
          onDelete: _delete,
        );
        if (!wide) return open ? list : _editor(context, back: true);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 240, child: list),
            const VerticalDivider(width: 1),
            Expanded(
              child: open
                  ? const EmptyState(
                      icon: Icons.edit_note,
                      title: 'Escolha ou crie uma anotação',
                      message:
                          'Use as anotações para planejar compras, dividir '
                          'contas ou guardar cálculos.',
                    )
                  : _editor(context, back: false),
            ),
          ],
        );
      },
    );
  }

  Widget _editor(BuildContext context, {required bool back}) {
    final theme = Theme.of(context);
    final sum = sumNoteLines(text.text);
    final note = _fc.calculatorNotes
        .where((n) => n.id == selectedId)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (back)
                IconButton(
                  key: const ValueKey('note-back'),
                  tooltip: 'Voltar às anotações',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => _open(null),
                ),
              Expanded(
                child: TextField(
                  key: const ValueKey('note-title'),
                  controller: title,
                  onChanged: (_) => _changed(),
                  style: theme.textTheme.titleMedium,
                  decoration: const InputDecoration(
                    hintText: 'Título (ex.: Planejamento de dezembro)',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                  ),
                ),
              ),
              if (note != null)
                IconButton(
                  key: const ValueKey('note-delete'),
                  tooltip: 'Excluir anotação',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(note),
                ),
            ],
          ),
          Expanded(
            child: TextField(
              key: const ValueKey('note-text'),
              controller: text,
              focusNode: _textFocus,
              onChanged: (_) => _changed(),
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                hintText:
                    'Escreva seus planos e contas. Um valor no fim da linha '
                    'entra na soma:\nAluguel 1.500,00\nMercado 800\n'
                    'Reserva -300',
                alignLabelWithHint: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  sum.count == 0
                      ? 'Coloque um valor no fim das linhas para somar.'
                      : 'Soma de ${sum.count} '
                            '${sum.count == 1 ? 'linha' : 'linhas'}: '
                            '${formatCalc(sum.total)}',
                  key: const ValueKey('note-sum'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: sum.count == 0 ? null : FontWeight.w700,
                    color: sum.count == 0 ? context.fin.subtle : null,
                  ),
                ),
              ),
              if (sum.count > 0)
                TextButton.icon(
                  key: const ValueKey('note-copy-sum'),
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: formatCalc(sum.total)),
                    );
                    showMessage(context, 'Soma copiada.');
                  },
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copiar'),
                ),
            ],
          ),
          if (note != null)
            Text(
              'Salvo automaticamente · ${Dates.format(note.updatedAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
        ],
      ),
    );
  }
}

class _NotesList extends StatelessWidget {
  final List<CalcNote> notes;
  final String? selectedId;
  final ValueChanged<CalcNote> onOpen;
  final VoidCallback onNew;
  final ValueChanged<CalcNote> onDelete;
  const _NotesList({
    required this.notes,
    required this.selectedId,
    required this.onOpen,
    required this.onNew,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: FilledButton.icon(
            key: const ValueKey('note-new'),
            onPressed: onNew,
            icon: const Icon(Icons.add),
            label: const Text('Nova anotação'),
          ),
        ),
        Expanded(
          child: notes.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Nenhuma anotação ainda. Crie uma para planejar e '
                    'guardar suas contas: ela fica salva no seu usuário.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                  ),
                )
              : ListView(
                  children: [
                    for (final n in notes)
                      ListTile(
                        key: ValueKey('note-${n.id}'),
                        selected: n.id == selectedId,
                        title: Text(
                          n.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          _subtitle(n),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => onOpen(n),
                        trailing: IconButton(
                          tooltip: 'Excluir',
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: () => onDelete(n),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  static String _subtitle(CalcNote n) {
    final sum = sumNoteLines(n.text);
    final date = Dates.format(n.updatedAt);
    return sum.count == 0 ? date : '$date · soma ${formatCalc(sum.total)}';
  }
}
