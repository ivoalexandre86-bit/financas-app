import 'package:flutter/material.dart';

import '../../../core/dates.dart';
import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/shared.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import 'share_dialog.dart';
import 'shared_expense_screen.dart' show adjustSharedSplit;
import 'split_inline.dart';
import 'shared_widgets.dart';

/// Despesa compartilhada (e o grupo) de uma compra da fatura, se houver.
(ShareGroup, SharedExpense)? sharedOfPurchase(
  SharedController? sc,
  FinTransaction tx,
) {
  if (sc == null || !sc.available || !sc.loaded) return null;
  final e = sc.expenseForTx(tx);
  final g = sc.group(e?.groupId);
  if (e == null || g == null || e.isDeleted) return null;
  return (g, e);
}

/// Divisão PREVISTA de uma compra de cartão vinculado a grupo que ainda não
/// virou despesa compartilhada (ex.: parcela/recorrência prevista na fatura
/// futura, ou compra cuja fatura ainda não foi paga). Projeta pela divisão da
/// categoria do grupo, do mesmo jeito que a sincronização real faz quando a
/// compra entra no grupo. Null quando não dá para prever com segurança: compra
/// que não é de cartão, cartão sem grupo meu, categoria do grupo inexistente,
/// ou percentuais que não somam 100%.
(ShareGroup, List<ShareAllocation>)? plannedSplitOfPurchase(
  SharedController? sc,
  FinTransaction tx,
) {
  if (sc == null || !sc.available || !sc.loaded) return null;
  if (tx.type != TransactionType.expense || tx.cardId == null) return null;
  if (SharedBudgetSync.isDerived(tx.id)) return null;
  final linked = sc.finance.sharedGroupsOfCard(tx.cardId);
  ShareGroup? group;
  for (final g in sc.managedGroups) {
    if (linked.contains(g.id)) {
      group = g;
      break;
    }
  }
  if (group == null) return null;
  final cat = sc.suggestCategory(group, tx.categoryId);
  if (cat == null || cat.archived) return null;
  if (ShareMath.checkPercentages(cat.percentages, group.splitIds) != null) {
    return null;
  }
  return (
    group,
    ShareMath.allocate(tx.amount.cents, cat.percentages, order: group.splitIds),
  );
}

/// A fatura mostra a coluna "Divisão": há grupo compartilhado que eu
/// gerencio.
bool showsInvoiceSplit(SharedController? sc) =>
    sc != null && sc.available && sc.loaded && sc.managedGroups.isNotEmpty;

/// Há despesas compartilhadas lançadas por mim (coluna "Divisão" nas
/// grades de lançamentos).
bool hasOwnSharedExpenses(SharedController? sc) =>
    sc != null &&
    sc.available &&
    sc.loaded &&
    sc.state.allExpenses.any((e) => !e.isDeleted && e.ownerId == sc.me);

/// Pode compartilhar esta compra agora (despesa já gravada).
bool canSharePurchase(SharedController? sc, FinTransaction tx) =>
    showsInvoiceSplit(sc) &&
    tx.type == TransactionType.expense &&
    !tx.isVirtual &&
    !SharedBudgetSync.isDerived(tx.id) &&
    sharedOfPurchase(sc, tx) == null;

/// Aviso ao pular uma cobrança compartilhada: em que mês ela está no grupo.
/// O grupo usa o mês do vencimento; a fatura costuma ter o nome do mês do
/// fechamento, e a mesma cobrança parece ser "do mês seguinte" no grupo.
String skipSharedNote(ShareGroup g, SharedExpense e) {
  final where =
      'No grupo ${g.name} esta mesma cobrança aparece em '
      '${e.month.longLabel} (vence em ${Dates.format(e.cashDate)})';
  return e.payments.isEmpty
      ? '$where e sai de lá também, com a parte de cada pessoa.'
      : '$where e continua lá, porque já tem pagamento registrado.';
}

/// "Casa 60/40": grupo e percentuais de cada pessoa.
String splitLabel(ShareGroup g, SharedExpense e) {
  final pcts = [
    for (final a in e.allocations)
      if (a.bp > 0) bpLabel(a.bp).replaceAll('%', ''),
  ];
  return '${g.name} ${pcts.join('/')}';
}

String splitTooltip(ShareGroup g, SharedExpense e) => [
  for (final a in e.allocations)
    if (a.bp > 0) '${g.nameOf(a.userId)}: ${bpLabel(a.bp)}',
].join('\n');

/// Célula "Divisão" da grade da fatura: mostra a divisão da compra e abre
/// o ajuste dos percentuais; compra fora do grupo ganha "Compartilhar".
class InvoiceSplitCell extends StatelessWidget {
  final FinTransaction tx;

  /// Mostra "Compartilhar" nas compras fora do grupo (fatura).
  final bool offerShare;

  /// Só o grupo e os % ("Casa 30/30/40"); tocar abre o ajuste. Usado na
  /// fatura, que tem uma coluna para cada pessoa.
  final bool groupOnly;
  const InvoiceSplitCell({
    super.key,
    required this.tx,
    this.offerShare = true,
    this.groupOnly = false,
  });

  Widget _groupLabel(BuildContext context, ShareGroup g, SharedExpense e) {
    return Tooltip(
      message: '${splitTooltip(g, e)}\nToque para ajustar',
      child: InkWell(
        key: ValueKey('invoice-split-${tx.id}'),
        onTap: g.myRole.canManage
            ? () => adjustSharedSplit(context, g, e)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Icon(
                e.overridden ? Icons.tune : Icons.group_outlined,
                size: 14,
                color: context.colors.primary,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  splitLabel(g, e),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sc = watchShared(context);
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    final shared = sharedOfPurchase(sc, tx);
    if (shared case (final g, final e) when groupOnly) {
      return ValueListenableBuilder(
        valueListenable: splitDrafts,
        builder: (context, drafts, normal) {
          final sum = splitImbalance(drafts, g, e);
          if (sum == null) return normal!;
          final red = context.fin.negative;
          return Tooltip(
            message:
                'A divisão não soma 100% e ainda não foi gravada. '
                'Toque para corrigir.',
            child: Builder(
              builder: (cell) => InkWell(
                key: ValueKey('invoice-split-fix-${tx.id}'),
                onTap: () => fixSplitMenu(cell, g, e),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 15, color: red),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          imbalanceLabel(sum),
                          key: ValueKey('invoice-split-imbalance-${tx.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodySmall?.copyWith(
                            color: red,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
        child: _groupLabel(context, g, e),
      );
    }
    if (shared case (final g, final e)) {
      return Padding(
        key: ValueKey('invoice-split-${tx.id}'),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SplitInline(group: g, expense: e),
        ),
      );
    }
    if (offerShare && canSharePurchase(sc, tx)) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: ValueKey('invoice-share-${tx.id}'),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            onPressed: () => showShareDialog(context, tx: tx),
            child: const Text('Compartilhar'),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text('—', style: subtle),
      ),
    );
  }
}
