import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/engine/shared_engine.dart';
import '../../../domain/models/shared.dart';
import '../../../state/shared_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../transactions/transaction_form_screen.dart';
import '../../../state/finance_controller.dart';
import 'card_link.dart';
import 'payment_dialogs.dart';
import 'shared_widgets.dart';

/// Detalhe de uma despesa compartilhada: total, categoria, participantes,
/// percentuais, valores, situação de cada parte e pagamentos.
class SharedExpenseScreen extends StatelessWidget {
  final String expenseId;
  const SharedExpenseScreen({super.key, required this.expenseId});

  @override
  Widget build(BuildContext context) {
    final sc = context.watch<SharedController>();
    final e = sc.state.expense(expenseId);
    final g = sc.group(e?.groupId);
    if (e == null || g == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Despesa compartilhada')),
        body: sc.loading
            ? const Center(child: CircularProgressIndicator())
            : const EmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'Despesa não encontrada',
                message: 'Ela pode ter sido excluída ou você saiu do grupo.',
              ),
      );
    }
    final me = sc.me;
    final manage = g.myRole.canManage;
    final canEdit = (e.ownerId == me || manage) && !e.isDeleted;
    bool canPay(ParticipantShare s) =>
        s.userId == me || e.ownerId == me || manage;
    final rec = g.recurrence(e.recurrenceId);
    final mine = e.shareOf(me);
    final source = sc.sourceTxOf(e);
    final convert = TransactionFormScreen.canConvert(source);
    final extend = sc.canExtendToSeries(e);
    final paid = e.ownerId == me ? sc.paidWith(e) : null;
    final fc = context.watch<FinanceController>();
    final paidLabel = paid == null
        ? null
        : paid.cardId != null
        ? 'Cartão ${fc.data.cardById[paid.cardId]?.name ?? ''}'.trim()
        : fc.data.accountById[paid.accountId]?.name;
    final linkCard = sc.canLinkCard(e);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Despesa compartilhada'),
        actions: [
          if (canEdit)
            PopupMenuButton<String>(
              onSelected: (v) => _menu(context, g, e, v),
              itemBuilder: (_) => [
                if (source != null)
                  const PopupMenuItem(
                    key: ValueKey('sh-edit'),
                    value: 'edit',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.edit_outlined),
                      title: Text('Editar despesa'),
                      subtitle: Text('Valor, data, descrição, conta'),
                    ),
                  ),
                if (convert) ...const [
                  PopupMenuItem(
                    key: ValueKey('sh-make-recurring'),
                    value: 'recurring',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.autorenew),
                      title: Text('Tornar recorrente'),
                    ),
                  ),
                  PopupMenuItem(
                    key: ValueKey('sh-make-installments'),
                    value: 'installments',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.view_week_outlined),
                      title: Text('Parcelar'),
                    ),
                  ),
                ],
                if (extend)
                  PopupMenuItem(
                    key: const ValueKey('sh-extend-series'),
                    value: 'series',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.playlist_add),
                      title: Text(
                        source?.isInstallment == true
                            ? 'Compartilhar todas as parcelas'
                            : 'Compartilhar as próximas ocorrências',
                      ),
                    ),
                  ),
                if (linkCard)
                  PopupMenuItem(
                    key: const ValueKey('sh-link-card'),
                    value: 'card',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.credit_card),
                      title: Text(
                        paid?.cardId != null
                            ? 'Trocar cartão'
                            : 'Vincular cartão',
                      ),
                      subtitle: const Text('Entra na fatura do cartão'),
                    ),
                  ),
                if (manage)
                  const PopupMenuItem(
                    value: 'split',
                    child: Text('Ajustar divisão desta despesa'),
                  ),
                if (manage && e.overridden)
                  const PopupMenuItem(
                    value: 'reset',
                    child: Text('Voltar ao padrão da categoria'),
                  ),
                const PopupMenuItem(
                  value: 'category',
                  child: Text('Trocar categoria'),
                ),
                const PopupMenuItem(value: 'notes', child: Text('Observação')),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Excluir despesa compartilhada'),
                ),
              ],
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(e.description, style: context.text.titleLarge),
                const SizedBox(height: 4),
                MoneyText(Money(e.total), style: context.text.headlineSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    payStatusPill(context, e.status),
                    if (e.isDeleted)
                      Pill('Excluída', color: context.fin.negative),
                    if (e.overridden)
                      Pill('Divisão manual', color: context.colors.primary),
                    if (source?.isInstallment == true)
                      Pill(
                        'Parcela ${source!.installmentNumber}/'
                        '${source.installmentCount}',
                        color: context.colors.primary,
                        icon: Icons.view_week_outlined,
                      ),
                    if (rec != null || source?.isRecurring == true)
                      Pill(
                        'Recorrente',
                        color: context.colors.primary,
                        icon: Icons.autorenew,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                InfoRow.text('Grupo', g.name),
                InfoRow.text('Categoria', e.categoryName),
                InfoRow.text('Pago por', g.nameOf(e.ownerId)),
                if (paidLabel != null)
                  InfoRow.text('Pago com', paidLabel)
                else
                  InfoRow.text('Origem', e.sourceLabel),
                InfoRow.text('Data', Dates.format(e.date)),
                if (e.dueDate != null && e.dueDate != e.date)
                  InfoRow.text(
                    e.source == 'card' ? 'Pagamento da fatura' : 'Vencimento',
                    Dates.format(e.dueDate!),
                  ),
                if (mine != null && e.ownerId != me)
                  InfoRow.text(
                    'Minha parte',
                    '${bpLabel(mine.bp)} = ${Money(mine.owed).format()}',
                  ),
                if (e.ownerId == me)
                  InfoRow.text(
                    'A receber dos outros',
                    Money(e.outstanding).format(),
                  ),
                if (e.notes.isNotEmpty) InfoRow.text('Observação', e.notes),
              ],
            ),
          ),
          SectionCard(
            title: 'Divisão',
            child: SharesTable(
              group: g,
              expense: e,
              onPay: (s) => canPay(s)
                  ? showPaymentDialog(context, g, e, s)
                  : showMessage(
                      context,
                      'Só a própria pessoa, quem pagou a conta ou um gestor '
                      'registram este pagamento',
                    ),
            ),
          ),
          SectionCard(
            title: 'Pagamentos',
            child: e.payments.isEmpty
                ? Text(
                    'Nenhum pagamento registrado. A parte de quem pagou a '
                    'conta já conta como paga; a dos outros fica pendente '
                    'até ser registrada aqui ou num acerto.',
                    style: context.text.bodySmall,
                  )
                : Column(
                    children: [
                      for (final p in e.payments)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            p.settlementId != null
                                ? Icons.swap_horiz
                                : Icons.payments_outlined,
                          ),
                          title: Text(
                            '${g.nameOf(p.userId)} → ${g.nameOf(e.ownerId)}',
                          ),
                          subtitle: Text(
                            [
                              Dates.format(p.date),
                              if (p.settlementId != null) 'via acerto',
                              if (p.note.isNotEmpty) p.note,
                            ].join(' · '),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MoneyText(Money(p.amount)),
                              if (p.settlementId == null &&
                                  (p.userId == me || e.ownerId == me || manage))
                                IconButton(
                                  tooltip: 'Excluir pagamento',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    if (await confirmDialog(
                                          context,
                                          title: 'Excluir pagamento?',
                                          message: 'A parte volta a ficar em aberto.',
                                          confirm: 'Excluir',
                                          destructive: true,
                                        ) &&
                                        context.mounted) {
                                      await runAction(
                                        context,
                                        () => sc.deletePayment(p),
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _menu(
    BuildContext context,
    ShareGroup g,
    SharedExpense e,
    String v,
  ) async {
    final sc = context.read<SharedController>();
    switch (v) {
      case 'edit' || 'recurring' || 'installments':
        final t = sc.sourceTxOf(e);
        if (t == null) return;
        await push<Object?>(
          context,
          TransactionFormScreen(
            tx: t,
            initialRecurring: v == 'recurring',
            initialInstallment: v == 'installments',
          ),
        );
      case 'series':
        final installments = sc.sourceTxOf(e)?.isInstallment == true;
        await runAction(
          context,
          () => sc.extendToSeries(e),
          success: installments
              ? 'Parcelas compartilhadas com ${g.name}'
              : 'Recorrência compartilhada com ${g.name}',
        );
      case 'card':
        await linkCardToExpense(context, g, e);
      case 'split':
        await _override(context, g, e);
      case 'reset':
        await runAction(
          context,
          () => sc.updateExpense(e, resetOverride: true),
          success: 'Divisão padrão aplicada',
        );
      case 'category':
        final id = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Categoria do grupo'),
            children: [
              for (final c in g.activeCategories)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, c.id),
                  child: Text(c.name),
                ),
            ],
          ),
        );
        if (id != null && context.mounted) {
          await runAction(context, () => sc.updateExpense(e, categoryId: id));
        }
      case 'notes':
        final c = TextEditingController(text: e.notes);
        final text = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Observação'),
            content: TextField(controller: c, maxLines: 3),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, c.text.trim()),
                child: const Text('Salvar'),
              ),
            ],
          ),
        );
        if (text != null && context.mounted) {
          await runAction(context, () => sc.updateExpense(e, notes: text));
        }
      case 'delete':
        final ok = await deleteSharedExpense(context, g, e);
        if (ok && context.mounted) Navigator.pop(context);
    }
  }

  Future<void> _override(
    BuildContext context,
    ShareGroup g,
    SharedExpense e,
  ) async {
    final sc = context.read<SharedController>();
    var value = {
      for (final a in e.allocations)
        if (g.splitIds.contains(a.userId)) a.userId: a.bp,
    };
    String? error = ShareMath.checkPercentages(value, g.splitIds);
    var updateDefault = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Divisão desta despesa'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PercentEditor(
                    ids: g.splitIds,
                    nameOf: g.splitLabel,
                    initial: value,
                    total: e.total,
                    onChanged: (v, err) {
                      value = v;
                      set(() => error = err);
                    },
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: updateDefault,
                    title: Text('Usar como padrão de ${e.categoryName}'),
                    subtitle: const Text(
                      'Sem marcar, a mudança vale só para esta despesa',
                    ),
                    onChanged: (v) => set(() => updateDefault = v!),
                  ),
                  if (e.payments.isNotEmpty)
                    Text(
                      'Esta despesa já tem pagamentos: eles continuam '
                      'registrados e o saldo em aberto é recalculado.',
                      style: ctx.text.bodySmall,
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: error != null
                  ? null
                  : () async {
                      final ok = await runAction(
                        ctx,
                        () => sc.updateExpense(
                          e,
                          override: value,
                          updateDefault: updateDefault,
                        ),
                        success: 'Divisão atualizada',
                      );
                      if (ok && ctx.mounted) Navigator.pop(ctx);
                    },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Quem pode excluir a despesa do grupo: quem pagou a conta ou um gestor.
bool canDeleteSharedExpense(ShareGroup g, SharedExpense e, String me) =>
    !e.isDeleted && (e.ownerId == me || g.myRole.canManage);

/// Pergunta e exclui a despesa compartilhada. Em despesa recorrente,
/// oferece "só esta" ou "esta e as próximas" (encerra o compartilhamento
/// da recorrência). Retorna se excluiu.
Future<bool> deleteSharedExpense(
  BuildContext context,
  ShareGroup g,
  SharedExpense e,
) async {
  final sc = context.read<SharedController>();
  final rec = g.recurrence(e.recurrenceId);
  final mine = e.ownerId == sc.me;
  var next = false;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Excluir despesa compartilhada?'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '“${e.description}” deixa de ser dividida e sai do '
                  'orçamento dos outros participantes.',
                ),
                if (rec != null) ...[
                  const SizedBox(height: 8),
                  RadioGroup<bool>(
                    groupValue: next,
                    onChanged: (v) => set(() => next = v ?? false),
                    child: Column(
                      children: [
                        RadioListTile<bool>(
                          key: const ValueKey('delete-only-this'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: false,
                          title: const Text('Só esta'),
                          subtitle: Text(Dates.format(e.date)),
                        ),
                        const RadioListTile<bool>(
                          key: ValueKey('delete-this-and-next'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: true,
                          title: Text('Esta e as próximas'),
                          subtitle: Text(
                            'Encerra o compartilhamento da recorrência.',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  mine
                      ? 'No seu orçamento a despesa continua lançada (para '
                            'apagá-la de vez, exclua também em Movimentações). '
                            'Pagamentos já registrados ficam no histórico.'
                      : 'No orçamento de quem pagou a despesa continua '
                            'lançada. Pagamentos já registrados ficam no '
                            'histórico.',
                  style: ctx.text.bodySmall,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    ),
  );
  if (go != true || !context.mounted) return false;
  return runAction(
    context,
    () => next && rec != null
        ? sc.deleteExpenseAndNext(e, rec)
        : sc.deleteExpense(e),
    success: 'Despesa excluída do grupo',
  );
}
