import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/other_entry.dart';
import '../../../state/finance_controller.dart';
import '../../widgets/common.dart';
import 'other_shared.dart';
import 'other_sheet.dart' show SheetRow;
import 'other_sheet_menu.dart' show SheetItem, SheetRowTargets;

/// O que mudar pela grade "Mês a mês".
enum SheetField { pay, category }

/// Onde a mudança vale, numa linha com série (recorrente/parcelada).
enum _Scope { row, fromAnchor, everything }

/// Pergunta até onde vale a mudança quando a linha tem séries que vão além
/// do que aparece. Nulo = cancelou.
Future<List<SheetItem>?> _askScope(
  BuildContext context,
  SheetRowTargets t,
  String action,
) async {
  if (!t.isSeries || t.everything.length <= t.row.length) return t.row;
  final anchor = t.anchor;
  final s = await showDialog<_Scope>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text('$action: até onde?'),
      children: [
        SimpleDialogOption(
          key: const ValueKey('oe-edit-scope-row'),
          onPressed: () => Navigator.pop(ctx, _Scope.row),
          child: Text('Só os meses mostrados (${t.row.length})'),
        ),
        if (anchor != null && t.fromAnchor.length < t.everything.length)
          SimpleDialogOption(
            key: const ValueKey('oe-edit-scope-next'),
            onPressed: () => Navigator.pop(ctx, _Scope.fromAnchor),
            child: Text(
              'De ${anchor.shortLabel} em diante (${t.fromAnchor.length})',
            ),
          ),
        SimpleDialogOption(
          key: const ValueKey('oe-edit-scope-all'),
          onPressed: () => Navigator.pop(ctx, _Scope.everything),
          child: Text('Toda a série (${t.everything.length})'),
        ),
      ],
    ),
  );
  return switch (s) {
    null => null,
    _Scope.row => t.row,
    _Scope.fromAnchor => t.fromAnchor,
    _Scope.everything => t.everything,
  };
}

/// Troca o cartão/conta ou a categoria de tudo o que está na linha [row]
/// (com a escolha de só esta parte, daqui em diante ou toda a série).
Future<void> editSheetRowField(
  BuildContext context, {
  required SheetRow row,
  required OtherExtras extras,
  required SheetField field,
  YearMonth? month,
}) async {
  final fc = context.read<FinanceController>();
  final t = SheetRowTargets.of(row, extras, fc.otherEntries, m: month);
  if (t.row.isEmpty) return;
  final income = t.row.any((i) => i.other?.isIncome ?? false);
  final pick = field == SheetField.pay
      ? await _pickPay(context, fc)
      : await _pickCategory(context, fc, income: income);
  if (pick == null || !context.mounted) return;
  final list = await _askScope(
    context,
    t,
    field == SheetField.pay ? 'Trocar cartão/conta' : 'Trocar categoria',
  );
  if (list == null || !context.mounted) return;
  final sc = sharedControllerOf(context, listen: false);
  var skipped = 0;
  var done = 0;
  await runAction(context, () async {
    final others = <OtherEntry>[];
    for (final i in list) {
      final e = i.other;
      if (e == null) continue;
      others.add(
        field == SheetField.pay
            ? e.copyWith(
                cardId: pick.startsWith('k:') ? pick.substring(2) : null,
                accountId: pick.startsWith('a:') ? pick.substring(2) : null,
              )
            : e.copyWith(categoryId: pick.isEmpty ? null : pick),
      );
    }
    if (others.isNotEmpty) {
      final what = field == SheetField.pay
          ? 'Cartão/conta: ${_payLabel(fc, pick)}'
          : 'Categoria: ${fc.data.categoryById[pick]?.name ?? 'padrão'}';
      await fc.updateOtherEntries(others, what);
      done += others.length;
    }
    final shared = [for (final i in list) ?i.shared];
    if (shared.isEmpty) return;
    if (sc == null) {
      skipped += shared.length;
      return;
    }
    if (field == SheetField.pay) {
      // Compartilhada: só dá para passar para um cartão, e só quem pagou.
      // A recorrência/parcelamento muda inteira de uma vez.
      final seen = <String>{};
      for (final e in shared) {
        if (!pick.startsWith('k:') || !sc.canLinkCard(e)) {
          skipped++;
          continue;
        }
        final key = sc.sourceRuleOf(e)?.id ?? e.id;
        if (seen.add(key)) await sc.linkCard(e, pick.substring(2));
        done++;
      }
    } else {
      // Categoria do grupo com o mesmo nome da escolhida.
      final name = fc.data.categoryById[pick]?.name.trim().toLowerCase();
      for (final e in shared) {
        final g = sc.group(e.groupId);
        final c = g?.categories
            .where((x) => x.name.trim().toLowerCase() == name)
            .firstOrNull;
        if (c == null) {
          skipped++;
          continue;
        }
        await sc.updateExpense(e, categoryId: c.id);
        done++;
      }
    }
  });
  if (!context.mounted) return;
  showMessage(
    context,
    [
      '$done ${done == 1 ? 'lançamento alterado' : 'lançamentos alterados'}',
      if (skipped > 0)
        '$skipped compartilhada(s) sem mudança '
            '(${field == SheetField.pay ? 'só cartão, e só quem pagou' : 'o grupo não tem essa categoria'})',
    ].join(' · '),
  );
}

String _payLabel(FinanceController fc, String pick) {
  if (pick.startsWith('k:')) {
    return fc.data.cardById[pick.substring(2)]?.name ?? 'cartão';
  }
  if (pick.startsWith('a:')) {
    return fc.data.accountById[pick.substring(2)]?.name ?? 'conta';
  }
  return 'conta padrão';
}

/// Escolha de conta/cartão: '' = conta padrão de Outras despesas,
/// `a:<id>` = conta, `k:<id>` = cartão.
Future<String?> _pickPay(BuildContext context, FinanceController fc) =>
    showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        key: const ValueKey('oe-pick-pay'),
        title: const Text('Cartão ou conta'),
        children: [
          SimpleDialogOption(
            key: const ValueKey('oe-pick-pay-default'),
            onPressed: () => Navigator.pop(ctx, ''),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: const Text('Conta padrão de Outras despesas'),
              subtitle: Text(fc.otherAccount?.name ?? ''),
            ),
          ),
          for (final c in fc.activeCards)
            SimpleDialogOption(
              key: ValueKey('oe-pick-pay-k:${c.id}'),
              onPressed: () => Navigator.pop(ctx, 'k:${c.id}'),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.credit_card),
                title: Text(c.name),
                subtitle: const Text('Cartão: entra na fatura'),
              ),
            ),
          for (final a in fc.activeAccounts)
            SimpleDialogOption(
              key: ValueKey('oe-pick-pay-a:${a.id}'),
              onPressed: () => Navigator.pop(ctx, 'a:${a.id}'),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.account_balance_outlined),
                title: Text(a.name),
                subtitle: const Text('Conta'),
              ),
            ),
        ],
      ),
    );

/// Escolha de categoria do orçamento ('' = a padrão de Outras despesas).
Future<String?> _pickCategory(
  BuildContext context,
  FinanceController fc, {
  required bool income,
}) {
  final kind = income ? CategoryKind.income : CategoryKind.expense;
  final cats = fc.data.categories.where((c) => c.kind == kind).toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  return showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      key: const ValueKey('oe-pick-cat'),
      title: const Text('Categoria'),
      children: [
        SimpleDialogOption(
          key: const ValueKey('oe-pick-cat-default'),
          onPressed: () => Navigator.pop(ctx, ''),
          child: Text(
            income ? 'Outras receitas (padrão)' : 'Outras despesas (padrão)',
          ),
        ),
        for (final c in cats)
          SimpleDialogOption(
            key: ValueKey('oe-pick-cat-${c.id}'),
            onPressed: () => Navigator.pop(ctx, c.id),
            child: Row(
              children: [
                Icon(Icons.circle, size: 12, color: Color(c.color)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.parentId == null
                        ? c.name
                        : '${fc.data.categoryById[c.parentId]?.name ?? ''} › ${c.name}',
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Ajuste rápido de uma outra despesa da grade: descrição, valor e dia do
/// vencimento, só neste mês ou também nos próximos da série.
Future<void> quickEditOther(BuildContext context, OtherEntry e) async {
  final fc = context.read<FinanceController>();
  final desc = TextEditingController(text: e.description);
  final value = TextEditingController(text: Money(e.amount).formatPlain());
  final day = TextEditingController(text: e.dueDate?.day.toString() ?? '');
  final hasNext =
      e.inSeries &&
      fc.otherEntries.any(
        (x) =>
            x.seriesId == e.seriesId &&
            x.seriesIndex > e.seriesIndex &&
            !x.isDeleted,
      );
  var following = hasNext;
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        key: const ValueKey('oe-quick-edit'),
        title: Text('Ajustar ${e.month.shortLabel}'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('oe-quick-desc'),
                controller: desc,
                decoration: const InputDecoration(labelText: 'Despesa'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('oe-quick-amount'),
                controller: value,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Valor (R\$)'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('oe-quick-day'),
                controller: day,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Dia do vencimento',
                  helperText: 'Em branco = sem vencimento',
                ),
              ),
              if (hasNext)
                CheckboxListTile(
                  key: const ValueKey('oe-quick-following'),
                  contentPadding: EdgeInsets.zero,
                  value: following,
                  onChanged: (v) => set(() => following = v ?? false),
                  title: const Text('Também nos próximos meses da série'),
                ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const ValueKey('oe-quick-save'),
            onPressed: () {
              final cents = Money.tryParse(value.text)?.cents;
              final d = int.tryParse(day.text.trim());
              if (desc.text.trim().isEmpty) {
                set(() => error = 'Informe a despesa');
              } else if (cents == null || cents <= 0) {
                set(() => error = 'Valor inválido');
              } else if (day.text.trim().isNotEmpty &&
                  (d == null || d < 1 || d > 31)) {
                set(() => error = 'Dia de 1 a 31');
              } else {
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final d = int.tryParse(day.text.trim());
  await runAction(
    context,
    () => fc.saveOtherEntry(
      e.copyWith(
        description: desc.text.trim(),
        amount: Money.tryParse(value.text)!.cents,
        dueDate: d == null
            ? null
            : Dates.clampedDate(e.month.year, e.month.month, d),
      ),
      following: following,
    ),
    success: 'Lançamento ajustado',
  );
}
