import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/money.dart';
import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/shared.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'group_grids.dart' show parsePercentBp, rebalancePercentages;
import 'shared_widgets.dart' show watchShared;

// Percentual e valor de cada pessoa do grupo, direto na tela (grades de
// compartilhadas, fatura e detalhamento do cartão do grupo). O % de cada
// pessoa é editável ali mesmo: com duas pessoas a outra fica com o resto;
// com mais, o dono absorve a diferença. Grava quando soma 100%.

int _sum(Map<String, int> p, List<String> ids) =>
    ids.fold(0, (a, id) => a + (p[id] ?? 0));

String _pctText(int bp) => bpLabel(bp).replaceAll('%', '');

String _short(String name) {
  final t = name.trim();
  final i = t.indexOf(' ');
  return i <= 0 ? t : t.substring(0, i);
}

/// Pessoas da divisão de [e]: quem está no grupo e quem tem parte.
List<String> splitPeople(ShareGroup g, SharedExpense e) => [
  ...g.splitIds,
  for (final a in e.allocations)
    if (a.bp > 0 && !g.splitIds.contains(a.userId)) a.userId,
];

/// Divisão atual de [e] (userId → pontos-base).
Map<String, int> splitOf(SharedExpense e) => {
  for (final a in e.allocations) a.userId: a.bp,
};

/// Valor de cada pessoa para [total] dividido por [split] (sem perder
/// centavos, igual ao servidor).
Map<String, int> splitAmounts(
  int total,
  Map<String, int> split,
  List<String> order,
) => {
  for (final a in ShareMath.allocate(total, split, order: order))
    a.userId: a.amount,
};

/// Só quem tem percentual, para gravar.
Map<String, int> _clean(Map<String, int> p) => {
  for (final e in p.entries)
    if (e.value > 0) e.key: e.value,
};

/// "Ivo [50]% R$ 17,46 · Elida [50]% R$ 17,46" numa linha da grade.
class SplitInline extends StatefulWidget {
  final ShareGroup group;
  final SharedExpense expense;

  /// Nome do grupo antes das pessoas (quando há mais de um grupo).
  final bool showGroup;
  const SplitInline({
    super.key,
    required this.group,
    required this.expense,
    this.showGroup = false,
  });

  @override
  State<SplitInline> createState() => _SplitInlineState();
}

class _SplitInlineState extends State<SplitInline> {
  /// Percentuais digitados que ainda não somam 100% (não gravados).
  Map<String, int>? _draft;
  bool _saving = false;

  ShareGroup get g => widget.group;
  SharedExpense get e => widget.expense;

  @override
  void didUpdateWidget(SplitInline old) {
    super.didUpdateWidget(old);
    if (old.expense.id != e.id) _draft = null;
  }

  Future<void> _commit(String id, String text) async {
    final bp = parsePercentBp(text);
    if (bp == null) {
      showMessage(context, 'Percentual inválido (use 0 a 100)', error: true);
      setState(() {});
      return;
    }
    final ids = g.splitIds;
    final cur = _draft ?? splitOf(e);
    if ((cur[id] ?? 0) == bp) return;
    final next = rebalancePercentages(cur, ids, id, bp);
    if (_sum(next, ids) != fullBp) {
      setState(() => _draft = next);
      return;
    }
    setState(() {
      _draft = next;
      _saving = true;
    });
    final ok = await runAction(
      context,
      () => context.read<SharedController>().updateExpense(
        e,
        override: _clean(next),
      ),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) _draft = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final editable = g.myRole.canManage && !e.isDeleted && !_saving;
    final ids = splitPeople(g, e);
    final split = _draft ?? splitOf(e);
    final amounts = splitAmounts(e.total, split, ids);
    final sum = _sum(split, ids);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final tab = context.text.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w700,
    );
    return SingleChildScrollView(
      key: ValueKey('split-inline-${e.id}'),
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showGroup) ...[
            Text(g.name, style: subtle),
            const SizedBox(width: 6),
          ],
          for (final (i, id) in ids.indexed) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text('·', style: subtle),
              ),
            Tooltip(
              message: g.splitLabel(id),
              child: Text(
                _short(g.nameOf(id)),
                style: context.text.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            PercentField(
              key: ValueKey('split-pct-${e.id}-$id'),
              value: split[id] ?? 0,
              enabled: editable,
              onCommit: (t) => _commit(id, t),
            ),
            const SizedBox(width: 4),
            Text(
              Money(amounts[id] ?? 0).format(),
              key: ValueKey('split-amt-${e.id}-$id'),
              style: tab,
            ),
          ],
          if (_saving) ...[
            const SizedBox(width: 8),
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ] else if (sum != fullBp) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: sum < fullBp
                  ? 'Faltam ${bpLabel(fullBp - sum)} para 100%: '
                        'ainda não gravado'
                  : 'Passou ${bpLabel(sum - fullBp)} de 100%: '
                        'ainda não gravado',
              child: Icon(
                Icons.warning_amber,
                size: 16,
                color: context.fin.negative,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Campo pequeno de percentual: grava ao sair do campo ou com Enter.
class PercentField extends StatefulWidget {
  final int value;
  final bool enabled;
  final ValueChanged<String> onCommit;
  final double width;
  const PercentField({
    super.key,
    required this.value,
    required this.enabled,
    required this.onCommit,
    this.width = 52,
  });

  @override
  State<PercentField> createState() => _PercentFieldState();
}

class _PercentFieldState extends State<PercentField> {
  late final _ctl = TextEditingController(text: _pctText(widget.value));
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  /// Último texto enviado (Enter e depois sair do campo não gravam duas
  /// vezes).
  String? _sent;

  @override
  void didUpdateWidget(PercentField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _sent = null;
    if (!_focus.hasFocus && _ctl.text != _pctText(widget.value)) {
      _ctl.text = _pctText(widget.value);
      _sent = null;
    }
  }

  void _commit() {
    final t = _ctl.text.trim();
    if (t == _pctText(widget.value) || t == _sent) return;
    _sent = t;
    widget.onCommit(_ctl.text);
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = context.text.bodySmall?.copyWith(
      color: context.colors.primary,
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (!widget.enabled) {
      return Text('${_pctText(widget.value)}%', style: style);
    }
    return SizedBox(
      width: widget.width,
      child: TextField(
        controller: _ctl,
        focusNode: _focus,
        textAlign: TextAlign.right,
        style: style,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          isDense: true,
          suffixText: '%',
          suffixStyle: style,
          filled: true,
          fillColor: context.colors.primary.withValues(alpha: 0.06),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(
              color: context.colors.primary.withValues(alpha: 0.25),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(
              color: context.colors.primary.withValues(alpha: 0.25),
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 6,
          ),
        ),
        onTap: () => _ctl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _ctl.text.length,
        ),
        onSubmitted: (_) => _commit(),
      ),
    );
  }
}

/// Quadro com o total de cada pessoa do grupo num conjunto de despesas
/// (ex.: compras do cartão do grupo no mês): percentual editável e valor
/// ao lado. Mudar o % aplica a mesma divisão a todas as despesas.
class SplitSummary extends StatefulWidget {
  final ShareGroup group;
  final List<SharedExpense> expenses;

  /// "Compras do CARTÃO CASA em dezembro" etc.
  final String title;

  /// Começa recolhido (só nome, período e total); toca para abrir as
  /// pessoas, os percentuais e os valores.
  final bool collapsible;

  /// Aberto ou fechado controlado por quem usa (lembrar a escolha); nulo =
  /// estado próprio, começando aberto.
  final bool? open;
  final ValueChanged<bool>? onOpenChanged;
  const SplitSummary({
    super.key,
    required this.group,
    required this.expenses,
    required this.title,
    this.collapsible = false,
    this.open,
    this.onOpenChanged,
  });

  @override
  State<SplitSummary> createState() => _SplitSummaryState();
}

class _SplitSummaryState extends State<SplitSummary> {
  Map<String, int>? _draft;
  bool _saving = false;
  bool _open = true;

  ShareGroup get g => widget.group;

  List<SharedExpense> get _live =>
      widget.expenses.where((e) => !e.isDeleted).toList();

  /// Quanto cabe a cada pessoa somando as despesas.
  Map<String, int> _owed(List<SharedExpense> list) {
    final out = <String, int>{};
    for (final e in list) {
      for (final a in e.allocations) {
        out[a.userId] = (out[a.userId] ?? 0) + a.amount;
      }
    }
    return out;
  }

  /// Percentual de cada um sobre o total (ponderado pelos valores).
  Map<String, int> _weighted(
    Map<String, int> owed,
    int total,
    List<String> ids,
  ) {
    if (total == 0) return {};
    final raw = {for (final id in ids) id: (owed[id] ?? 0) * fullBp / total};
    final out = {for (final id in ids) id: raw[id]!.floor()};
    var left = fullBp - _sum(out, ids);
    final byRest = [...ids]
      ..sort((a, b) => (raw[b]! - out[b]!).compareTo(raw[a]! - out[a]!));
    for (final id in byRest) {
      if (left <= 0) break;
      if ((owed[id] ?? 0) == 0) continue;
      out[id] = out[id]! + 1;
      left--;
    }
    return out;
  }

  Future<void> _commit(
    String id,
    String text,
    Map<String, int> current,
    List<SharedExpense> list,
  ) async {
    final bp = parsePercentBp(text);
    if (bp == null) {
      showMessage(context, 'Percentual inválido (use 0 a 100)', error: true);
      setState(() {});
      return;
    }
    if ((current[id] ?? 0) == bp) return;
    final ids = g.splitIds;
    final next = rebalancePercentages(current, ids, id, bp);
    if (_sum(next, ids) != fullBp) {
      setState(() => _draft = next);
      return;
    }
    final paid = list.where((e) => e.payments.isNotEmpty).length;
    final label = [
      for (final i in ids)
        if ((next[i] ?? 0) > 0) '${_short(g.nameOf(i))} ${bpLabel(next[i]!)}',
    ].join(' / ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aplicar a todas?'),
        content: Text(
          'A divisão $label vale para '
          '${list.length == 1 ? 'a despesa' : 'as ${list.length} despesas'} '
          'deste quadro.'
          '${paid > 0 ? ' $paid já têm pagamento: os pagamentos continuam '
                    'registrados e o saldo é recalculado.' : ''}'
          ' Para mudar só uma, use o % na linha dela.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const ValueKey('split-summary-apply'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      setState(() => _draft = null);
      return;
    }
    setState(() {
      _draft = next;
      _saving = true;
    });
    final done = await runAction(
      context,
      () => context.read<SharedController>().setSplitMany(list, _clean(next)),
      success: 'Divisão aplicada',
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (done) _draft = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = _live;
    final ids = <String>{
      ...g.splitIds,
      for (final e in list)
        for (final a in e.allocations)
          if (a.amount > 0) a.userId,
    }.toList();
    final total = list.fold(0, (a, e) => a + e.total);
    final owed = _owed(list);
    final weighted = _weighted(owed, total, ids);
    final split = _draft ?? weighted;
    // Com rascunho, mostra o valor que cada um passaria a ter.
    final amounts = _draft == null ? owed : <String, int>{};
    if (_draft != null) {
      for (final e in list) {
        splitAmounts(
          e.total,
          _draft!,
          ids,
        ).forEach((k, v) => amounts[k] = (amounts[k] ?? 0) + v);
      }
    }
    final mixed = list.any((e) {
      final s = splitOf(e);
      return ids.any((id) => (s[id] ?? 0) != (split[id] ?? 0));
    });
    final editable = g.myRole.canManage && !_saving && list.isNotEmpty;
    final sum = _sum(split, ids);
    final tab = context.text.titleSmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w700,
    );
    // Rascunho que não fecha 100% fica sempre à vista.
    final open =
        !widget.collapsible || (widget.open ?? _open) || _draft != null;
    final headerRow = Row(
      children: [
        if (widget.collapsible) ...[
          AnimatedRotation(
            turns: open ? 0 : -0.25,
            duration: const Duration(milliseconds: 150),
            child: Icon(
              Icons.expand_more,
              size: 20,
              color: context.colors.primary,
            ),
          ),
          const SizedBox(width: 4),
        ],
        Icon(Icons.groups_outlined, size: 18, color: context.colors.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '${widget.title} · ${g.name}',
            style: context.text.titleSmall,
          ),
        ),
        if (widget.collapsible && !open && !isPhone(context))
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(
              '${ids.length} ${ids.length == 1 ? 'pessoa' : 'pessoas'}',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ),
        Text(Money(total).format(), style: tab),
      ],
    );
    final header = !widget.collapsible
        ? headerRow
        : Semantics(
            button: true,
            expanded: open,
            label: open
                ? 'Recolher divisão de ${g.name}'
                : 'Abrir divisão de ${g.name}',
            child: Tooltip(
              message: open ? 'Recolher divisão' : 'Ver divisão por pessoa',
              child: InkWell(
                key: ValueKey('split-summary-toggle-${g.id}'),
                borderRadius: BorderRadius.circular(6),
                onTap: () {
                  setState(() => _open = !open);
                  widget.onOpenChanged?.call(!open);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: ExcludeSemantics(child: headerRow),
                ),
              ),
            ),
          );
    return Card(
      key: ValueKey('split-summary-${g.id}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            if (open) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 18,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final id in ids)
                    Row(
                      key: ValueKey('split-summary-${g.id}-$id'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          g.splitLabel(id),
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 6),
                        PercentField(
                          key: ValueKey('split-summary-pct-${g.id}-$id'),
                          value: split[id] ?? 0,
                          enabled: editable,
                          width: 64,
                          onCommit: (t) => _commit(id, t, split, list),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          Money(amounts[id] ?? 0).format(),
                          key: ValueKey('split-summary-amt-${g.id}-$id'),
                          style: tab,
                        ),
                      ],
                    ),
                  if (_saving)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              if (sum != fullBp && list.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  sum < fullBp
                      ? 'Faltam ${bpLabel(fullBp - sum)} para 100%.'
                      : 'Passou ${bpLabel(sum - fullBp)} de 100%.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.fin.negative,
                  ),
                ),
              ] else if (editable) ...[
                const SizedBox(height: 6),
                Text(
                  mixed
                      ? 'As despesas têm divisões diferentes: o % acima é a média '
                            'pelo valor. Mudar aqui aplica o mesmo % a todas; '
                            'para uma só, ajuste o % na linha dela.'
                      : 'Mudar o % aqui aplica a todas as despesas deste '
                            'quadro; para uma só, ajuste o % na linha dela.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// Um [SplitSummary] para cada grupo presente em [expenses].
class SplitSummaries extends StatelessWidget {
  final List<SharedExpense> expenses;
  final String title;
  final bool collapsible;

  /// Grupos que o usuário deixou fechados (os demais ficam abertos).
  final Set<String> closed;
  final void Function(String groupId, bool open)? onOpenChanged;
  const SplitSummaries({
    super.key,
    required this.expenses,
    required this.title,
    this.collapsible = false,
    this.closed = const {},
    this.onOpenChanged,
  });

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final byGroup = <String, List<SharedExpense>>{};
    for (final e in expenses) {
      if (e.isDeleted) continue;
      (byGroup[e.groupId] ??= []).add(e);
    }
    final groups = [for (final id in byGroup.keys) ?sc.group(id)];
    if (groups.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, g) in groups.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          SplitSummary(
            group: g,
            expenses: byGroup[g.id]!,
            title: title,
            collapsible: collapsible,
            open: collapsible ? !closed.contains(g.id) : null,
            onOpenChanged: onOpenChanged == null
                ? null
                : (o) => onOpenChanged!(g.id, o),
          ),
        ],
      ],
    );
  }
}

/// [SplitInline] de uma despesa compartilhada, achando o grupo dela.
class ExpenseSplitInline extends StatelessWidget {
  final SharedExpense expense;
  const ExpenseSplitInline({super.key, required this.expense});

  @override
  Widget build(BuildContext context) {
    final sc = watchShared(context);
    final g = sc?.group(expense.groupId);
    if (g == null) {
      return Text(
        '—',
        style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
      );
    }
    return SplitInline(group: g, expense: expense);
  }
}

/// Percentuais digitados nas colunas por pessoa que ainda não somam 100%
/// (por despesa). Compartilhado entre as células da mesma linha.
final splitDrafts = ValueNotifier<Map<String, Map<String, int>>>({});

/// Célula de uma pessoa do grupo (coluna própria na grade da fatura): % da
/// pessoa (editável) e o valor ao lado.
class PersonSplitCell extends StatelessWidget {
  final ShareGroup group;
  final SharedExpense expense;
  final String userId;
  const PersonSplitCell({
    super.key,
    required this.group,
    required this.expense,
    required this.userId,
  });

  Future<void> _commit(BuildContext context, String text) async {
    final e = expense;
    final bp = parsePercentBp(text);
    if (bp == null) {
      showMessage(context, 'Percentual inválido (use 0 a 100)', error: true);
      return;
    }
    final ids = group.splitIds;
    final drafts = splitDrafts.value;
    final cur = drafts[e.id] ?? splitOf(e);
    if ((cur[userId] ?? 0) == bp) return;
    final next = rebalancePercentages(cur, ids, userId, bp);
    splitDrafts.value = {...drafts, e.id: next};
    if (_sum(next, ids) != fullBp) return;
    final sc = context.read<SharedController>();
    final ok = await runAction(
      context,
      () => sc.updateExpense(e, override: _clean(next)),
    );
    if (ok) splitDrafts.value = {...splitDrafts.value}..remove(e.id);
  }

  @override
  Widget build(BuildContext context) {
    final e = expense;
    return ValueListenableBuilder(
      valueListenable: splitDrafts,
      builder: (context, drafts, _) {
        final draft = drafts[e.id];
        final ids = splitPeople(group, e);
        final split = draft ?? splitOf(e);
        final amount = splitAmounts(e.total, split, ids)[userId] ?? 0;
        final open = draft != null && _sum(draft, ids) != fullBp;
        final editable = group.myRole.canManage && !e.isDeleted;
        final tab = context.text.bodySmall?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
          fontWeight: FontWeight.w700,
          color: open ? context.fin.negative : null,
        );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Tooltip(
            message: open
                ? 'A divisão soma ${bpLabel(_sum(draft, ids))}: ajuste outra '
                      'pessoa para fechar 100%'
                : '${group.splitLabel(userId)} · ${group.name}',
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                PercentField(
                  key: ValueKey('person-pct-${e.id}-$userId'),
                  value: split[userId] ?? 0,
                  enabled: editable,
                  onCommit: (t) => _commit(context, t),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    Money(amount).format(),
                    key: ValueKey('person-amt-${e.id}-$userId'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tab,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Soma do rascunho de [e] quando ela não fecha 100% (a linha fica em
/// vermelho até ajustar); nulo quando está tudo certo.
int? splitImbalance(
  Map<String, Map<String, int>> drafts,
  ShareGroup g,
  SharedExpense e,
) {
  final d = drafts[e.id];
  if (d == null) return null;
  final sum = _sum(d, splitPeople(g, e));
  return sum == fullBp ? null : sum;
}

/// "Soma 125% · sobram 25%" / "Soma 90% · faltam 10%".
String imbalanceLabel(int sum) => sum > fullBp
    ? 'Soma ${bpLabel(sum)} · sobram ${bpLabel(sum - fullBp)}'
    : 'Soma ${bpLabel(sum)} · faltam ${bpLabel(fullBp - sum)}';

/// Correções rápidas de uma divisão que não fecha 100%: pôr a diferença
/// numa pessoa, dividir igualmente ou desfazer o que foi digitado.
Future<void> fixSplitMenu(
  BuildContext anchor,
  ShareGroup g,
  SharedExpense e,
) async {
  final draft = splitDrafts.value[e.id];
  if (draft == null) return;
  final ids = g.splitIds;
  final diff = _sum(draft, ids) - fullBp;
  final box = anchor.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(anchor).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return;
  final pos = RelativeRect.fromRect(
    box.localToGlobal(Offset.zero, ancestor: overlay) & box.size,
    Offset.zero & overlay.size,
  );
  // Quem foi alterado fica com o que foi digitado; o resto se divide
  // entre os demais na proporção que já tinham.
  final saved = splitOf(e);
  Map<String, int>? keep(String id) {
    final v = draft[id] ?? 0;
    if (v > fullBp) return null;
    final others = [
      for (final o in ids)
        if (o != id) o,
    ];
    if (others.isEmpty) return null;
    final base = {for (final o in others) o: draft[o] ?? 0};
    final weight = base.values.fold(0, (a, b) => a + b);
    final rest = fullBp - v;
    final out = <String, int>{id: v};
    var left = rest;
    for (final (i, o) in others.indexed) {
      final share = i == others.length - 1
          ? left
          : weight == 0
          ? rest ~/ others.length
          : rest * base[o]! ~/ weight;
      out[o] = share;
      left -= share;
    }
    return out;
  }

  final options = <(String, Map<String, int>?)>[
    for (final id in ids)
      if ((draft[id] ?? 0) != (saved[id] ?? 0))
        if (keep(id) case final k?)
          (
            'Manter ${_short(g.nameOf(id))} em ${bpLabel(draft[id] ?? 0)} e '
                'dividir o resto entre os outros',
            k,
          ),
    for (final id in ids)
      if ((draft[id] ?? 0) - diff case final v when v >= 0 && v <= fullBp)
        (
          'Ajustar ${_short(g.nameOf(id))} para ${bpLabel(v)}',
          {...draft, id: v},
        ),
    ('Dividir igualmente', ShareMath.equal(ids)),
    ('Desfazer o que digitei', null),
  ];
  final picked = await showMenu<int>(
    context: anchor,
    position: pos,
    items: [
      for (final (i, (label, _)) in options.indexed)
        PopupMenuItem(
          key: ValueKey('split-fix-$i'),
          value: i,
          child: Text(label),
        ),
    ],
  );
  if (picked == null || !anchor.mounted) return;
  final next = options[picked].$2;
  if (next == null) {
    splitDrafts.value = {...splitDrafts.value}..remove(e.id);
    return;
  }
  splitDrafts.value = {...splitDrafts.value, e.id: next};
  final ok = await runAction(
    anchor,
    () => anchor.read<SharedController>().updateExpense(
      e,
      override: _clean(next),
    ),
    success: 'Divisão ajustada',
  );
  if (ok) splitDrafts.value = {...splitDrafts.value}..remove(e.id);
}
