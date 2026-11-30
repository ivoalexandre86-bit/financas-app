import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../domain/engine/other_entries_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/other_entry.dart';
import '../../../domain/models/shared.dart';
import '../../../state/shared_controller.dart';

/// De onde vem uma linha da tela "Outras despesas".
enum OtherSource {
  other('Outras despesas', 'Outra despesa', Icons.call_split),
  shared('Compartilhadas', 'Compartilhada', Icons.groups_outlined);

  /// Nome no filtro e nome de uma linha (coluna "Tipo").
  final String label;
  final String single;
  final IconData icon;
  const OtherSource(this.label, this.single, this.icon);
}

/// Despesa compartilhada (do grupo, no servidor) mostrada como linha da
/// grade de "Outras despesas", do ponto de vista de quem está logado.
class SharedRowMeta {
  final SharedExpense expense;
  final String groupName;

  /// Fui eu quem pagou a conta (os outros me devem).
  final bool iPaid;
  final int myOwed;

  /// Quanto eu ainda devo a quem pagou (só quando outra pessoa pagou).
  final int iOwe;

  /// Pendente/Pago: reembolsos dos outros (paguei) ou a minha parte.
  final PayStatus status;
  final String payerName;

  const SharedRowMeta({
    required this.expense,
    required this.groupName,
    required this.iPaid,
    required this.myOwed,
    required this.iOwe,
    required this.status,
    required this.payerName,
  });

  /// Parte das outras pessoas, recebido e a receber (só quando paguei).
  int get assigned => iPaid ? expense.total - myOwed : expense.total - myOwed;
  int get received => iPaid
      ? expense.shares
            .where((s) => !s.isPayer)
            .fold(0, (a, s) => a + s.paid.clamp(0, s.owed))
      : 0;
  int get toReceive => iPaid ? expense.outstanding : 0;
}

/// Linhas compartilhadas convertidas, com os nomes das pessoas.
class OtherExtras {
  final Map<String, SharedRowMeta> shared;

  /// Pessoa sintética ("sh~userId") → nome no grupo.
  final Map<String, String> names;

  /// Quem sou eu nas linhas compartilhadas.
  final Set<String> meIds;

  const OtherExtras({
    this.shared = const {},
    this.names = const {},
    this.meIds = const {},
  });

  static const none = OtherExtras();

  SharedRowMeta? meta(OtherEntry e) => shared[e.id];
  bool isShared(OtherEntry e) => shared.containsKey(e.id);
  OtherSource sourceOf(OtherEntry e) =>
      isShared(e) ? OtherSource.shared : OtherSource.other;
  String? name(String personId) => names[personId];

  /// Id da linha que representa a despesa compartilhada.
  static String rowId(String expenseId) => 'sh:$expenseId';
  static String personId(String userId) => 'sh~$userId';
  static String? userIdOf(String personId) =>
      personId.startsWith('sh~') ? personId.substring(3) : null;

  /// Converte as despesas dos grupos (inclui excluídas, para o filtro
  /// "Excluídos").
  static (List<OtherEntry>, OtherExtras) fromShared(SharedState st) {
    final me = st.userId;
    final entries = <OtherEntry>[];
    final meta = <String, SharedRowMeta>{};
    final names = <String, String>{};
    for (final g in st.groups) {
      for (final m in g.members) {
        names[personId(m.userId)] = m.userId == me ? 'Eu' : m.name;
      }
      for (final e in g.expenses) {
        final id = rowId(e.id);
        final mine = e.shareOf(me);
        final iPaid = e.ownerId == me;
        meta[id] = SharedRowMeta(
          expense: e,
          groupName: g.name,
          iPaid: iPaid,
          myOwed: mine?.owed ?? 0,
          iOwe: iPaid ? 0 : (mine?.outstanding ?? 0),
          status: iPaid ? e.status : (mine?.status ?? PayStatus.paid),
          payerName: iPaid ? 'você' : g.nameOf(e.ownerId),
        );
        entries.add(
          OtherEntry(
            id: id,
            type: TransactionType.expense,
            description: e.description,
            amount: e.total,
            month: e.month,
            dueDate: e.cashDate,
            notes: e.notes,
            linked: true,
            allocations: [
              for (final a in e.allocations)
                Allocation(personId(a.userId), AllocMode.fixed, a.amount),
            ],
            payments: [
              for (final s in e.shares)
                if (s.settled > 0)
                  OtherPayment(
                    id: '${e.id}-${s.userId}',
                    personId: personId(s.userId),
                    amount: s.settled,
                    date: e.cashDate,
                  ),
            ],
            deletedAt: e.deletedAt,
            createdAt: e.date,
            updatedAt: e.date,
          ),
        );
      }
    }
    return (
      entries,
      OtherExtras(shared: meta, names: names, meIds: {personId(me)}),
    );
  }
}

/// Valores de uma linha (avulsa ou compartilhada) para grade e indicadores.
class OtherRowValues {
  final int assigned, received, outstanding, iOwe, myPart;
  final PayStatus? status;
  const OtherRowValues({
    required this.assigned,
    required this.received,
    required this.outstanding,
    required this.iOwe,
    required this.myPart,
    required this.status,
  });

  factory OtherRowValues.of(OtherEntry e, Set<String> me, OtherExtras x) {
    final m = x.meta(e);
    if (m != null) {
      return OtherRowValues(
        assigned: m.assigned,
        received: m.received,
        outstanding: m.toReceive,
        iOwe: m.iOwe,
        myPart: m.myOwed,
        status: m.status,
      );
    }
    final s = OtherSummary.of([e], me);
    return OtherRowValues(
      assigned: s.assigned,
      received: s.received,
      outstanding: s.outstanding,
      iOwe: 0,
      myPart: e.amount - s.assigned,
      status: e.status(me),
    );
  }
}

/// Controlador de despesas compartilhadas, quando existe (testes e modo
/// local não têm).
SharedController? sharedControllerOf(
  BuildContext context, {
  bool listen = true,
}) {
  try {
    final sc = listen
        ? context.watch<SharedController>()
        : context.read<SharedController>();
    return sc.available ? sc : null;
  } on ProviderNotFoundException {
    return null;
  }
}
