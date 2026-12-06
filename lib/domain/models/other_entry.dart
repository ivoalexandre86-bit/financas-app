import '../../core/dates.dart';
import 'enums.dart';

/// Pessoa cadastrada para dividir despesas (cadastro geral do app).
/// [isMe] marca o próprio usuário: a parte dele não gera cobrança.
/// [userId]/[email] vinculam a pessoa a um usuário do sistema (alguém com
/// login no app, como o dono da conta); nulos = só um nome.
class Person {
  final String id;
  final String name;
  final int color;
  final bool isMe;
  final String? userId;
  final String? email;
  const Person({
    required this.id,
    required this.name,
    this.color = 0xFF1565C0,
    this.isMe = false,
    this.userId,
    this.email,
  });

  bool get isUser => userId != null;

  Person copyWith({String? name, int? color, bool? isMe}) => Person(
    id: id,
    name: name ?? this.name,
    color: color ?? this.color,
    isMe: isMe ?? this.isMe,
    userId: userId,
    email: email,
  );

  /// Vincula a um usuário do sistema ([userId] nulo desfaz o vínculo).
  Person linkedTo(String? userId, {String? email}) => Person(
    id: id,
    name: name,
    color: color,
    isMe: isMe,
    userId: userId,
    email: userId == null ? null : email,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'isMe': isMe,
    if (userId != null) 'userId': userId,
    if (userId != null && email != null) 'email': email,
  };

  factory Person.fromJson(Map<String, Object?> j) => Person(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    color: (j['color'] as num?)?.toInt() ?? 0xFF1565C0,
    isMe: j['isMe'] as bool? ?? false,
    userId: j['userId'] as String?,
    email: j['email'] as String?,
  );
}

/// Como a parte de uma pessoa é definida.
enum AllocMode { percent, fixed }

/// Parte de uma pessoa num lançamento: percentual ou valor fixo (centavos).
class Allocation {
  final String personId;
  final AllocMode mode;

  /// Percentual (0–100) ou centavos, conforme [mode].
  final num value;
  const Allocation(this.personId, this.mode, this.value);

  Map<String, Object?> toJson() => {
    'personId': personId,
    'mode': mode.name,
    'value': value,
  };

  factory Allocation.fromJson(Map<String, Object?> j) => Allocation(
    j['personId'] as String,
    AllocMode.values.asNameMap()[j['mode']] ?? AllocMode.percent,
    (j['value'] as num?) ?? 0,
  );
}

const paymentMethods = ['Pix', 'Dinheiro', 'Transferência', 'Cartão', 'Outro'];

/// Pagamento (reembolso) feito por uma pessoa para a sua parte.
class OtherPayment {
  final String id;
  final String personId;
  final int amount; // centavos
  final DateTime date;
  final String method;
  final String note;
  const OtherPayment({
    required this.id,
    required this.personId,
    required this.amount,
    required this.date,
    this.method = 'Pix',
    this.note = '',
  });

  /// Id fixo da receita de reembolso gerada por este pagamento (evita
  /// duplicidade: o mesmo pagamento sempre grava o mesmo lançamento).
  String get incomeTxId => 'oe_pay_$id';

  OtherPayment copyWith({
    int? amount,
    DateTime? date,
    String? method,
    String? note,
  }) => OtherPayment(
    id: id,
    personId: personId,
    amount: amount ?? this.amount,
    date: date ?? this.date,
    method: method ?? this.method,
    note: note ?? this.note,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'personId': personId,
    'amount': amount,
    'date': Dates.toIso(date),
    'method': method,
    'note': note,
  };

  factory OtherPayment.fromJson(Map<String, Object?> j) => OtherPayment(
    id: j['id'] as String,
    personId: j['personId'] as String,
    amount: (j['amount'] as num).toInt(),
    date: DateTime.parse(j['date'] as String),
    method: j['method'] as String? ?? 'Pix',
    note: j['note'] as String? ?? '',
  );
}

/// Linha do histórico de um lançamento.
class HistoryEntry {
  final DateTime at;
  final String text;
  const HistoryEntry(this.at, this.text);
  Map<String, Object?> toJson() => {'at': at.toIso8601String(), 'text': text};
  factory HistoryEntry.fromJson(Map<String, Object?> j) =>
      HistoryEntry(DateTime.parse(j['at'] as String), j['text'] as String);
}

/// Lançamento que faz parte de uma série: recorrência ou parcelamento.
enum OtherSeriesKind {
  recurring('Recorrente'),
  installment('Parcelado');

  final String label;
  const OtherSeriesKind(this.label);
}

/// Situação de pagamento.
enum PayStatus {
  pending('Pendente'),
  partial('Parcial'),
  paid('Pago');

  final String label;
  const PayStatus(this.label);
}

/// Parte calculada de uma pessoa, com o que já pagou.
class PersonShare {
  final String personId;
  final double? percent;
  final int owed;
  final int paid;
  const PersonShare(this.personId, this.percent, this.owed, this.paid);
  int get balance => owed - paid;
  PayStatus get status => paid <= 0
      ? PayStatus.pending
      : paid >= owed
      ? PayStatus.paid
      : PayStatus.partial;
}

/// "Outras despesas" / "Outras receitas": lançamentos detalhados que entram
/// no orçamento como **uma linha por mês** (como a fatura do cartão).
class OtherEntry {
  final String id;
  final TransactionType type; // income | expense
  final String description;
  final int amount; // centavos, total
  final YearMonth month; // mês de referência
  final DateTime? dueDate;
  final String notes;

  /// Entra na linha consolidada do orçamento do mês.
  final bool linked;

  /// Vinculada pela **minha parte** (soma das pessoas marcadas como "eu")
  /// em vez do total. A parte dos outros fica fora do orçamento, então os
  /// reembolsos deles também não viram receita.
  final bool linkMineOnly;

  /// Situação do próprio lançamento: despesa paga por mim / receita recebida.
  final bool settled;
  final List<Allocation> allocations;
  final List<OtherPayment> payments;
  final List<HistoryEntry> history;

  /// Série (recorrência ou parcelamento) a que pertence; nulo = avulso.
  final String? seriesId;
  final OtherSeriesKind? seriesKind;

  /// Posição na série (1 = primeira) e total de lançamentos da série.
  final int seriesIndex;
  final int seriesCount;

  /// Conta ou cartão por onde a despesa sai no orçamento; nulos = a conta
  /// padrão de Outras despesas.
  final String? accountId;
  final String? cardId;

  /// Categoria no orçamento; nula = "Outras despesas"/"Outras receitas".
  final String? categoryId;

  /// Exclusão lógica (preserva o histórico de pagamentos).
  final DateTime? deletedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  OtherEntry({
    required this.id,
    required this.type,
    required this.description,
    required this.amount,
    required this.month,
    this.dueDate,
    this.notes = '',
    this.linked = true,
    this.linkMineOnly = false,
    this.settled = false,
    this.allocations = const [],
    this.payments = const [],
    this.history = const [],
    this.seriesId,
    this.seriesKind,
    this.seriesIndex = 0,
    this.seriesCount = 0,
    this.accountId,
    this.cardId,
    this.categoryId,
    this.deletedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  bool get isIncome => type == TransactionType.income;
  bool get isDeleted => deletedAt != null;
  bool get inSeries => seriesId != null;

  /// "3/10" nas parcelas; "3ª de 12" nas recorrências.
  String get seriesLabel => switch (seriesKind) {
    OtherSeriesKind.installment => '$seriesIndex/$seriesCount',
    OtherSeriesKind.recurring => '$seriesIndexª de $seriesCount',
    null => '',
  };

  /// Valor de cada pessoa. Percentuais são divididos sem perder centavos;
  /// valores fixos são usados como estão.
  Map<String, int> owedByPerson() {
    final out = <String, int>{};
    final pct = <String, double>{};
    for (final a in allocations) {
      if (a.mode == AllocMode.fixed) {
        out[a.personId] = a.value.round();
      } else if (a.value > 0) {
        pct[a.personId] = a.value.toDouble();
      }
    }
    if (pct.isEmpty) return out;
    final total = pct.values.fold(0.0, (a, p) => a + p);
    var used = 0;
    final fracs = <String, double>{};
    for (final e in pct.entries) {
      final exact = amount * e.value / 100;
      out[e.key] = exact.floor();
      fracs[e.key] = exact - exact.floor();
      used += exact.floor();
    }
    final target = (amount * total.clamp(0, 100) / 100).round();
    final order = fracs.keys.toList()
      ..sort((a, b) => fracs[b]!.compareTo(fracs[a]!));
    for (var k = 0; used < target && order.isNotEmpty; k++) {
      final id = order[k % order.length];
      out[id] = out[id]! + 1;
      used++;
    }
    return out;
  }

  /// Minha parte: soma das pessoas em [meIds].
  int mineOf(Set<String> meIds) => owedByPerson().entries
      .where((x) => meIds.contains(x.key))
      .fold(0, (a, x) => a + x.value);

  /// Valor que entra no orçamento quando vinculada.
  int budgetAmount(Set<String> meIds) =>
      linkMineOnly && !isIncome ? mineOf(meIds) : amount;

  int get allocated => owedByPerson().values.fold(0, (a, v) => a + v);
  int get unallocated => amount - allocated;

  int paidBy(String personId) => payments
      .where((p) => p.personId == personId)
      .fold(0, (a, p) => a + p.amount);

  List<PersonShare> shares() {
    final owed = owedByPerson();
    return [
      for (final a in allocations)
        PersonShare(
          a.personId,
          a.mode == AllocMode.percent ? a.value.toDouble() : null,
          owed[a.personId] ?? 0,
          paidBy(a.personId),
        ),
    ];
  }

  /// Partes por pessoa, com o que não foi dividido atribuído ao responsável
  /// pelo orçamento ([meId]; vazio quando não há "eu" cadastrado). Só vale
  /// para despesas: em receitas a parte sem divisão segue sem pagador.
  List<PersonShare> sharesWithOwner(String meId) {
    final list = shares();
    final rest = unallocated;
    if (isIncome || rest <= 0 || allocations.isEmpty) return list;
    final i = list.indexWhere((s) => s.personId == meId);
    final owed = (i < 0 ? 0 : list[i].owed) + rest;
    final share = PersonShare(
      meId,
      amount <= 0 ? null : owed * 100 / amount,
      owed,
      paidBy(meId),
    );
    if (i < 0) {
      list.add(share);
    } else {
      list[i] = share;
    }
    return list;
  }

  /// Partes de outras pessoas (exclui quem é "eu").
  List<PersonShare> othersShares(Set<String> meIds) =>
      shares().where((s) => !meIds.contains(s.personId)).toList();

  /// Situação dos reembolsos das outras pessoas.
  PayStatus? reimbursementStatus(Set<String> meIds) {
    final o = othersShares(meIds).where((s) => s.owed > 0).toList();
    if (o.isEmpty) return null;
    if (o.every((s) => s.status == PayStatus.paid)) return PayStatus.paid;
    if (o.every((s) => s.status == PayStatus.pending)) return PayStatus.pending;
    return PayStatus.partial;
  }

  int get paidTotal => payments.fold(0, (a, p) => a + p.amount);

  /// Receita: quanto já entrou (tudo, se marcada como recebida).
  int get received => settled ? amount : paidTotal.clamp(0, amount);

  /// Situação do lançamento como um todo: despesa = reembolsos das outras
  /// pessoas; receita = recebimento.
  PayStatus? status(Set<String> meIds) {
    if (!isIncome) return reimbursementStatus(meIds);
    final r = received;
    return r <= 0
        ? PayStatus.pending
        : r >= amount
        ? PayStatus.paid
        : PayStatus.partial;
  }

  OtherEntry withHistory(String text) =>
      copyWith(history: [...history, HistoryEntry(DateTime.now(), text)]);

  OtherEntry copyWith({
    TransactionType? type,
    String? description,
    int? amount,
    YearMonth? month,
    Object? dueDate = _keep,
    String? notes,
    bool? linked,
    bool? linkMineOnly,
    bool? settled,
    List<Allocation>? allocations,
    List<OtherPayment>? payments,
    List<HistoryEntry>? history,
    Object? seriesId = _keep,
    Object? seriesKind = _keep,
    int? seriesIndex,
    int? seriesCount,
    Object? accountId = _keep,
    Object? cardId = _keep,
    Object? categoryId = _keep,
    Object? deletedAt = _keep,
    DateTime? updatedAt,
    String? id,
  }) => OtherEntry(
    id: id ?? this.id,
    type: type ?? this.type,
    description: description ?? this.description,
    amount: amount ?? this.amount,
    month: month ?? this.month,
    dueDate: dueDate == _keep ? this.dueDate : dueDate as DateTime?,
    notes: notes ?? this.notes,
    linked: linked ?? this.linked,
    linkMineOnly: linkMineOnly ?? this.linkMineOnly,
    settled: settled ?? this.settled,
    allocations: allocations ?? this.allocations,
    payments: payments ?? this.payments,
    history: history ?? this.history,
    seriesId: seriesId == _keep ? this.seriesId : seriesId as String?,
    seriesKind: seriesKind == _keep
        ? this.seriesKind
        : seriesKind as OtherSeriesKind?,
    seriesIndex: seriesIndex ?? this.seriesIndex,
    seriesCount: seriesCount ?? this.seriesCount,
    accountId: accountId == _keep ? this.accountId : accountId as String?,
    cardId: cardId == _keep ? this.cardId : cardId as String?,
    categoryId: categoryId == _keep ? this.categoryId : categoryId as String?,
    deletedAt: deletedAt == _keep ? this.deletedAt : deletedAt as DateTime?,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'description': description,
    'amount': amount,
    'month': month.key,
    'dueDate': dueDate == null ? null : Dates.toIso(dueDate!),
    'notes': notes,
    'linked': linked,
    if (linkMineOnly) 'linkMineOnly': true,
    'settled': settled,
    'allocations': [for (final a in allocations) a.toJson()],
    'payments': [for (final p in payments) p.toJson()],
    'history': [for (final h in history) h.toJson()],
    'seriesId': seriesId,
    'seriesKind': seriesKind?.name,
    'seriesIndex': seriesIndex,
    'seriesCount': seriesCount,
    'accountId': ?accountId,
    'cardId': ?cardId,
    'categoryId': ?categoryId,
    'deletedAt': deletedAt?.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory OtherEntry.fromJson(Map<String, Object?> j) {
    List<T> list<T>(String k, T Function(Map<String, Object?>) f) => [
      for (final x in (j[k] as List?) ?? const [])
        f((x as Map).cast<String, Object?>()),
    ];
    DateTime? date(Object? v) => v == null ? null : DateTime.parse(v as String);
    return OtherEntry(
      id: j['id'] as String,
      type: TransactionType.values.byName(j['type'] as String),
      description: j['description'] as String? ?? '',
      amount: (j['amount'] as num?)?.toInt() ?? 0,
      month: YearMonth.parse(j['month'] as String),
      dueDate: date(j['dueDate']),
      notes: j['notes'] as String? ?? '',
      linked: j['linked'] as bool? ?? true,
      linkMineOnly: j['linkMineOnly'] as bool? ?? false,
      settled: j['settled'] as bool? ?? false,
      allocations: list('allocations', Allocation.fromJson),
      payments: list('payments', OtherPayment.fromJson),
      history: list('history', HistoryEntry.fromJson),
      seriesId: j['seriesId'] as String?,
      seriesKind: OtherSeriesKind.values.asNameMap()[j['seriesKind']],
      seriesIndex: (j['seriesIndex'] as num?)?.toInt() ?? 0,
      accountId: j['accountId'] as String?,
      cardId: j['cardId'] as String?,
      categoryId: j['categoryId'] as String?,
      seriesCount: (j['seriesCount'] as num?)?.toInt() ?? 0,
      deletedAt: date(j['deletedAt']),
      createdAt: date(j['createdAt']),
      updatedAt: date(j['updatedAt']),
    );
  }
}

const _keep = Object();
