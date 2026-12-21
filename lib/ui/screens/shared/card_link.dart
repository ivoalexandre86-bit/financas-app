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
import '../cards/card_whatsapp_categories.dart'
    show editCardWhatsCategory, whatsSplitLabel, maxWhatsCategories;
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
/// do grupo (ex.: "Cartão casa" dos dois). Todos os participantes veem os
/// cartões e as compras deles; só quem vinculou um cartão o tira do grupo.
class GroupCardSection extends StatelessWidget {
  final ShareGroup group;
  const GroupCardSection({super.key, required this.group});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final fc = context.watch<FinanceController>();
    final manage = group.myRole.canManage;
    // Meus cartões (no meu orçamento) e os dos outros (vindos do servidor).
    final cards = manage ? sc.groupCards(group.id) : const <CreditCard>[];
    final others = [
      for (final c in group.cards)
        if (c.ownerId != sc.me) c,
    ];
    final free = fc.activeCards.where((c) => !cards.contains(c)).toList();
    final count = cards.length + others.length;
    return SectionCard(
      title: count > 1 ? 'Cartões do grupo' : 'Cartão do grupo',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cards.isEmpty && others.isEmpty && !manage)
            const ListTile(
              key: ValueKey('group-card'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.credit_card_off_outlined),
              title: Text('Nenhum cartão no grupo'),
            )
          else if (cards.isEmpty && manage)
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
            for (final c in cards) ...[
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
              _CardLinkedCategories(card: c),
            ],
          for (final c in others)
            ListTile(
              key: ValueKey('group-card-shared-${c.id}'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.credit_card,
                color: c.color == null ? null : Color(c.color!),
              ),
              title: Text(c.name),
              subtitle: Text(
                'Cartão de ${c.ownerName.isEmpty ? group.nameOf(c.ownerId) : c.ownerName}'
                ' · compras no grupo${c.since == null ? '' : ' (faturas pagas desde ${DateFormat('MMMM/yyyy', 'pt_BR').format(c.since!)})'}',
              ),
            ),
          if (manage && cards.isNotEmpty && free.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('group-card-add'),
                icon: const Icon(Icons.add_card_outlined, size: 18),
                label: const Text('Adicionar outro cartão'),
                onPressed: () => _add(context, sc, cards),
              ),
            ),
          if (count > 0) ...[
            _CardMonthSplit(
              group: group,
              mine: cards,
              shared: {for (final c in group.cards) c.id},
              label: count == 1
                  ? (cards.firstOrNull?.name ?? others.first.name)
                  : null,
            ),
            const SizedBox(height: 8),
          ],
          Text(
            manage
                ? 'Cada compra dos cartões do grupo vira uma despesa do grupo '
                      'com a divisão da categoria. Dá para ter mais de um cartão '
                      '(ex.: o cartão casa de cada um). Todos do grupo veem os '
                      'cartões e as compras; cada um vê a parte que lhe cabe. O % '
                      'de cada pessoa aparece com o valor ao lado e pode ser '
                      'ajustado direto aqui (vale para as compras do mês) ou em '
                      'cada compra, na fatura e no detalhe do cartão (coluna '
                      'Divisão). Para tirar uma compra do grupo, exclua a despesa '
                      'compartilhada: ela não volta. A compra entra uma única vez '
                      'na fatura de quem tem o cartão. Também dá para vincular '
                      'pelo cadastro do cartão. Vinculando categorias a um cartão, '
                      'só elas aparecem como opção ao lançar nele (no app e no '
                      'WhatsApp), cada uma já com a divisão configurada.'
                : 'Os cartões usados nas compras do grupo. Cada compra vira uma '
                      'despesa do grupo, e a sua parte aparece no seu orçamento.',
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

/// Categorias vinculadas a um cartão do grupo, cada uma com a sua divisão.
/// Só essas aparecem como opção ao lançar neste cartão (no app e no
/// WhatsApp), já com o respectivo split. Edita a mesma configuração do
/// cadastro do cartão.
class _CardLinkedCategories extends StatelessWidget {
  final CreditCard card;
  const _CardLinkedCategories({required this.card});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final fc = context.watch<FinanceController>();
    final list = card.whatsappCategories;
    final full = list.length >= maxWhatsCategories;
    return Padding(
      padding: const EdgeInsets.only(left: 36, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (list.isEmpty)
            Text(
              'Nenhuma categoria vinculada: hoje todas valem neste cartão. '
              'Vincule categoria/subcategoria e a divisão de cada uma.',
              style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
            ),
          for (final (i, c) in list.indexed)
            Padding(
              key: ValueKey('group-card-cat-${card.id}-${c.categoryId}'),
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(
                    c.isShared ? Icons.call_split : Icons.person_outline,
                    size: 16,
                    color: context.colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fc.engine.categoryLabel(c.categoryId),
                          style: context.text.bodyMedium,
                        ),
                        Text(
                          whatsSplitLabel(c, sc),
                          style: context.text.bodySmall?.copyWith(
                            color: context.fin.subtle,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: ValueKey('group-card-cat-edit-${card.id}-${c.categoryId}'),
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    onPressed: () =>
                        editCardWhatsCategory(context, card, index: i),
                  ),
                  IconButton(
                    key: ValueKey('group-card-cat-del-${card.id}-${c.categoryId}'),
                    tooltip: 'Tirar',
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () => runAction(
                      context,
                      () => fc.saveCard(
                        card.copyWith(
                          whatsappCategories: [...list]..removeAt(i),
                        ),
                      ),
                      success: 'Categoria retirada',
                    ),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('group-card-cat-add-${card.id}'),
              icon: const Icon(Icons.add, size: 16),
              label: Text(
                list.isEmpty
                    ? 'Vincular categoria a este cartão'
                    : 'Adicionar categoria',
              ),
              onPressed: full
                  ? null
                  : () => editCardWhatsCategory(context, card),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compras do cartão do grupo num mês: % e valor de cada pessoa, com o %
/// editável (aplica a todas as compras do mês).
class _CardMonthSplit extends StatefulWidget {
  final ShareGroup group;

  /// Meus cartões do grupo (compras achadas pelo meu orçamento).
  final List<CreditCard> mine;

  /// Cartões do grupo no servidor (compras de qualquer participante).
  final Set<String> shared;

  /// Nome do cartão, quando é um só.
  final String? label;
  const _CardMonthSplit({
    required this.group,
    required this.mine,
    required this.shared,
    this.label,
  });

  @override
  State<_CardMonthSplit> createState() => _CardMonthSplitState();
}

class _CardMonthSplitState extends State<_CardMonthSplit> {
  YearMonth month = YearMonth.now();

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final ids = {for (final c in widget.mine) c.id};
    final single = widget.label != null;
    final label = widget.label ?? 'Cartões do grupo';
    final list = [
      for (final e in widget.group.expenses)
        if (!e.isDeleted &&
            e.month == month &&
            (widget.shared.contains(e.groupCardId) ||
                ids.contains(sc.paidWith(e)?.cardId)))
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
              'Nenhuma compra ${single ? 'do $label' : 'dos cartões'} no grupo neste mês.',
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
