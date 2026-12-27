import '../../core/dates.dart';
import '../../core/money.dart';
import '../models/entities.dart';
import '../models/month_closing.dart';
import 'billing_cycle.dart';
import 'projection_filter.dart';
import 'recurrence.dart';

export 'projection_filter.dart';

/// Foto imutável dos dados de um usuário, entrada do motor de cálculo.
class FinanceData {
  final List<Account> accounts;
  final List<CreditCard> cards;
  final List<FinCategory> categories;
  final List<Project> projects;
  final List<FinTransaction> transactions;
  final List<RecurringRule> recurringRules;
  final List<InstallmentGroup> installmentGroups;
  final List<InvoicePayment> invoicePayments;
  final AppSettings settings;

  /// Meses fechados ou com resultado ajustado manualmente.
  final List<MonthClosing> monthClosings;

  late final Map<String, Account> accountById = {
    for (final a in accounts) a.id: a,
  };
  late final Map<String, CreditCard> cardById = {
    for (final c in cards) c.id: c,
  };
  late final Map<String, FinCategory> categoryById = {
    for (final c in categories) c.id: c,
  };
  late final Map<String, Project> projectById = {
    for (final p in projects) p.id: p,
  };
  late final Map<String, RecurringRule> ruleById = {
    for (final r in recurringRules) r.id: r,
  };
  late final Map<String, InstallmentGroup> groupById = {
    for (final g in installmentGroups) g.id: g,
  };
  late final Map<YearMonth, MonthClosing> closingByMonth = {
    for (final c in monthClosings) c.month: c,
  };

  /// Dependentes cadastrados na conta ou no cartão.
  List<Dependent> dependentsFor({String? accountId, String? cardId}) =>
      cardId != null
      ? (cardById[cardId]?.dependents ?? const [])
      : accountId != null
      ? (accountById[accountId]?.dependents ?? const [])
      : const [];

  /// Dependente que fez o lançamento (nulo = titular ou dependente removido).
  Dependent? holderOf(FinTransaction t) {
    final id = t.holderId;
    if (id == null) return null;
    for (final d in dependentsFor(accountId: t.accountId, cardId: t.cardId)) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// Nome de quem usou: o dependente, ou "Titular".
  String holderName(FinTransaction t) => holderOf(t)?.name ?? holderTitular;

  /// Rótulo de quem é o titular nas listas de dependentes.
  static const holderTitular = 'Titular';

  /// Se existe algum dependente cadastrado (mostra coluna e filtros).
  late final bool hasDependents =
      accounts.any((a) => a.dependents.isNotEmpty) ||
      cards.any((c) => c.dependents.isNotEmpty);

  FinanceData({
    this.accounts = const [],
    this.cards = const [],
    this.categories = const [],
    this.projects = const [],
    this.transactions = const [],
    this.recurringRules = const [],
    this.installmentGroups = const [],
    this.invoicePayments = const [],
    this.settings = const AppSettings(),
    this.monthClosings = const [],
  });

  FinanceData copyWith({
    List<FinTransaction>? transactions,
    AppSettings? settings,
  }) => FinanceData(
    accounts: accounts,
    cards: cards,
    categories: categories,
    projects: projects,
    transactions: transactions ?? this.transactions,
    recurringRules: recurringRules,
    installmentGroups: installmentGroups,
    invoicePayments: invoicePayments,
    settings: settings ?? this.settings,
    monthClosings: monthClosings,
  );
}

/// Evento reconhecido em um mês, com valor assinado (+ receita, − despesa).
class RecognizedEvent {
  final FinTransaction tx;
  final YearMonth month;
  final EventSource source;

  /// Receita (+) ou despesa (−). Transferências não são reconhecidas.
  /// Para compras no cartão é a parte da compra que cabe neste mês (a
  /// compra inteira, salvo quando a fatura foi paga em parcelas).
  final Money signed;

  /// Data de reconhecimento: data do lançamento, ou data do pagamento /
  /// vencimento da fatura para compras no cartão.
  final DateTime date;
  const RecognizedEvent(
    this.tx,
    this.month,
    this.source,
    this.signed,
    this.date,
  );

  bool get isIncome => signed.cents > 0;
  bool get isExpense => signed.cents < 0;
}

class MonthTotals {
  Money income = Money.zero;
  Money expenses = Money.zero; // positivo
  Money transfersNet = Money.zero; // só quando há filtro de conta

  /// Ajuste manual do fechamento do mês (linha própria; não entra em
  /// [income] nem em [expenses]).
  Money adjustment = Money.zero;
  Money get net => income - expenses + adjustment;
}

class ProjectionColumn {
  final YearMonth month;
  final Money income;
  final Money expenses;
  final Money transfersNet;
  final Money opening;
  final Money accumulated;
  final bool isPast;
  final bool isCurrent;

  /// Ajuste manual do fechamento do mês, mostrado numa linha própria.
  final Money adjustment;
  const ProjectionColumn({
    required this.month,
    required this.income,
    required this.expenses,
    required this.transfersNet,
    required this.opening,
    required this.accumulated,
    required this.isPast,
    required this.isCurrent,
    this.adjustment = Money.zero,
  });
  Money get net => income - expenses + adjustment;

  /// Receitas com o ajuste positivo somado (para quem só tem duas séries).
  Money get incomeWithAdjustment =>
      adjustment.isNegative ? income : income + adjustment;

  /// Despesas com o ajuste negativo somado (para quem só tem duas séries).
  Money get expensesWithAdjustment =>
      adjustment.isNegative ? expenses - adjustment : expenses;
}

class ProjectionResult {
  final List<ProjectionColumn> columns;
  final Money openingBalance;
  final bool openingIsAccountBalance;
  final bool showsTransfers;
  const ProjectionResult(
    this.columns,
    this.openingBalance,
    this.openingIsAccountBalance,
    this.showsTransfers,
  );

  Money get totalIncome => columns.map((c) => c.income).sum();
  Money get totalExpenses => columns.map((c) => c.expenses).sum();
  Money get totalAdjustment => columns.map((c) => c.adjustment).sum();
  Money get totalNet => totalIncome - totalExpenses + totalAdjustment;
}

/// Parte do valor de uma fatura reconhecida em um mês (regime de caixa).
///
/// Cada pagamento gera uma parte no mês da data do pagamento; o saldo ainda
/// não pago fica no mês do vencimento, como previsão.
class InvoiceSlice {
  final YearMonth month;

  /// Data do pagamento, ou do vencimento para o saldo em aberto.
  final DateTime date;

  /// Valor da parte (positivo = despesa; negativo = saldo credor).
  final Money amount;

  /// `true` quando a parte corresponde a um pagamento efetivo.
  final bool settled;
  const InvoiceSlice(this.month, this.date, this.amount, this.settled);
}

/// Parte de uma compra no cartão reconhecida em um mês.
class TxShare {
  final InvoiceSlice slice;

  /// Valor da compra que cabe nesta parte (no sinal da fatura: compra +,
  /// estorno −).
  final Money amount;
  const TxShare(this.slice, this.amount);
  YearMonth get month => slice.month;
  DateTime get date => slice.date;
}

/// Fatura calculada de um cartão.
class Invoice {
  final CreditCard card;
  final YearMonth month; // mês de fechamento
  final DateTime closingDate;
  final DateTime dueDate;
  final List<FinTransaction> transactions;
  final List<InvoicePayment> payments;
  final Money total;
  final Money paid;
  final InvoiceStatus status;

  /// Se os rótulos desta fatura ([label], [longLabel], [title]) usam o mês do
  /// vencimento em vez do mês de fechamento (opção em Preferências). Só muda a
  /// exibição; [month] continua sendo o mês de fechamento.
  final bool labelByDueMonth;

  Invoice({
    required this.card,
    required this.month,
    required this.closingDate,
    required this.dueDate,
    required this.transactions,
    required this.payments,
    required this.total,
    required this.paid,
    required this.status,
    this.labelByDueMonth = false,
  });

  Money get remaining {
    final r = total - paid;
    return r.isNegative ? Money.zero : r;
  }

  String get key => month.key;
  bool get isSettled => status == InvoiceStatus.paid;

  /// Rótulo curto do mês da fatura ("Out/26"), respeitando a opção de nomear
  /// pelo mês do vencimento ([labelByDueMonth]).
  String get label =>
      BillingCycle.invoiceLabel(card, month, byDueMonth: labelByDueMonth);

  /// Versão longa de [label] ("Outubro de 2026").
  String get longLabel =>
      BillingCycle.invoiceLongLabel(card, month, byDueMonth: labelByDueMonth);

  /// Fatura com valor zero ou negativo por causa de estornos e créditos.
  bool get isCredit => !total.isPositive && transactions.isNotEmpty;

  /// Fatura sem compras nem pagamentos (não aparece nas listas).
  bool get isEmpty => transactions.isEmpty && payments.isEmpty;

  /// Título exibido na lista, ex.: "Fatura C6 – Out/26".
  String get title => 'Fatura ${card.name} – $label';

  /// Total da fatura por quem usou: titular e cada dependente do cartão
  /// (só quem tem compras). Compra de dependente removido conta no titular.
  late final List<({Dependent? holder, Money total, int count})> byHolder = () {
    final totals = <String, Money>{};
    final counts = <String, int>{};
    for (final t in transactions) {
      final id = card.dependentById(t.holderId)?.id ?? '';
      totals[id] = (totals[id] ?? Money.zero) + signedOf(t);
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return [
      for (final d in <Dependent?>[null, ...card.dependents])
        if (counts[d?.id ?? ''] case final n?)
          (holder: d, total: totals[d?.id ?? '']!, count: n),
    ];
  }();

  /// Valor da compra no sinal da fatura (compra +, estorno/crédito −).
  static Money signedOf(FinTransaction t) =>
      t.type == TransactionType.income ? -t.amount : t.amount;

  /// Partes da fatura por mês de caixa: pagamentos no mês em que foram
  /// feitos; saldo em aberto no mês do vencimento.
  late final List<InvoiceSlice> slices = _buildSlices();

  List<InvoiceSlice> _buildSlices() {
    final dueMonth = YearMonth.of(dueDate);
    if (!total.isPositive) {
      final settled = payments.isNotEmpty;
      final date = settled
          ? payments.map((p) => p.date).reduce((a, b) => a.isAfter(b) ? a : b)
          : dueDate;
      return [InvoiceSlice(YearMonth.of(date), date, total, settled)];
    }
    final sorted = [...payments]..sort((a, b) => a.date.compareTo(b.date));
    final byMonth = <YearMonth, InvoiceSlice>{};
    final out = <InvoiceSlice>[];
    var left = total;
    for (final p in sorted) {
      if (!left.isPositive) break;
      final a = p.amount < left ? p.amount : left;
      if (!a.isPositive) continue;
      left -= a;
      final m = YearMonth.of(p.date);
      final prev = byMonth[m];
      final s = InvoiceSlice(m, p.date, (prev?.amount ?? Money.zero) + a, true);
      if (prev != null) out.remove(prev);
      byMonth[m] = s;
      out.add(s);
    }
    if (left.isPositive) out.add(InvoiceSlice(dueMonth, dueDate, left, false));
    return out;
  }

  /// Data em que a fatura aparece na lista: data do último pagamento quando
  /// quitada; vencimento enquanto houver saldo em aberto.
  DateTime get cashDate => slices.last.date;

  /// Mês de referência (caixa) da fatura.
  YearMonth get cashMonth => slices.last.month;

  /// Divide cada compra entre as partes da fatura, proporcionalmente e sem
  /// perder centavos: a soma das partes de cada mês é exatamente o valor da
  /// parte da fatura, e a soma das partes de cada compra é o valor da compra.
  late final Map<String, List<TxShare>> shares = _buildShares();

  Map<String, List<TxShare>> _buildShares() {
    final out = <String, List<TxShare>>{};
    final sl = slices;
    if (sl.length == 1 || total.cents == 0) {
      for (final t in transactions) {
        out[t.id] = [TxShare(sl.last, signedOf(t))];
      }
      return out;
    }
    // Arredondamento acumulado: a parte j da compra i é
    // round(S_i·p_j/T) − round(S_{i−1}·p_j/T), com S a soma acumulada.
    final ordered = [...transactions]..sort((a, b) => a.id.compareTo(b.id));
    int r(int cum, int part) => (cum.toDouble() * part / total.cents).round();
    var cum = 0;
    for (final t in ordered) {
      final a = signedOf(t).cents;
      final next = cum + a;
      final list = <TxShare>[];
      var used = 0;
      for (var j = 0; j < sl.length - 1; j++) {
        final v = r(next, sl[j].amount.cents) - r(cum, sl[j].amount.cents);
        used += v;
        if (v != 0) list.add(TxShare(sl[j], Money(v)));
      }
      final rest = a - used;
      if (rest != 0 || list.isEmpty) list.add(TxShare(sl.last, Money(rest)));
      out[t.id] = list;
      cum = next;
    }
    return out;
  }
}

/// Situação de um projeto: o que já foi pago, o que está guardado para ele e
/// quanto falta para o orçamento.
class ProjectSummary {
  final Project project;

  /// Despesas realizadas, já descontados os estornos no cartão.
  final Money actual;

  /// Despesas ainda não realizadas.
  final Money planned;

  /// Separado para o projeto sem sair da conta.
  final Money reserved;

  /// Transferido para outra conta minha pelo projeto e ainda não gasto.
  final Money transferred;

  /// Receitas recebidas pelo projeto (não abatem o que foi dedicado).
  final Money received;

  /// Quanto estará dedicado depois de tudo o que está previsto. Um gasto
  /// previsto que usa a reserva não conta duas vezes.
  final Money forecastDedicated;
  final int transactionCount;
  const ProjectSummary(
    this.project, {
    required this.actual,
    required this.planned,
    required this.reserved,
    required this.transferred,
    required this.received,
    required this.forecastDedicated,
    required this.transactionCount,
  });

  /// Guardado para o projeto, mas ainda não gasto.
  Money get held => reserved + transferred;

  /// Tudo o que já foi para o projeto: pago + guardado.
  Money get dedicated => actual + held;

  bool get hasBudget => project.budget.isPositive;
  Money get remaining => project.budget - dedicated;
  Money get forecastRemaining => project.budget - forecastDedicated;
  bool get isOver => hasBudget && remaining.isNegative;
  double get progress => hasBudget
      ? (dedicated.cents / project.budget.cents).clamp(0, 1.5).toDouble()
      : 0;

  /// Quanto dedicar por mês, contando o atual, para completar o orçamento
  /// até a data final (nulo = sem data, sem orçamento ou já completo).
  Money? monthlyNeeded(DateTime today) {
    final end = project.endDate;
    if (end == null || !hasBudget || !remaining.isPositive) return null;
    final n = YearMonth.of(today).monthsUntil(YearMonth.of(end)) + 1;
    return n <= 1 ? remaining : Money((remaining.cents / n).ceil());
  }
}

/// Item da lista de próximos vencimentos.
class UpcomingItem {
  final DateTime date;
  final String description;
  final Money amount;
  final bool isIncome;
  final String where;
  final String statusLabel;
  final bool overdue;
  final FinTransaction? tx;
  final Invoice? invoice;
  const UpcomingItem({
    required this.date,
    required this.description,
    required this.amount,
    required this.isIncome,
    required this.where,
    required this.statusLabel,
    required this.overdue,
    this.tx,
    this.invoice,
  });
}

/// Quantidade e valor de um grupo de pendências.
class PendingTally {
  int count = 0;
  Money total = Money.zero;
  void add(Money v) {
    count++;
    total += v;
  }
}

/// Resumo das pendências de um mês (indicadores da tela inicial).
class MonthPendings {
  /// Despesas fora do cartão ainda não pagas (previstas ou pendentes).
  final PendingTally expenses = PendingTally();

  /// Receitas ainda não recebidas.
  final PendingTally incomes = PendingTally();

  /// Faturas de cartão com vencimento no mês e saldo em aberto.
  final PendingTally invoices = PendingTally();

  /// Das pendências acima, as que já venceram (data anterior a hoje).
  final PendingTally overdue = PendingTally();
}

/// Do saldo atual ao projetado para o fim do mês corrente: cada parcela que
/// separa os dois. [current] + [toReceive] − [toPay] + [othersShare] +
/// [earlier] é sempre igual a [projected].
class BalanceBridge {
  final Money current;

  /// Receitas do mês ainda não recebidas.
  final Money toReceive;

  /// Despesas e faturas do mês ainda não pagas (valor cheio).
  final Money toPay;

  /// Parte de outras pessoas nas despesas do mês, menos o que já devolveram:
  /// sai da conta, mas não conta como despesa do titular.
  final Money othersShare;

  /// O que vem de meses anteriores (em aberto, partes não devolvidas,
  /// fechamentos e ajustes) e de cartões ou contas inativos.
  final Money earlier;
  final Money projected;
  const BalanceBridge({
    required this.current,
    required this.toReceive,
    required this.toPay,
    required this.othersShare,
    required this.earlier,
    required this.projected,
  });
}

/// Conta de onde pode sair o dinheiro para cobrir outra.
class CoverSource {
  final Account account;
  final Money balance;

  /// Saldo menos o que está reservado em projetos.
  final Money free;
  const CoverSource(this.account, this.balance, this.free);
}

/// Conta no negativo e as contas que podem cobri-la (a melhor primeiro).
class NegativeCover {
  final Account account;

  /// Quanto falta para zerar (positivo).
  final Money missing;
  final List<CoverSource> sources;
  const NegativeCover(this.account, this.missing, this.sources);

  /// O que falta, até o saldo livre da origem.
  Money suggested(CoverSource s) => s.free < missing ? s.free : missing;
}

/// Motor central de cálculos financeiros.
///
/// Todas as telas obtêm valores daqui, garantindo as mesmas regras:
/// * Transferências nunca são receita/despesa.
/// * Pagamento de fatura liquida o passivo do cartão e **não** é despesa.
/// * Compras no cartão são despesa uma única vez, no mês definido por
///   [CardExpenseBasis] (vencimento da fatura, por padrão).
/// * Ocorrências recorrentes são geradas virtualmente e deduplicadas contra
///   lançamentos já persistidos (chave regra + data da ocorrência).
/// * Valores em centavos inteiros (sem ponto flutuante).
class FinancialEngine {
  final FinanceData data;
  final DateTime today;

  /// Lançamentos que entram na previsão e nos relatórios só em parte:
  /// chave ([budgetKey]) → (minha parte, total), em centavos. Usado nas
  /// despesas compartilhadas que eu paguei quando escolho lançar "só a
  /// minha parte". Saldos, faturas e listas continuam com o valor cheio.
  final Map<String, (int, int)> budgetShares;

  /// Cartões vinculados a um grupo de despesas compartilhadas: ficam à
  /// parte do orçamento do titular, que conta só a parte dele nas compras
  /// ([budgetShares]).
  final Set<String> sharedCardIds;

  FinancialEngine(
    this.data, {
    DateTime? today,
    this.budgetShares = const {},
    this.sharedCardIds = const {},
  }) : today = Dates.dateOnly(today ?? DateTime.now());

  /// [cardId] é cartão de grupo compartilhado ([sharedCardIds]).
  bool isSharedCard(String? cardId) =>
      cardId != null && sharedCardIds.contains(cardId);

  /// Valor de [v] (de [t]) que conta no orçamento do titular.
  Money budgetPart(FinTransaction t, Money v) => _budgetPart(t, v);

  /// Parte da fatura [inv] (na parcela [slice]) que conta no orçamento do
  /// titular: a soma da parte dele em cada compra.
  Money invoiceBudgetPart(Invoice inv, InvoiceSlice slice) {
    // Tira do valor da parcela só a parte dos outros em cada compra (o que
    // não é compra, como ajustes, fica como está).
    var others = Money.zero;
    for (final tx in inv.transactions) {
      if (budgetShareOf(tx) == null) continue;
      for (final sh in inv.shares[tx.id] ?? const <TxShare>[]) {
        if (identical(sh.slice, slice) ||
            (sh.month == slice.month && sh.date == slice.date)) {
          others += sh.amount - _budgetPart(tx, sh.amount);
        }
      }
    }
    return slice.amount - others;
  }

  /// Chaves de [budgetShares]: `t:<id>` para um lançamento e
  /// `o:<regra>|<data>` para a ocorrência de uma recorrência (vale para a
  /// virtual e para a já lançada).
  static String txKey(String id) => 't:$id';

  static String occurrenceKey(String ruleId, DateTime d) =>
      'o:$ruleId|${Dates.toIso(d)}';

  /// Linhas "a receber" dos outros nas faturas que eu paguei: dinheiro que
  /// volta para a conta, mas não é receita do titular.
  static const othersReceivablePrefix = 'sh_rf_';

  /// [t] é o que outra pessoa ainda me deve e fica fora dos totais.
  bool isOthersReceivable(FinTransaction t) =>
      t.id.startsWith(othersReceivablePrefix) && budgetShareOf(t) != null;

  /// O que falta receber dos outros, por mês, respeitando o [filter].
  Map<YearMonth, Money> othersReceivable([
    ProjectionFilter filter = ProjectionFilter.none,
  ]) {
    final match = _matcher(filter);
    final out = <YearMonth, Money>{};
    for (final t in data.transactions) {
      if (!isOthersReceivable(t) || !match(t)) continue;
      if (t.status == TransactionStatus.completed) continue;
      final m = YearMonth.of(t.date);
      out[m] = (out[m] ?? Money.zero) + t.amount;
    }
    return out;
  }

  /// Parte de [t] que conta no orçamento: (minha parte, total) ou null.
  (int, int)? budgetShareOf(FinTransaction t) {
    if (budgetShares.isEmpty) return null;
    return budgetShares[txKey(t.id)] ??
        (t.recurringId != null && t.occurrenceDate != null
            ? budgetShares[occurrenceKey(t.recurringId!, t.occurrenceDate!)]
            : null);
  }

  /// Valor que conta no orçamento ([budgetShares]).
  Money _budgetPart(FinTransaction t, Money v) {
    final s = budgetShareOf(t);
    if (s == null || s.$2 <= 0) return v;
    return Money((v.cents * s.$1 / s.$2).round());
  }

  YearMonth get currentMonth => YearMonth.of(today);

  // ---------------------------------------------------------------------------
  // Expansão de recorrências

  final Map<String, List<FinTransaction>> _expandCache = {};

  /// Transações persistidas + ocorrências virtuais de recorrências até
  /// [until] (inclusive).
  List<FinTransaction> transactionsUntil(DateTime until) {
    final key = Dates.toIso(until);
    return _expandCache.putIfAbsent(key, () {
      final persisted = data.transactions;
      final materialized = <String>{
        for (final t in persisted)
          if (t.recurringId != null && t.occurrenceDate != null)
            '${t.recurringId}|${Dates.toIso(t.occurrenceDate!)}',
      };
      final result = <FinTransaction>[...persisted];
      for (final rule in data.recurringRules) {
        for (final d in Recurrence.occurrences(rule, rule.startDate, until)) {
          final k = '${rule.id}|${Dates.toIso(d)}';
          if (materialized.contains(k)) continue;
          result.add(virtualOccurrence(rule, d));
        }
      }
      return result;
    });
  }

  static FinTransaction virtualOccurrence(RecurringRule rule, DateTime d) =>
      FinTransaction(
        id: 'v:${rule.id}:${Dates.toIso(d)}',
        type: rule.type,
        amount: rule.amount,
        description: rule.description,
        categoryId: rule.categoryId,
        date: d,
        accountId: rule.accountId,
        cardId: rule.cardId,
        projectId: rule.projectId,
        holderId: rule.holderId,
        notes: rule.notes,
        status: TransactionStatus.planned,
        recurringId: rule.id,
        occurrenceDate: d,
        dueDate:
            rule.dueOffsetDays != 0 &&
                rule.type == TransactionType.expense &&
                rule.cardId == null
            ? Dates.addDays(d, rule.dueOffsetDays)
            : null,
        isVirtual: true,
        createdAt: rule.createdAt,
        updatedAt: rule.updatedAt,
      );

  // ---------------------------------------------------------------------------
  // Reconhecimento (regime de caixa)

  final Map<YearMonth, Map<String, Map<YearMonth, Invoice>>> _indexCache = {};

  /// Todas as faturas de todos os cartões cujas compras ocorrem até o fim de
  /// [upTo] (recorrências virtuais incluídas), por cartão e mês de
  /// fechamento. Uma fatura que fecha até [upTo] está sempre completa.
  Map<String, Map<YearMonth, Invoice>> _invoiceIndex(YearMonth upTo) =>
      _indexCache.putIfAbsent(upTo, () {
        final txs = <String, Map<YearMonth, List<FinTransaction>>>{};
        for (final t in transactionsUntil(upTo.lastDay)) {
          if (t.cardId == null || t.isTransfer) continue;
          if (t.status == TransactionStatus.cancelled) continue;
          final card = data.cardById[t.cardId];
          if (card == null) continue;
          final m = BillingCycle.invoiceForTransaction(card, t);
          txs.putIfAbsent(card.id, () => {}).putIfAbsent(m, () => []).add(t);
        }
        final pays = <String, Map<YearMonth, List<InvoicePayment>>>{};
        for (final p in data.invoicePayments) {
          pays
              .putIfAbsent(p.cardId, () => {})
              .putIfAbsent(YearMonth.parse(p.invoiceKey), () => [])
              .add(p);
        }
        final out = <String, Map<YearMonth, Invoice>>{};
        for (final card in data.cards) {
          final t = txs[card.id] ?? const {};
          final p = pays[card.id] ?? const {};
          out[card.id] = {
            for (final m in {...t.keys, ...p.keys})
              m: buildInvoice(card, m, t[m] ?? const [], p[m] ?? const []),
          };
        }
        return out;
      });

  /// Fatura (calculada) a que pertence uma compra no cartão.
  Invoice? invoiceOf(FinTransaction tx) {
    final card = data.cardById[tx.cardId];
    if (card == null || tx.isTransfer) return null;
    final m = BillingCycle.invoiceForTransaction(card, tx);
    final idx = _invoiceIndex(
      m < currentMonth.add(2) ? currentMonth.add(2) : m,
    );
    return idx[card.id]?[m] ?? buildInvoice(card, m, [tx], const []);
  }

  /// Vencimento real de um lançamento: compras no cartão vencem com a
  /// fatura; os demais usam o próprio vencimento (ou a data).
  DateTime dueDateOf(FinTransaction tx) {
    if (tx.cardId != null) {
      final inv = invoiceOf(tx);
      if (inv != null) return inv.dueDate;
    }
    return tx.effectiveDueDate;
  }

  /// Em aberto (nem concluído nem cancelado) e com vencimento já passado.
  bool isOverdue(FinTransaction tx) =>
      tx.status != TransactionStatus.completed &&
      tx.status != TransactionStatus.cancelled &&
      dueDateOf(tx).isBefore(today);

  /// Partes de uma compra no cartão por mês de caixa (mês de pagamento da
  /// fatura; vencimento enquanto não paga). Vazio para outros lançamentos.
  List<TxShare> sharesOf(FinTransaction tx) {
    final inv = invoiceOf(tx);
    if (inv == null) return const [];
    return inv.shares[tx.id] ??
        [TxShare(inv.slices.last, Invoice.signedOf(tx))];
  }

  /// Mês em que a transação é reconhecida como receita/despesa, ou `null`
  /// para transferências e cartões inexistentes. Compras no cartão seguem o
  /// mês de pagamento da fatura (o último, se paga em partes).
  YearMonth? recognitionMonth(FinTransaction tx) {
    if (tx.isTransfer) return null;
    if (tx.cardId != null) {
      final s = sharesOf(tx);
      return s.isEmpty ? null : s.last.month;
    }
    return YearMonth.of(tx.date);
  }

  /// Data efetiva de impacto no caixa: pagamento da fatura (ou vencimento,
  /// enquanto não paga) para compras no cartão.
  DateTime cashDate(FinTransaction tx) {
    if (tx.cardId != null) {
      final s = sharesOf(tx);
      if (s.isNotEmpty) return s.last.date;
    }
    return tx.date;
  }

  /// Data em que o lançamento aparece na lista de transações (mesma regra de
  /// [cashDate]).
  DateTime listDate(FinTransaction tx) => cashDate(tx);

  /// Data em que o lançamento é reconhecido como receita/despesa.
  DateTime recognitionDate(FinTransaction tx) => cashDate(tx);

  /// Partes de faturas (de todos os cartões) reconhecidas entre [from] e
  /// [to], ordenadas por data. Faturas vazias são ignoradas.
  List<({Invoice invoice, InvoiceSlice slice})> invoiceSlicesIn(
    YearMonth from,
    YearMonth to,
  ) {
    final out = <({Invoice invoice, InvoiceSlice slice})>[];
    for (final byMonth in _invoiceIndex(to.add(2)).values) {
      for (final inv in byMonth.values) {
        if (inv.isEmpty) continue;
        for (final s in inv.slices) {
          if (s.month < from || s.month > to) continue;
          out.add((invoice: inv, slice: s));
        }
      }
    }
    out.sort((a, b) => a.slice.date.compareTo(b.slice.date));
    return out;
  }

  /// Valor cheio das faturas reconhecidas em [month], por cartão: inclui a
  /// parte dos outros nas compras compartilhadas, que o orçamento não conta.
  /// Fatura paga em partes: só a parte que cai no mês.
  Map<String, Money> invoiceTotalsIn(YearMonth month) {
    final out = <String, Money>{};
    for (final (:invoice, :slice) in invoiceSlicesIn(month, month)) {
      // Mesma regra de [recognizedEvents] para cartão inativo.
      if (!invoice.card.active && !slice.settled) continue;
      final id = invoice.card.id;
      out[id] = (out[id] ?? Money.zero) + slice.amount;
    }
    return out;
  }

  /// Lançamento já realizado: concluído, ou compra no cartão cuja fatura já
  /// fechou (parcelas faturadas contam como gasto efetivo).
  bool isRealized(FinTransaction tx) {
    if (tx.status == TransactionStatus.cancelled || tx.isVirtual) return false;
    if (tx.status == TransactionStatus.completed) return true;
    final card = data.cardById[tx.cardId];
    if (card == null) return false;
    final inv = BillingCycle.invoiceForTransaction(card, tx);
    return !BillingCycle.closingDate(card, inv).isAfter(today);
  }

  EventSource sourceOf(FinTransaction tx) {
    if (tx.isInstallment) return EventSource.installment;
    if (tx.isRecurring) return EventSource.recurring;
    if (tx.cardId != null) return EventSource.card;
    return EventSource.other;
  }

  Set<String> _expandCategories(Set<String> ids) {
    if (ids.isEmpty) return ids;
    final out = {...ids};
    for (final c in data.categories) {
      if (c.parentId != null && ids.contains(c.parentId)) out.add(c.id);
    }
    return out;
  }

  /// [tx] passa no filtro [f]?
  bool matches(ProjectionFilter f, FinTransaction tx) => _matcher(f)(tx);

  bool Function(FinTransaction) _matcher(ProjectionFilter f) {
    final cats = _expandCategories(f.categoryIds);
    return (tx) {
      if (!f.statuses.contains(tx.status)) return false;
      if (f.types.isNotEmpty && !f.types.contains(tx.type)) return false;
      if (f.hasLocationFilter) {
        final inAccount =
            f.accountIds.isNotEmpty &&
            (f.accountIds.contains(tx.accountId) ||
                f.accountIds.contains(tx.destinationAccountId));
        final inCard = f.cardIds.isNotEmpty && f.cardIds.contains(tx.cardId);
        if (!inAccount && !inCard) return false;
      }
      if (cats.isNotEmpty && !cats.contains(tx.categoryId)) return false;
      if (f.projectIds.isNotEmpty && !f.projectIds.contains(tx.projectId)) {
        return false;
      }
      if (f.sources.isNotEmpty && !f.sources.contains(sourceOf(tx))) {
        return false;
      }
      return true;
    };
  }

  /// Lançamento ainda não realizado numa conta inativa: fica fora da
  /// projeção e dos totais (o que já foi concluído continua no histórico).
  bool _inactivePending(FinTransaction tx) {
    if (tx.status == TransactionStatus.completed) return false;
    final acc = data.accountById[tx.accountId];
    return acc != null && !acc.active;
  }

  /// Eventos reconhecidos (receitas e despesas) até o fim de [until],
  /// aplicando o filtro.
  Iterable<RecognizedEvent> recognizedEvents(
    ProjectionFilter filter,
    YearMonth until,
  ) sync* {
    final match = _matcher(filter);
    // Compras no cartão contam no mês de pagamento da fatura, que pode ser
    // anterior ao vencimento (pagamento antecipado); por isso olhamos as
    // faturas que fecham até dois meses depois do período.
    final index = _invoiceIndex(until.add(2));
    for (final tx in transactionsUntil(until.lastDay)) {
      if (tx.isTransfer || tx.cardId != null || !match(tx)) continue;
      if (_inactivePending(tx)) continue;
      final m = YearMonth.of(tx.date);
      if (m > until) continue;
      final amount = _budgetPart(tx, tx.amount);
      final signed = tx.type == TransactionType.income ? amount : -amount;
      yield RecognizedEvent(tx, m, sourceOf(tx), signed, tx.date);
    }
    for (final byMonth in index.values) {
      for (final inv in byMonth.values) {
        if (inv.slices.every((s) => s.month > until)) continue;
        final inactive = !inv.card.active;
        for (final tx in inv.transactions) {
          if (!match(tx)) continue;
          for (final sh in inv.shares[tx.id] ?? const <TxShare>[]) {
            if (sh.month > until || sh.amount.isZero) continue;
            // Cartão inativo: só o que já foi pago (histórico) conta.
            if (inactive && !sh.slice.settled) continue;
            yield RecognizedEvent(
              tx,
              sh.month,
              sourceOf(tx),
              -_budgetPart(tx, sh.amount),
              sh.date,
            );
          }
        }
      }
    }
  }

  /// Eventos de um único mês (base do drill-down).
  List<RecognizedEvent> monthEvents(ProjectionFilter filter, YearMonth month) =>
      recognizedEvents(filter, month).where((e) => e.month == month).toList()
        ..sort((a, b) {
          final c = a.date.compareTo(b.date);
          return c != 0 ? c : a.tx.date.compareTo(b.tx.date);
        });

  /// Fechamento/ajuste manual do mês, quando vale para o [filter]. Só a
  /// visão sem filtros usa os valores fechados: um recorte (por conta,
  /// categoria etc.) continua mostrando o cálculo dos lançamentos.
  MonthClosing? closingFor(ProjectionFilter filter, YearMonth month) =>
      filter.isEmpty ? data.closingByMonth[month] : null;

  /// Totais calculados a partir dos lançamentos, ignorando fechamentos.
  MonthTotals computedMonthTotals(ProjectionFilter filter, YearMonth month) {
    final t = MonthTotals();
    for (final e in monthEvents(filter, month)) {
      if (e.isIncome) {
        t.income += e.signed;
      } else {
        t.expenses += -e.signed;
      }
    }
    return t;
  }

  MonthTotals monthTotals(ProjectionFilter filter, YearMonth month) {
    final closing = closingFor(filter, month);
    if (closing != null) {
      // Receitas e despesas calculadas ao fechar; o ajuste manual fica à
      // parte, numa linha própria.
      return MonthTotals()
        ..income = closing.computedIncome
        ..expenses = closing.computedExpenses
        ..adjustment = closing.adjustment;
    }
    final t = MonthTotals();
    for (final e in monthEvents(filter, month)) {
      if (e.isIncome) {
        t.income += e.signed;
      } else {
        t.expenses += -e.signed;
      }
    }
    return t;
  }

  // ---------------------------------------------------------------------------
  // Projeção mensal (matriz)

  /// Matriz de projeção.
  ///
  /// Resultado = Receitas − Despesas; Acumulado = anterior + resultado
  /// (+ transferências líquidas quando filtrado por conta).
  ///
  /// Saldo inicial: [openingOverride] se informado; senão, quando o filtro
  /// representa saldo de contas, soma dos saldos iniciais das contas + todo
  /// o resultado reconhecido antes do primeiro mês; caso contrário, zero.
  ProjectionResult projection(
    MonthRange range, {
    ProjectionFilter filter = ProjectionFilter.none,
    Money? openingOverride,
  }) {
    final buckets = <YearMonth, MonthTotals>{
      for (final m in range.months) m: MonthTotals(),
    };
    final accountScoped = filter.isBalanceScoped;
    var prior = Money.zero;
    final closings = filter.isEmpty
        ? data.closingByMonth
        : const <YearMonth, MonthClosing>{};

    for (final e in recognizedEvents(filter, range.to)) {
      // Mês fechado: os lançamentos dão lugar aos valores do fechamento.
      if (closings.containsKey(e.month)) continue;
      if (e.month < range.from) {
        prior += e.signed;
        continue;
      }
      final b = buckets[e.month]!;
      if (e.isIncome) {
        b.income += e.signed;
      } else {
        b.expenses += -e.signed;
      }
    }

    for (final c in closings.values) {
      if (c.month > range.to) continue;
      if (c.month < range.from) {
        prior += c.net;
      } else {
        buckets[c.month]!
          ..income = c.computedIncome
          ..expenses = c.computedExpenses
          ..adjustment = c.adjustment;
      }
    }

    // Transferências só alteram o saldo quando olhamos contas específicas.
    final showTransfers = accountScoped && filter.accountIds.isNotEmpty;
    if (showTransfers) {
      final match = _matcher(filter);
      for (final tx in transactionsUntil(range.to.lastDay)) {
        if (!tx.isTransfer || !match(tx)) continue;
        final m = YearMonth.of(tx.date);
        if (m > range.to) continue;
        var delta = Money.zero;
        if (filter.accountIds.contains(tx.destinationAccountId)) {
          delta += tx.amount;
        }
        if (filter.accountIds.contains(tx.accountId)) delta -= tx.amount;
        if (m < range.from) {
          prior += delta;
        } else {
          buckets[m]!.transfersNet += delta;
        }
      }
    }

    Money opening;
    if (openingOverride != null) {
      opening = openingOverride;
    } else if (accountScoped) {
      final accounts = filter.hasLocationFilter
          ? data.accounts.where((a) => filter.accountIds.contains(a.id))
          : data.accounts;
      opening = accounts.map((a) => a.initialBalance).sum() + prior;
    } else {
      opening = Money.zero;
    }

    final cols = <ProjectionColumn>[];
    var running = opening;
    for (final m in range.months) {
      final b = buckets[m]!;
      final start = running;
      running = running + b.net + b.transfersNet;
      cols.add(
        ProjectionColumn(
          month: m,
          income: b.income,
          expenses: b.expenses,
          adjustment: b.adjustment,
          transfersNet: b.transfersNet,
          opening: start,
          accumulated: running,
          isPast: m < currentMonth,
          isCurrent: m == currentMonth,
        ),
      );
    }
    return ProjectionResult(
      cols,
      opening,
      openingOverride == null && accountScoped,
      showTransfers,
    );
  }

  // ---------------------------------------------------------------------------
  // Saldos reais

  /// Saldo real da conta: saldo inicial + movimentações **concluídas**
  /// (receitas, despesas, transferências) − pagamentos de fatura.
  Money accountBalance(String accountId) {
    final acc = data.accountById[accountId];
    var bal = acc?.initialBalance ?? Money.zero;
    for (final t in data.transactions) {
      if (t.status != TransactionStatus.completed) continue;
      switch (t.type) {
        case TransactionType.income:
          if (t.accountId == accountId) bal += t.amount;
        case TransactionType.expense:
          if (t.accountId == accountId) bal -= t.amount;
        case TransactionType.transfer:
          if (t.accountId == accountId) bal -= t.amount;
          if (t.destinationAccountId == accountId) bal += t.amount;
      }
    }
    for (final p in data.invoicePayments) {
      if (p.accountId == accountId) bal -= p.amount;
    }
    return bal;
  }

  /// Saldo atual somado das contas ativas.
  Money get currentBalance => data.accounts
      .where((a) => a.active)
      .map((a) => accountBalance(a.id))
      .sum();

  /// Contas ativas no negativo que outra conta ativa pode cobrir. Só usa o
  /// saldo livre (sem o reservado em projetos) e nunca tira de investimentos
  /// nem da conta do casal. Origens: primeiro as que cobrem tudo, poupança
  /// por último, maior saldo antes.
  List<NegativeCover> negativeCovers() {
    final active = data.accounts.where((a) => a.active).toList();
    final balances = {for (final a in active) a.id: accountBalance(a.id)};
    final sources = [
      for (final a in active)
        if (a.type != AccountType.investment && !a.joint)
          CoverSource(
            a,
            balances[a.id]!,
            balances[a.id]! - reservedInAccount(a.id),
          ),
    ].where((s) => s.free.isPositive).toList();
    if (sources.isEmpty) return const [];
    return [
      for (final a in active)
        if (a.type != AccountType.investment && balances[a.id]!.isNegative)
          NegativeCover(
            a,
            -balances[a.id]!,
            [...sources]..sort((x, y) {
              int rank(CoverSource s) =>
                  (s.free >= -balances[a.id]! ? 0 : 2) +
                  (s.account.type == AccountType.savings ? 1 : 0);
              final r = rank(x).compareTo(rank(y));
              return r != 0 ? r : y.free.compareTo(x.free);
            }),
          ),
    ];
  }

  /// Compromissos em aberto até o fim de [month]: despesas de conta não
  /// concluídas + saldo devedor das faturas que vencem até lá.
  Money openCommitmentsUntil(YearMonth month) {
    var total = Money.zero;
    for (final t in transactionsUntil(month.lastDay)) {
      if (t.cardId != null || t.type != TransactionType.expense) continue;
      if (t.status == TransactionStatus.completed ||
          t.status == TransactionStatus.cancelled) {
        continue;
      }
      // Conta ou cartão inativo: fora daqui como nas pendências e na
      // projeção, senão o Disponível desconta algo que nenhuma tela mostra.
      if (_inactivePending(t)) continue;
      if (YearMonth.of(t.date) <= month) total += t.amount;
    }
    for (final card in data.cards.where((c) => c.active)) {
      for (final inv in invoicesForCard(card)) {
        if (YearMonth.of(inv.dueDate) <= month) total += inv.remaining;
      }
    }
    return total;
  }

  /// Saldo disponível = saldo atual − compromissos em aberto do mês corrente.
  Money get availableBalance =>
      currentBalance - openCommitmentsUntil(currentMonth);

  /// Explica a diferença entre [currentBalance] e o projetado para o fim do
  /// mês corrente.
  BalanceBridge get balanceBridge {
    final m = currentMonth;
    final projected = projection(MonthRange(m, m)).columns.first.accumulated;
    var toReceive = Money.zero, toPay = Money.zero;
    for (final t in transactionsUntil(m.lastDay)) {
      if (t.cardId != null || t.isTransfer || YearMonth.of(t.date) != m) {
        continue;
      }
      if (t.status == TransactionStatus.completed ||
          t.status == TransactionStatus.cancelled ||
          _inactivePending(t)) {
        continue;
      }
      if (t.type == TransactionType.income) {
        toReceive += t.amount;
      } else {
        toPay += t.amount;
      }
    }
    for (final card in data.cards.where((c) => c.active)) {
      for (final inv in invoicesForCard(card)) {
        if (YearMonth.of(inv.dueDate) == m) toPay += inv.remaining;
      }
    }
    // Mesmo mês sem a divisão com outras pessoas: a diferença é a parte delas.
    final full = budgetShares.isEmpty
        ? this
        : FinancialEngine(data, today: today, sharedCardIds: sharedCardIds);
    final others =
        computedMonthTotals(ProjectionFilter.none, m).net -
        full.computedMonthTotals(ProjectionFilter.none, m).net;
    return BalanceBridge(
      current: currentBalance,
      toReceive: toReceive,
      toPay: toPay,
      othersShare: others,
      earlier: projected - currentBalance - toReceive + toPay - others,
      projected: projected,
    );
  }

  // ---------------------------------------------------------------------------
  // Faturas

  /// Faturas de um cartão, da primeira compra até a última parcela futura
  /// (ou até [until]). Recorrências no cartão são incluídas até [until].
  List<Invoice> invoicesForCard(CreditCard card, {YearMonth? until}) {
    final horizon = until ?? currentMonth.add(1);
    final byMonth = <YearMonth, List<FinTransaction>>{};
    for (final t in transactionsUntil(horizon.lastDay)) {
      if (t.cardId != card.id || t.isTransfer) continue;
      if (t.status == TransactionStatus.cancelled) continue;
      final m = BillingCycle.invoiceForTransaction(card, t);
      if (t.isVirtual && m > horizon) continue;
      byMonth.putIfAbsent(m, () => []).add(t);
    }
    final payments = <YearMonth, List<InvoicePayment>>{};
    for (final p in data.invoicePayments) {
      if (p.cardId != card.id) continue;
      payments.putIfAbsent(YearMonth.parse(p.invoiceKey), () => []).add(p);
    }
    final months = {
      ...byMonth.keys,
      ...payments.keys,
      BillingCycle.currentInvoice(card, today),
    }.toList()..sort();
    return [
      for (final m in months)
        buildInvoice(card, m, byMonth[m] ?? const [], payments[m] ?? const []),
    ];
  }

  Invoice invoice(CreditCard card, YearMonth month) {
    final all = invoicesForCard(
      card,
      until: month > currentMonth.add(1) ? month : null,
    );
    return all.firstWhere(
      (i) => i.month == month,
      orElse: () => buildInvoice(card, month, const [], const []),
    );
  }

  Invoice buildInvoice(
    CreditCard card,
    YearMonth m,
    List<FinTransaction> txs,
    List<InvoicePayment> pays,
  ) {
    var total = Money.zero;
    for (final t in txs) {
      total += t.type == TransactionType.income ? -t.amount : t.amount;
    }
    final paid = pays.map((p) => p.amount).sum();
    final closing = BillingCycle.closingDate(card, m);
    final due = BillingCycle.dueDate(card, m);
    final current = BillingCycle.currentInvoice(card, today);

    InvoiceStatus status;
    if (m > current) {
      status = InvoiceStatus.future;
    } else if (m == current) {
      status = (paid >= total && total.isPositive)
          ? InvoiceStatus.paid
          : paid.isPositive
          ? InvoiceStatus.partial
          : InvoiceStatus.open;
    } else if (paid >= total) {
      status = InvoiceStatus.paid;
    } else if (today.isAfter(due)) {
      status = InvoiceStatus.overdue;
    } else if (paid.isPositive) {
      status = InvoiceStatus.partial;
    } else {
      status = InvoiceStatus.closed;
    }
    final sorted = [...txs]..sort((a, b) => b.date.compareTo(a.date));
    return Invoice(
      card: card,
      month: m,
      closingDate: closing,
      dueDate: due,
      transactions: sorted,
      payments: pays,
      total: total,
      paid: paid,
      status: status,
      labelByDueMonth: data.settings.invoiceByDueMonth,
    );
  }

  /// Limite disponível = limite − saldo devedor de todas as faturas
  /// (inclui parcelas futuras já contratadas; exclui recorrências ainda não
  /// lançadas).
  Money availableLimit(CreditCard card) {
    var used = Money.zero;
    for (final t in data.transactions) {
      if (t.cardId != card.id || t.status == TransactionStatus.cancelled) {
        continue;
      }
      used += t.type == TransactionType.income ? -t.amount : t.amount;
    }
    for (final p in data.invoicePayments) {
      if (p.cardId == card.id) used -= p.amount;
    }
    return card.limit - used;
  }

  // ---------------------------------------------------------------------------
  // Próximos vencimentos

  List<UpcomingItem> upcoming({int days = 30, int limit = 10}) {
    final end = today.add(Duration(days: days));
    final items = <UpcomingItem>[];
    for (final t in transactionsUntil(end)) {
      if (t.cardId != null) continue; // entram pela fatura
      if (t.status == TransactionStatus.completed ||
          t.status == TransactionStatus.cancelled) {
        continue;
      }
      if (t.date.isAfter(end)) continue;
      // Pendências antigas aparecem como atrasadas (até 60 dias).
      if (t.date.isBefore(today.subtract(const Duration(days: 60)))) continue;
      items.add(
        UpcomingItem(
          date: t.date,
          description: t.description,
          amount: t.amount,
          isIncome: t.type == TransactionType.income,
          where: locationLabel(t),
          statusLabel: t.status.label,
          overdue: t.effectiveDueDate.isBefore(today) && !isOthersReceivable(t),
          tx: t,
        ),
      );
    }
    for (final card in data.cards.where((c) => c.active)) {
      for (final inv in invoicesForCard(card)) {
        if (inv.remaining.isZero || inv.dueDate.isAfter(end)) continue;
        if (inv.dueDate.isBefore(today.subtract(const Duration(days: 60)))) {
          continue;
        }
        items.add(
          UpcomingItem(
            date: inv.dueDate,
            description: 'Fatura ${card.name} (${inv.label})',
            amount: inv.remaining,
            isIncome: false,
            where: card.name,
            statusLabel: inv.status.label,
            overdue: inv.dueDate.isBefore(today),
            invoice: inv,
          ),
        );
      }
    }
    items.sort((a, b) => a.date.compareTo(b.date));
    return items.take(limit).toList();
  }

  /// Pendências do mês: despesas a pagar, receitas a receber, faturas a
  /// pagar e o que já está vencido. Compras no cartão entram pela fatura;
  /// transferências e canceladas ficam de fora.
  MonthPendings monthPendings(YearMonth month) {
    final p = MonthPendings();
    // No mês corrente, o que ficou em aberto e já venceu em meses anteriores
    // também conta como "Vencidas" — é o mesmo passivo que o Disponível
    // desconta, então sem isto o painel escondia esses atrasados.
    final carryOver = month == currentMonth;
    for (final t in transactionsUntil(month.lastDay)) {
      if (t.cardId != null || t.isTransfer) continue;
      if (t.status == TransactionStatus.cancelled ||
          t.status == TransactionStatus.completed) {
        continue;
      }
      final tm = YearMonth.of(t.date);
      if (tm == month) {
        final isIncome = t.type == TransactionType.income;
        (isIncome ? p.incomes : p.expenses).add(t.amount);
        if (t.effectiveDueDate.isBefore(today) && !isOthersReceivable(t)) {
          p.overdue.add(t.amount);
        }
      } else if (carryOver &&
          !isOthersReceivable(t) &&
          tm.compareTo(month) < 0 &&
          t.effectiveDueDate.isBefore(today)) {
        p.overdue.add(t.amount);
      }
    }
    for (final card in data.cards.where((c) => c.active)) {
      for (final inv in invoicesForCard(card)) {
        if (inv.isCredit || !inv.remaining.isPositive) continue;
        final im = YearMonth.of(inv.dueDate);
        if (im == month) {
          p.invoices.add(inv.remaining);
          if (inv.dueDate.isBefore(today)) p.overdue.add(inv.remaining);
        } else if (carryOver &&
            im.compareTo(month) < 0 &&
            inv.dueDate.isBefore(today)) {
          p.overdue.add(inv.remaining);
        }
      }
    }
    return p;
  }

  // ---------------------------------------------------------------------------
  // Indicadores

  /// Total previsto de despesas recorrentes reconhecidas no mês.
  Money recurringExpensesIn(YearMonth month) => monthEvents(
    const ProjectionFilter(
      types: {TransactionType.expense},
      sources: {EventSource.recurring},
    ),
    month,
  ).map((e) => -e.signed).sum();

  /// Parcelas ainda não pagas/faturadas (compromissos futuros).
  ({Money total, int count}) futureInstallments() {
    var total = Money.zero;
    var count = 0;
    for (final t in data.transactions) {
      if (!t.isInstallment || t.status == TransactionStatus.cancelled) continue;
      // Receita parcelada (reembolso) não é compromisso.
      if (t.type != TransactionType.expense) continue;
      if (t.status == TransactionStatus.completed && t.cardId == null) continue;
      final cash = cashDate(t);
      if (cash.isAfter(today)) {
        total += t.amount;
        count++;
      }
    }
    return (total: total, count: count);
  }

  // ---------------------------------------------------------------------------
  // Projetos

  ProjectSummary projectSummary(Project p) {
    var actual = Money.zero;
    var planned = Money.zero;
    var received = Money.zero;
    var count = 0;
    // Por conta: o que entrou por transferência do projeto e o que já saiu
    // dela (gasto do projeto ou transferência), só realizado e com previstos.
    final inNow = <String, Money>{}, outNow = <String, Money>{};
    final inAll = <String, Money>{}, outAll = <String, Money>{};
    void add(Map<String, Money> m, String? id, Money v) {
      if (id != null) m[id] = (m[id] ?? Money.zero) + v;
    }

    final fromReserve = {
      for (final r in p.reserves)
        if (r.txId != null && reserveUseOf(p, r) != null) r.txId!: -r.amount,
    };
    for (final t in projectTransactions(p)) {
      if (t.status == TransactionStatus.cancelled) continue;
      final done = isRealized(t);
      if (t.type == TransactionType.income) {
        if (t.cardId == null) {
          if (done) received += t.amount;
        } else if (done) {
          actual -= t.amount;
        } else {
          planned -= t.amount;
        }
        continue;
      }
      if (t.isTransfer) {
        add(inAll, t.destinationAccountId, t.amount);
        if (done) add(inNow, t.destinationAccountId, t.amount);
      } else {
        count++;
        if (done) {
          actual += t.amount;
        } else {
          planned += t.amount;
        }
      }
      // O que foi pago com a reserva não saiu do dinheiro transferido.
      final used = fromReserve[t.id] ?? Money.zero;
      final out = used > t.amount ? Money.zero : t.amount - used;
      add(outAll, t.accountId, out);
      if (done) add(outNow, t.accountId, out);
    }
    Money kept(Map<String, Money> into, Map<String, Money> out) {
      var total = Money.zero;
      for (final e in into.entries) {
        final v = e.value - (out[e.key] ?? Money.zero);
        if (v.isPositive) total += v;
      }
      return total;
    }

    return ProjectSummary(
      p,
      actual: actual,
      planned: planned,
      reserved: projectReserves(p).values.sum(),
      transferred: kept(inNow, outNow),
      received: received,
      forecastDedicated:
          actual +
          planned +
          kept(inAll, outAll) +
          projectReserves(p, includePlanned: true).values.sum(),
      transactionCount: count,
    );
  }

  late final Map<String, FinTransaction> _txById = {
    for (final t in data.transactions) t.id: t,
  };

  /// Lançamento pago com a reserva em [r], ou `null` se ele não vale mais
  /// (excluído, cancelado ou fora do projeto).
  FinTransaction? reserveUseOf(Project p, ProjectReserve r) {
    final t = _txById[r.txId];
    return t == null ||
            t.projectId != p.id ||
            t.type != TransactionType.expense ||
            t.status == TransactionStatus.cancelled
        ? null
        : t;
  }

  /// Quanto está reservado para o projeto, por conta. Um gasto previsto só
  /// consome a reserva quando é pago; com [includePlanned], ela já é
  /// descontada (é o que ainda dá para usar ou liberar).
  Map<String, Money> projectReserves(Project p, {bool includePlanned = false}) {
    final out = <String, Money>{};
    for (final r in p.reserves) {
      var v = r.amount;
      if (r.txId != null) {
        final t = reserveUseOf(p, r);
        if (t == null || (!includePlanned && !isRealized(t))) continue;
        // O lançamento pode ter sido editado para um valor menor.
        if (-v > t.amount) v = -t.amount;
      }
      out[r.accountId] = (out[r.accountId] ?? Money.zero) + v;
    }
    out.removeWhere((_, v) => !v.isPositive);
    return out;
  }

  /// Dinheiro da conta separado para projetos ativos. Continua no saldo.
  Money reservedInAccount(String accountId) => data.projects
      .where((p) => !p.archived)
      .map((p) => projectReserves(p)[accountId] ?? Money.zero)
      .sum();

  List<FinTransaction> projectTransactions(Project p) {
    final horizon = p.endDate ?? Dates.addMonths(today, 12);
    return transactionsUntil(horizon).where((t) => t.projectId == p.id).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  // ---------------------------------------------------------------------------
  // Rótulos

  String locationLabel(FinTransaction t) {
    if (t.cardId != null) return data.cardById[t.cardId]?.name ?? 'Cartão';
    if (t.isTransfer) {
      final from = data.accountById[t.accountId]?.name ?? '?';
      final to = data.accountById[t.destinationAccountId]?.name ?? '?';
      return '$from → $to';
    }
    return data.accountById[t.accountId]?.name ?? 'Sem conta';
  }

  String categoryLabel(String? id) {
    final c = data.categoryById[id];
    if (c == null) return 'Sem categoria';
    final parent = data.categoryById[c.parentId];
    return parent == null ? c.name : '${parent.name} › ${c.name}';
  }

  /// Categoria raiz (para agrupamentos).
  String rootCategoryId(String? id) {
    final c = data.categoryById[id];
    if (c == null) return '';
    return c.parentId ?? c.id;
  }
}
