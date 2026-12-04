import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../core/money.dart';
import '../../../domain/models/other_entry.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../widgets/common.dart';
import 'other_shared.dart';

/// O que excluir a partir do menu de uma linha do "Mês a mês".
enum SheetDelete { one, next, row }

/// O lançamento faz parte de uma série que continua (recorrente/parcelada).
bool sheetEntryRepeats(OtherEntry e, OtherExtras x) {
  final meta = x.meta(e);
  if (meta != null) return meta.expense.recurrenceId != null;
  return e.inSeries;
}

/// Exclui um lançamento, ele e os próximos, ou a linha inteira ([list]),
/// misturando outras despesas e compartilhadas. Pede confirmação.
Future<void> deleteFromSheet(
  BuildContext context, {
  required SheetDelete mode,
  required OtherExtras extras,
  OtherEntry? anchor,
  List<OtherEntry> list = const [],
  String? rowLabel,
}) async {
  final fc = context.read<FinanceController>();
  final sc = sharedControllerOf(context, listen: false);
  final targets = switch (mode) {
    SheetDelete.row => list.where((e) => !e.isDeleted).toList(),
    _ => [?anchor],
  };
  if (targets.isEmpty) return;
  final shared = [
    for (final e in targets)
      if (extras.meta(e) case final m?) m.expense,
  ];
  final total = targets.fold<int>(0, (a, e) => a + e.amount);
  final n = targets.length;
  final what = switch (mode) {
    SheetDelete.one =>
      '“${anchor!.description}” (${Money(anchor.amount).format()})',
    SheetDelete.next =>
      '“${anchor!.description}” deste mês em diante (a série deixa de se repetir)',
    SheetDelete.row =>
      '${rowLabel == null ? 'a linha' : '“$rowLabel”'} inteira: '
          '$n ${n == 1 ? 'lançamento' : 'lançamentos'}, '
          '${Money(total).format()}',
  };
  final ok = await confirmDialog(
    context,
    title: mode == SheetDelete.row ? 'Excluir a linha inteira?' : 'Excluir?',
    message: [
      'Exclui $what.',
      'O lançamento sai para todas as pessoas da divisão.',
      if (shared.isNotEmpty)
        'Compartilhadas saem do grupo e do orçamento dos outros; no '
            'orçamento de quem pagou a despesa continua lançada.',
      if (mode == SheetDelete.row && shared.any((e) => e.recurrenceId != null))
        'As recorrências compartilhadas da linha são encerradas.',
    ].join('\n\n'),
    confirm: 'Excluir',
    destructive: true,
  );
  if (!ok || !context.mounted) return;
  await runAction(context, () async {
    final others = targets.where((e) => !extras.isShared(e)).toList();
    for (final e in others) {
      await fc.deleteOtherEntry(e, following: mode == SheetDelete.next);
    }
    if (shared.isEmpty) return;
    if (sc == null) {
      throw StateError('Despesas compartilhadas só com a conta na nuvem');
    }
    switch (mode) {
      case SheetDelete.one:
        await sc.deleteExpense(shared.single);
      case SheetDelete.next:
        final e = shared.single;
        final ShareRecurrence? r = sc
            .group(e.groupId)
            ?.recurrence(e.recurrenceId);
        if (r != null) {
          await sc.deleteExpenseAndNext(e, r);
        } else {
          await sc.deleteExpense(e);
        }
      case SheetDelete.row:
        await sc.deleteMany(shared);
    }
  }, success: n == 1 ? 'Lançamento excluído' : '$n lançamentos excluídos');
}
