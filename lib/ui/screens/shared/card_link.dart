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
}) {
  final cards = context.read<FinanceController>().activeCards;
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

/// Seção "Cartão do grupo" na tela do grupo: o cartão usado nas compras
/// do grupo (ex.: "Cartão casa"). É meu, não aparece para os outros.
class GroupCardSection extends StatelessWidget {
  final ShareGroup group;
  const GroupCardSection({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final card = sc.groupCard(group.id);
    return SectionCard(
      title: 'Cartão do grupo',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            key: const ValueKey('group-card'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              card == null ? Icons.add_card_outlined : Icons.credit_card,
              color: card == null ? null : Color(card.color),
            ),
            title: Text(card?.name ?? 'Nenhum cartão vinculado'),
            subtitle: Text(
              card == null
                  ? 'Vincule o cartão das compras do grupo (ex.: cartão casa)'
                  : 'Todas as compras deste cartão entram no grupo '
                        '(faturas pagas desde ${_since(context)})',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pick(context, sc, card),
          ),
          if (card != null) ...[
            _CardMonthSplit(group: group, card: card),
            const SizedBox(height: 8),
          ],
          Text(
            'Cada compra do cartão vira uma despesa do grupo com a divisão '
            'da categoria. O % de cada pessoa aparece com o valor ao lado e '
            'pode ser ajustado direto aqui (vale para as compras do mês) ou '
            'em cada compra, na fatura e no detalhe do cartão (coluna '
            'Divisão). Para tirar uma compra do grupo, exclua a despesa '
            'compartilhada: ela não volta. Só você vê este vínculo; a compra '
            'entra uma única vez na sua fatura e os outros veem só a parte '
            'deles.',
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }

  String _since(BuildContext context) {
    final iso = context
        .read<FinanceController>()
        .data
        .settings
        .sharedGroupCardSince[group.id];
    final d = iso == null ? DateTime.now() : Dates.fromIso(iso);
    return DateFormat('MMMM/yyyy', 'pt_BR').format(d);
  }

  Future<void> _pick(
    BuildContext context,
    SharedController sc,
    CreditCard? card,
  ) async {
    final id = await pickCardDialog(
      context,
      title: 'Cartão do grupo ${group.name}',
      current: card?.id,
      allowNone: true,
    );
    if (id == null || !context.mounted) return;
    await runAction(
      context,
      () => sc.setGroupCard(group.id, id == noCard ? null : id),
      success: id == noCard ? 'Cartão desvinculado' : 'Cartão vinculado',
    );
  }
}

/// Compras do cartão do grupo num mês: % e valor de cada pessoa, com o %
/// editável (aplica a todas as compras do mês).
class _CardMonthSplit extends StatefulWidget {
  final ShareGroup group;
  final CreditCard card;
  const _CardMonthSplit({required this.group, required this.card});

  @override
  State<_CardMonthSplit> createState() => _CardMonthSplitState();
}

class _CardMonthSplitState extends State<_CardMonthSplit> {
  YearMonth month = YearMonth.now();

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final list = [
      for (final e in widget.group.expenses)
        if (!e.isDeleted &&
            e.month == month &&
            sc.paidWith(e)?.cardId == widget.card.id)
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
              'Nenhuma compra do ${widget.card.name} no grupo neste mês.',
              style: context.text.bodySmall,
            ),
          )
        else
          SplitSummary(
            group: widget.group,
            expenses: list,
            title:
                '${widget.card.name} · ${list.length} '
                '${list.length == 1 ? 'compra' : 'compras'}',
          ),
      ],
    );
  }
}
