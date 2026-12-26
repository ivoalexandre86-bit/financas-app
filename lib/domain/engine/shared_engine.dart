import '../../core/dates.dart';
import '../../core/money.dart';
import '../models/entities.dart';
import '../models/shared.dart';
import 'financial_engine.dart';
import 'other_entries_engine.dart';
import 'recurrence.dart';

/// Cálculos das despesas compartilhadas (mesmas regras do servidor).
class ShareMath {
  /// Divide [total] conforme [shares] (userId → pontos-base) sem perder
  /// centavos: piso de cada parte + centavos restantes para as maiores
  /// frações (empate: ordem de [order], ou de inserção).
  static List<ShareAllocation> allocate(
    int total,
    Map<String, int> shares, {
    List<String>? order,
  }) {
    final ids = [
      ...?order?.where((id) => (shares[id] ?? 0) > 0),
      ...shares.keys.where(
        (id) => (shares[id] ?? 0) > 0 && !(order?.contains(id) ?? false),
      ),
    ];
    final amounts = <String, int>{};
    final rests = <String, int>{};
    for (final id in ids) {
      final exact = total * shares[id]!;
      amounts[id] = exact ~/ fullBp;
      rests[id] = exact % fullBp;
    }
    var left = total - amounts.values.fold(0, (a, b) => a + b);
    final byRest = [...ids]
      ..sort((a, b) {
        final c = rests[b]!.compareTo(rests[a]!);
        return c != 0 ? c : ids.indexOf(a).compareTo(ids.indexOf(b));
      });
    for (final id in byRest) {
      if (left <= 0) break;
      amounts[id] = amounts[id]! + 1;
      left--;
    }
    return [
      for (final id in ids) ShareAllocation(id, shares[id]!, amounts[id]!),
    ];
  }

  /// Mensagem de erro, ou `null` quando a configuração é válida.
  static String? checkPercentages(Map<String, int> p, List<String> activeIds) {
    var sum = 0;
    for (final e in p.entries) {
      if (e.value < 0 || e.value > fullBp) return 'Percentual inválido';
      if (e.value == 0) continue;
      if (!activeIds.contains(e.key)) {
        return 'Só participantes do grupo (ou convidados) podem ter percentual';
      }
      sum += e.value;
    }
    if (sum != fullBp) {
      return 'A soma dos percentuais deve ser 100% (está em ${bpLabel(sum)})';
    }
    return null;
  }

  /// Partes iguais entre [ids] (centésimos que sobram vão para os primeiros).
  static Map<String, int> equal(List<String> ids) {
    if (ids.isEmpty) return {};
    final base = fullBp ~/ ids.length;
    var rest = fullBp - base * ids.length;
    return {for (final id in ids) id: base + (rest-- > 0 ? 1 : 0)};
  }
}

String _norm(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().trim().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ');
}

/// O que uma pessoa me deve nas compras divididas de uma fatura que eu já
/// paguei: uma linha "a receber" por pessoa e fatura no orçamento.
class InvoiceReceivable {
  final String id;
  final String userId;
  final String userName;
  final Invoice invoice;

  /// Data do último pagamento da fatura (mês em que a linha aparece).
  final DateTime date;
  final List<(SharedExpense, int)> items;

  /// O que ela já me pagou nas compras desta fatura.
  final List<SharePayment> received;
  const InvoiceReceivable({
    required this.id,
    required this.userId,
    required this.userName,
    required this.invoice,
    required this.date,
    required this.items,
    this.received = const [],
  });

  int get total => items.fold(0, (a, i) => a + i.$2);
}

/// Integração das despesas compartilhadas com o orçamento de cada usuário.
///
/// A despesa original fica **uma vez** no orçamento de quem a pagou. Os
/// demais recebem só a sua parte; quem pagou recebe os reembolsos. Os ids são
/// fixos (`sh_…`), então recalcular é idempotente e nunca duplica:
///
/// * participante: `sh_pr_<despesa>` = parte em aberto (pendente, no
///   vencimento) e `sh_pp_<pagamento>` = cada pagamento feito (concluído).
/// * quem pagou: `sh_rr_<despesa>_<pessoa>` = reembolso a receber (previsto)
///   e `sh_rp_<pagamento>` = reembolso recebido (concluído).
/// * quem pagou, quando a despesa conta só pela minha parte:
///   `sh_rf_<cartão>_<fatura>_<pessoa>` = o que ela deve na fatura já paga
///   (previsto). Tem parte zero: é dinheiro a receber, não receita.
///
/// Acertos não geram lançamentos próprios: eles só quitam partes (viram
/// pagamentos), evitando contar o mesmo dinheiro duas vezes.
class SharedBudgetSync {
  static const sharedCategoryId = 'cat_shared_expenses';
  static const reimbursementCategoryId = OtherSync.reimbursementCategoryId;

  static bool isDerived(String id) => id.startsWith('sh_');

  /// Id da despesa compartilhada de um lançamento derivado.
  static String? expenseIdOf(String txId, SharedState s) {
    if (txId.startsWith('sh_pr_')) return txId.substring(6);
    if (txId.startsWith('sh_rr_')) {
      final rest = txId.substring(6);
      final i = rest.indexOf('_');
      return i < 0 ? rest : rest.substring(0, i);
    }
    if (txId.startsWith('sh_pp_') || txId.startsWith('sh_rp_')) {
      final pid = txId.substring(6);
      for (final e in s.allExpenses) {
        if (e.payments.any((p) => p.id == pid)) return e.id;
      }
    }
    return null;
  }

  /// O que falta receber dos outros nas faturas já pagas, por pessoa e
  /// fatura. [where] limita às despesas que contam só pela minha parte (as
  /// demais já têm a própria linha `sh_rr_`). [settled] inclui quem já me
  /// pagou tudo (linha sem itens em aberto, só com o que foi recebido).
  static List<InvoiceReceivable> invoiceReceivables({
    required SharedState state,
    required FinancialEngine engine,
    bool Function(SharedExpense e)? where,
    bool settled = false,
  }) {
    final me = state.userId;
    final paidCards = {for (final p in engine.data.invoicePayments) p.cardId};
    if (me.isEmpty || paidCards.isEmpty) return const [];
    final bySource = <String, (ShareGroup, SharedExpense)>{};
    final occ = RegExp(r'^r:(.+):(\d{4}-\d{2}-\d{2})$');
    for (final g in state.groups) {
      for (final e in g.expenses) {
        final key = e.sourceKey;
        if (e.ownerId != me || e.isDeleted || key == null) continue;
        if (e.outstanding <= 0 && !(settled && e.payments.isNotEmpty)) continue;
        if (where != null && !where(e)) continue;
        final m = occ.firstMatch(key);
        if (m == null) {
          bySource[FinancialEngine.txKey(key)] = (g, e);
          continue;
        }
        final date = Dates.fromIso(m[2]!);
        final rules = engine.data.recurringRules;
        for (final id in OwnerReconcile.ruleChain(m[1]!, rules)) {
          bySource[FinancialEngine.occurrenceKey(id, date)] = (g, e);
        }
      }
    }
    if (bySource.isEmpty) return const [];
    final out = <InvoiceReceivable>[];
    final seen = <String>{};
    for (final card in engine.data.cards) {
      if (!paidCards.contains(card.id)) continue;
      for (final inv in engine.invoicesForCard(card)) {
        if (!inv.paid.isPositive) continue;
        final owed = <String, List<(SharedExpense, int)>>{};
        final received = <String, List<SharePayment>>{};
        final names = <String, String>{};
        for (final t in inv.transactions) {
          final hit =
              bySource[FinancialEngine.txKey(t.id)] ??
              (t.recurringId != null && t.occurrenceDate != null
                  ? bySource[FinancialEngine.occurrenceKey(
                      t.recurringId!,
                      t.occurrenceDate!,
                    )]
                  : null);
          if (hit == null || !seen.add(hit.$2.id)) continue;
          for (final s in hit.$2.shares) {
            if (s.userId == me) continue;
            final paid = [
              for (final p in hit.$2.payments)
                if (p.userId == s.userId) p,
            ];
            if (s.outstanding <= 0 && !(settled && paid.isNotEmpty)) continue;
            final items = owed[s.userId] ??= [];
            if (s.outstanding > 0) items.add((hit.$2, s.outstanding));
            (received[s.userId] ??= []).addAll(paid);
            names[s.userId] ??= hit.$1.nameOf(s.userId);
          }
        }
        for (final MapEntry(key: user, value: items) in owed.entries) {
          out.add(
            InvoiceReceivable(
              id:
                  '${FinancialEngine.othersReceivablePrefix}'
                  '${card.id}_${inv.key}_$user',
              userId: user,
              userName: names[user]!,
              invoice: inv,
              date: inv.payments
                  .map((p) => p.date)
                  .reduce((a, b) => a.isAfter(b) ? a : b),
              items: items,
              received: received[user]!,
            ),
          );
        }
      }
    }
    return out;
  }

  /// Linhas do orçamento de [list] ([invoiceReceivables]).
  static List<FinTransaction> receivableLines(
    List<InvoiceReceivable> list,
    String accountId,
  ) => [
    for (final r in list)
      FinTransaction(
        id: r.id,
        type: TransactionType.income,
        amount: Money(r.total),
        description: 'A receber de ${r.userName} – ${r.invoice.title}',
        categoryId: reimbursementCategoryId,
        date: r.date,
        accountId: accountId,
        notes:
            'Parte de ${r.userName} em ${r.items.length} '
            '${r.items.length == 1 ? 'compra dividida' : 'compras divididas'} '
            'da fatura. Não conta como receita.',
        status: TransactionStatus.planned,
      ),
  ];

  static List<FinCategory> missingCategories(List<FinCategory> existing) {
    final ids = existing.map((c) => c.id).toSet();
    return [
      if (!ids.contains(sharedCategoryId))
        FinCategory(
          id: sharedCategoryId,
          name: 'Despesas compartilhadas',
          kind: CategoryKind.expense,
          icon: 'people',
          color: 0xFF5C6BC0,
        ),
      if (!ids.contains(reimbursementCategoryId))
        FinCategory(
          id: reimbursementCategoryId,
          name: 'Reembolsos',
          kind: CategoryKind.income,
          color: 0xFF7CB342,
        ),
    ];
  }

  /// Mesmo nome, ignorando maiúsculas, acentos e espaços extras.
  static bool sameName(String a, String b) => _norm(a) == _norm(b);

  /// Nome normalizado (sem acentos, maiúsculas e espaços extras).
  static String foldName(String s) => _norm(s);

  /// Categoria do meu orçamento com o mesmo nome da categoria do grupo.
  static String categoryFor(String groupCategory, List<FinCategory> mine) {
    final n = _norm(groupCategory);
    return mine
            .where((c) => c.kind == CategoryKind.expense && _norm(c.name) == n)
            .firstOrNull
            ?.id ??
        sharedCategoryId;
  }

  static List<FinTransaction> desired({
    required SharedState state,
    required List<FinCategory> categories,
    required String accountId,
    SharedBudgetMode mode = SharedBudgetMode.total,
    bool Function(SharedExpense e)? partOnly,
  }) {
    final me = state.userId;
    final out = <FinTransaction>[];
    for (final g in state.groups) {
      for (final e in g.expenses) {
        if (e.ownerId == me) {
          // Só a minha parte (o modo, ou compra no cartão do grupo): a
          // despesa conta só pela minha parte (FinancialEngine.budgetShares)
          // e a parte dos outros fica fora do orçamento. O que já recebi
          // entra na conta (saldo) como reembolso, sem contar como receita.
          final only =
              mode == SharedBudgetMode.mine || (partOnly?.call(e) ?? false);
          for (final s in e.shares) {
            if (s.isPayer) continue;
            final name = g.nameOf(s.userId);
            for (final p in e.payments.where((p) => p.userId == s.userId)) {
              out.add(
                FinTransaction(
                  id: 'sh_rp_${p.id}',
                  type: TransactionType.income,
                  amount: Money(p.amount),
                  description: 'Reembolso $name – ${e.description}',
                  categoryId: reimbursementCategoryId,
                  date: p.date,
                  accountId: accountId,
                  notes:
                      'Despesa compartilhada · ${g.name}'
                      '${p.note.isEmpty ? '' : ' · ${p.note}'}',
                  status: TransactionStatus.completed,
                ),
              );
            }
            if (!only && !e.isDeleted && s.outstanding > 0) {
              out.add(
                FinTransaction(
                  id: 'sh_rr_${e.id}_${s.userId}',
                  type: TransactionType.income,
                  amount: Money(s.outstanding),
                  description: 'A receber de $name – ${e.description}',
                  categoryId: reimbursementCategoryId,
                  date: e.cashDate,
                  accountId: accountId,
                  notes:
                      'Despesa compartilhada · ${g.name} · '
                      '${bpLabel(s.bp)} de ${Money(e.total).format()}',
                  status: TransactionStatus.planned,
                ),
              );
            }
          }
        } else {
          final s = e.shareOf(me);
          if (s == null) continue;
          final cat = categoryFor(e.categoryName, categories);
          final payer = g.nameOf(e.ownerId);
          for (final p in e.payments.where((p) => p.userId == me)) {
            out.add(
              FinTransaction(
                id: 'sh_pp_${p.id}',
                type: TransactionType.expense,
                amount: Money(p.amount),
                description: '${e.description} (minha parte)',
                categoryId: cat,
                date: p.date,
                accountId: accountId,
                notes:
                    'Despesa compartilhada · ${g.name} · paga a $payer'
                    '${p.note.isEmpty ? '' : ' · ${p.note}'}',
                status: TransactionStatus.completed,
              ),
            );
          }
          if (!e.isDeleted && s.outstanding > 0) {
            out.add(
              FinTransaction(
                id: 'sh_pr_${e.id}',
                type: TransactionType.expense,
                amount: Money(s.outstanding),
                description: '${e.description} (minha parte)',
                categoryId: cat,
                date: e.cashDate,
                dueDate: e.cashDate,
                accountId: accountId,
                notes:
                    'Despesa compartilhada · ${g.name} · ${bpLabel(s.bp)} de '
                    '${Money(e.total).format()} · a pagar a $payer',
                status: TransactionStatus.pending,
              ),
            );
          }
        }
      }
    }
    return out;
  }

  /// (gravar, excluir) para alinhar o orçamento com [desired]. Lançamentos
  /// já concluídos de grupos que deixei de ver ficam (o dinheiro já saiu).
  static (List<FinTransaction>, List<String>) diff({
    required List<FinTransaction> existing,
    required List<FinTransaction> desired,
    SharedBudgetMode mode = SharedBudgetMode.total,
  }) {
    final current = {
      for (final t in existing)
        if (isDerived(t.id)) t.id: t,
    };
    final puts = <FinTransaction>[];
    for (final t in desired) {
      final old = current.remove(t.id);
      if (old == null) {
        puts.add(t);
      } else if (!_same(old, t)) {
        puts.add(
          FinTransaction.fromJson({
            ...t.toJson(),
            'createdAt': old.createdAt.toIso8601String(),
          }),
        );
      }
    }
    final deletes = [
      for (final t in current.values)
        if (!(t.status == TransactionStatus.completed &&
            (t.id.startsWith('sh_pp_') ||
                (t.id.startsWith('sh_rp_') && mode == SharedBudgetMode.total))))
          t.id,
    ];
    return (puts, deletes);
  }

  /// Despesas compartilhadas que eu paguei, para lançar só a minha parte:
  /// chave do lançamento de origem → (minha parte, total). Ver
  /// [FinancialEngine.budgetShares].
  ///
  /// [where] limita às despesas escolhidas (padrão: todas). Os reembolsos
  /// já recebidos delas (`sh_rp_…`) entram com parte zero: mexem no saldo
  /// da conta, não no orçamento.
  static Map<String, (int, int)> budgetShares({
    required SharedState state,
    required List<RecurringRule> rules,
    bool Function(SharedExpense e)? where,
  }) {
    final me = state.userId;
    final out = <String, (int, int)>{};
    if (me.isEmpty) return out;
    for (final g in state.groups) {
      for (final e in g.expenses) {
        final key = e.sourceKey;
        if (e.ownerId != me || e.isDeleted || key == null || e.total <= 0) {
          continue;
        }
        if (where != null && !where(e)) continue;
        for (final p in e.payments) {
          if (p.userId != me && p.amount > 0) {
            out[FinancialEngine.txKey('sh_rp_${p.id}')] = (0, p.amount);
          }
        }
        final part = (e.allocationOf(me)?.amount ?? 0, e.total);
        final occ = RegExp(r'^r:(.+):(\d{4}-\d{2}-\d{2})$').firstMatch(key);
        if (occ == null) {
          out[FinancialEngine.txKey(key)] = part;
          continue;
        }
        final date = Dates.fromIso(occ[2]!);
        for (final id in OwnerReconcile.ruleChain(occ[1]!, rules)) {
          out[FinancialEngine.occurrenceKey(id, date)] = part;
        }
      }
    }
    return out;
  }

  static bool _same(FinTransaction a, FinTransaction b) {
    Map<String, Object?> k(FinTransaction t) => Map.of(t.toJson())
      ..remove('createdAt')
      ..remove('updatedAt');
    final ka = k(a), kb = k(b);
    return ka.length == kb.length && ka.keys.every((x) => ka[x] == kb[x]);
  }
}

/// Dados de uma despesa a enviar ao servidor (criação ou atualização).
class ShareSource {
  final String groupId;
  final String sourceKey;
  final String description;
  final int total;
  final DateTime date;
  final DateTime? dueDate;
  final String source;
  final String? recurrenceId;
  final DateTime? occurrenceDate;
  const ShareSource({
    required this.groupId,
    required this.sourceKey,
    required this.description,
    required this.total,
    required this.date,
    this.dueDate,
    required this.source,
    this.recurrenceId,
    this.occurrenceDate,
  });

  Map<String, Object?> toJson() => {
    'groupId': groupId,
    'sourceKey': sourceKey,
    'description': description,
    'total': total,
    'date': Dates.toIso(date),
    'dueDate': dueDate == null ? null : Dates.toIso(dueDate!),
    'source': source,
    'recurrenceId': ?recurrenceId,
    'occurrenceDate': occurrenceDate == null
        ? null
        : Dates.toIso(occurrenceDate!),
  };

  bool sameAs(SharedExpense e) =>
      e.total == total &&
      e.description == description &&
      Dates.toIso(e.date) == Dates.toIso(date) &&
      (e.dueDate == null ? null : Dates.toIso(e.dueDate!)) ==
          (dueDate == null ? null : Dates.toIso(dueDate!));
}

/// O que mudou no meu orçamento e precisa subir para as despesas que eu
/// compartilhei: valor/data editados, lançamento excluído, novas ocorrências
/// de recorrências compartilhadas.
class OwnerReconcile {
  /// Meses à frente em que as ocorrências recorrentes já ficam lançadas
  /// (aparecem na projeção de todos os participantes).
  static const horizonMonths = 12;

  static String recurringKey(String ruleId, DateTime d) =>
      'r:$ruleId:${Dates.toIso(d)}';

  /// Dados de origem de um lançamento meu.
  static ShareSource sourceOf(
    FinancialEngine engine,
    FinTransaction t, {
    required String groupId,
    String? sourceKey,
    String? recurrenceId,
  }) {
    final cash = engine.cashDate(t);
    return ShareSource(
      groupId: groupId,
      sourceKey: sourceKey ?? t.id,
      description: t.description,
      total: t.amount.cents,
      date: t.date,
      dueDate: t.isCardTransaction ? cash : (t.shownDueDate ?? cash),
      source: recurrenceId != null
          ? 'recurring'
          : t.isCardTransaction
          ? 'card'
          : t.externalId != null
          ? 'import'
          : 'account',
      recurrenceId: recurrenceId,
      occurrenceDate: recurrenceId != null ? t.occurrenceDate : null,
    );
  }

  /// Regras recorrentes que descendem de [ruleId] (edições "só futuras"
  /// criam uma nova versão da regra).
  static Set<String> ruleChain(String ruleId, List<RecurringRule> rules) {
    final ids = {ruleId};
    var grew = true;
    while (grew) {
      grew = false;
      for (final r in rules) {
        if (r.previousRuleId != null &&
            ids.contains(r.previousRuleId) &&
            ids.add(r.id)) {
          grew = true;
        }
      }
    }
    return ids;
  }

  /// Primeira versão da regra [ruleId] (sobe por `previousRuleId`). Todas
  /// as versões de uma mesma recorrência têm a mesma raiz.
  static String lineageRoot(String ruleId, List<RecurringRule> rules) {
    final byId = {for (final r in rules) r.id: r};
    var cur = ruleId;
    final seen = <String>{};
    while (seen.add(cur)) {
      final prev = byId[cur]?.previousRuleId;
      if (prev == null || !byId.containsKey(prev)) {
        // Versão anterior excluída do orçamento: ainda assim é a raiz.
        return prev ?? cur;
      }
      cur = prev;
    }
    return cur;
  }

  /// Todas as versões (anteriores e posteriores) da regra [ruleId].
  static Set<String> lineage(String ruleId, List<RecurringRule> rules) {
    final root = lineageRoot(ruleId, rules);
    return {...ruleChain(root, rules), ruleId};
  }

  /// (regra, data da ocorrência) de uma chave `r:<regra>:<aaaa-mm-dd>`.
  static (String, String)? parseRecurringKey(String? key) {
    if (key == null || !key.startsWith('r:')) return null;
    final i = key.lastIndexOf(':');
    if (i <= 2) return null;
    return (key.substring(2, i), key.substring(i + 1));
  }

  /// Recorrências compartilhadas por mim no mesmo grupo que são a mesma
  /// conta: versões da mesma regra (edições "esta e as próximas") ou com a
  /// mesma descrição (a mesma conta tornada recorrente mais de uma vez).
  /// Fica a mais antiga; as outras geram lançamentos em dobro e devem ser
  /// encerradas. Retorna os ids a encerrar.
  static List<String> duplicateRecurrences({
    required SharedState state,
    required List<RecurringRule> rules,
  }) => [
    for (final g in state.groups)
      if (g.myRole.canManage)
        ...() {
          final x = _SeriesIndex(g, state.userId, rules);
          return [
            for (final r in x.mine)
              if (x.canonicalOf(r).id != r.id) r.id,
          ];
        }(),
  ];

  /// Recorrência que vale para a mesma conta de [r] (a mais antiga), dentro
  /// do grupo [g].
  static ShareRecurrence canonicalOf(
    ShareGroup g,
    String me,
    List<RecurringRule> rules,
    ShareRecurrence r,
  ) => _SeriesIndex(g, me, rules).canonicalOf(r);

  /// (criar/atualizar, excluir ids das despesas).
  ///
  /// Além de acompanhar o orçamento, conserta lançamentos repetidos: cada
  /// ocorrência de uma recorrência fica uma vez só no grupo (a que tem
  /// pagamento, ou a da recorrência mais antiga), mesmo que a mesma conta
  /// tenha sido compartilhada mais de uma vez.
  static (List<ShareSource>, List<String>) plan({
    required SharedState state,
    required FinancialEngine engine,
    DateTime? today,
  }) {
    final me = state.userId;
    final now = Dates.dateOnly(today ?? engine.today);
    final until = YearMonth.of(now).add(horizonMonths).lastDay;
    final txs = engine.transactionsUntil(until);
    final rules = engine.data.recurringRules;
    final ruleById = {for (final r in rules) r.id: r};
    final byId = {for (final t in engine.data.transactions) t.id: t};
    final upserts = <ShareSource>[];
    final deletes = <String>{};
    for (final g in state.groups) {
      if (!g.myRole.canManage) continue;
      final mine = g.liveExpenses
          .where((e) => e.ownerId == me && e.sourceKey != null)
          .toList();
      final byKey = {for (final e in mine) e.sourceKey!: e};
      // Lançamentos avulsos.
      for (final e in mine.where((e) => e.recurrenceId == null)) {
        if (parseRecurringKey(e.sourceKey) != null) continue;
        final t = byId[e.sourceKey];
        if (t == null || t.status == TransactionStatus.cancelled) {
          deletes.add(e.id);
          continue;
        }
        final s = sourceOf(engine, t, groupId: g.id);
        if (!s.sameAs(e)) upserts.add(s);
      }
      // Recorrências: uma por conta (a mais antiga); as repetidas saem.
      final x = _SeriesIndex(g, me, rules);
      final valid = {for (final r in x.mine) x.canonicalOf(r).id};
      final extra = {
        for (final r in x.mine)
          if (!valid.contains(r.id)) r.id,
      };
      // Mensal: uma por mês (versões podem ter mudado o dia); senão por data.
      String occKey(String series, String ruleId, String iso) {
        final r = ruleById[ruleId];
        final monthly = r != null && Recurrence.step(r).$1 > 0;
        return monthly
            ? '$series|${YearMonth.of(Dates.fromIso(iso))}'
            : '$series|$iso';
      }

      // Ocorrências já no grupo, por (conta, mês ou data).
      final byOcc = <String, List<SharedExpense>>{};
      for (final e in mine) {
        final k = parseRecurringKey(e.sourceKey);
        if (k == null) continue;
        // Da recorrência repetida e sem pagamento: sai (ela é encerrada).
        if (extra.contains(e.recurrenceId) && e.payments.isEmpty) {
          deletes.add(e.id);
          continue;
        }
        final series = x.seriesOfExpense(e, k.$1);
        (byOcc[occKey(series, k.$1, k.$2)] ??= []).add(e);
      }
      final keeper = <String, SharedExpense>{};
      byOcc.forEach((k, list) {
        int rank(SharedExpense e) => e.payments.isNotEmpty
            ? 0
            : valid.contains(e.recurrenceId)
            ? 1
            : 2;
        list.sort((a, b) {
          final r = rank(a).compareTo(rank(b));
          return r != 0 ? r : a.id.compareTo(b.id);
        });
        keeper[k] = list.first;
        for (final e in list.skip(1)) {
          if (e.payments.isEmpty) deletes.add(e.id);
        }
      });
      for (final r in x.mine.where((r) => valid.contains(r.id))) {
        final series = x.seriesOf(r);
        final chain = lineage(r.sourceRuleId!, rules);
        final from = YearMonth.of(r.createdAt?.toLocal() ?? now).firstDay;
        final wanted = <String>{};
        final skipped = <String>{};
        for (final t in txs) {
          if (t.recurringId == null || !chain.contains(t.recurringId)) continue;
          final occ = t.occurrenceDate ?? t.date;
          if (occ.isBefore(from) || occ.isAfter(until)) continue;
          if (t.status == TransactionStatus.cancelled) {
            skipped.add(occKey(series, t.recurringId!, Dates.toIso(occ)));
            continue;
          }
          // Lançamento avulso que virou recorrente: a 1ª ocorrência já está
          // no grupo como despesa avulsa (com os pagamentos dela).
          final single = byKey[t.id];
          if (single != null && single.recurrenceId == null) continue;
          final key = recurringKey(r.sourceRuleId!, occ);
          final ok = occKey(series, t.recurringId!, Dates.toIso(occ));
          // Duas ocorrências da mesma regra caindo na mesma chave (não
          // acontece em regra mensal): a 2ª fica pela data exata.
          final cur = wanted.add(ok) ? keeper[ok] : null;
          final s = sourceOf(
            engine,
            t,
            groupId: g.id,
            sourceKey: key,
            recurrenceId: r.id,
          );
          if (cur == null) {
            // Excluída do grupo só esta ocorrência: não volta.
            if (byKey[key] != null) {
              if (!s.sameAs(byKey[key]!)) upserts.add(s);
              continue;
            }
            if (r.skippedKeys.contains(key) || r.paused) continue;
            upserts.add(s);
          } else if (cur.sourceKey == key && cur.recurrenceId == r.id) {
            if (!s.sameAs(cur)) upserts.add(s);
          }
          // Outra chave (ex.: de uma recorrência já encerrada, com
          // pagamento): fica como está, sem criar outra.
        }
        // Ocorrências futuras que deixaram de existir (regra encerrada,
        // ocorrência cancelada) e ainda não têm pagamento. A pulada no
        // orçamento sai também quando a compra já passou mas a fatura (ou o
        // vencimento) ainda não: ninguém deve a parte de algo que não virá.
        for (final e in mine.where((e) => e.recurrenceId == r.id)) {
          final k = parseRecurringKey(e.sourceKey);
          final ok = k == null
              ? null
              : occKey(x.seriesOfExpense(e, k.$1), k.$1, k.$2);
          if (!wanted.contains(ok) &&
              (e.date.isAfter(now) ||
                  (skipped.contains(ok) && e.cashDate.isAfter(now))) &&
              e.payments.isEmpty) {
            deletes.add(e.id);
          }
        }
      }
    }
    return (upserts, deletes.toList());
  }
}

/// Agrupa as recorrências de um grupo que são a mesma conta: mesma regra do
/// orçamento (qualquer versão) ou mesma descrição.
class _SeriesIndex {
  final List<ShareRecurrence> mine;
  final List<RecurringRule> rules;
  final _parent = <String, String>{};
  final _roots = <String, String>{};
  final _canonical = <String, ShareRecurrence>{};

  _SeriesIndex(ShareGroup g, String me, this.rules)
    : mine =
          g.recurrences
              .where((r) => r.ownerId == me && r.sourceRuleId != null)
              .toList()
            ..sort((a, b) {
              final ca = a.createdAt, cb = b.createdAt;
              if (ca != null && cb != null && ca != cb) {
                return ca.compareTo(cb);
              }
              if (ca == null && cb != null) return 1;
              if (cb == null && ca != null) return -1;
              return a.id.compareTo(b.id);
            }) {
    for (final r in mine) {
      _union('rec:${r.id}', 'root:${_root(r.sourceRuleId!)}');
      final d = SharedBudgetSync.foldName(r.description);
      if (d.isNotEmpty) _union('rec:${r.id}', 'desc:$d');
    }
    for (final r in mine) {
      _canonical.putIfAbsent(seriesOf(r), () => r);
    }
  }

  String _root(String ruleId) =>
      _roots[ruleId] ??= OwnerReconcile.lineageRoot(ruleId, rules);

  String _find(String a) {
    _parent.putIfAbsent(a, () => a);
    var r = a;
    while (_parent[r] != r) {
      r = _parent[r]!;
    }
    return r;
  }

  void _union(String a, String b) {
    final ra = _find(a), rb = _find(b);
    if (ra != rb) _parent[rb] = ra;
  }

  String seriesOf(ShareRecurrence r) => _find('rec:${r.id}');

  ShareRecurrence canonicalOf(ShareRecurrence r) =>
      _canonical[seriesOf(r)] ?? r;

  /// Conta de uma ocorrência: a da regra dela; se a regra não é de nenhuma
  /// recorrência ativa, a da descrição.
  String seriesOfExpense(SharedExpense e, String ruleId) {
    final byRule = 'root:${_root(ruleId)}';
    if (_parent.containsKey(byRule)) return _find(byRule);
    final byDesc = 'desc:${SharedBudgetSync.foldName(e.description)}';
    if (_parent.containsKey(byDesc)) return _find(byDesc);
    return byRule;
  }
}

// Relatórios ------------------------------------------------------------------

class SharedFilter {
  final String? groupId;
  final String? ownerId;
  final String? participantId;
  final String? category;
  final YearMonth? from;
  final YearMonth? to;
  final PayStatus? status;
  const SharedFilter({
    this.groupId,
    this.ownerId,
    this.participantId,
    this.category,
    this.from,
    this.to,
    this.status,
  });

  bool get isEmpty =>
      groupId == null &&
      ownerId == null &&
      participantId == null &&
      category == null &&
      from == null &&
      to == null &&
      status == null;

  SharedFilter copyWith({
    Object? groupId = _u,
    Object? ownerId = _u,
    Object? participantId = _u,
    Object? category = _u,
    Object? from = _u,
    Object? to = _u,
    Object? status = _u,
  }) => SharedFilter(
    groupId: groupId == _u ? this.groupId : groupId as String?,
    ownerId: ownerId == _u ? this.ownerId : ownerId as String?,
    participantId: participantId == _u
        ? this.participantId
        : participantId as String?,
    category: category == _u ? this.category : category as String?,
    from: from == _u ? this.from : from as YearMonth?,
    to: to == _u ? this.to : to as YearMonth?,
    status: status == _u ? this.status : status as PayStatus?,
  );

  /// Situação considerada: a do participante filtrado, ou da despesa.
  PayStatus statusOf(SharedExpense e) => participantId == null
      ? e.status
      : e.shareOf(participantId!)?.status ?? PayStatus.paid;

  bool matches(SharedExpense e) {
    if (e.isDeleted) return false;
    if (groupId != null && e.groupId != groupId) return false;
    if (ownerId != null && e.ownerId != ownerId) return false;
    if (participantId != null && e.allocationOf(participantId!) == null) {
      return false;
    }
    if (category != null && e.categoryName != category) return false;
    final m = e.month;
    if (from != null && m < from!) return false;
    if (to != null && m > to!) return false;
    if (status != null && statusOf(e) != status) return false;
    return true;
  }
}

const _u = Object();

/// Totais por participante.
class ParticipantTotals {
  int owed = 0;
  int paid = 0; // inclui a parte de quem pagou a conta
  int outstanding = 0;

  /// Valor que este participante pagou de contas inteiras do grupo.
  int fronted = 0;
}

class SharedTotals {
  int total = 0;
  int count = 0;
  int outstanding = 0;
  final Map<String, ParticipantTotals> byUser = {};
  final Map<String, int> byCategory = {};

  ParticipantTotals user(String id) => byUser[id] ??= ParticipantTotals();

  void add(SharedExpense e) {
    total += e.total;
    count++;
    outstanding += e.outstanding;
    byCategory[e.categoryName] = (byCategory[e.categoryName] ?? 0) + e.total;
    user(e.ownerId).fronted += e.total;
    for (final s in e.shares) {
      final u = user(s.userId);
      u.owed += s.owed;
      u.paid += s.settled;
      u.outstanding += s.outstanding;
    }
  }
}

class SharedReport {
  static List<SharedExpense> filter(SharedState s, SharedFilter f) =>
      s.allExpenses.where(f.matches).toList()
        ..sort((a, b) => a.cashDate.compareTo(b.cashDate));

  static SharedTotals totals(Iterable<SharedExpense> list) {
    final t = SharedTotals();
    list.forEach(t.add);
    return t;
  }

  static Map<YearMonth, SharedTotals> byMonth(Iterable<SharedExpense> list) {
    final out = <YearMonth, SharedTotals>{};
    for (final e in list) {
      (out[e.month] ??= SharedTotals()).add(e);
    }
    return Map.fromEntries(
      out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
  }

  /// Saldo entre pares: quanto [debtor] ainda deve a [creditor] (positivo)
  /// nas despesas pagas por [creditor].
  static int owedBetween(
    Iterable<SharedExpense> list,
    String debtor,
    String creditor,
  ) => list
      .where((e) => !e.isDeleted && e.ownerId == creditor)
      .fold(0, (a, e) => a + (e.shareOf(debtor)?.outstanding ?? 0));
}

// Simulação --------------------------------------------------------------------

/// Nova despesa recorrente hipotética da simulação.
class SimSharedItem {
  final String description;
  final String categoryId;
  final int monthly;
  const SimSharedItem(this.description, this.categoryId, this.monthly);
}

/// Cenário de simulação das despesas compartilhadas. Nada aqui altera dados
/// reais: o resultado é calculado em memória a partir das despesas do grupo.
class SharedScenario {
  /// Percentuais simulados por categoria do grupo (userId → bp). Pessoas
  /// hipotéticas usam ids começando com `sim:`.
  final Map<String, Map<String, int>> percentages;

  /// Participantes (reais ou hipotéticos) do cenário.
  final List<String> participants;

  /// Variação dos valores por categoria (ex.: 1.1 = +10%). Ausente = 1.
  final Map<String, double> scale;
  final double globalScale;
  final List<SimSharedItem> extra;

  const SharedScenario({
    required this.percentages,
    required this.participants,
    this.scale = const {},
    this.globalScale = 1,
    this.extra = const [],
  });

  /// Cenário inicial = configuração atual do grupo.
  factory SharedScenario.of(ShareGroup g) => SharedScenario(
    percentages: {
      for (final c in g.activeCategories) c.id: Map.of(c.percentages),
    },
    participants: g.splitIds,
  );

  String? error(ShareGroup g) {
    for (final c in g.activeCategories) {
      final p = percentages[c.id] ?? const {};
      final e = ShareMath.checkPercentages(p, participants);
      if (e != null) return '${c.name}: $e';
    }
    return null;
  }
}

class SimMonth {
  final YearMonth month;
  int currentTotal = 0;
  int simTotal = 0;
  final Map<String, int> current = {};
  final Map<String, int> sim = {};
  SimMonth(this.month);
}

class SharedSimulation {
  /// Compara, mês a mês, a responsabilidade de cada participante hoje e no
  /// cenário. Despesas com divisão manual mantêm os percentuais delas
  /// (quem saiu do cenário tem a parte redistribuída entre os demais).
  static List<SimMonth> run(
    ShareGroup g,
    SharedScenario sc, {
    required YearMonth from,
    int months = 12,
  }) {
    final out = [for (var i = 0; i < months; i++) SimMonth(from.add(i))];
    SimMonth? slot(YearMonth m) {
      final i = from.monthsUntil(m);
      return i >= 0 && i < months ? out[i] : null;
    }

    final catByName = {for (final c in g.activeCategories) c.name: c.id};
    for (final e in g.liveExpenses) {
      final m = slot(e.month);
      if (m == null) continue;
      m.currentTotal += e.total;
      for (final a in e.allocations) {
        m.current[a.userId] = (m.current[a.userId] ?? 0) + a.amount;
      }
      final catId = e.categoryId ?? catByName[e.categoryName];
      final factor = sc.globalScale * (sc.scale[catId] ?? 1);
      final total = (e.total * factor).round();
      Map<String, int> p;
      if (e.overridden || catId == null || sc.percentages[catId] == null) {
        p = _redistribute({
          for (final a in e.allocations) a.userId: a.bp,
        }, sc.participants);
      } else {
        p = sc.percentages[catId]!;
      }
      m.simTotal += total;
      for (final a in ShareMath.allocate(total, p, order: sc.participants)) {
        m.sim[a.userId] = (m.sim[a.userId] ?? 0) + a.amount;
      }
    }
    for (final x in sc.extra) {
      final p = sc.percentages[x.categoryId];
      if (p == null || x.monthly <= 0) continue;
      for (final m in out) {
        m.simTotal += x.monthly;
        for (final a in ShareMath.allocate(
          x.monthly,
          p,
          order: sc.participants,
        )) {
          m.sim[a.userId] = (m.sim[a.userId] ?? 0) + a.amount;
        }
      }
    }
    return out;
  }

  /// Tira quem não está em [keep] e reparte a parte dele proporcionalmente.
  static Map<String, int> _redistribute(Map<String, int> p, List<String> keep) {
    final kept = {
      for (final e in p.entries)
        if (keep.contains(e.key)) e.key: e.value,
    };
    final sum = kept.values.fold(0, (a, b) => a + b);
    if (sum == fullBp) return kept;
    if (sum == 0) return ShareMath.equal(keep);
    final out = {for (final e in kept.entries) e.key: e.value * fullBp ~/ sum};
    final diff = fullBp - out.values.fold<int>(0, (a, b) => a + b);
    final first = out.keys.first;
    out[first] = out[first]! + diff;
    return out;
  }
}
