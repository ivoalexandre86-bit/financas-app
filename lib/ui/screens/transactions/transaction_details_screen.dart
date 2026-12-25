import '../../../domain/engine/financial_engine.dart';
import '../../../domain/engine/other_entries_engine.dart';
import '../simulations/other_receivables.dart';
import '../simulations/other_entries.dart';
import '../simulations/simulations_screen.dart';
import '../../../core/money.dart';
import '../../../domain/engine/shared_engine.dart';
import '../rules/category_rules_screen.dart';
import '../shared/invoice_split.dart' show sharedOfPurchase, skipSharedNote;
import '../shared/share_dialog.dart';
import '../shared/shared_expense_screen.dart';
import '../shared/shared_widgets.dart' show watchShared;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../data/cloud/ai_api.dart';
import '../../../domain/models/establishment.dart';
import '../receipts/establishments_screen.dart';
import '../receipts/receipt_file_viewer.dart';
import '../../../domain/engine/billing_cycle.dart';
import '../../../domain/models/entities.dart';
import '../../../state/joint_accounts.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/settle_dialog.dart';
import '../../widgets/transaction_tile.dart';
import '../cards/invoice_details_screen.dart';
import '../installments/installment_details_screen.dart';
import '../installments/installment_edit_screen.dart';
import '../recurring/recurring_form_screen.dart';
import 'transaction_form_screen.dart';

class TransactionDetailsScreen extends StatelessWidget {
  final FinTransaction tx;
  const TransactionDetailsScreen({super.key, required this.tx});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    // Linha consolidada de "Outras despesas/receitas": abre o detalhamento
    // do mês (como a fatura do cartão). Reembolso: abre o lançamento.
    final other = OtherSync.parseMonthTx(tx.id);
    if (other != null) {
      return SimulationsScreen(
        initialTab: other.$1 == TransactionType.income ? 2 : 1,
        initialMonth: other.$2,
      );
    }
    if (tx.id.startsWith('oe_pay_')) {
      final entry = fc.otherEntries
          .where((x) => x.payments.any((p) => p.incomeTxId == tx.id))
          .firstOrNull;
      if (entry != null) return OtherEntryScreen(entryId: entry.id);
    }
    // O que alguém me deve numa fatura já paga: abre a baixa.
    if (tx.id.startsWith(FinancialEngine.othersReceivablePrefix)) {
      final r = fc.invoiceReceivables.where((r) => r.id == tx.id);
      if (r.isNotEmpty) return ReceivablesScreen.of(r);
    }
    // Parte/reembolso de despesa compartilhada: abre a despesa do grupo.
    final shared = watchShared(context);
    if (shared != null && SharedBudgetSync.isDerived(tx.id)) {
      final id = SharedBudgetSync.expenseIdOf(tx.id, shared.state);
      if (id != null) return SharedExpenseScreen(expenseId: id);
    }
    final e = fc.engine;
    // Recarrega a versão atual (pode ter sido editada).
    final t = tx.isVirtual
        ? (e
                  .transactionsUntil(tx.date)
                  .where((x) => x.id == tx.id)
                  .firstOrNull ??
              fc.data.transactions
                  .where(
                    (x) =>
                        x.recurringId == tx.recurringId &&
                        x.occurrenceDate == tx.occurrenceDate,
                  )
                  .firstOrNull)
        : fc.data.transactions.where((x) => x.id == tx.id).firstOrNull;
    if (t == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(
          icon: Icons.delete_outline,
          title: 'Transação removida',
        ),
      );
    }
    final isIncome = t.type == TransactionType.income;
    final card = fc.data.cardById[t.cardId];
    final invoice = card == null
        ? null
        : BillingCycle.invoiceForTransaction(card, t);
    final rule = fc.data.ruleById[t.recurringId];
    final project = fc.data.projectById[t.projectId];
    final sharedExpense = shared?.expenseForTx(t);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Detalhes'),
        actions: [
          if (shared != null &&
              shared.available &&
              t.type == TransactionType.expense &&
              !SharedBudgetSync.isDerived(t.id) &&
              !OtherSync.isDerived(t.id) &&
              !JointOverlay.isTx(t.id) &&
              !JointOverlay.isAccount(t.accountId) &&
              shared.expenseForTx(t) == null)
            IconButton(
              tooltip: 'Compartilhar',
              icon: const Icon(Icons.group_add_outlined),
              onPressed: () => t.isRecurring && rule != null
                  ? showShareDialog(context, rule: rule)
                  : showShareDialog(context, tx: t),
            ),
          if (!t.isTransfer && t.categoryId != null)
            IconButton(
              tooltip: 'Criar regra de categoria',
              icon: const Icon(Icons.rule_outlined),
              onPressed: () => showRuleDialog(
                context,
                pattern: t.description,
                categoryId: t.categoryId,
              ),
            ),
          IconButton(
            tooltip: 'Editar',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => push(context, TransactionFormScreen(tx: t)),
          ),
          IconButton(
            tooltip: 'Excluir',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await confirmDialog(
                context,
                title: t.isVirtual ? 'Pular ocorrência?' : 'Excluir transação?',
                message: t.isVirtual
                    ? [
                        'Esta ocorrência prevista será removida da projeção. A regra recorrente continua ativa.',
                        if (sharedOfPurchase(shared, t) case (final g, final e))
                          skipSharedNote(g, e),
                      ].join('\n\n')
                    : t.isInstallment
                    ? 'Somente esta parcela será excluída. Para cancelar as parcelas futuras use os detalhes do parcelamento.'
                    : 'Esta ação não pode ser desfeita.',
                confirm: t.isVirtual ? 'Pular' : 'Excluir',
                destructive: true,
              );
              if (!ok || !context.mounted) return;
              final done = await runAction(
                context,
                () => fc.deleteTransaction(t),
                success: 'Transação removida',
              );
              if (done && context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Column(
              children: [
                Text(
                  t.description,
                  style: context.text.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                MoneyText(
                  isIncome || t.isTransfer ? t.amount : -t.amount,
                  showPlus: isIncome,
                  color: isIncome ? context.fin.positive : null,
                  style: context.text.headlineMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    Pill(t.type.label, color: context.colors.primary),
                    Pill(t.status.label, color: statusColor(context, t.status)),
                    if (t.isVirtual)
                      Pill(
                        'Prevista',
                        color: context.fin.subtle,
                        icon: Icons.autorenew,
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          if (sharedExpense != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: Text(
                  'Compartilhada · ${shared!.group(sharedExpense.groupId)?.name ?? ''}',
                ),
                subtitle: Text(
                  'Total ${sharedExpense.total == t.amount.cents ? '' : '${Money(sharedExpense.total).format()} · '}'
                  'a receber dos outros ${Money(sharedExpense.outstanding).format()} · '
                  '${sharedExpense.status.label}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => push(
                  context,
                  SharedExpenseScreen(expenseId: sharedExpense.id),
                ),
              ),
            ),
          SectionCard(
            child: Column(
              children: [
                InfoRow.text(
                  card != null ? 'Data da compra' : 'Data',
                  Dates.format(t.date),
                ),
                if (t.shownDueDate != null && card == null)
                  InfoRow.text('Vencimento', Dates.format(t.shownDueDate!)),
                if (!t.isTransfer)
                  InfoRow.text('Categoria', e.categoryLabel(t.categoryId)),
                InfoRow.text(
                  t.isTransfer ? 'Contas' : 'Conta / cartão',
                  e.locationLabel(t),
                ),
                if (invoice != null) ...[
                  InfoRow.text('Fatura', invoice.shortLabel),
                  InfoRow.text(
                    'Fechamento',
                    Dates.format(BillingCycle.closingDate(card!, invoice)),
                  ),
                  InfoRow.text(
                    'Vencimento',
                    Dates.format(BillingCycle.dueDate(card, invoice)),
                  ),
                ],
                if (!t.isTransfer)
                  InfoRow.text(
                    'Reconhecido em',
                    card == null
                        ? e.recognitionMonth(t)?.longLabel ?? '—'
                        : e
                              .sharesOf(t)
                              .map(
                                (s) =>
                                    '${s.month.longLabel}${s.slice.settled ? '' : ' (previsto)'}',
                              )
                              .join(' + '),
                  ),
                if (fc.data.holderOf(t) case final h?)
                  InfoRow.text('Quem usou', h.label),
                if (project != null) InfoRow.text('Projeto', project.name),
                if (t.isInstallment)
                  InfoRow.text('Parcela', t.installmentLabel),
                if (t.recurringId != null)
                  InfoRow.text(
                    'Recorrência',
                    rule?.description ?? 'Regra removida',
                  ),
                if (t.externalId != null)
                  InfoRow.text('Origem', 'Open Finance'),
                if (fc.establishmentById[t.establishmentId] case final est?)
                  InfoRow(
                    'Estabelecimento',
                    InkWell(
                      key: const ValueKey('tx-establishment'),
                      onTap: () =>
                          showEstablishmentDialog(context, establishment: est),
                      child: Text(
                        est.cnpj == null
                            ? est.name
                            : '${est.name}\nCNPJ ${Cnpj.format(est.cnpj)}',
                        textAlign: TextAlign.end,
                        style: TextStyle(color: context.colors.primary),
                      ),
                    ),
                  ),
                if (t.receiptKey != null)
                  InfoRow.text('Chave da NFC-e', t.receiptKey!),
                if (t.notes.isNotEmpty) InfoRow.text('Observações', t.notes),
                if (t.tags.isNotEmpty) InfoRow.text('Tags', t.tags.join(', ')),
              ],
            ),
          ),
          if (t.receiptFileId != null &&
              Provider.of<AiService?>(context, listen: false) != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('tx-receipt-file'),
              icon: const Icon(Icons.receipt_long),
              label: const Text('Ver comprovante'),
              onPressed: () => showReceiptFile(context, t.receiptFileId!),
            ),
          ],
          const SizedBox(height: 16),
          if (card != null && !t.isTransfer)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Compras no cartão são pagas pela fatura: ao pagar a fatura, todas as compras dela ficam pagas.',
                textAlign: TextAlign.center,
                style: context.text.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ),
          if (t.settlement case final s?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SectionCard(
                child: Column(
                  children: [
                    InfoRow.text(
                      isIncome ? 'Recebido em' : 'Pago em',
                      Dates.format(s.paidAt),
                    ),
                    InfoRow.text(
                      isIncome ? 'Valor recebido' : 'Valor pago',
                      t.amount.format(),
                    ),
                    if (s.prevAmount != t.amount)
                      InfoRow.text('Valor do título', s.prevAmount.format()),
                    if (s.interest.isPositive)
                      InfoRow.text('Juros/multa', s.interest.format()),
                    if (s.discount.isPositive)
                      InfoRow.text('Desconto', s.discount.format()),
                    if (s.partial)
                      InfoRow.text('Baixa', 'Parcial (saldo em aberto)'),
                    if (Dates.dateOnly(s.paidAt) !=
                        Dates.dateOnly(s.prevDueDate ?? s.prevDate))
                      InfoRow.text(
                        'Situação',
                        Dates.dateOnly(s.paidAt).isAfter(
                              Dates.dateOnly(s.prevDueDate ?? s.prevDate),
                            )
                            ? 'Pago com atraso de ${Dates.dateOnly(s.paidAt).difference(Dates.dateOnly(s.prevDueDate ?? s.prevDate)).inDays} dia(s)'
                            : 'Pago antecipado',
                      ),
                  ],
                ),
              ),
            ),
          if (FinanceController.canSettle(t))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('details-settle'),
                    icon: const Icon(Icons.task_alt),
                    label: const Text('Dar baixa'),
                    onPressed: () => showSettleDialog(context, fc, [t]),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('details-quick-paid'),
                    icon: const Icon(Icons.check),
                    label: Text(
                      isIncome ? 'Marcar como recebida' : 'Marcar como paga',
                    ),
                    onPressed: () => runAction(
                      context,
                      () => fc.setStatus(t, TransactionStatus.completed),
                      success: 'Status atualizado',
                    ),
                  ),
                ],
              ),
            ),
          if (FinanceController.canUnsettle(t))
            OutlinedButton.icon(
              key: const ValueKey('details-unsettle'),
              icon: const Icon(Icons.undo),
              label: Text(
                t.settlement != null
                    ? 'Estornar baixa'
                    : 'Voltar para pendente',
              ),
              onPressed: () => confirmUnsettle(context, fc, [t]),
            ),
          if (!t.isTransfer)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('details-edit'),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(card != null ? 'Ajustar compra' : 'Editar'),
                    onPressed: () =>
                        push(context, TransactionFormScreen(tx: t)),
                  ),
                  if (TransactionFormScreen.canConvert(t) &&
                      t.type == TransactionType.expense)
                    FilledButton.tonalIcon(
                      key: const ValueKey('details-split'),
                      icon: const Icon(Icons.view_week_outlined),
                      label: const Text('Parcelar'),
                      onPressed: () => push(
                        context,
                        TransactionFormScreen(tx: t, initialInstallment: true),
                      ),
                    ),
                  if (t.isInstallment &&
                      fc.data.groupById[t.installmentGroupId] != null)
                    FilledButton.tonalIcon(
                      key: const ValueKey('details-edit-group'),
                      icon: const Icon(Icons.view_week_outlined),
                      label: const Text('Editar parcelamento'),
                      onPressed: () => push(
                        context,
                        InstallmentEditScreen(groupId: t.installmentGroupId!),
                      ),
                    ),
                  if (TransactionFormScreen.canConvert(t))
                    FilledButton.tonalIcon(
                      key: const ValueKey('details-recurring'),
                      icon: const Icon(Icons.autorenew),
                      label: const Text('Tornar recorrente'),
                      onPressed: () => push(
                        context,
                        TransactionFormScreen(tx: t, initialRecurring: true),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          if (t.isInstallment)
            OutlinedButton.icon(
              icon: const Icon(Icons.view_week_outlined),
              label: const Text('Ver parcelamento'),
              onPressed: () => push(
                context,
                InstallmentDetailsScreen(groupId: t.installmentGroupId!),
              ),
            ),
          if (rule != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.autorenew),
              label: const Text('Ver regra recorrente'),
              onPressed: () => push(context, RecurringFormScreen(rule: rule)),
            ),
          if (invoice != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.receipt_outlined),
              label: Text('Ver fatura ${invoice.shortLabel}'),
              onPressed: () => push(
                context,
                InvoiceDetailsScreen(cardId: card!.id, month: invoice),
              ),
            ),
        ],
      ),
    );
  }
}
