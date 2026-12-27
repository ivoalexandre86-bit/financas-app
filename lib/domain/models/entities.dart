import '../../core/dates.dart';
import '../../core/money.dart';
import 'enums.dart';

export 'banks.dart';
export 'enums.dart';

// Helpers de serialização ---------------------------------------------------

String? _d(DateTime? d) => d == null ? null : Dates.toIso(d);
DateTime? _pd(Object? s) => s == null ? null : Dates.fromIso(s as String);
DateTime _ts(Object? s) =>
    s == null ? DateTime.now() : DateTime.parse(s as String);

/// Sentinela para `copyWith` permitir atribuir `null` explicitamente.
const Object _unset = Object();

// Dependente ----------------------------------------------------------------

/// Pessoa que usa uma conta ou um cartão do titular (cartão adicional,
/// cartão de dependente, conta conjunta). É só um rótulo: não tem login.
/// Lançamentos com `holderId` nulo são do titular.
class Dependent {
  final String id;
  final String name;

  /// Final do cartão adicional (opcional; só faz sentido em cartões).
  final String lastFour;

  /// WhatsApp do dependente, só dígitos (opcional). Despesas que ele manda
  /// ao bot entram neste cartão/conta com "Quem usou" = ele.
  final String phone;

  const Dependent({
    required this.id,
    required this.name,
    this.lastFour = '',
    this.phone = '',
  });

  Dependent copyWith({String? name, String? lastFour, String? phone}) =>
      Dependent(
        id: id,
        name: name ?? this.name,
        lastFour: lastFour ?? this.lastFour,
        phone: phone ?? this.phone,
      );

  /// "Ana" ou "Ana •• 1234".
  String get label => lastFour.isEmpty ? name : '$name •• $lastFour';

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (lastFour.isNotEmpty) 'lastFour': lastFour,
    if (phone.isNotEmpty) 'phone': phone,
  };

  factory Dependent.fromJson(Map<String, Object?> j) => Dependent(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? '',
    lastFour: (j['lastFour'] as String?) ?? '',
    phone: (j['phone'] as String?) ?? '',
  );

  static List<Dependent> listFromJson(Object? v) => [
    for (final d in (v as List?) ?? const [])
      if (d is Map) Dependent.fromJson(Map<String, Object?>.from(d)),
  ];

  /// "(47) 99999-1234" para exibir; outros formatos ficam como estão.
  static String formatPhone(String digits) {
    var d = digits;
    if (d.length == 13 && d.startsWith('55')) d = d.substring(2);
    if (d.length == 11) {
      return '(${d.substring(0, 2)}) ${d.substring(2, 7)}-${d.substring(7)}';
    }
    if (d.length == 10) {
      return '(${d.substring(0, 2)}) ${d.substring(2, 6)}-${d.substring(6)}';
    }
    return digits;
  }
}

// Conta ----------------------------------------------------------------------

class Account {
  final String id;
  final String name;
  final String institution;

  /// Código COMPE da instituição (ex.: "341"); vazio quando não é um banco
  /// da lista padrão.
  final String institutionCode;
  final AccountType type;
  final Money initialBalance;
  final bool active;
  final int color;

  /// Dependentes / portadores adicionais (ver [Dependent]).
  final List<Dependent> dependents;

  /// Conta compartilhada do casal: o dinheiro é dos dois. Ao lançar, o app
  /// pergunta se debita (ou credita) a minha conta ou a do casal, e o saldo
  /// dela aparece à parte do meu.
  final bool joint;
  final DateTime createdAt;
  final DateTime updatedAt;

  Account({
    required this.id,
    required this.name,
    this.institution = '',
    this.institutionCode = '',
    this.type = AccountType.checking,
    this.initialBalance = Money.zero,
    this.active = true,
    this.color = 0xFF2457D6,
    this.dependents = const [],
    this.joint = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  Account copyWith({
    String? name,
    String? institution,
    String? institutionCode,
    AccountType? type,
    Money? initialBalance,
    bool? active,
    int? color,
    List<Dependent>? dependents,
    bool? joint,
  }) => Account(
    id: id,
    name: name ?? this.name,
    institution: institution ?? this.institution,
    institutionCode: institutionCode ?? this.institutionCode,
    type: type ?? this.type,
    initialBalance: initialBalance ?? this.initialBalance,
    active: active ?? this.active,
    color: color ?? this.color,
    dependents: dependents ?? this.dependents,
    joint: joint ?? this.joint,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'institution': institution,
    'institutionCode': institutionCode,
    'type': type.name,
    'initialBalance': initialBalance.cents,
    'active': active,
    'color': color,
    if (dependents.isNotEmpty)
      'dependents': dependents.map((d) => d.toJson()).toList(),
    if (joint) 'joint': true,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory Account.fromJson(Map<String, Object?> j) => Account(
    id: j['id'] as String,
    name: j['name'] as String,
    institution: (j['institution'] as String?) ?? '',
    institutionCode: (j['institutionCode'] as String?) ?? '',
    type: enumByName(
      AccountType.values,
      j['type'] as String?,
      AccountType.checking,
    ),
    initialBalance: Money((j['initialBalance'] as int?) ?? 0),
    active: (j['active'] as bool?) ?? true,
    color: (j['color'] as int?) ?? 0xFF2457D6,
    dependents: Dependent.listFromJson(j['dependents']),
    joint: j['joint'] == true,
    createdAt: _ts(j['createdAt']),
    updatedAt: _ts(j['updatedAt']),
  );

  Dependent? dependentById(String? id) {
    if (id == null) return null;
    for (final d in dependents) {
      if (d.id == id) return d;
    }
    return null;
  }
}

// Cartão de crédito -----------------------------------------------------------

class CreditCard {
  final String id;
  final String name;
  final String bank;

  /// Código COMPE do banco emissor (ex.: "260"); vazio quando livre.
  final String bankCode;
  final String brand;
  final String lastFour;
  final Money limit;

  /// Dia de fechamento da fatura (1–31; limitado ao fim do mês).
  final int closingDay;

  /// Dia de vencimento da fatura (1–31; limitado ao fim do mês).
  final int dueDay;
  final bool active;
  final String? paymentAccountId;
  final int color;

  /// Dependentes / portadores adicionais (ver [Dependent]).
  final List<Dependent> dependents;

  /// Categorias oferecidas ao lançar neste cartão pelo WhatsApp e a divisão
  /// de cada uma. Vazia: todas as categorias, como antes.
  final List<CardWhatsCategory> whatsappCategories;
  final DateTime createdAt;
  final DateTime updatedAt;

  CreditCard({
    required this.id,
    required this.name,
    this.bank = '',
    this.bankCode = '',
    this.brand = '',
    this.lastFour = '',
    this.limit = Money.zero,
    required this.closingDay,
    required this.dueDay,
    this.active = true,
    this.paymentAccountId,
    this.color = 0xFF1B2A4A,
    this.dependents = const [],
    this.whatsappCategories = const [],
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  CreditCard copyWith({
    String? name,
    String? bank,
    String? bankCode,
    String? brand,
    String? lastFour,
    Money? limit,
    int? closingDay,
    int? dueDay,
    bool? active,
    Object? paymentAccountId = _unset,
    int? color,
    List<Dependent>? dependents,
    List<CardWhatsCategory>? whatsappCategories,
  }) => CreditCard(
    id: id,
    name: name ?? this.name,
    bank: bank ?? this.bank,
    bankCode: bankCode ?? this.bankCode,
    brand: brand ?? this.brand,
    lastFour: lastFour ?? this.lastFour,
    limit: limit ?? this.limit,
    closingDay: closingDay ?? this.closingDay,
    dueDay: dueDay ?? this.dueDay,
    active: active ?? this.active,
    paymentAccountId: identical(paymentAccountId, _unset)
        ? this.paymentAccountId
        : paymentAccountId as String?,
    color: color ?? this.color,
    dependents: dependents ?? this.dependents,
    whatsappCategories: whatsappCategories ?? this.whatsappCategories,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'bank': bank,
    'bankCode': bankCode,
    'brand': brand,
    'lastFour': lastFour,
    'limit': limit.cents,
    'closingDay': closingDay,
    'dueDay': dueDay,
    'active': active,
    'paymentAccountId': paymentAccountId,
    'color': color,
    if (dependents.isNotEmpty)
      'dependents': dependents.map((d) => d.toJson()).toList(),
    if (whatsappCategories.isNotEmpty)
      'whatsappCategories': whatsappCategories.map((c) => c.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory CreditCard.fromJson(Map<String, Object?> j) => CreditCard(
    id: j['id'] as String,
    name: j['name'] as String,
    bank: (j['bank'] as String?) ?? '',
    bankCode: (j['bankCode'] as String?) ?? '',
    brand: (j['brand'] as String?) ?? '',
    lastFour: (j['lastFour'] as String?) ?? '',
    limit: Money((j['limit'] as int?) ?? 0),
    closingDay: j['closingDay'] as int,
    dueDay: j['dueDay'] as int,
    active: (j['active'] as bool?) ?? true,
    paymentAccountId: j['paymentAccountId'] as String?,
    color: (j['color'] as int?) ?? 0xFF1B2A4A,
    dependents: Dependent.listFromJson(j['dependents']),
    whatsappCategories: CardWhatsCategory.listFromJson(j['whatsappCategories']),
    createdAt: _ts(j['createdAt']),
    updatedAt: _ts(j['updatedAt']),
  );

  Dependent? dependentById(String? id) {
    if (id == null) return null;
    for (final d in dependents) {
      if (d.id == id) return d;
    }
    return null;
  }
}

/// Categoria oferecida no WhatsApp para um cartão e, se houver, a divisão
/// dela num grupo de despesas compartilhadas (ex.: no "Cartão casa",
/// Mercado é dividido 50/50 no grupo Casa).
class CardWhatsCategory {
  /// Categoria (ou subcategoria) do orçamento.
  final String categoryId;

  /// Grupo e categoria do grupo onde a despesa é dividida; null = só minha.
  final String? groupId;
  final String? shareCategoryId;

  /// Percentuais (pontos-base) usados neste cartão; null = os da categoria
  /// do grupo.
  final Map<String, int>? percentages;

  const CardWhatsCategory({
    required this.categoryId,
    this.groupId,
    this.shareCategoryId,
    this.percentages,
  });

  bool get isShared => groupId != null && shareCategoryId != null;

  Map<String, Object?> toJson() => {
    'categoryId': categoryId,
    if (isShared) 'groupId': groupId,
    if (isShared) 'shareCategoryId': shareCategoryId,
    if (isShared && percentages != null) 'percentages': percentages,
  };

  factory CardWhatsCategory.fromJson(Map<String, Object?> j) {
    final p = j['percentages'];
    return CardWhatsCategory(
      categoryId: j['categoryId'] as String,
      groupId: j['groupId'] as String?,
      shareCategoryId: j['shareCategoryId'] as String?,
      percentages: p is Map
          ? {
              for (final e in p.entries)
                if (e.value is num) e.key as String: (e.value as num).toInt(),
            }
          : null,
    );
  }

  static List<CardWhatsCategory> listFromJson(Object? v) => [
    for (final c in (v as List?) ?? const [])
      if (c is Map && c['categoryId'] is String)
        CardWhatsCategory.fromJson(Map<String, Object?>.from(c)),
  ];
}

// Categoria -----------------------------------------------------------------

class FinCategory {
  final String id;
  final String name;
  final CategoryKind kind;
  final String? parentId;
  final String icon; // chave do ícone (ver ui/widgets/category_icons.dart)
  final int color;

  /// Criada pelo administrador para todos os usuários (só ele altera).
  final bool global;
  final DateTime createdAt;
  final DateTime updatedAt;

  FinCategory({
    required this.id,
    required this.name,
    required this.kind,
    this.parentId,
    this.icon = 'other',
    this.color = 0xFF6B7280,
    this.global = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  FinCategory copyWith({
    String? name,
    CategoryKind? kind,
    Object? parentId = _unset,
    String? icon,
    int? color,
    bool? global,
  }) => FinCategory(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    parentId: identical(parentId, _unset) ? this.parentId : parentId as String?,
    icon: icon ?? this.icon,
    color: color ?? this.color,
    global: global ?? this.global,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'parentId': parentId,
    'icon': icon,
    'color': color,
    if (global) 'global': true,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory FinCategory.fromJson(Map<String, Object?> j) => FinCategory(
    id: j['id'] as String,
    name: j['name'] as String,
    kind: enumByName(
      CategoryKind.values,
      j['kind'] as String?,
      CategoryKind.expense,
    ),
    parentId: j['parentId'] as String?,
    icon: (j['icon'] as String?) ?? 'other',
    color: (j['color'] as int?) ?? 0xFF6B7280,
    global: j['global'] == true,
    createdAt: _ts(j['createdAt']),
    updatedAt: _ts(j['updatedAt']),
  );
}

// Projeto -------------------------------------------------------------------

/// Movimento da reserva de um projeto: dinheiro separado (positivo) ou
/// liberado (negativo) que continua no saldo da conta [accountId].
///
/// Com [txId], é a parte da reserva usada para pagar aquele lançamento: só
/// vale enquanto ele existir, não estiver cancelado e for do projeto.
class ProjectReserve {
  final String id;
  final DateTime date;
  final Money amount;
  final String accountId;
  final String note;
  final String? txId;

  const ProjectReserve({
    required this.id,
    required this.date,
    required this.amount,
    required this.accountId,
    this.note = '',
    this.txId,
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'date': _d(date),
    'amount': amount.cents,
    'accountId': accountId,
    'note': note,
    if (txId != null) 'txId': txId,
  };

  factory ProjectReserve.fromJson(Map<String, Object?> j) => ProjectReserve(
    id: j['id'] as String,
    date: _pd(j['date'])!,
    amount: Money((j['amount'] as int?) ?? 0),
    accountId: (j['accountId'] as String?) ?? '',
    note: (j['note'] as String?) ?? '',
    txId: j['txId'] as String?,
  );
}

class Project {
  final String id;
  final String name;
  final String description;
  final Money budget;
  final DateTime? startDate;
  final DateTime? endDate;
  final bool archived;
  final int color;

  /// Dinheiro separado para o projeto sem sair da conta.
  final List<ProjectReserve> reserves;
  final DateTime createdAt;
  final DateTime updatedAt;

  Project({
    required this.id,
    required this.name,
    this.description = '',
    this.budget = Money.zero,
    this.startDate,
    this.endDate,
    this.archived = false,
    this.color = 0xFF2457D6,
    this.reserves = const [],
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  Project copyWith({
    String? name,
    String? description,
    Money? budget,
    Object? startDate = _unset,
    Object? endDate = _unset,
    bool? archived,
    int? color,
    List<ProjectReserve>? reserves,
  }) => Project(
    id: id,
    name: name ?? this.name,
    description: description ?? this.description,
    budget: budget ?? this.budget,
    startDate: identical(startDate, _unset)
        ? this.startDate
        : startDate as DateTime?,
    endDate: identical(endDate, _unset) ? this.endDate : endDate as DateTime?,
    archived: archived ?? this.archived,
    color: color ?? this.color,
    reserves: reserves ?? this.reserves,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'budget': budget.cents,
    'startDate': _d(startDate),
    'endDate': _d(endDate),
    'archived': archived,
    'color': color,
    if (reserves.isNotEmpty) 'reserves': [for (final r in reserves) r.toJson()],
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory Project.fromJson(Map<String, Object?> j) => Project(
    id: j['id'] as String,
    name: j['name'] as String,
    description: (j['description'] as String?) ?? '',
    budget: Money((j['budget'] as int?) ?? 0),
    startDate: _pd(j['startDate']),
    endDate: _pd(j['endDate']),
    archived: (j['archived'] as bool?) ?? false,
    color: (j['color'] as int?) ?? 0xFF2457D6,
    reserves: [
      for (final r in (j['reserves'] as List?) ?? const [])
        ProjectReserve.fromJson(Map<String, Object?>.from(r as Map)),
    ],
    createdAt: _ts(j['createdAt']),
    updatedAt: _ts(j['updatedAt']),
  );
}

// Transação -----------------------------------------------------------------

/// Lançamento financeiro. O valor ([amount]) é sempre positivo; o sentido é
/// dado por [type].
///
/// Regras de vínculo:
/// * Receita/Despesa: exatamente um de [accountId] ou [cardId].
/// * Transferência: [accountId] (origem) e [destinationAccountId] (destino).
/// * Parcela: [installmentGroupId] + [installmentNumber]/[installmentCount].
///   Em cartão, [date] é a data da compra e a parcela N cai na fatura
///   (ciclo da compra + N − 1). Em conta, [date] já é o vencimento da parcela.
/// * Ocorrência de recorrência: [recurringId] + [occurrenceDate] (chave de
///   deduplicação contra as ocorrências virtuais geradas pela regra).
class FinTransaction {
  final String id;
  final TransactionType type;
  final Money amount;
  final String description;
  final String? categoryId;
  final DateTime date;
  final String? accountId;
  final String? cardId;
  final String? destinationAccountId;
  final String? projectId;

  /// Dependente da conta/cartão que fez o lançamento; `null` = titular.
  final String? holderId;
  final String notes;
  final TransactionStatus status;
  final String? recurringId;
  final DateTime? occurrenceDate;
  final String? installmentGroupId;
  final int? installmentNumber;
  final int? installmentCount;
  final String? externalId;

  /// Data de vencimento informada pelo usuário (opcional). Quando presente,
  /// é ela que define se o lançamento pendente está atrasado.
  final DateTime? dueDate;

  /// Linha digitável do boleto a pagar (só dígitos), quando informada.
  /// Com ela o WhatsApp lembra do vencimento e ajuda a pagar.
  final String? boletoCode;

  /// Pix copia e cola da conta a pagar (pode coexistir com o boleto).
  final String? pixCode;

  /// Estabelecimento do cadastro (lido da nota fiscal, cupom ou áudio).
  final String? establishmentId;

  /// Chave de acesso da NFC-e (44 dígitos): evita lançar a mesma nota duas
  /// vezes.
  final String? receiptKey;

  /// Foto/PDF do comprovante guardado no servidor ("Ver comprovante").
  final String? receiptFileId;

  /// Marcadores livres ("Viagem", "Reforma") que atravessam categorias.
  final List<String> tags;

  /// Baixa registrada (data, valor e conta do pagamento). Guarda os dados
  /// anteriores para a baixa poder ser estornada.
  final Settlement? settlement;

  /// `true` para ocorrências geradas pelo motor a partir de uma regra
  /// recorrente e ainda não persistidas.
  final bool isVirtual;
  final DateTime createdAt;
  final DateTime updatedAt;

  FinTransaction({
    required this.id,
    required this.type,
    required this.amount,
    required this.description,
    this.categoryId,
    required this.date,
    this.accountId,
    this.cardId,
    this.destinationAccountId,
    this.projectId,
    this.holderId,
    this.notes = '',
    this.status = TransactionStatus.completed,
    this.recurringId,
    this.occurrenceDate,
    this.installmentGroupId,
    this.installmentNumber,
    this.installmentCount,
    this.externalId,
    this.dueDate,
    this.boletoCode,
    this.pixCode,
    this.establishmentId,
    this.receiptKey,
    this.receiptFileId,
    this.tags = const [],
    this.settlement,
    this.isVirtual = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  /// Data usada para saber se o lançamento está atrasado: o vencimento,
  /// se informado; senão, a própria data.
  DateTime get effectiveDueDate => dueDate ?? date;

  /// Despesa em conta: sempre tem vencimento (o informado ou a própria data).
  /// No cartão vale o vencimento da fatura.
  bool get hasOwnDueDate => type == TransactionType.expense && cardId == null;

  /// Vencimento exibido: sempre presente nas despesas em conta; nas
  /// receitas, só quando informado.
  DateTime? get shownDueDate => hasOwnDueDate ? effectiveDueDate : dueDate;

  bool get isInstallment => installmentGroupId != null;
  bool get isRecurring => recurringId != null;
  bool get isCardTransaction => cardId != null;
  bool get isTransfer => type == TransactionType.transfer;

  /// Lançamento criado por "Ajustar saldo": acerta a conta com o banco, não
  /// é receita nem despesa de verdade.
  static const balanceAdjustDescription = 'Ajuste de saldo';
  bool get isBalanceAdjust =>
      description == balanceAdjustDescription && categoryId == null;

  String get installmentLabel =>
      isInstallment ? '$installmentNumber/$installmentCount' : '';

  FinTransaction copyWith({
    String? id,
    TransactionType? type,
    Money? amount,
    String? description,
    Object? categoryId = _unset,
    DateTime? date,
    Object? accountId = _unset,
    Object? cardId = _unset,
    Object? destinationAccountId = _unset,
    Object? projectId = _unset,
    Object? holderId = _unset,
    String? notes,
    TransactionStatus? status,
    Object? recurringId = _unset,
    Object? occurrenceDate = _unset,
    Object? installmentGroupId = _unset,
    Object? installmentNumber = _unset,
    Object? installmentCount = _unset,
    Object? externalId = _unset,
    Object? dueDate = _unset,
    Object? boletoCode = _unset,
    Object? pixCode = _unset,
    Object? establishmentId = _unset,
    Object? receiptKey = _unset,
    Object? receiptFileId = _unset,
    List<String>? tags,
    Object? settlement = _unset,
    bool? isVirtual,
  }) => FinTransaction(
    id: id ?? this.id,
    type: type ?? this.type,
    amount: amount ?? this.amount,
    description: description ?? this.description,
    categoryId: identical(categoryId, _unset)
        ? this.categoryId
        : categoryId as String?,
    date: date ?? this.date,
    accountId: identical(accountId, _unset)
        ? this.accountId
        : accountId as String?,
    cardId: identical(cardId, _unset) ? this.cardId : cardId as String?,
    destinationAccountId: identical(destinationAccountId, _unset)
        ? this.destinationAccountId
        : destinationAccountId as String?,
    projectId: identical(projectId, _unset)
        ? this.projectId
        : projectId as String?,
    holderId: identical(holderId, _unset) ? this.holderId : holderId as String?,
    notes: notes ?? this.notes,
    status: status ?? this.status,
    recurringId: identical(recurringId, _unset)
        ? this.recurringId
        : recurringId as String?,
    occurrenceDate: identical(occurrenceDate, _unset)
        ? this.occurrenceDate
        : occurrenceDate as DateTime?,
    installmentGroupId: identical(installmentGroupId, _unset)
        ? this.installmentGroupId
        : installmentGroupId as String?,
    installmentNumber: identical(installmentNumber, _unset)
        ? this.installmentNumber
        : installmentNumber as int?,
    installmentCount: identical(installmentCount, _unset)
        ? this.installmentCount
        : installmentCount as int?,
    externalId: identical(externalId, _unset)
        ? this.externalId
        : externalId as String?,
    dueDate: identical(dueDate, _unset) ? this.dueDate : dueDate as DateTime?,
    boletoCode: identical(boletoCode, _unset)
        ? this.boletoCode
        : boletoCode as String?,
    pixCode: identical(pixCode, _unset) ? this.pixCode : pixCode as String?,
    establishmentId: identical(establishmentId, _unset)
        ? this.establishmentId
        : establishmentId as String?,
    receiptKey: identical(receiptKey, _unset)
        ? this.receiptKey
        : receiptKey as String?,
    receiptFileId: identical(receiptFileId, _unset)
        ? this.receiptFileId
        : receiptFileId as String?,
    tags: tags ?? this.tags,
    settlement: identical(settlement, _unset)
        ? this.settlement
        : settlement as Settlement?,
    isVirtual: isVirtual ?? this.isVirtual,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'amount': amount.cents,
    'description': description,
    'categoryId': categoryId,
    'date': Dates.toIso(date),
    'accountId': accountId,
    'cardId': cardId,
    'destinationAccountId': destinationAccountId,
    'projectId': projectId,
    if (holderId != null) 'holderId': holderId,
    'notes': notes,
    'status': status.name,
    'recurringId': recurringId,
    'occurrenceDate': _d(occurrenceDate),
    'installmentGroupId': installmentGroupId,
    'installmentNumber': installmentNumber,
    'installmentCount': installmentCount,
    'externalId': externalId,
    'dueDate': _d(dueDate),
    if (boletoCode != null) 'boletoCode': boletoCode,
    if (pixCode != null) 'pixCode': pixCode,
    if (establishmentId != null) 'establishmentId': establishmentId,
    if (receiptKey != null) 'receiptKey': receiptKey,
    if (receiptFileId != null) 'receiptFileId': receiptFileId,
    if (tags.isNotEmpty) 'tags': tags,
    if (settlement != null) 'settlement': settlement!.toJson(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory FinTransaction.fromJson(Map<String, Object?> j) => FinTransaction(
    id: j['id'] as String,
    type: enumByName(
      TransactionType.values,
      j['type'] as String?,
      TransactionType.expense,
    ),
    amount: Money(j['amount'] as int),
    description: (j['description'] as String?) ?? '',
    categoryId: j['categoryId'] as String?,
    date: Dates.fromIso(j['date'] as String),
    accountId: j['accountId'] as String?,
    cardId: j['cardId'] as String?,
    destinationAccountId: j['destinationAccountId'] as String?,
    projectId: j['projectId'] as String?,
    holderId: j['holderId'] as String?,
    notes: (j['notes'] as String?) ?? '',
    status: enumByName(
      TransactionStatus.values,
      j['status'] as String?,
      TransactionStatus.completed,
    ),
    recurringId: j['recurringId'] as String?,
    occurrenceDate: _pd(j['occurrenceDate']),
    installmentGroupId: j['installmentGroupId'] as String?,
    installmentNumber: j['installmentNumber'] as int?,
    installmentCount: j['installmentCount'] as int?,
    externalId: j['externalId'] as String?,
    dueDate: _pd(j['dueDate']),
    boletoCode: j['boletoCode'] as String?,
    pixCode: j['pixCode'] as String?,
    establishmentId: j['establishmentId'] as String?,
    receiptKey: j['receiptKey'] as String?,
    receiptFileId: j['receiptFileId'] as String?,
    tags: [
      for (final t in (j['tags'] as List?) ?? const [])
        if (t is String && t.trim().isNotEmpty) t,
    ],
    settlement: j['settlement'] is Map
        ? Settlement.fromJson((j['settlement'] as Map).cast<String, Object?>())
        : null,
    createdAt: _ts(j['createdAt']),
    updatedAt: _ts(j['updatedAt']),
  );
}

/// Baixa de um título (conta a pagar ou a receber): quando e de onde foi
/// pago e como o lançamento estava antes, para o estorno devolver tudo.
///
/// Na baixa, a data do lançamento passa a ser a data do pagamento (o app
/// é por regime de caixa), o valor passa a ser o valor pago (com juros ou
/// desconto) e a conta, a conta de onde saiu o dinheiro. O vencimento
/// original é preservado.
class Settlement {
  final DateTime paidAt;
  final DateTime prevDate;
  final DateTime? prevDueDate;
  final Money prevAmount;
  final String? prevAccountId;
  final TransactionStatus prevStatus;

  /// Juros/multa pagos além do valor do título.
  final Money interest;

  /// Desconto obtido sobre o valor do título.
  final Money discount;

  /// Baixa parcial: lançamento criado com o saldo que ficou em aberto
  /// (removido no estorno).
  final String? remainderTxId;
  final DateTime recordedAt;

  Settlement({
    required this.paidAt,
    required this.prevDate,
    this.prevDueDate,
    required this.prevAmount,
    this.prevAccountId,
    this.prevStatus = TransactionStatus.pending,
    this.interest = Money.zero,
    this.discount = Money.zero,
    this.remainderTxId,
    DateTime? recordedAt,
  }) : recordedAt = recordedAt ?? DateTime.now();

  bool get partial => remainderTxId != null;

  Map<String, Object?> toJson() => {
    'paidAt': Dates.toIso(paidAt),
    'prevDate': Dates.toIso(prevDate),
    'prevDueDate': _d(prevDueDate),
    'prevAmount': prevAmount.cents,
    'prevAccountId': prevAccountId,
    'prevStatus': prevStatus.name,
    if (interest.isPositive) 'interest': interest.cents,
    if (discount.isPositive) 'discount': discount.cents,
    if (remainderTxId != null) 'remainderTxId': remainderTxId,
    'recordedAt': recordedAt.toIso8601String(),
  };

  factory Settlement.fromJson(Map<String, Object?> j) => Settlement(
    paidAt: Dates.fromIso(j['paidAt'] as String),
    prevDate: Dates.fromIso(j['prevDate'] as String),
    prevDueDate: _pd(j['prevDueDate']),
    prevAmount: Money((j['prevAmount'] as num?)?.toInt() ?? 0),
    prevAccountId: j['prevAccountId'] as String?,
    prevStatus: enumByName(
      TransactionStatus.values,
      j['prevStatus'] as String?,
      TransactionStatus.pending,
    ),
    interest: Money((j['interest'] as num?)?.toInt() ?? 0),
    discount: Money((j['discount'] as num?)?.toInt() ?? 0),
    remainderTxId: j['remainderTxId'] as String?,
    recordedAt: _ts(j['recordedAt']),
  );
}

// Recorrência ---------------------------------------------------------------

class PausePeriod {
  final DateTime from;
  final DateTime? to; // null = ainda pausada
  const PausePeriod(this.from, [this.to]);

  bool covers(DateTime d) =>
      !d.isBefore(from) && (to == null || d.isBefore(to!));

  Map<String, Object?> toJson() => {'from': _d(from), 'to': _d(to)};
  factory PausePeriod.fromJson(Map<String, Object?> j) =>
      PausePeriod(_pd(j['from'])!, _pd(j['to']));
}

class RecurringRule {
  final String id;
  final TransactionType type; // receita ou despesa
  final Money amount;
  final String description;
  final String? categoryId;
  final String? accountId;
  final String? cardId;
  final String? projectId;

  /// Dependente da conta/cartão que fez o lançamento; `null` = titular.
  final String? holderId;
  final RecurrenceFrequency frequency;

  /// Intervalo para frequência personalizada (ex.: a cada 2 meses).
  final int interval;
  final RecurrenceUnit unit;

  /// Dia do mês desejado (frequências mensais); `null` usa o dia de início.
  final int? dayOfMonth;
  final DateTime startDate;
  final DateTime? endDate;
  final List<PausePeriod> pauses;
  final String notes;

  /// Regra anterior quando esta foi criada por uma edição "somente futuras".
  final String? previousRuleId;

  /// Dias entre a data de cada ocorrência e o seu vencimento (despesas em
  /// conta). Ex.: ocorrência dia 5 com vencimento dia 10 = 5.
  final int dueOffsetDays;
  final DateTime createdAt;
  final DateTime updatedAt;

  RecurringRule({
    required this.id,
    required this.type,
    required this.amount,
    required this.description,
    this.categoryId,
    this.accountId,
    this.cardId,
    this.projectId,
    this.holderId,
    this.frequency = RecurrenceFrequency.monthly,
    this.interval = 1,
    this.unit = RecurrenceUnit.months,
    this.dayOfMonth,
    required this.startDate,
    this.endDate,
    this.pauses = const [],
    this.notes = '',
    this.previousRuleId,
    this.dueOffsetDays = 0,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  bool get isPaused => pauses.any((p) => p.to == null);
  bool isEndedBy(DateTime d) => endDate != null && endDate!.isBefore(d);

  RecurringRule copyWith({
    String? id,
    TransactionType? type,
    Money? amount,
    String? description,
    Object? categoryId = _unset,
    Object? accountId = _unset,
    Object? cardId = _unset,
    Object? projectId = _unset,
    Object? holderId = _unset,
    RecurrenceFrequency? frequency,
    int? interval,
    RecurrenceUnit? unit,
    Object? dayOfMonth = _unset,
    DateTime? startDate,
    Object? endDate = _unset,
    List<PausePeriod>? pauses,
    String? notes,
    Object? previousRuleId = _unset,
    int? dueOffsetDays,
  }) => RecurringRule(
    id: id ?? this.id,
    type: type ?? this.type,
    amount: amount ?? this.amount,
    description: description ?? this.description,
    categoryId: identical(categoryId, _unset)
        ? this.categoryId
        : categoryId as String?,
    accountId: identical(accountId, _unset)
        ? this.accountId
        : accountId as String?,
    cardId: identical(cardId, _unset) ? this.cardId : cardId as String?,
    projectId: identical(projectId, _unset)
        ? this.projectId
        : projectId as String?,
    holderId: identical(holderId, _unset) ? this.holderId : holderId as String?,
    frequency: frequency ?? this.frequency,
    interval: interval ?? this.interval,
    unit: unit ?? this.unit,
    dayOfMonth: identical(dayOfMonth, _unset)
        ? this.dayOfMonth
        : dayOfMonth as int?,
    startDate: startDate ?? this.startDate,
    endDate: identical(endDate, _unset) ? this.endDate : endDate as DateTime?,
    pauses: pauses ?? this.pauses,
    notes: notes ?? this.notes,
    previousRuleId: identical(previousRuleId, _unset)
        ? this.previousRuleId
        : previousRuleId as String?,
    dueOffsetDays: dueOffsetDays ?? this.dueOffsetDays,
    createdAt: id == null ? createdAt : DateTime.now(),
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'amount': amount.cents,
    'description': description,
    'categoryId': categoryId,
    'accountId': accountId,
    'cardId': cardId,
    'projectId': projectId,
    if (holderId != null) 'holderId': holderId,
    'frequency': frequency.name,
    'interval': interval,
    'unit': unit.name,
    'dayOfMonth': dayOfMonth,
    'startDate': _d(startDate),
    'endDate': _d(endDate),
    'pauses': pauses.map((p) => p.toJson()).toList(),
    'notes': notes,
    'previousRuleId': previousRuleId,
    'dueOffsetDays': dueOffsetDays,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory RecurringRule.fromJson(Map<String, Object?> j) => RecurringRule(
    id: j['id'] as String,
    type: enumByName(
      TransactionType.values,
      j['type'] as String?,
      TransactionType.expense,
    ),
    amount: Money(j['amount'] as int),
    description: (j['description'] as String?) ?? '',
    categoryId: j['categoryId'] as String?,
    accountId: j['accountId'] as String?,
    cardId: j['cardId'] as String?,
    projectId: j['projectId'] as String?,
    holderId: j['holderId'] as String?,
    frequency: enumByName(
      RecurrenceFrequency.values,
      j['frequency'] as String?,
      RecurrenceFrequency.monthly,
    ),
    interval: (j['interval'] as int?) ?? 1,
    unit: enumByName(
      RecurrenceUnit.values,
      j['unit'] as String?,
      RecurrenceUnit.months,
    ),
    dayOfMonth: j['dayOfMonth'] as int?,
    startDate: _pd(j['startDate'])!,
    endDate: _pd(j['endDate']),
    pauses: ((j['pauses'] as List?) ?? const [])
        .map((p) => PausePeriod.fromJson(Map<String, Object?>.from(p as Map)))
        .toList(),
    notes: (j['notes'] as String?) ?? '',
    previousRuleId: j['previousRuleId'] as String?,
    dueOffsetDays: (j['dueOffsetDays'] as int?) ?? 0,
    createdAt: _ts(j['createdAt']),
    updatedAt: _ts(j['updatedAt']),
  );
}

// Compra parcelada ------------------------------------------------------------

class InstallmentGroup {
  final String id;

  /// Despesa (compra parcelada) ou receita (ex.: reembolso em parcelas).
  final TransactionType type;
  final String description;
  final Money totalAmount;
  final int count;
  final DateTime purchaseDate;
  final String? accountId;
  final String? cardId;
  final String? categoryId;
  final String? projectId;

  /// Dependente da conta/cartão que fez o lançamento; `null` = titular.
  final String? holderId;
  final String notes;

  /// Dias entre a data de cada parcela em conta e o seu vencimento.
  final int dueOffsetDays;
  final DateTime createdAt;
  final DateTime updatedAt;

  InstallmentGroup({
    required this.id,
    this.type = TransactionType.expense,
    required this.description,
    required this.totalAmount,
    required this.count,
    required this.purchaseDate,
    this.accountId,
    this.cardId,
    this.categoryId,
    this.projectId,
    this.holderId,
    this.notes = '',
    this.dueOffsetDays = 0,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  Map<String, Object?> toJson() => {
    'id': id,
    if (type == TransactionType.income) 'type': type.name,
    'description': description,
    'totalAmount': totalAmount.cents,
    'count': count,
    'purchaseDate': _d(purchaseDate),
    'accountId': accountId,
    'cardId': cardId,
    'categoryId': categoryId,
    'projectId': projectId,
    if (holderId != null) 'holderId': holderId,
    'notes': notes,
    'dueOffsetDays': dueOffsetDays,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory InstallmentGroup.fromJson(Map<String, Object?> j) => InstallmentGroup(
    id: j['id'] as String,
    type: j['type'] == 'income'
        ? TransactionType.income
        : TransactionType.expense,
    description: (j['description'] as String?) ?? '',
    totalAmount: Money(j['totalAmount'] as int),
    count: j['count'] as int,
    purchaseDate: _pd(j['purchaseDate'])!,
    accountId: j['accountId'] as String?,
    cardId: j['cardId'] as String?,
    categoryId: j['categoryId'] as String?,
    projectId: j['projectId'] as String?,
    holderId: j['holderId'] as String?,
    notes: (j['notes'] as String?) ?? '',
    dueOffsetDays: (j['dueOffsetDays'] as int?) ?? 0,
    createdAt: _ts(j['createdAt']),
    updatedAt: _ts(j['updatedAt']),
  );

  bool get isIncome => type == TransactionType.income;
}

// Pagamento de fatura -----------------------------------------------------------

/// Pagamento (total ou parcial) de uma fatura. É uma liquidação do passivo do
/// cartão — **não** é uma despesa nova (evita contagem dupla).
class InvoicePayment {
  final String id;
  final String cardId;

  /// Mês de fechamento da fatura ("2026-08").
  final String invoiceKey;
  final Money amount;
  final DateTime date;
  final String? accountId;
  final DateTime createdAt;

  InvoicePayment({
    required this.id,
    required this.cardId,
    required this.invoiceKey,
    required this.amount,
    required this.date,
    this.accountId,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, Object?> toJson() => {
    'id': id,
    'cardId': cardId,
    'invoiceKey': invoiceKey,
    'amount': amount.cents,
    'date': _d(date),
    'accountId': accountId,
    'createdAt': createdAt.toIso8601String(),
  };

  factory InvoicePayment.fromJson(Map<String, Object?> j) => InvoicePayment(
    id: j['id'] as String,
    cardId: j['cardId'] as String,
    invoiceKey: j['invoiceKey'] as String,
    amount: Money(j['amount'] as int),
    date: _pd(j['date'])!,
    accountId: j['accountId'] as String?,
    createdAt: _ts(j['createdAt']),
  );
}

// Open Finance --------------------------------------------------------------

class OpenFinanceConnection {
  final String id;
  final String providerId;
  final String institutionName;
  final ConsentStatus consentStatus;
  final DateTime? consentExpiresAt;
  final DateTime? lastSyncAt;
  final String? lastError;
  final String? linkedAccountId;
  final String? linkedCardId;

  /// Conexão (item) e conta no provedor real; nulos no sandbox.
  final String? providerItemId;
  final String? providerAccountId;

  /// Lançar sozinho o que chegar do banco sem par entre os lançamentos
  /// (desligado: fica em "Novos" para revisar).
  final bool autoImport;

  /// Cursor do servidor: a próxima leitura traz só o que mudou depois dele.
  final String? syncCursor;
  final DateTime createdAt;

  OpenFinanceConnection({
    required this.id,
    required this.providerId,
    required this.institutionName,
    this.consentStatus = ConsentStatus.pending,
    this.consentExpiresAt,
    this.lastSyncAt,
    this.lastError,
    this.linkedAccountId,
    this.linkedCardId,
    this.providerItemId,
    this.providerAccountId,
    this.autoImport = false,
    this.syncCursor,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  OpenFinanceConnection copyWith({
    ConsentStatus? consentStatus,
    bool? autoImport,
    Object? syncCursor = _unset,
    Object? consentExpiresAt = _unset,
    Object? lastSyncAt = _unset,
    Object? lastError = _unset,
    Object? linkedAccountId = _unset,
    Object? linkedCardId = _unset,
  }) => OpenFinanceConnection(
    id: id,
    providerId: providerId,
    institutionName: institutionName,
    consentStatus: consentStatus ?? this.consentStatus,
    consentExpiresAt: identical(consentExpiresAt, _unset)
        ? this.consentExpiresAt
        : consentExpiresAt as DateTime?,
    lastSyncAt: identical(lastSyncAt, _unset)
        ? this.lastSyncAt
        : lastSyncAt as DateTime?,
    lastError: identical(lastError, _unset)
        ? this.lastError
        : lastError as String?,
    linkedAccountId: identical(linkedAccountId, _unset)
        ? this.linkedAccountId
        : linkedAccountId as String?,
    linkedCardId: identical(linkedCardId, _unset)
        ? this.linkedCardId
        : linkedCardId as String?,
    providerItemId: providerItemId,
    providerAccountId: providerAccountId,
    autoImport: autoImport ?? this.autoImport,
    syncCursor: identical(syncCursor, _unset)
        ? this.syncCursor
        : syncCursor as String?,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'providerId': providerId,
    'institutionName': institutionName,
    'consentStatus': consentStatus.name,
    'consentExpiresAt': consentExpiresAt?.toIso8601String(),
    'lastSyncAt': lastSyncAt?.toIso8601String(),
    'lastError': lastError,
    'linkedAccountId': linkedAccountId,
    'linkedCardId': linkedCardId,
    'providerItemId': providerItemId,
    'providerAccountId': providerAccountId,
    'autoImport': autoImport,
    'syncCursor': syncCursor,
    'createdAt': createdAt.toIso8601String(),
  };

  factory OpenFinanceConnection.fromJson(Map<String, Object?> j) =>
      OpenFinanceConnection(
        id: j['id'] as String,
        providerId: j['providerId'] as String,
        institutionName: j['institutionName'] as String,
        consentStatus: enumByName(
          ConsentStatus.values,
          j['consentStatus'] as String?,
          ConsentStatus.pending,
        ),
        consentExpiresAt: j['consentExpiresAt'] == null
            ? null
            : DateTime.parse(j['consentExpiresAt'] as String),
        lastSyncAt: j['lastSyncAt'] == null
            ? null
            : DateTime.parse(j['lastSyncAt'] as String),
        lastError: j['lastError'] as String?,
        linkedAccountId: j['linkedAccountId'] as String?,
        linkedCardId: j['linkedCardId'] as String?,
        providerItemId: j['providerItemId'] as String?,
        providerAccountId: j['providerAccountId'] as String?,
        autoImport: j['autoImport'] == true,
        syncCursor: j['syncCursor'] as String?,
        createdAt: _ts(j['createdAt']),
      );
}

/// Transação recebida do provedor Open Finance, antes da conciliação.
class ExternalTransaction {
  final String id;
  final String connectionId;
  final String externalId;
  final DateTime date;

  /// Valor com sinal: positivo = entrada, negativo = saída.
  final Money signedAmount;
  final String description;
  final ExternalTxStatus status;
  final String? matchedTransactionId;

  /// O banco ainda não confirmou (agendado, data futura, compra em
  /// processamento): entra na projeção como previsto.
  final bool providerPending;

  ExternalTransaction({
    required this.id,
    required this.connectionId,
    required this.externalId,
    required this.date,
    required this.signedAmount,
    required this.description,
    this.status = ExternalTxStatus.pending,
    this.matchedTransactionId,
    this.providerPending = false,
  });

  ExternalTransaction copyWith({
    ExternalTxStatus? status,
    Object? matchedTransactionId = _unset,
    DateTime? date,
    Money? signedAmount,
    String? description,
    bool? providerPending,
  }) => ExternalTransaction(
    id: id,
    connectionId: connectionId,
    externalId: externalId,
    date: date ?? this.date,
    signedAmount: signedAmount ?? this.signedAmount,
    description: description ?? this.description,
    providerPending: providerPending ?? this.providerPending,
    status: status ?? this.status,
    matchedTransactionId: identical(matchedTransactionId, _unset)
        ? this.matchedTransactionId
        : matchedTransactionId as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'connectionId': connectionId,
    'externalId': externalId,
    'date': _d(date),
    'signedAmount': signedAmount.cents,
    'description': description,
    'status': status.name,
    'matchedTransactionId': matchedTransactionId,
    if (providerPending) 'providerPending': true,
  };

  factory ExternalTransaction.fromJson(Map<String, Object?> j) =>
      ExternalTransaction(
        id: j['id'] as String,
        connectionId: j['connectionId'] as String,
        externalId: j['externalId'] as String,
        date: _pd(j['date'])!,
        signedAmount: Money(j['signedAmount'] as int),
        description: (j['description'] as String?) ?? '',
        status: enumByName(
          ExternalTxStatus.values,
          j['status'] as String?,
          ExternalTxStatus.pending,
        ),
        matchedTransactionId: j['matchedTransactionId'] as String?,
        providerPending: j['providerPending'] == true,
      );
}

// Preferências --------------------------------------------------------------

class AppSettings {
  final String themeMode; // system | light | dark

  /// Paleta de cores escolhida (ver `palettes` em ui/appearance.dart);
  /// nulo = padrão do estilo; 'custom' = [themePrimary]/[themeAccent].
  final String? themePalette;

  /// Cor principal e de realce personalizadas (ARGB).
  final int? themePrimary;
  final int? themeAccent;
  final CardExpenseBasis cardExpenseBasis;
  final bool isSampleData;

  /// Lista de transações: agrupa as compras do cartão em uma linha por
  /// fatura (padrão) ou mostra as compras individualmente.
  final bool groupCardInvoices;

  /// Nomear a fatura pelo mês do **vencimento** (como no extrato do banco)
  /// em vez do mês de **fechamento** (padrão). Só muda o rótulo exibido: a
  /// fatura continua identificada internamente pelo mês de fechamento.
  final bool invoiceByDueMonth;

  /// Colunas da grade de transações (ordem, visibilidade e largura), no
  /// formato JSON de `GridColumnsConfig`. Nulo = padrão.
  final List<Object?>? txGridColumns;

  /// Conta usada nas linhas consolidadas de "Outras despesas/receitas" e
  /// nos reembolsos. Nulo = primeira conta ativa.
  final String? otherAccountId;

  /// Últimos filtros usados em cada grade (chave = grade), para reabrir a
  /// tela como o usuário deixou. Ver `RememberedFilters`.
  final Map<String, Object?>? gridFilters;

  /// Organização do menu lateral escolhida pelo usuário (seções, ordem e
  /// itens de cada uma), no formato JSON de `MenuLayout`. Nulo = padrão.
  final List<Object?>? menuLayout;

  /// Cards da tela Início escolhidos pelo usuário (ordem, largura, altura e
  /// ocultos), no formato JSON de `HomeLayout`. Nulo = padrão.
  final List<Object?>? homeLayout;

  /// Telas favoritas (ids de destino do menu), na ordem em que foram
  /// marcadas, mostradas no topo do menu para acesso rápido. Vazio = nenhuma.
  final List<String> favorites;

  /// Categoria "Atalhos" do menu: ids de ações (ver `menuShortcutActions`) e de
  /// telas, na ordem. Nulo = padrão.
  final List<String>? shortcuts;

  /// Lembrete diário pelo WhatsApp das contas e faturas que vencem hoje e
  /// amanhã (lido pelo servidor).
  final bool whatsappReminders;

  /// Aviso pelo WhatsApp quando um orçamento chega no limite.
  final bool whatsappBudgetAlerts;

  /// Mostra "R\$ ••••" no lugar dos valores (para usar o app em público).
  final bool hideValues;

  /// PIN que bloqueia o app ao abrir, como "sal:sha256(sal+PIN)". Nulo =
  /// sem bloqueio.
  final String? pinLock;

  /// Modelo dos filtros das grades: listas suspensas/chips (padrão) ou
  /// lista com caixas de seleção, com "Limpar" em cada filtro.
  final FilterStyle filterStyle;

  /// Reserva mínima: quanto o usuário quer manter em caixa (simulações de
  /// dívidas e planejamento do fechamento do mês avisam abaixo dela).
  final Money minimumReserve;

  /// Identidade visual deste usuário: logo (PNG em base64, sem o prefixo
  /// data:), título e subtítulo mostrados no menu e na tela de entrada.
  final String? brandLogo;
  final String? brandTitle;
  final String? brandSubtitle;

  /// Cartão vinculado a cada grupo de despesas compartilhadas (id do grupo
  /// → id do cartão), ex.: "Cartão casa" no grupo Casa. As despesas novas
  /// do grupo já vêm nesse cartão e entram na fatura dele.
  final Map<String, String> sharedGroupCards;

  /// Outros cartões do mesmo grupo, além do principal de
  /// [sharedGroupCards] (id do grupo → ids dos cartões). As compras de
  /// todos entram no grupo.
  final Map<String, List<String>> sharedGroupMoreCards;

  /// Conta das linhas das despesas compartilhadas (minha parte, a receber,
  /// reembolsos). Nulo = mesma conta de "Outras despesas".
  final String? sharedAccountId;

  /// O que das despesas compartilhadas que eu paguei entra no orçamento.
  final SharedBudgetMode sharedBudgetMode;

  /// Desde quando (data ISO, 1º dia do mês do vínculo) as compras do
  /// cartão do grupo entram sozinhas no grupo, pela data de pagamento da
  /// fatura. Sem data = mês atual.
  final Map<String, String> sharedGroupCardSince;

  /// Meu cartão (id) → cartões do grupo de outros participantes que são
  /// adicionais dele (dependentes): as compras feitas neles também vêm no
  /// meu banco (Open Finance) e já estão no grupo. Sem entrada = todos os
  /// cartões dos outros participantes nos grupos desse cartão.
  final Map<String, List<String>> dependentShareCards;

  /// Compras/recorrências do cartão do grupo que o usuário tirou do grupo
  /// (id do lançamento, ou `rule:<id>`): não voltam a ser compartilhadas.
  final List<String> sharedAutoSkip;

  /// Usuários (ids) que já viram a apresentação do app. Por pessoa, porque
  /// quem divide a conta usa as mesmas configurações.
  final List<String> welcomeSeenBy;

  /// Anotações da calculadora (JSON de `CalcNote`), deste usuário.
  final List<Object?>? calculatorNotes;

  /// Últimas contas da calculadora (JSON de `CalcHistoryEntry`).
  final List<Object?>? calculatorHistory;

  const AppSettings({
    this.themeMode = 'system',
    this.themePalette,
    this.themePrimary,
    this.themeAccent,
    this.cardExpenseBasis = CardExpenseBasis.invoiceDue,
    this.isSampleData = false,
    this.groupCardInvoices = true,
    this.invoiceByDueMonth = false,
    this.txGridColumns,
    this.otherAccountId,
    this.gridFilters,
    this.menuLayout,
    this.homeLayout,
    this.favorites = const [],
    this.shortcuts,
    this.whatsappReminders = false,
    this.whatsappBudgetAlerts = false,
    this.hideValues = false,
    this.pinLock,
    this.filterStyle = FilterStyle.classic,
    this.minimumReserve = Money.zero,
    this.brandLogo,
    this.brandTitle,
    this.brandSubtitle,
    this.sharedGroupCards = const {},
    this.sharedGroupMoreCards = const {},
    this.sharedAccountId,
    this.sharedBudgetMode = SharedBudgetMode.total,
    this.sharedGroupCardSince = const {},
    this.dependentShareCards = const {},
    this.sharedAutoSkip = const [],
    this.welcomeSeenBy = const [],
    this.calculatorNotes,
    this.calculatorHistory,
  });

  /// [resetMenuLayout] volta o menu lateral ao padrão.
  /// [resetThemeColors] volta às cores padrão do estilo.
  AppSettings copyWith({
    String? themeMode,
    String? themePalette,
    int? themePrimary,
    int? themeAccent,
    bool resetThemeColors = false,
    CardExpenseBasis? cardExpenseBasis,
    bool? isSampleData,
    bool? groupCardInvoices,
    bool? invoiceByDueMonth,
    List<Object?>? txGridColumns,
    String? otherAccountId,
    Map<String, Object?>? gridFilters,
    List<Object?>? menuLayout,
    bool resetMenuLayout = false,
    List<Object?>? homeLayout,
    bool resetHomeLayout = false,
    List<String>? favorites,
    List<String>? shortcuts,
    bool resetShortcuts = false,
    bool? whatsappReminders,
    bool? whatsappBudgetAlerts,
    bool? hideValues,
    String? pinLock,
    bool clearPin = false,
    FilterStyle? filterStyle,
    Money? minimumReserve,
    String? brandLogo,
    String? brandTitle,
    String? brandSubtitle,
    bool removeBrandLogo = false,
    Map<String, String>? sharedGroupCards,
    Map<String, List<String>>? sharedGroupMoreCards,
    String? sharedAccountId,
    SharedBudgetMode? sharedBudgetMode,
    Map<String, String>? sharedGroupCardSince,
    Map<String, List<String>>? dependentShareCards,
    List<String>? sharedAutoSkip,
    List<String>? welcomeSeenBy,
    List<Object?>? calculatorNotes,
    List<Object?>? calculatorHistory,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    themePalette: resetThemeColors ? null : themePalette ?? this.themePalette,
    themePrimary: resetThemeColors ? null : themePrimary ?? this.themePrimary,
    themeAccent: resetThemeColors ? null : themeAccent ?? this.themeAccent,
    cardExpenseBasis: cardExpenseBasis ?? this.cardExpenseBasis,
    isSampleData: isSampleData ?? this.isSampleData,
    groupCardInvoices: groupCardInvoices ?? this.groupCardInvoices,
    invoiceByDueMonth: invoiceByDueMonth ?? this.invoiceByDueMonth,
    txGridColumns: txGridColumns ?? this.txGridColumns,
    otherAccountId: otherAccountId ?? this.otherAccountId,
    gridFilters: gridFilters ?? this.gridFilters,
    menuLayout: resetMenuLayout ? null : menuLayout ?? this.menuLayout,
    homeLayout: resetHomeLayout ? null : homeLayout ?? this.homeLayout,
    favorites: favorites ?? this.favorites,
    shortcuts: resetShortcuts ? null : shortcuts ?? this.shortcuts,
    whatsappReminders: whatsappReminders ?? this.whatsappReminders,
    whatsappBudgetAlerts: whatsappBudgetAlerts ?? this.whatsappBudgetAlerts,
    hideValues: hideValues ?? this.hideValues,
    pinLock: clearPin ? null : pinLock ?? this.pinLock,
    filterStyle: filterStyle ?? this.filterStyle,
    minimumReserve: minimumReserve ?? this.minimumReserve,
    brandLogo: removeBrandLogo ? null : brandLogo ?? this.brandLogo,
    // Título/subtítulo vazios voltam ao padrão.
    brandTitle: brandTitle == null
        ? this.brandTitle
        : (brandTitle.trim().isEmpty ? null : brandTitle.trim()),
    brandSubtitle: brandSubtitle == null
        ? this.brandSubtitle
        : (brandSubtitle.trim().isEmpty ? null : brandSubtitle.trim()),
    sharedGroupCards: sharedGroupCards ?? this.sharedGroupCards,
    sharedGroupMoreCards: sharedGroupMoreCards ?? this.sharedGroupMoreCards,
    sharedAccountId: sharedAccountId ?? this.sharedAccountId,
    sharedBudgetMode: sharedBudgetMode ?? this.sharedBudgetMode,
    sharedGroupCardSince: sharedGroupCardSince ?? this.sharedGroupCardSince,
    dependentShareCards: dependentShareCards ?? this.dependentShareCards,
    sharedAutoSkip: sharedAutoSkip ?? this.sharedAutoSkip,
    welcomeSeenBy: welcomeSeenBy ?? this.welcomeSeenBy,
    calculatorNotes: calculatorNotes ?? this.calculatorNotes,
    calculatorHistory: calculatorHistory ?? this.calculatorHistory,
  );

  Map<String, Object?> toJson() => {
    'themeMode': themeMode,
    'themePalette': themePalette,
    'themePrimary': themePrimary,
    'themeAccent': themeAccent,
    'cardExpenseBasis': cardExpenseBasis.name,
    'isSampleData': isSampleData,
    'groupCardInvoices': groupCardInvoices,
    'invoiceByDueMonth': invoiceByDueMonth,
    'txGridColumns': txGridColumns,
    'otherAccountId': otherAccountId,
    'gridFilters': gridFilters,
    'menuLayout': menuLayout,
    'homeLayout': homeLayout,
    if (favorites.isNotEmpty) 'favorites': favorites,
    'shortcuts': ?shortcuts,
    'whatsappReminders': whatsappReminders,
    'whatsappBudgetAlerts': whatsappBudgetAlerts,
    'hideValues': hideValues,
    'pinLock': pinLock,
    'filterStyle': filterStyle.name,
    'minimumReserve': minimumReserve.cents,
    'brandLogo': brandLogo,
    'brandTitle': brandTitle,
    'brandSubtitle': brandSubtitle,
    if (sharedGroupCards.isNotEmpty) 'sharedGroupCards': sharedGroupCards,
    if (sharedGroupMoreCards.isNotEmpty)
      'sharedGroupMoreCards': sharedGroupMoreCards,
    'sharedAccountId': ?sharedAccountId,
    if (sharedBudgetMode != SharedBudgetMode.total)
      'sharedBudgetMode': sharedBudgetMode.name,
    if (sharedGroupCardSince.isNotEmpty)
      'sharedGroupCardSince': sharedGroupCardSince,
    if (dependentShareCards.isNotEmpty)
      'dependentShareCards': dependentShareCards,
    if (sharedAutoSkip.isNotEmpty) 'sharedAutoSkip': sharedAutoSkip,
    if (welcomeSeenBy.isNotEmpty) 'welcomeSeenBy': welcomeSeenBy,
    if (calculatorNotes?.isNotEmpty ?? false)
      'calculatorNotes': calculatorNotes,
    if (calculatorHistory?.isNotEmpty ?? false)
      'calculatorHistory': calculatorHistory,
  };

  factory AppSettings.fromJson(Map<String, Object?> j) => AppSettings(
    themeMode: (j['themeMode'] as String?) ?? 'system',
    themePalette: j['themePalette'] as String?,
    themePrimary: (j['themePrimary'] as num?)?.toInt(),
    themeAccent: (j['themeAccent'] as num?)?.toInt(),
    cardExpenseBasis: enumByName(
      CardExpenseBasis.values,
      j['cardExpenseBasis'] as String?,
      CardExpenseBasis.invoiceDue,
    ),
    isSampleData: (j['isSampleData'] as bool?) ?? false,
    groupCardInvoices: (j['groupCardInvoices'] as bool?) ?? true,
    invoiceByDueMonth: (j['invoiceByDueMonth'] as bool?) ?? false,
    txGridColumns: j['txGridColumns'] as List<Object?>?,
    otherAccountId: j['otherAccountId'] as String?,
    gridFilters: j['gridFilters'] is Map
        ? Map<String, Object?>.from(j['gridFilters'] as Map)
        : null,
    menuLayout: j['menuLayout'] is List
        ? List<Object?>.from(j['menuLayout'] as List)
        : null,
    homeLayout: j['homeLayout'] is List
        ? List<Object?>.from(j['homeLayout'] as List)
        : null,
    favorites: j['favorites'] is List
        ? [
            for (final x in j['favorites'] as List)
              if (x is String) x,
          ]
        : const [],
    shortcuts: j['shortcuts'] is List
        ? [
            for (final x in j['shortcuts'] as List)
              if (x is String) x,
          ]
        : null,
    whatsappReminders: (j['whatsappReminders'] as bool?) ?? false,
    whatsappBudgetAlerts: (j['whatsappBudgetAlerts'] as bool?) ?? false,
    hideValues: (j['hideValues'] as bool?) ?? false,
    pinLock: j['pinLock'] as String?,
    filterStyle: enumByName(
      FilterStyle.values,
      j['filterStyle'] as String?,
      FilterStyle.classic,
    ),
    minimumReserve: Money((j['minimumReserve'] as num?)?.toInt() ?? 0),
    brandLogo: j['brandLogo'] as String?,
    brandTitle: j['brandTitle'] as String?,
    brandSubtitle: j['brandSubtitle'] as String?,
    sharedGroupCards: j['sharedGroupCards'] is Map
        ? {
            for (final e in (j['sharedGroupCards'] as Map).entries)
              if (e.value is String) '${e.key}': e.value as String,
          }
        : const {},
    sharedGroupMoreCards: j['sharedGroupMoreCards'] is Map
        ? {
            for (final e in (j['sharedGroupMoreCards'] as Map).entries)
              if (e.value is List)
                '${e.key}': [
                  for (final x in e.value as List)
                    if (x is String) x,
                ],
          }
        : const {},
    sharedAccountId: j['sharedAccountId'] as String?,
    sharedBudgetMode: enumByName(
      SharedBudgetMode.values,
      j['sharedBudgetMode'] as String?,
      SharedBudgetMode.total,
    ),
    sharedGroupCardSince: j['sharedGroupCardSince'] is Map
        ? {
            for (final e in (j['sharedGroupCardSince'] as Map).entries)
              if (e.value is String) '${e.key}': e.value as String,
          }
        : const {},
    dependentShareCards: j['dependentShareCards'] is Map
        ? {
            for (final e in (j['dependentShareCards'] as Map).entries)
              if (e.value is List)
                '${e.key}': [
                  for (final x in e.value as List)
                    if (x is String) x,
                ],
          }
        : const {},
    sharedAutoSkip: j['sharedAutoSkip'] is List
        ? [
            for (final x in j['sharedAutoSkip'] as List)
              if (x is String) x,
          ]
        : const [],
    welcomeSeenBy: j['welcomeSeenBy'] is List
        ? [
            for (final x in j['welcomeSeenBy'] as List)
              if (x is String) x,
          ]
        : const [],
    calculatorNotes: j['calculatorNotes'] is List
        ? List<Object?>.from(j['calculatorNotes'] as List)
        : null,
    calculatorHistory: j['calculatorHistory'] is List
        ? List<Object?>.from(j['calculatorHistory'] as List)
        : null,
  );
}

/// Como as despesas compartilhadas que eu paguei entram no orçamento.
enum SharedBudgetMode {
  /// Valor cheio do que eu paguei; a parte dos outros fica "a receber".
  total('Total da despesa'),

  /// Só a minha parte: a parte dos outros fica fora do orçamento.
  mine('Só a minha parte');

  final String label;
  const SharedBudgetMode(this.label);
}

/// Modelo dos filtros das grades.
enum FilterStyle {
  /// Listas suspensas e chips (modelo original).
  classic('Listas suspensas'),

  /// Lista com caixas de seleção: marca vários valores e limpa cada filtro.
  checklist('Lista com caixas');

  final String label;
  const FilterStyle(this.label);
}
