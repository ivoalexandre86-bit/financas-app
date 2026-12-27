import '../../core/dates.dart';
import '../../core/money.dart';
import '../models/asset.dart';
import '../models/debt.dart';
import '../models/entities.dart';
import 'financial_engine.dart';

/// Composição do patrimônio líquido, bloco a bloco.
///
/// Saldo de conta corrente, faturas, parcelas e ajustes de resultado são
/// dinheiro do dia a dia e ficam de fora.
class NetWorth {
  /// Investimentos registrados e saldo das contas do tipo Investimentos.
  final Money investments;

  /// Bens registrados (imóveis, veículos…).
  final Money assets;

  /// Saldo do FGTS (ativo à parte: só vira caixa num saque).
  final Money fgts;

  /// Dívidas: as registradas à mão no patrimônio e o saldo devedor dos
  /// contratos ativos da aba Dívidas.
  final Money liabilities;

  const NetWorth({
    required this.investments,
    required this.assets,
    this.fgts = Money.zero,
    required this.liabilities,
  });

  Money get total => investments + assets + fgts - liabilities;
}

/// Ponto do gráfico de evolução (fim de cada mês).
class NetWorthPoint {
  final YearMonth month;
  final Money value;
  const NetWorthPoint(this.month, this.value);
}

class NetWorthEngine {
  final FinancialEngine engine;

  /// Contratos da aba Dívidas (os arquivados não contam).
  final List<DebtContract> debts;
  const NetWorthEngine(this.engine, {this.debts = const []});

  FinanceData get data => engine.data;

  Iterable<Account> get _investmentAccounts =>
      data.accounts.where((a) => a.active && a.type == AccountType.investment);

  NetWorth compute(List<Asset> items) {
    var assets = Money.zero, liabilities = Money.zero, fgts = Money.zero;
    var investments = _investmentAccounts
        .map((a) => engine.accountBalance(a.id))
        .sum();
    for (final a in items) {
      if (a.isFgts) {
        fgts += a.value;
      } else if (a.isLiability) {
        liabilities += a.value;
      } else if (a.isInvestment) {
        investments += a.value;
      } else {
        assets += a.value;
      }
    }
    return NetWorth(
      investments: investments,
      assets: assets,
      fgts: fgts,
      liabilities: liabilities + contracts,
    );
  }

  /// Saldo devedor somado dos contratos ativos.
  Money get contracts => debts
      .where((d) => !d.archived)
      .map((d) => d.outstanding ?? Money.zero)
      .sum();

  /// Saldo das contas de investimento no fim de [date] (só movimentações
  /// concluídas).
  Money _investmentAccountsAt(DateTime date) {
    final ids = {for (final a in _investmentAccounts) a.id};
    if (ids.isEmpty) return Money.zero;
    var bal = _investmentAccounts.map((a) => a.initialBalance).sum();
    for (final t in data.transactions) {
      if (t.status != TransactionStatus.completed || t.date.isAfter(date)) {
        continue;
      }
      final from = ids.contains(t.accountId);
      switch (t.type) {
        case TransactionType.income:
          if (from) bal += t.amount;
        case TransactionType.expense:
          if (from) bal -= t.amount;
        case TransactionType.transfer:
          if (from) bal -= t.amount;
          if (ids.contains(t.destinationAccountId)) bal += t.amount;
      }
    }
    for (final p in data.invoicePayments) {
      if (ids.contains(p.accountId) && !p.date.isAfter(date)) bal -= p.amount;
    }
    return bal;
  }

  /// Evolução mensal (até [maxMonths] meses): os meses anteriores usam o
  /// histórico de valores; o mês atual é o patrimônio completo.
  List<NetWorthPoint> history(List<Asset> items, {int maxMonths = 12}) {
    final now = engine.currentMonth;
    var first = now;
    void since(DateTime date) {
      final m = YearMonth.of(date);
      if (m < first) first = m;
    }

    for (final a in items) {
      if (a.history.isNotEmpty) since(a.history.first.date);
    }
    final ids = {for (final a in _investmentAccounts) a.id};
    for (final t in data.transactions) {
      if (t.status == TransactionStatus.completed &&
          (ids.contains(t.accountId) || ids.contains(t.destinationAccountId))) {
        since(t.date);
      }
    }
    final oldest = now.add(-(maxMonths - 1));
    if (first < oldest) first = oldest;
    return [
      for (final m in YearMonth.range(first, now))
        NetWorthPoint(
          m,
          m == now ? compute(items).total : _pastTotal(items, m.lastDay),
        ),
    ];
  }

  Money _pastTotal(List<Asset> items, DateTime end) {
    var v = _investmentAccountsAt(end);
    for (final a in items) {
      final x = a.valueAt(end);
      if (x != null) v += a.isLiability ? -x : x;
    }
    // Contrato não guarda saldos antigos: conta a partir da data do saldo.
    for (final d in debts) {
      if (d.archived || (d.balanceDate ?? d.createdAt).isAfter(end)) continue;
      v -= d.outstanding ?? Money.zero;
    }
    return v;
  }
}
