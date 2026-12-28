import '../../core/dates.dart';
import '../../core/money.dart';
import 'fgts.dart';

// Bens e dívidas registrados à mão para o patrimônio líquido.

enum AssetKind {
  realEstate('Imóvel'),
  vehicle('Veículo'),
  investment('Investimento'),
  other('Outro bem'),
  fgts('FGTS', separate: true),
  financing('Financiamento', liability: true),
  loan('Empréstimo', liability: true),
  otherDebt('Outra dívida', liability: true);

  final String label;
  final bool liability;

  /// Tem tela própria (ex.: FGTS) e não aparece no formulário genérico.
  final bool separate;
  const AssetKind(this.label, {this.liability = false, this.separate = false});

  static List<AssetKind> of({required bool liability}) =>
      values.where((k) => k.liability == liability && !k.separate).toList();
}

/// Valor de um bem (ou dívida) em uma data.
class AssetValue {
  final DateTime date;
  final Money value;
  const AssetValue(this.date, this.value);

  Map<String, Object?> toJson() => {
    'date': Dates.toIso(date),
    'value': value.cents,
  };

  factory AssetValue.fromJson(Map<String, Object?> j) => AssetValue(
    Dates.fromIso(j['date'] as String),
    Money((j['value'] as int?) ?? 0),
  );
}

/// Aporte num investimento com dinheiro que saiu de uma conta. [txId] é o
/// lançamento em Movimentações: se ele for alterado ou excluído, o valor do
/// investimento acompanha.
class AssetMove {
  final String txId;
  final DateTime date;
  final Money amount;
  const AssetMove({
    required this.txId,
    required this.date,
    required this.amount,
  });

  Map<String, Object?> toJson() => {
    'txId': txId,
    'date': Dates.toIso(date),
    'amount': amount.cents,
  };

  factory AssetMove.fromJson(Map<String, Object?> j) => AssetMove(
    txId: j['txId'] as String,
    date: Dates.fromIso(j['date'] as String),
    amount: Money((j['amount'] as int?) ?? 0),
  );
}

/// Bem (imóvel, veículo, investimento…) ou dívida fora do app (financiamento,
/// empréstimo). [value] é sempre positivo; [isLiability] diz se subtrai.
class Asset {
  final String id;
  final String name;
  final AssetKind kind;
  final Money value;
  final String notes;
  final DateTime updatedAt;

  /// Dados do FGTS (só quando [kind] é [AssetKind.fgts]).
  final FgtsDetails? fgts;

  /// Valores anteriores, em ordem de data (um por dia).
  final List<AssetValue> history;

  /// Aportes que saíram de uma conta (só investimentos).
  final List<AssetMove> moves;

  Asset({
    required this.id,
    required this.name,
    required this.kind,
    required this.value,
    this.notes = '',
    this.history = const [],
    this.moves = const [],
    this.fgts,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  bool get isLiability => kind.liability;
  bool get isFgts => kind == AssetKind.fgts;
  bool get isInvestment => kind == AssetKind.investment;

  /// Valor com sinal: negativo para dívidas.
  Money get signed => isLiability ? -value : value;

  /// Último valor registrado até [date] (ou `null` se não havia).
  Money? valueAt(DateTime date) {
    Money? v;
    for (final h in history) {
      if (h.date.isAfter(date)) break;
      v = h.value;
    }
    return v;
  }

  /// Registra [v] em [date] no histórico (substitui o valor do mesmo dia).
  Asset withValue(Money v, DateTime date) {
    final d = Dates.dateOnly(date);
    final h = [
      ...history.where((x) => Dates.dateOnly(x.date) != d),
      AssetValue(d, v),
    ]..sort((a, b) => a.date.compareTo(b.date));
    // Uma data antiga só entra no histórico; o valor atual é o mais recente.
    return copyWith(value: h.last.value, history: h);
  }

  /// Soma [delta] ao valor a partir de [date]: os valores registrados depois
  /// dessa data também mudam. Nunca fica negativo.
  Asset shifted(Money delta, DateTime date) {
    final d = Dates.dateOnly(date);
    Money add(Money v) => (v + delta).isNegative ? Money.zero : v + delta;
    final h = [
      for (final x in history)
        Dates.dateOnly(x.date).isBefore(d)
            ? x
            : AssetValue(x.date, add(x.value)),
      if (!history.any((x) => Dates.dateOnly(x.date) == d))
        AssetValue(d, add(valueAt(d) ?? Money.zero)),
    ]..sort((a, b) => a.date.compareTo(b.date));
    return copyWith(value: h.last.value, history: h);
  }

  /// Registra (ou troca, pelo [AssetMove.txId]) um aporte e ajusta o valor.
  Asset withMove(AssetMove m) {
    final old = moves.where((x) => x.txId == m.txId).firstOrNull;
    if (old != null && old.amount == m.amount && old.date == m.date) {
      return this;
    }
    final base = old == null ? this : shifted(-old.amount, old.date);
    return base
        .shifted(m.amount, m.date)
        .copyWith(moves: [...moves.where((x) => x.txId != m.txId), m]);
  }

  /// Desfaz o aporte do lançamento [txId].
  Asset withoutMove(String txId) {
    final old = moves.where((x) => x.txId == txId).firstOrNull;
    if (old == null) return this;
    return shifted(
      -old.amount,
      old.date,
    ).copyWith(moves: moves.where((x) => x.txId != txId).toList());
  }

  Asset copyWith({
    String? name,
    AssetKind? kind,
    Money? value,
    String? notes,
    List<AssetValue>? history,
    List<AssetMove>? moves,
    FgtsDetails? fgts,
  }) => Asset(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    value: value ?? this.value,
    notes: notes ?? this.notes,
    history: history ?? this.history,
    moves: moves ?? this.moves,
    fgts: fgts ?? this.fgts,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'value': value.cents,
    'isLiability': isLiability,
    'notes': notes,
    'history': [for (final h in history) h.toJson()],
    if (moves.isNotEmpty) 'moves': [for (final m in moves) m.toJson()],
    if (fgts != null) 'fgts': fgts!.toJson(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory Asset.fromJson(Map<String, Object?> j) {
    final kind = AssetKind.values.where((k) => k.name == j['kind']).firstOrNull;
    return Asset(
      id: j['id'] as String,
      name: (j['name'] as String?) ?? 'Bem',
      kind:
          kind ??
          ((j['isLiability'] as bool?) ?? false
              ? AssetKind.otherDebt
              : AssetKind.other),
      value: Money((j['value'] as int?) ?? 0),
      notes: (j['notes'] as String?) ?? '',
      history: [
        for (final h in (j['history'] as List?) ?? const [])
          AssetValue.fromJson(Map<String, Object?>.from(h as Map)),
      ]..sort((a, b) => a.date.compareTo(b.date)),
      moves: [
        for (final m in (j['moves'] as List?) ?? const [])
          AssetMove.fromJson(Map<String, Object?>.from(m as Map)),
      ],
      fgts: j['fgts'] is Map
          ? FgtsDetails.fromJson(Map<String, Object?>.from(j['fgts'] as Map))
          : null,
      updatedAt: j['updatedAt'] == null
          ? null
          : DateTime.parse(j['updatedAt'] as String),
    );
  }
}
