import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';

import '../../../domain/models/entities.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'split_inline.dart' show SplitSummary;

/// Valor devolvido por [pickCardDialog] para "sem cartão".
const noCard = '';

/// Escolhe um dos meus cartões ativos. Devolve o id, [noCard] (quando
/// [allowNone]) ou null se cancelar.
Future<String?> pickCardDialog(
  BuildContext context, {
  required String title,
  String? message,
  String? current,
  String? suggested,
  bool allowNone = false,
  Set<String> exclude = const {},
}) {
  final cards = context
      .read<FinanceController>()
      .activeCards
      .where((c) => !exclude.contains(c.id))
      .toList();
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        if (message != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(message, style: ctx.text.bodySmall),
          ),
        for (final c in [
          ...cards.where((c) => c.id == suggested),
          ...cards.where((c) => c.id != suggested),
        ])
          SimpleDialogOption(
            key: ValueKey('pick-card-${c.id}'),
            onPressed: () => Navigator.pop(ctx, c.id),
            child: Row(
              children: [
                Icon(Icons.credit_card, size: 20, color: Color(c.color)),
                const SizedBox(width: 12),
                Expanded(child: Text(c.name)),
                if (c.id == current)
                  const Icon(Icons.check, size: 18)
                else if (c.id == suggested)
                  Text('cartão do grupo', style: ctx.text.bodySmall),
              ],
            ),
          ),
        if (cards.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 8, 24, 8),
            child: Text('Cadastre um cartão em Contas e cartões.'),
          ),
        if (allowNone && current != null)
          SimpleDialogOption(
            key: const ValueKey('pick-card-none'),
            onPressed: () => Navigator.pop(ctx, noCard),
            child: const Row(
              children: [
                Icon(Icons.link_off, size: 20),
                SizedBox(width: 12),
                Text('Sem cartão'),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Vincula um cartão à despesa compartilhada [e] (lançamento de origem vai
/// para a fatura do cartão).
Future<void> linkCardToExpense(
  BuildContext context,
  ShareGroup g,
  SharedExpense e,
) async {
  final sc = context.read<SharedController>();
  final current = sc.paidWith(e)?.cardId;
  final recurring = e.recurrenceId != null;
  final id = await pickCardDialog(
    context,
    title: 'Vincular cartão',
    message: recurring
        ? 'A recorrência passa para o cartão daqui em diante: cada cobrança '
              'entra na fatura do mês.'
        : 'A despesa sai da conta e entra na fatura do cartão (no mês em '
              'que a fatura é paga). Continua um único lançamento.',
    current: current,
    suggested: sc.groupCard(g.id)?.id,
  );
  if (id == null || id == noCard || id == current || !context.mounted) return;
  final card = context.read<FinanceController>().data.cardById[id];
  await runAction(
    context,
    () => sc.linkCard(e, id),
    success: 'Despesa vinculada ao ${card?.name ?? 'cartão'}',
  );
}

/// Seção "Cartões do grupo" na tela do grupo: os cartões usados nas compras
/// do grupo (ex.: "Cartão casa" dos dois). São meus, não aparecem para os
/// outros.
class GroupCardSection extends StatelessWidget {
  final ShareGroup group;
  const GroupCardSection({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final fc = context.watch<FinanceController>();
    final cards = sc.groupCards(group.id);
    final free = fc.activeCards.where((c) => !cards.contains(c)).toList();
    return SectionCard(
      title: cards.length > 1 ? 'Cartões do grupo' : 'Cartão do grupo',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cards.isEmpty)
            ListTile(
              key: const ValueKey('group-card'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.add_card_outlined),
              title: const Text('Nenhum cartão vinculado'),
              subtitle: const Text(
                'Vincule o cartão das compras do grupo (ex.: cartão casa)',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _add(context, sc, cards),
            )
          else
            for (final c in cards)
              ListTile(
                key: ValueKey('group-card-${c.id}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.credit_card, color: Color(c.color)),
                title: Text(c.name),
                subtitle: Text(
                  'Todas as compras deste cartão entram no grupo (faturas '
                  'pagas desde ${_since(fc, c)})',
                ),
                trailing: IconButton(
                  key: ValueKey('group-card-remove-${c.id}'),
                  tooltip: 'Tirar do grupo',
                  icon: const Icon(Icons.link_off),
                  onPressed: () => runAction(
                    context,
                    () => sc.linkGroupCard(group.id, c.id, false),
                    success: '${c.name} saiu do grupo',
                  ),
                ),
              ),
          if (cards.isNotEmpty && free.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('group-card-add'),
                icon: const Icon(Icons.add_card_outlined, size: 18),
                label: const Text('Adicionar outro cartão'),
                onPressed: () => _add(context, sc, cards),
              ),
            ),
          if (cards.isNotEmpty) ...[
            _CardMonthSplit(group: group, cards: cards),
            const SizedBox(height: 8),
          ],
          Text(
            'Cada compra dos cartões do grupo vira uma despesa do grupo com a '
            'divisão da categoria. Dá para ter mais de um cartão (ex.: o '
            'cartão casa de cada um). O % de cada pessoa aparece com o valor '
            'ao lado e pode ser ajustado direto aqui (vale para as compras do '
            'mês) ou em cada compra, na fatura e no detalhe do cartão (coluna '
            'Divisão). Para tirar uma compra do grupo, exclua a despesa '
            'compartilhada: ela não volta. Só você vê este vínculo; a compra '
            'entra uma única vez na sua fatura e os outros veem só a parte '
            'deles. Também dá para vincular pelo cadastro do cartão.',
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }

  String _since(FinanceController fc, CreditCard c) {
    final d = fc.sharedGroupCardSinceOf(group.id, c.id) ?? DateTime.now();
    return DateFormat('MMMM/yyyy', 'pt_BR').format(d);
  }

  Future<void> _add(
    BuildContext context,
    SharedController sc,
    List<CreditCard> current,
  ) async {
    final id = await pickCardDialog(
      context,
      title: current.isEmpty
          ? 'Cartão do grupo ${group.name}'
          : 'Adicionar cartão ao grupo ${group.name}',
      message: current.isEmpty
          ? null
          : 'Os cartões que já estão no grupo continuam.',
      exclude: {for (final c in current) c.id},
    );
    if (id == null || id == noCard || !context.mounted) return;
    await runAction(
      context,
      () => sc.linkGroupCard(group.id, id, true),
      success: 'Cartão vinculado',
    );
  }
}

/// Compras do cartão do grupo num mês: % e valor de cada pessoa, com o %
/// editável (aplica a todas as compras do mês).
class _CardMonthSplit extends StatefulWidget {
  final ShareGroup group;
  final List<CreditCard> cards;
  const _CardMonthSplit({required this.group, required this.cards});

  @override
  State<_CardMonthSplit> createState() => _CardMonthSplitState();
}

class _CardMonthSplitState extends State<_CardMonthSplit> {
  YearMonth month = YearMonth.now();

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final ids = {for (final c in widget.cards) c.id};
    final label = widget.cards.length == 1
        ? widget.cards.first.name
        : 'Cartões do grupo';
    final list = [
      for (final e in widget.group.expenses)
        if (!e.isDeleted &&
            e.month == month &&
            ids.contains(sc.paidWith(e)?.cardId))
          e,
    ];
    return Column(
      key: const ValueKey('group-card-split'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: MonthSwitcher(
            month: month,
            onChanged: (m) => setState(() => month = m),
          ),
        ),
        const SizedBox(height: 4),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Nenhuma compra ${widget.cards.length == 1 ? 'do $label' : 'dos cartões'} no grupo neste mês.',
              style: context.text.bodySmall,
            ),
          )
        else
          SplitSummary(
            group: widget.group,
            expenses: list,
            title:
                '$label · ${list.length} '
                '${list.length == 1 ? 'compra' : 'compras'}',
          ),
      ],
    );
  }
}
