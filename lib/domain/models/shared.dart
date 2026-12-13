import '../../core/dates.dart';
import 'other_entry.dart' show PayStatus;

export 'other_entry.dart' show PayStatus;

/// Despesas compartilhadas entre usuários do app (dados vindos do servidor).
///
/// Percentuais em pontos-base (10000 = 100%); valores em centavos.

const fullBp = 10000;

/// "60%", "33,33%".
String bpLabel(int bp) {
  final s = (bp / 100).toStringAsFixed(bp % 100 == 0 ? 0 : 2);
  return '${s.replaceAll('.', ',')}%';
}

/// Lê "60", "33,33", "33.3" → pontos-base. `null` se inválido.
int? parseBp(String text) {
  final s = text.replaceAll('%', '').replaceAll(',', '.').trim();
  if (s.isEmpty) return 0;
  final v = double.tryParse(s);
  if (v == null || v < 0 || v > 100) return null;
  return (v * 100).round();
}

DateTime? _date(Object? s) => s == null ? null : Dates.fromIso(s as String);
DateTime? _ts(Object? s) => s == null ? null : DateTime.parse(s as String);
Map<String, int> _bpMap(Object? m) => {
  for (final e in ((m as Map?) ?? const {}).entries)
    e.key as String: (e.value as num).toInt(),
};

enum ShareRole {
  owner('Dono'),
  manager('Gestor'),
  member('Participante');

  final String label;
  const ShareRole(this.label);

  static ShareRole parse(Object? s) =>
      ShareRole.values.asNameMap()[s] ?? ShareRole.member;

  bool get canManage => this != ShareRole.member;
}

enum GroupKind {
  household('Casa'),
  couple('Casal'),
  family('Família'),
  roommates('Moradores'),
  other('Outro');

  final String label;
  const GroupKind(this.label);

  static GroupKind parse(Object? s) =>
      GroupKind.values.asNameMap()[s] ?? GroupKind.household;
}

class ShareMember {
  final String userId;
  final String name;
  final String? email;
  final ShareRole role;

  /// active | invited | rejected | revoked | left | former
  final String status;

  /// Participante sem login: só o nome, criado pelo dono. Pode ser vinculado
  /// depois a um usuário do app.
  final bool guest;
  const ShareMember({
    required this.userId,
    required this.name,
    this.email,
    this.role = ShareRole.member,
    this.status = 'active',
    this.guest = false,
  });

  bool get isActive => status == 'active';
  bool get isInvited => status == 'invited';

  String get statusLabel => switch (status) {
    'active' when guest => 'Sem login',
    'active' => 'Ativo',
    'invited' => 'Convidado',
    'rejected' => 'Recusou',
    'revoked' => 'Removido',
    'left' => 'Saiu',
    _ => 'Ex-participante',
  };

  factory ShareMember.fromJson(Map<String, Object?> j) => ShareMember(
    userId: j['userId'] as String,
    name: j['name'] as String? ?? '',
    email: j['email'] as String?,
    role: ShareRole.parse(j['role']),
    status: j['status'] as String? ?? 'active',
    guest: j['guest'] == true,
  );
}

class ShareCategory {
  final String id;
  final String name;
  final int sort;
  final Map<String, int> percentages;
  final bool archived;
  const ShareCategory({
    required this.id,
    required this.name,
    this.sort = 0,
    this.percentages = const {},
    this.archived = false,
  });

  factory ShareCategory.fromJson(Map<String, Object?> j) => ShareCategory(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    sort: (j['sort'] as num?)?.toInt() ?? 0,
    percentages: _bpMap(j['percentages']),
    archived: j['archived'] as bool? ?? false,
  );
}

class ShareRecurrence {
  final String id;
  final String ownerId;
  final String? sourceRuleId;
  final String? categoryId;
  final String description;
  final Map<String, int>? override;
  final bool paused;
  final DateTime? createdAt;

  /// Ocorrências (chaves `r:<regra>:<data>`) que o dono excluiu do grupo
  /// uma a uma; não voltam a ser compartilhadas.
  final Set<String> skippedKeys;
  const ShareRecurrence({
    required this.id,
    required this.ownerId,
    this.sourceRuleId,
    this.categoryId,
    required this.description,
    this.override,
    this.paused = false,
    this.createdAt,
    this.skippedKeys = const {},
  });

  factory ShareRecurrence.fromJson(Map<String, Object?> j) => ShareRecurrence(
    id: j['id'] as String,
    ownerId: j['ownerId'] as String,
    sourceRuleId: j['sourceRuleId'] as String?,
    categoryId: j['categoryId'] as String?,
    description: j['description'] as String? ?? '',
    override: j['override'] == null ? null : _bpMap(j['override']),
    paused: j['paused'] as bool? ?? false,
    createdAt: _ts(j['createdAt']),
    skippedKeys: {
      for (final k in (j['skippedKeys'] as List?) ?? const []) k as String,
    },
  );
}

class ShareAllocation {
  final String userId;
  final int bp;
  final int amount;
  const ShareAllocation(this.userId, this.bp, this.amount);

  factory ShareAllocation.fromJson(Map<String, Object?> j) => ShareAllocation(
    j['userId'] as String,
    (j['bp'] as num).toInt(),
    (j['amount'] as num).toInt(),
  );
}

class SharePayment {
  final String id;
  final String userId;
  final int amount;
  final DateTime date;
  final String note;
  final String? settlementId;
  final String? recordedBy;
  const SharePayment({
    required this.id,
    required this.userId,
    required this.amount,
    required this.date,
    this.note = '',
    this.settlementId,
    this.recordedBy,
  });

  factory SharePayment.fromJson(Map<String, Object?> j) => SharePayment(
    id: j['id'] as String,
    userId: j['userId'] as String,
    amount: (j['amount'] as num).toInt(),
    date: _date(j['date'])!,
    note: j['note'] as String? ?? '',
    settlementId: j['settlementId'] as String?,
    recordedBy: j['recordedBy'] as String?,
  );
}

/// Parte de um participante numa despesa, com o que já pagou.
class ParticipantShare {
  final String userId;
  final int bp;
  final int owed;
  final int paid;

  /// Quem pagou a conta: a parte dele está quitada por definição.
  final bool isPayer;
  const ParticipantShare(
    this.userId,
    this.bp,
    this.owed,
    this.paid, {
    this.isPayer = false,
  });

  int get outstanding => isPayer ? 0 : (owed - paid).clamp(0, owed);
  int get settled => isPayer ? owed : paid;

  PayStatus get status => isPayer || paid >= owed
      ? PayStatus.paid
      : paid <= 0
      ? PayStatus.pending
      : PayStatus.partial;
}

class SharedExpense {
  final String id;
  final String groupId;
  final String ownerId;
  final String? categoryId;
  final String categoryName;
  final String description;
  final int total;
  final DateTime date;
  final DateTime? dueDate;

  /// account | card | manual | import | recurring
  final String source;
  final String? sourceKey;
  final String? recurrenceId;
  final DateTime? occurrenceDate;
  final bool overridden;
  final String notes;

  /// Cartão do grupo em que a compra foi feita ([ShareCard.id]), se houver.
  final String? groupCardId;
  final DateTime? deletedAt;
  final List<ShareAllocation> allocations;
  final List<SharePayment> payments;

  const SharedExpense({
    required this.id,
    required this.groupId,
    required this.ownerId,
    this.categoryId,
    required this.categoryName,
    required this.description,
    required this.total,
    required this.date,
    this.dueDate,
    this.source = 'manual',
    this.sourceKey,
    this.recurrenceId,
    this.occurrenceDate,
    this.overridden = false,
    this.notes = '',
    this.groupCardId,
    this.deletedAt,
    this.allocations = const [],
    this.payments = const [],
  });

  bool get isDeleted => deletedAt != null;

  /// Data que vale para o orçamento (vencimento ou pagamento da fatura).
  DateTime get cashDate => dueDate ?? date;
  YearMonth get month => YearMonth.of(cashDate);

  String get sourceLabel => switch (source) {
    'card' => 'Cartão de crédito',
    'account' => 'Conta',
    'import' => 'Importada',
    'recurring' => 'Recorrente',
    _ => 'Lançamento manual',
  };

  ShareAllocation? allocationOf(String userId) =>
      allocations.where((a) => a.userId == userId).firstOrNull;

  int paidBy(String userId) =>
      payments.where((p) => p.userId == userId).fold(0, (a, p) => a + p.amount);

  List<ParticipantShare> get shares => [
    for (final a in allocations)
      ParticipantShare(
        a.userId,
        a.bp,
        a.amount,
        paidBy(a.userId),
        isPayer: a.userId == ownerId,
      ),
  ];

  ParticipantShare? shareOf(String userId) =>
      shares.where((s) => s.userId == userId).firstOrNull;

  /// Quanto os outros ainda devem a quem pagou.
  int get outstanding => shares.fold(0, (a, s) => a + s.outstanding);

  PayStatus get status {
    final others = shares.where((s) => !s.isPayer).toList();
    if (others.every((s) => s.status == PayStatus.paid)) return PayStatus.paid;
    if (others.every((s) => s.status == PayStatus.pending)) {
      return PayStatus.pending;
    }
    return PayStatus.partial;
  }

  factory SharedExpense.fromJson(String groupId, Map<String, Object?> j) =>
      SharedExpense(
        id: j['id'] as String,
        groupId: groupId,
        ownerId: j['ownerId'] as String,
        categoryId: j['categoryId'] as String?,
        categoryName: j['categoryName'] as String? ?? '',
        description: j['description'] as String? ?? '',
        total: (j['total'] as num).toInt(),
        date: _date(j['date'])!,
        dueDate: _date(j['dueDate']),
        source: j['source'] as String? ?? 'manual',
        sourceKey: j['sourceKey'] as String?,
        recurrenceId: j['recurrenceId'] as String?,
        occurrenceDate: _date(j['occurrenceDate']),
        overridden: j['overridden'] as bool? ?? false,
        notes: j['notes'] as String? ?? '',
        groupCardId: j['cardId'] as String?,
        deletedAt: _ts(j['deletedAt']),
        allocations: [
          for (final a in (j['allocations'] as List? ?? const []))
            ShareAllocation.fromJson((a as Map).cast()),
        ],
        payments: [
          for (final p in (j['payments'] as List? ?? const []))
            SharePayment.fromJson((p as Map).cast()),
        ],
      );
}

class ShareSettlement {
  final String id;
  final String fromUserId;
  final String toUserId;
  final int amount;
  final DateTime date;
  final String note;
  const ShareSettlement({
    required this.id,
    required this.fromUserId,
    required this.toUserId,
    required this.amount,
    required this.date,
    this.note = '',
  });

  factory ShareSettlement.fromJson(Map<String, Object?> j) => ShareSettlement(
    id: j['id'] as String,
    fromUserId: j['fromUserId'] as String,
    toUserId: j['toUserId'] as String,
    amount: (j['amount'] as num).toInt(),
    date: _date(j['date'])!,
    note: j['note'] as String? ?? '',
  );
}

/// Cartão usado nas compras do grupo (ex.: "Cartão casa"). Fica no
/// orçamento de quem o vinculou; todos os participantes o veem, com as
/// compras dele no grupo.
class ShareCard {
  final String id;
  final String ownerId;
  final String ownerName;

  /// Id do cartão no orçamento do dono (só vem para o próprio dono).
  final String? cardKey;
  final String name;
  final int? color;

  /// Mês a partir do qual as compras (pela fatura) entram no grupo.
  final DateTime? since;

  const ShareCard({
    required this.id,
    required this.ownerId,
    this.ownerName = '',
    this.cardKey,
    required this.name,
    this.color,
    this.since,
  });

  factory ShareCard.fromJson(Map<String, Object?> j) => ShareCard(
    id: j['id'] as String,
    ownerId: j['ownerId'] as String,
    ownerName: j['ownerName'] as String? ?? '',
    cardKey: j['cardKey'] as String?,
    name: j['name'] as String? ?? '',
    color: (j['color'] as num?)?.toInt(),
    since: _date(j['since']),
  );
}

class ShareGroup {
  final String id;
  final String name;
  final GroupKind kind;
  final String ownerId;
  final bool archived;
  final ShareRole myRole;

  /// Categoria do meu orçamento → categoria do grupo (última escolha).
  final Map<String, String> categoryMap;
  final List<ShareMember> members;
  final List<ShareCategory> categories;
  final List<ShareRecurrence> recurrences;
  final List<SharedExpense> expenses;
  final List<ShareSettlement> settlements;

  /// Cartões do grupo, de todos os participantes.
  final List<ShareCard> cards;

  /// Grupo em que este foi juntado (fica arquivado); nulo = não foi.
  final String? mergedInto;

  /// Categorias equivalentes da junção (id aqui → id no grupo de destino).
  final Map<String, String> mergedCategories;

  const ShareGroup({
    required this.id,
    required this.name,
    this.kind = GroupKind.household,
    required this.ownerId,
    this.archived = false,
    this.myRole = ShareRole.member,
    this.categoryMap = const {},
    this.members = const [],
    this.categories = const [],
    this.recurrences = const [],
    this.expenses = const [],
    this.settlements = const [],
    this.cards = const [],
    this.mergedInto,
    this.mergedCategories = const {},
  });

  List<ShareMember> get activeMembers =>
      members.where((m) => m.isActive).toList();

  /// Ids ativos, dono primeiro (mesma ordem da divisão no servidor).
  List<String> get activeIds => [for (final m in activeMembers) m.userId];

  /// Quem entra na divisão: ativos e convidados que ainda não responderam
  /// (a parte deles aparece quando aceitam), dono primeiro.
  List<String> get splitIds => [
    for (final m in members)
      if (m.isActive || m.isInvited) m.userId,
  ];

  /// Nome para a divisão, avisando quem ainda não aceitou o convite.
  String splitLabel(String userId) {
    final m = member(userId);
    if (m == null) return 'Ex-participante';
    return m.isInvited ? '${m.name} (convidado)' : m.name;
  }

  List<ShareCategory> get activeCategories =>
      categories.where((c) => !c.archived).toList();

  ShareMember? member(String userId) =>
      members.where((m) => m.userId == userId).firstOrNull;

  String nameOf(String userId) => member(userId)?.name ?? 'Ex-participante';

  ShareCategory? category(String? id) =>
      id == null ? null : categories.where((c) => c.id == id).firstOrNull;

  ShareRecurrence? recurrence(String? id) =>
      id == null ? null : recurrences.where((r) => r.id == id).firstOrNull;

  List<SharedExpense> get liveExpenses =>
      expenses.where((e) => !e.isDeleted).toList();

  ShareCard? card(String? id) =>
      id == null ? null : cards.where((c) => c.id == id).firstOrNull;

  /// Compras do cartão do grupo [cardId] (as excluídas ficam de fora).
  List<SharedExpense> expensesOfCard(String cardId) => [
    for (final e in expenses)
      if (!e.isDeleted && e.groupCardId == cardId) e,
  ];

  factory ShareGroup.fromJson(Map<String, Object?> j) {
    final id = j['id'] as String;
    List<Map<String, Object?>> list(String k) => [
      for (final x in (j[k] as List? ?? const [])) (x as Map).cast(),
    ];
    return ShareGroup(
      id: id,
      name: j['name'] as String? ?? '',
      kind: GroupKind.parse(j['kind']),
      ownerId: j['ownerId'] as String,
      archived: j['archived'] as bool? ?? false,
      myRole: ShareRole.parse(j['myRole']),
      categoryMap: {
        for (final e in ((j['categoryMap'] as Map?) ?? const {}).entries)
          e.key as String: e.value as String,
      },
      members: list('members').map(ShareMember.fromJson).toList(),
      categories: list('categories').map(ShareCategory.fromJson).toList(),
      recurrences: list('recurrences').map(ShareRecurrence.fromJson).toList(),
      expenses: [
        for (final e in list('expenses')) SharedExpense.fromJson(id, e),
      ],
      settlements: list('settlements').map(ShareSettlement.fromJson).toList(),
      cards: list('cards').map(ShareCard.fromJson).toList(),
      mergedInto: j['mergedInto'] as String?,
      mergedCategories: {
        if (j['mergeMap'] case {'categories': final Map<dynamic, dynamic> m})
          for (final e in m.entries)
            if (e.value is String) '${e.key}': e.value as String,
      },
    );
  }
}

class ShareInvite {
  final String groupId;
  final String groupName;
  final String ownerName;
  final String? invitedBy;
  const ShareInvite(
    this.groupId,
    this.groupName,
    this.ownerName,
    this.invitedBy,
  );

  factory ShareInvite.fromJson(Map<String, Object?> j) => ShareInvite(
    j['groupId'] as String,
    j['groupName'] as String? ?? '',
    j['ownerName'] as String? ?? '',
    j['invitedBy'] as String?,
  );
}

/// Pessoa da conta do casal.
class JointMember {
  final String userId;
  final String name;
  final String? email;
  final String role; // owner | member
  final String status; // active | invited
  const JointMember({
    required this.userId,
    required this.name,
    this.email,
    this.role = 'member',
    this.status = 'active',
  });

  bool get active => status == 'active';

  factory JointMember.fromJson(Map<String, Object?> j) => JointMember(
    userId: j['userId'] as String,
    name: j['name'] as String? ?? '',
    email: j['email'] as String?,
    role: j['role'] as String? ?? 'member',
    status: j['status'] as String? ?? 'active',
  );
}

/// Lançamento na conta do casal (fica no servidor; os dois veem).
class JointEntry {
  final String id;
  final String? authorId;
  final String authorName;
  final bool income;
  final int amount;
  final DateTime date;
  final DateTime? dueDate;
  final bool completed;
  final String description;
  final String? category;
  final String? sourceKey;
  final DateTime? createdAt;
  const JointEntry({
    required this.id,
    this.authorId,
    this.authorName = '',
    required this.income,
    required this.amount,
    required this.date,
    this.dueDate,
    this.completed = true,
    required this.description,
    this.category,
    this.sourceKey,
    this.createdAt,
  });

  factory JointEntry.fromJson(Map<String, Object?> j) => JointEntry(
    id: j['id'] as String,
    authorId: j['authorId'] as String?,
    authorName: j['authorName'] as String? ?? '',
    income: j['type'] == 'income',
    amount: (j['amount'] as num).toInt(),
    date: DateTime.parse(j['date'] as String),
    dueDate: j['dueDate'] == null
        ? null
        : DateTime.parse(j['dueDate'] as String),
    completed: j['status'] != 'pending',
    description: j['description'] as String? ?? '',
    category: j['category'] as String?,
    sourceKey: j['sourceKey'] as String?,
    createdAt: j['createdAt'] == null
        ? null
        : DateTime.tryParse(j['createdAt'] as String),
  );
}

/// Conta do casal: conta bancária no servidor, com saldo dos dois.
class JointAccount {
  final String id;
  final String ownerId;
  final String ownerName;
  final String name;
  final int initialBalance;
  final int? color;
  final bool archived;
  final String role; // owner | member (o meu papel)
  final List<JointMember> members;
  final List<JointEntry> entries;
  const JointAccount({
    required this.id,
    required this.ownerId,
    this.ownerName = '',
    required this.name,
    this.initialBalance = 0,
    this.color,
    this.archived = false,
    this.role = 'owner',
    this.members = const [],
    this.entries = const [],
  });

  bool get isOwner => role == 'owner';

  /// O(a) parceiro(a): quem não é o dono (ativo ou convidado).
  JointMember? partnerOf(String me) =>
      members.where((m) => m.userId != me).firstOrNull;

  factory JointAccount.fromJson(Map<String, Object?> j) => JointAccount(
    id: j['id'] as String,
    ownerId: j['ownerId'] as String? ?? '',
    ownerName: j['ownerName'] as String? ?? '',
    name: j['name'] as String? ?? '',
    initialBalance: (j['initialBalance'] as num?)?.toInt() ?? 0,
    color: (j['color'] as num?)?.toInt(),
    archived: j['archived'] == true,
    role: j['role'] as String? ?? 'member',
    members: [
      for (final m in (j['members'] as List? ?? const []))
        JointMember.fromJson((m as Map).cast()),
    ],
    entries: [
      for (final e in (j['entries'] as List? ?? const []))
        JointEntry.fromJson((e as Map).cast()),
    ],
  );
}

/// Convite para entrar na conta do casal de outra pessoa.
class JointInvite {
  final String accountId;
  final String accountName;
  final String ownerName;
  final String? invitedBy;
  const JointInvite(
    this.accountId,
    this.accountName,
    this.ownerName,
    this.invitedBy,
  );

  factory JointInvite.fromJson(Map<String, Object?> j) => JointInvite(
    j['accountId'] as String,
    j['accountName'] as String? ?? '',
    j['ownerName'] as String? ?? '',
    j['invitedBy'] as String?,
  );
}

/// Tudo o que o usuário enxerga das despesas compartilhadas.
class SharedState {
  final String userId;
  final List<ShareInvite> invites;
  final List<ShareGroup> groups;
  final List<JointAccount> accounts;
  final List<JointInvite> accountInvites;
  const SharedState({
    required this.userId,
    this.invites = const [],
    this.groups = const [],
    this.accounts = const [],
    this.accountInvites = const [],
  });

  JointAccount? jointAccount(String? id) =>
      id == null ? null : accounts.where((a) => a.id == id).firstOrNull;

  static const empty = SharedState(userId: '');

  ShareGroup? group(String? id) =>
      id == null ? null : groups.where((g) => g.id == id).firstOrNull;

  Iterable<SharedExpense> get allExpenses => groups.expand((g) => g.expenses);

  SharedExpense? expense(String id) =>
      allExpenses.where((e) => e.id == id).firstOrNull;

  factory SharedState.fromJson(Map<String, Object?> j) => SharedState(
    userId: j['userId'] as String? ?? '',
    invites: [
      for (final i in (j['invites'] as List? ?? const []))
        ShareInvite.fromJson((i as Map).cast()),
    ],
    groups: [
      for (final g in (j['groups'] as List? ?? const []))
        ShareGroup.fromJson((g as Map).cast()),
    ],
    accounts: [
      for (final a in (j['accounts'] as List? ?? const []))
        JointAccount.fromJson((a as Map).cast()),
    ],
    accountInvites: [
      for (final i in (j['accountInvites'] as List? ?? const []))
        JointInvite.fromJson((i as Map).cast()),
    ],
  );
}

/// Entrada de histórico (auditoria) do grupo.
class ShareAuditEntry {
  final String action;
  final Map<String, Object?> details;
  final DateTime at;
  final String? actorName;
  const ShareAuditEntry(this.action, this.details, this.at, this.actorName);

  factory ShareAuditEntry.fromJson(Map<String, Object?> j) => ShareAuditEntry(
    j['action'] as String,
    ((j['details'] as Map?) ?? const {}).cast(),
    DateTime.parse(j['at'] as String).toLocal(),
    j['actorName'] as String?,
  );
}
