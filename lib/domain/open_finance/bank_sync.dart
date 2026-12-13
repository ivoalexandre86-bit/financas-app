import '../../core/dates.dart';
import '../../core/money.dart';
import '../models/entities.dart';

/// Transação como o provedor (Pluggy) a devolve, já no formato do app.
class ProviderTransaction {
  /// ID do provedor com prefixo (ex.: `pluggy:abc`).
  final String externalId;
  final DateTime date;

  /// Valor com sinal: positivo = entrada, negativo = saída.
  final Money signedAmount;
  final String description;

  /// Ainda não confirmado pelo banco (agendado, data futura, em
  /// processamento).
  final bool pending;

  /// Removido no banco (agendamento cancelado, lançamento desfeito).
  final bool deleted;

  const ProviderTransaction({
    required this.externalId,
    required this.date,
    required this.signedAmount,
    required this.description,
    this.pending = false,
    this.deleted = false,
  });
}

/// Compra que outro participante já lançou no grupo compartilhado ligado ao
/// cartão desta conexão (ex.: compra de um dependente do cartão). O banco
/// traz a mesma compra; ela não deve entrar de novo no orçamento.
class GroupPurchase {
  final String expenseId;

  /// Linha do meu orçamento que representa a compra (minha parte).
  final String budgetTxId;
  final String groupName;
  final Money total;
  final DateTime date;
  final String description;

  const GroupPurchase({
    required this.expenseId,
    required this.budgetTxId,
    required this.groupName,
    required this.total,
    required this.date,
    required this.description,
  });
}

/// O que a sincronização deve gravar.
class BankSyncResult {
  final List<ExternalTransaction> externals;
  final List<FinTransaction> transactions;
  final List<String> deletedTransactionIds;

  /// Novos itens do banco nesta leitura.
  final int added;

  /// Conciliados com um lançamento já existente (manual, recorrência ou
  /// previsto).
  final int matched;

  /// Lançados sozinhos como concluídos.
  final int imported;

  /// Previstos (agendados) que entraram na projeção.
  final int scheduled;

  /// Previstos que o banco confirmou.
  final int confirmed;

  /// Removidos no banco.
  final int removed;

  /// Já lançados no grupo por outro participante (não importados).
  final int inGroup;

  const BankSyncResult({
    this.inGroup = 0,
    required this.externals,
    required this.transactions,
    required this.deletedTransactionIds,
    required this.added,
    required this.matched,
    required this.imported,
    required this.scheduled,
    required this.confirmed,
    required this.removed,
  });

  bool get isEmpty =>
      externals.isEmpty &&
      transactions.isEmpty &&
      deletedTransactionIds.isEmpty;
}

/// Conciliação da sincronização bancária, sem efeitos colaterais.
///
/// Regras:
/// - cada item do banco é identificado pelo ID do provedor: ler de novo o
///   mesmo item só atualiza o que já existe (nunca duplica);
/// - os IDs gravados são derivados do ID do provedor, então dois aparelhos
///   sincronizando ao mesmo tempo gravam os mesmos documentos;
/// - um item novo procura seu par entre os lançamentos (manuais,
///   ocorrências de recorrência e previstos pelo banco) com as regras de
///   duplicidade de sempre: mesmo sentido, mesmo valor, até
///   [toleranceDays] dias de diferença, dentro da conta/cartão vinculados;
/// - agendado no banco sem par vira lançamento **previsto** (entra na
///   projeção); quando o banco confirma, o mesmo lançamento passa a
///   concluído — conta uma vez só;
/// - se o banco confirmar com outro ID (remove o previsto e cria o
///   confirmado), o confirmado assume o lançamento previsto;
/// - agendamento cancelado no banco remove o previsto que a sincronização
///   criou; lançamento manual conciliado só perde o vínculo.
class BankSync {
  BankSync._();

  static const toleranceDays = 3;

  static String _slug(String s) => s.replaceAll(RegExp('[^A-Za-z0-9_-]'), '_');

  /// ID do documento da transação externa.
  static String externalDocId(String connectionId, String externalId) =>
      'ext_${_slug(connectionId)}_${_slug(externalId)}';

  /// ID do lançamento criado (ou materializado) pela sincronização.
  static String transactionDocId(String externalId) =>
      'tx_of_${_slug(externalId)}';

  /// Lançamento criado pela própria sincronização (não pelo usuário).
  static bool createdBySync(FinTransaction t) =>
      t.id.startsWith('tx_of_') &&
      t.recurringId == null &&
      t.installmentGroupId == null;

  /// Lançamento que a sincronização cria para o item [e] do banco, na
  /// conta/cartão vinculados a [connection].
  static FinTransaction newTransaction(
    OpenFinanceConnection connection,
    ExternalTransaction e,
    String? Function(String description, bool income) categoryFor,
  ) {
    final income = e.signedAmount.isPositive;
    return FinTransaction(
      id: transactionDocId(e.externalId),
      type: income ? TransactionType.income : TransactionType.expense,
      amount: e.signedAmount.abs(),
      description: e.description,
      categoryId:
          categoryFor(e.description, income) ??
          (income ? 'cat_other_income' : 'cat_other_expense'),
      date: e.date,
      accountId: connection.linkedCardId == null
          ? connection.linkedAccountId
          : null,
      cardId: connection.linkedCardId,
      status: e.providerPending
          ? TransactionStatus.planned
          : TransactionStatus.completed,
      externalId: e.externalId,
      notes: e.providerPending
          ? 'Previsto pelo banco (${connection.institutionName})'
          : 'Importado via Open Finance (${connection.institutionName})',
    );
  }

  static BankSyncResult plan({
    required OpenFinanceConnection connection,
    required List<ProviderTransaction> fetched,
    required List<ExternalTransaction> existing,
    required List<FinTransaction> candidates,
    required String? Function(String description, bool income) categoryFor,
    List<GroupPurchase> groupPurchases = const [],
  }) {
    final exts = <String, ExternalTransaction>{
      for (final e in existing)
        if (e.connectionId == connection.id) e.externalId: e,
    };
    final txs = <String, FinTransaction>{
      for (final t in candidates)
        if (!t.isVirtual) t.id: t,
    };
    final virtuals = [
      for (final t in candidates)
        if (t.isVirtual) t,
    ];
    final usedVirtual = <String>{};
    final extOut = <String, ExternalTransaction>{};
    final txOut = <String, FinTransaction>{};
    final orphans = <String>{};
    var added = 0, matched = 0, imported = 0, scheduled = 0;
    var confirmed = 0, removed = 0, inGroup = 0;

    void putExt(ExternalTransaction e) {
      exts[e.externalId] = e;
      extOut[e.id] = e;
    }

    void putTx(FinTransaction t) {
      txs[t.id] = t;
      txOut[t.id] = t;
    }

    FinTransaction? linked(ExternalTransaction e) {
      final id = e.matchedTransactionId;
      if (id == null) return null;
      final t = txs[id];
      return t != null && t.externalId == e.externalId ? t : null;
    }

    bool inScope(FinTransaction t) =>
        (connection.linkedAccountId == null ||
            t.accountId == connection.linkedAccountId) &&
        (connection.linkedCardId == null ||
            t.cardId == connection.linkedCardId);

    /// Lançamento que acompanha a confirmação do banco.
    FinTransaction settle(FinTransaction t, ProviderTransaction f) {
      var u = t;
      if (createdBySync(t)) {
        u = u.copyWith(
          date: Dates.dateOnly(f.date),
          amount: f.signedAmount.abs(),
        );
      }
      if (!f.pending &&
          t.cardId == null &&
          t.status != TransactionStatus.cancelled) {
        u = u.copyWith(status: TransactionStatus.completed);
      }
      return u;
    }

    final byId = <String, ProviderTransaction>{
      for (final f in fetched) f.externalId: f,
    };

    // 1. Removidos no banco.
    for (final f in byId.values.where((f) => f.deleted)) {
      final e = exts[f.externalId];
      if (e == null ||
          e.status == ExternalTxStatus.removed ||
          e.status == ExternalTxStatus.superseded) {
        continue;
      }
      final t = linked(e);
      if (t != null) {
        final released = t.copyWith(externalId: null);
        if (createdBySync(t)) {
          // Pode ser assumido pelo confirmado (outro ID) logo abaixo.
          txs[t.id] = released;
          orphans.add(t.id);
        } else {
          putTx(released);
        }
      }
      putExt(
        e.copyWith(
          status: ExternalTxStatus.removed,
          matchedTransactionId: null,
        ),
      );
      removed++;
    }

    // Cada compra do grupo representa um item do banco só (lido depois das
    // remoções: o previsto removido libera a compra para o confirmado).
    final groupUsedBy = <String, ExternalTransaction>{
      for (final e in exts.values)
        if (e.status == ExternalTxStatus.inGroup)
          if (e.matchedTransactionId case final id?) id: e,
    };

    // 2. Já conhecidos: só o que mudou (ex.: previsto → confirmado).
    final fresh = <ProviderTransaction>[];
    for (final f in byId.values.where((f) => !f.deleted)) {
      final e = exts[f.externalId];
      if (e == null || e.status == ExternalTxStatus.removed) {
        fresh.add(f);
        continue;
      }
      if (e.status == ExternalTxStatus.superseded) continue;
      final day = Dates.dateOnly(f.date);
      final changed =
          e.providerPending != f.pending ||
          e.date != day ||
          e.signedAmount != f.signedAmount;
      if (!changed) continue;
      final t = linked(e);
      if (t != null) {
        if (e.providerPending && !f.pending) confirmed++;
        putTx(settle(t, f));
      }
      putExt(
        e.copyWith(
          date: day,
          signedAmount: f.signedAmount,
          description: f.description,
          providerPending: f.pending,
        ),
      );
    }

    // 3. Novos: procura o par; sem par, previsto ou lançado sozinho.
    fresh.sort((a, b) => a.date.compareTo(b.date));
    for (final f in fresh) {
      added++;
      final income = f.signedAmount.isPositive;
      final amount = f.signedAmount.abs();
      final day = Dates.dateOnly(f.date);
      bool fits(FinTransaction t) =>
          !t.isTransfer &&
          t.status != TransactionStatus.cancelled &&
          (t.type == TransactionType.income) == income &&
          t.amount == amount &&
          inScope(t) &&
          Dates.daysBetween(t.date, day).abs() <= toleranceDays;

      FinTransaction? best;
      ExternalTransaction? supersede;
      var bestDiff = 1 << 30;
      void consider(FinTransaction t, int rank, [ExternalTransaction? s]) {
        final diff = Dates.daysBetween(t.date, day).abs() * 4 + rank;
        if (diff < bestDiff) {
          best = t;
          bestDiff = diff;
          supersede = s;
        }
      }

      for (final t in txs.values) {
        if (!fits(t)) continue;
        if (t.externalId == null) {
          consider(t, orphans.contains(t.id) ? 0 : 1);
        } else if (!f.pending) {
          // Previsto do banco ainda aberto com outro ID: o confirmado o
          // substitui (a remoção do previsto pode chegar depois).
          final e = exts[t.externalId];
          if (e != null &&
              e.providerPending &&
              e.status != ExternalTxStatus.removed &&
              !byId.containsKey(e.externalId)) {
            consider(t, 3, e);
          }
        }
      }
      for (final v in virtuals) {
        if (usedVirtual.contains(v.id) || !fits(v)) continue;
        consider(v, 2);
      }

      final docId = externalDocId(connection.id, f.externalId);
      final ext = ExternalTransaction(
        id: docId,
        connectionId: connection.id,
        externalId: f.externalId,
        date: day,
        signedAmount: f.signedAmount,
        description: f.description,
        providerPending: f.pending,
      );
      final match = best;
      if (match != null) {
        var t = match;
        if (t.isVirtual) {
          usedVirtual.add(t.id);
          t = t.copyWith(id: transactionDocId(f.externalId), isVirtual: false);
        }
        orphans.remove(t.id);
        final s = supersede;
        if (s != null) {
          putExt(
            s.copyWith(
              status: ExternalTxStatus.superseded,
              matchedTransactionId: null,
            ),
          );
        }
        putTx(settle(t.copyWith(externalId: f.externalId), f));
        putExt(
          ext.copyWith(
            status: ExternalTxStatus.matched,
            matchedTransactionId: t.id,
          ),
        );
        matched++;
        continue;
      }
      // Sem par no meu orçamento: a compra pode ter sido lançada no grupo
      // por outro participante (dependente do cartão). Fica registrada,
      // mas não vira lançamento — a minha parte já vem do grupo.
      if (!income) {
        GroupPurchase? same;
        ExternalTransaction? replaced;
        var sameDiff = 1 << 30;
        for (final g in groupPurchases) {
          if (g.total != amount) continue;
          final diff = Dates.daysBetween(g.date, day).abs();
          if (diff > toleranceDays) continue;
          // Já coberta por outro item: só um previsto do banco que sumiu
          // nesta leitura (confirmado com outro ID) cede a compra.
          final holder = groupUsedBy[g.budgetTxId];
          final takeOver =
              holder != null &&
              !f.pending &&
              holder.providerPending &&
              !byId.containsKey(holder.externalId);
          if (holder != null && !takeOver) continue;
          final rank = diff * 2 + (takeOver ? 1 : 0);
          if (rank < sameDiff) {
            same = g;
            replaced = takeOver ? holder : null;
            sameDiff = rank;
          }
        }
        if (same != null) {
          final r = replaced;
          if (r != null) {
            putExt(
              r.copyWith(
                status: ExternalTxStatus.superseded,
                matchedTransactionId: null,
              ),
            );
          }
          groupUsedBy[same.budgetTxId] = ext;
          putExt(
            ext.copyWith(
              status: ExternalTxStatus.inGroup,
              matchedTransactionId: same.budgetTxId,
            ),
          );
          inGroup++;
          continue;
        }
      }
      final canCreate =
          connection.linkedAccountId != null || connection.linkedCardId != null;
      if (canCreate && (f.pending || connection.autoImport)) {
        final t = newTransaction(connection, ext, categoryFor);
        putTx(t);
        putExt(
          ext.copyWith(
            status: ExternalTxStatus.imported,
            matchedTransactionId: t.id,
          ),
        );
        f.pending ? scheduled++ : imported++;
      } else {
        putExt(ext);
      }
    }

    return BankSyncResult(
      externals: extOut.values.toList(),
      transactions: [
        for (final t in txOut.values)
          if (!orphans.contains(t.id)) t,
      ],
      deletedTransactionIds: orphans.toList(),
      added: added,
      matched: matched,
      imported: imported,
      scheduled: scheduled,
      confirmed: confirmed,
      removed: removed,
      inGroup: inGroup,
    );
  }
}

/// O que a reconciliação do cartão do grupo deve gravar.
class GroupCardReconcileResult {
  final List<ExternalTransaction> externals;
  final List<FinTransaction> transactions;
  final List<String> deletedTransactionIds;

  /// Lançamentos do banco que passaram a contar pelo grupo.
  final int claimed;

  /// Itens que deixaram de estar no grupo e voltaram ao orçamento.
  final int released;

  const GroupCardReconcileResult({
    this.externals = const [],
    this.transactions = const [],
    this.deletedTransactionIds = const [],
    this.claimed = 0,
    this.released = 0,
  });

  bool get isEmpty =>
      externals.isEmpty &&
      transactions.isEmpty &&
      deletedTransactionIds.isEmpty;
}

/// Mantém em dia a ligação entre os itens do banco do cartão do grupo e as
/// compras que os dependentes lançaram no grupo, nos dois sentidos. Roda
/// sempre que as compartilhadas chegam, porque a ordem dos fatos varia:
/// - o banco trouxe a compra antes de o dependente lançá-la no grupo (ou
///   antes de o app ler o grupo): o lançamento criado pela sincronização
///   sai e o item passa a [ExternalTxStatus.inGroup];
/// - a compra saiu do grupo (excluída, refeita com outro valor ou data): o
///   item volta ao orçamento como a sincronização o lançaria (ou para
///   revisar, se a conexão não lança sozinha).
/// Só mexe em lançamentos criados pela sincronização; o que o usuário
/// lançou ou conciliou à mão, e o que já está no grupo como compra minha,
/// fica como está.
class GroupCardReconcile {
  GroupCardReconcile._();

  static GroupCardReconcileResult plan({
    required List<OpenFinanceConnection> connections,
    required List<ExternalTransaction> externals,
    required List<FinTransaction> transactions,
    required List<GroupPurchase> Function(OpenFinanceConnection c) purchasesFor,
    required String? Function(String description, bool income) categoryFor,
    Set<String> protectedTxIds = const {},
  }) {
    final txById = {for (final t in transactions) t.id: t};
    final extOut = <String, ExternalTransaction>{};
    final txOut = <String, FinTransaction>{};
    final deleted = <String>{};
    var claimed = 0, released = 0;

    bool fits(GroupPurchase g, ExternalTransaction e) =>
        !e.signedAmount.isPositive &&
        g.total == e.signedAmount.abs() &&
        Dates.daysBetween(g.date, e.date).abs() <= BankSync.toleranceDays;

    for (final c in connections) {
      if (c.linkedCardId == null) continue;
      final mine = [
        for (final e in externals)
          if (e.connectionId == c.id) e,
      ];
      if (mine.isEmpty) continue;
      final purchases = {for (final g in purchasesFor(c)) g.budgetTxId: g};
      final used = <String>{};

      // 1. No grupo, mas a compra não está mais lá (ou mudou).
      for (final e in mine) {
        if (e.status != ExternalTxStatus.inGroup) continue;
        final g = purchases[e.matchedTransactionId];
        if (g != null && fits(g, e) && used.add(g.budgetTxId)) continue;
        final canCreate = c.autoImport || e.providerPending;
        if (canCreate) {
          final t = BankSync.newTransaction(c, e, categoryFor);
          txOut[t.id] = t;
          deleted.remove(t.id);
          extOut[e.id] = e.copyWith(
            status: ExternalTxStatus.imported,
            matchedTransactionId: t.id,
          );
        } else {
          extOut[e.id] = e.copyWith(
            status: ExternalTxStatus.pending,
            matchedTransactionId: null,
          );
        }
        released++;
      }

      // 2. Lançado pela sincronização (ou à espera de revisão), mas o
      // dependente já pôs no grupo. Compras minhas já enviadas ao grupo
      // ([protectedTxIds]) ficam.
      final open = <(ExternalTransaction, FinTransaction?)>[
        for (final e in mine)
          if (!extOut.containsKey(e.id))
            if (e.status == ExternalTxStatus.pending)
              (e, null)
            else if (e.status == ExternalTxStatus.imported)
              if (txById[e.matchedTransactionId] case final t?
                  when BankSync.createdBySync(t) &&
                      !protectedTxIds.contains(t.id) &&
                      t.externalId == e.externalId &&
                      t.cardId == c.linkedCardId &&
                      t.type == TransactionType.expense &&
                      t.status != TransactionStatus.cancelled)
                (e, t),
      ]..sort((a, b) => a.$1.date.compareTo(b.$1.date));
      for (final (e, t) in open) {
        GroupPurchase? best;
        var bestDiff = 1 << 30;
        for (final g in purchases.values) {
          if (used.contains(g.budgetTxId) || !fits(g, e)) continue;
          final diff = Dates.daysBetween(g.date, e.date).abs();
          if (diff < bestDiff) {
            best = g;
            bestDiff = diff;
          }
        }
        if (best == null) continue;
        used.add(best.budgetTxId);
        if (t != null) {
          deleted.add(t.id);
          txOut.remove(t.id);
        }
        extOut[e.id] = e.copyWith(
          status: ExternalTxStatus.inGroup,
          matchedTransactionId: best.budgetTxId,
        );
        claimed++;
      }
    }
    return GroupCardReconcileResult(
      externals: extOut.values.toList(),
      transactions: txOut.values.toList(),
      deletedTransactionIds: deleted.toList(),
      claimed: claimed,
      released: released,
    );
  }
}
