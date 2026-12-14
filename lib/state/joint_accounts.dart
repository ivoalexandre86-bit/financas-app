// Conta do casal: conta bancária que fica no servidor e aparece no orçamento
// dos dois. No app ela vira uma conta virtual (`sha_<id>`) e os lançamentos
// dela, transações virtuais (`sha_tx_<id>`), montadas em memória a cada
// carga (nunca gravadas no banco local). As gravações que tocam a conta do
// casal vão para o servidor.

import '../core/money.dart';
import '../domain/engine/financial_engine.dart';
import '../domain/engine/shared_engine.dart' show SharedBudgetSync;
import '../domain/models/entities.dart';
import '../domain/models/enums.dart';
import '../domain/models/shared.dart';

/// Quem grava na conta do casal (o [SharedController], que fala com o
/// servidor).
abstract class JointWriter {
  Future<String> addJointEntry(String accountId, Map<String, Object?> body);
  Future<void> updateJointEntry(String entryId, Map<String, Object?> body);
  Future<void> deleteJointEntry(String entryId);
  Future<void> updateJointAccount(
    String accountId, {
    String? name,
    int? initialBalance,
    int? color,
    bool? archived,
  });

  /// Baixa o estado de novo (o orçamento se atualiza sozinho).
  Future<void> refreshJoint();
}

class JointOverlay {
  JointOverlay._();

  static const _acc = 'sha_';
  static const _tx = 'sha_tx_';

  /// Cor das contas do casal sem cor escolhida.
  static const defaultColor = 0xFFD94C86;

  static bool isAccount(String? id) =>
      id != null && id.startsWith(_acc) && !id.startsWith(_tx);
  static bool isTx(String? id) => id != null && id.startsWith(_tx);
  static String accountKey(String serverId) => '$_acc$serverId';
  static String txKey(String entryId) => '$_tx$entryId';
  static String serverAccountId(String id) => id.substring(_acc.length);
  static String entryId(String id) => id.substring(_tx.length);

  /// Transferência de/para a conta do casal: fica no meu banco e vai ao
  /// servidor como lançamento espelho com esta chave.
  static String transferKey(String txId) => 'tx:$txId';

  /// Pagamento de fatura feito pela conta do casal (espelho no servidor).
  static String invoicePaymentKey(String payId) => 'invpay:$payId';

  /// Lançamento novo vindo do meu orçamento (repetir não duplica).
  static String newKey(String txId) => 'new:$txId';

  /// Os dados sem nada da conta do casal.
  static FinanceData strip(FinanceData d) => _with(
    d,
    accounts: [
      for (final a in d.accounts)
        if (!isAccount(a.id)) a,
    ],
    transactions: [
      for (final t in d.transactions)
        if (!isTx(t.id)) t,
    ],
  );

  /// Os dados com as contas do casal de [s] (e os lançamentos delas).
  static FinanceData apply(FinanceData d, SharedState? s) {
    final accounts = s?.accounts ?? const <JointAccount>[];
    final hasOverlay =
        d.accounts.any((a) => isAccount(a.id)) ||
        d.transactions.any((t) => isTx(t.id));
    if (accounts.isEmpty && !hasOverlay) return d;
    final base = hasOverlay ? strip(d) : d;
    if (accounts.isEmpty) return base;
    final me = s!.userId;
    final localTx = {for (final t in base.transactions) t.id};
    final localPay = {for (final p in base.invoicePayments) p.id};
    bool coveredLocally(JointEntry e) {
      if (e.authorId != me) return false;
      final k = e.sourceKey ?? '';
      if (k.startsWith('tx:')) return localTx.contains(k.substring(3));
      if (k.startsWith('invpay:')) return localPay.contains(k.substring(7));
      return false;
    }

    final virtualAccounts = <Account>[];
    final virtualTx = <FinTransaction>[];
    for (final a in accounts) {
      final id = accountKey(a.id);
      virtualAccounts.add(
        Account(
          id: id,
          name: a.name,
          initialBalance: Money(a.initialBalance),
          color: a.color ?? defaultColor,
          active: !a.archived,
          joint: true,
        ),
      );
      for (final e in a.entries) {
        if (coveredLocally(e)) continue;
        final type = e.income
            ? TransactionType.income
            : TransactionType.expense;
        final created = e.createdAt ?? e.date;
        virtualTx.add(
          FinTransaction(
            id: txKey(e.id),
            type: type,
            amount: Money(e.amount),
            description: e.description,
            categoryId: _categoryFor(base.categories, e.category, type),
            date: e.date,
            dueDate: e.dueDate,
            status: e.completed
                ? TransactionStatus.completed
                : TransactionStatus.pending,
            accountId: id,
            notes: e.authorId == me || e.authorName.isEmpty
                ? ''
                : 'Lançado por ${e.authorName}',
            createdAt: created,
            updatedAt: created,
          ),
        );
      }
    }
    return _with(
      base,
      accounts: [...base.accounts, ...virtualAccounts],
      transactions: [...base.transactions, ...virtualTx],
    );
  }

  /// Corpo do lançamento no servidor para [t].
  static Map<String, Object?> body(
    FinTransaction t,
    FinanceData d, {
    String? sourceKey,
    bool? income,
  }) => {
    'type': (income ?? t.type == TransactionType.income) ? 'income' : 'expense',
    'amount': t.amount.cents,
    'date': ymd(t.date),
    'dueDate': t.dueDate == null ? null : ymd(t.dueDate!),
    'status': t.status == TransactionStatus.completed ? 'completed' : 'pending',
    'description': t.description.trim(),
    'category': d.categoryById[t.categoryId]?.name,
    'sourceKey': ?sourceKey,
  };

  /// Lançamento (e a conta dele) com a chave de origem [key].
  static ({String accountId, JointEntry entry})? bySource(
    SharedState? s,
    String key,
  ) {
    for (final a in s?.accounts ?? const <JointAccount>[]) {
      for (final e in a.entries) {
        if (e.sourceKey == key) return (accountId: a.id, entry: e);
      }
    }
    return null;
  }

  static String ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static String? _categoryFor(
    List<FinCategory> categories,
    String? name,
    TransactionType type,
  ) {
    if (name == null || name.trim().isEmpty) return null;
    final kind = type == TransactionType.income
        ? CategoryKind.income
        : CategoryKind.expense;
    final same = categories
        .where((c) => SharedBudgetSync.sameName(c.name, name))
        .toList();
    return (same.where((c) => c.kind == kind).firstOrNull ?? same.firstOrNull)
        ?.id;
  }

  static FinanceData _with(
    FinanceData d, {
    required List<Account> accounts,
    required List<FinTransaction> transactions,
  }) => FinanceData(
    accounts: accounts,
    cards: d.cards,
    categories: d.categories,
    projects: d.projects,
    transactions: transactions,
    recurringRules: d.recurringRules,
    installmentGroups: d.installmentGroups,
    invoicePayments: d.invoicePayments,
    settings: d.settings,
    monthClosings: d.monthClosings,
  );
}
