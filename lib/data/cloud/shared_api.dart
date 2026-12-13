import '../../core/dates.dart';
import '../../domain/models/shared.dart';
import 'api_client.dart';

/// Acesso às despesas compartilhadas no servidor.
abstract class SharedApi {
  Future<SharedState> state();
  Future<List<ShareAuditEntry>> history(String groupId);

  /// Cria o grupo; [categories] (nomes) troca as categorias padrão.
  Future<String> createGroup(
    String name,
    GroupKind kind, {
    List<String>? categories,
  });
  Future<void> updateGroup(
    String id, {
    String? name,
    GroupKind? kind,
    bool? archived,
  });

  Future<void> invite(String groupId, String email, ShareRole role);
  Future<void> respondInvite(String groupId, bool accept);
  Future<void> setRole(String groupId, String userId, ShareRole role);
  Future<void> removeMember(String groupId, String userId);

  /// Participante sem login (só nome) com [bp] em todas as categorias.
  Future<String> addGuest(String groupId, String name, int bp);

  /// Vincula o participante sem login [guestId] ao usuário do [email].
  Future<void> linkGuest(
    String groupId,
    String guestId,
    String email,
    ShareRole role,
  );

  Future<String> createCategory(
    String groupId,
    String name,
    Map<String, int> p,
  );
  Future<void> updateCategory(
    String id, {
    String? name,
    Map<String, int>? percentages,
    bool? archived,
  });
  Future<int> recalculate(String groupId, {String? categoryId});

  Future<String> upsertExpense(Map<String, Object?> body);

  /// Põe/atualiza um cartão meu entre os cartões do grupo (todos veem).
  Future<void> upsertGroupCard(
    String groupId, {
    required String cardKey,
    required String name,
    int? color,
    DateTime? since,
  });

  /// Tira um cartão meu do grupo.
  Future<void> removeGroupCard(String groupId, String cardKey);

  /// Junta o grupo [groupId] no [intoId] (os dois meus): tudo passa para o
  /// destino, sem repetir, e o grupo [groupId] fica arquivado.
  Future<Map<String, Object?>> mergeGroup(String groupId, String intoId);
  Future<void> updateExpense(String id, Map<String, Object?> body);
  Future<void> deleteExpense(String id);

  Future<void> addPayment(
    String expenseId, {
    required String userId,
    required int amount,
    required DateTime date,
    String note = '',
  });
  Future<void> deletePayment(String id);
  Future<void> settle(
    String groupId, {
    required String fromUserId,
    required String toUserId,
    required int amount,
    required DateTime date,
    String note = '',
  });
  Future<void> deleteSettlement(String id);

  Future<String> createRecurrence(Map<String, Object?> body);
  Future<void> updateRecurrence(String id, Map<String, Object?> body);

  /// Encerra a recorrência. Com [from], exclui as ocorrências sem
  /// pagamento a partir dessa data (em vez de só as futuras).
  Future<void> cancelRecurrence(String id, DateTime today, {DateTime? from});
  // Conta do casal ----------------------------------------------------------

  /// Cria a conta no servidor e, com [partnerEmail], já convida a pessoa.
  Future<({String id, String? partnerName})> createJointAccount(
    String name,
    int initialBalance, {
    int? color,
    String? partnerEmail,
  });
  Future<void> updateJointAccount(
    String id, {
    String? name,
    int? initialBalance,
    int? color,
    bool? archived,
  });
  Future<void> inviteJointPartner(String id, String email);
  Future<void> removeJointMember(String id, String userId);
  Future<void> respondJointInvite(String id, bool accept);
  Future<String> addJointEntry(String accountId, Map<String, Object?> body);
  Future<void> updateJointEntry(String id, Map<String, Object?> body);
  Future<void> deleteJointEntry(String id);
}

class HttpSharedApi implements SharedApi {
  final ApiClient api;
  HttpSharedApi(this.api);

  @override
  Future<SharedState> state() async =>
      SharedState.fromJson(await api.get('shared/state'));

  @override
  Future<List<ShareAuditEntry>> history(String groupId) async => [
    for (final h
        in (await api.get('shared/groups/$groupId/history'))['history'] as List)
      ShareAuditEntry.fromJson((h as Map).cast()),
  ];

  @override
  Future<String> createGroup(
    String name,
    GroupKind kind, {
    List<String>? categories,
  }) async =>
      (await api.post('shared/groups', {
            'name': name,
            'kind': kind.name,
            if (categories != null && categories.isNotEmpty)
              'categories': categories,
          }))['id']
          as String;

  @override
  Future<void> updateGroup(
    String id, {
    String? name,
    GroupKind? kind,
    bool? archived,
  }) => api.patch('shared/groups/$id', {
    'name': ?name,
    'kind': ?kind?.name,
    'archived': ?archived,
  });

  @override
  Future<void> invite(String groupId, String email, ShareRole role) => api.post(
    'shared/groups/$groupId/members',
    {'email': email, 'role': role.name},
  );

  @override
  Future<void> respondInvite(String groupId, bool accept) =>
      api.post('shared/groups/$groupId/${accept ? 'accept' : 'reject'}');

  @override
  Future<void> setRole(String groupId, String userId, ShareRole role) =>
      api.patch('shared/groups/$groupId/members/$userId', {'role': role.name});

  @override
  Future<void> removeMember(String groupId, String userId) =>
      api.delete('shared/groups/$groupId/members/$userId');

  @override
  Future<String> addGuest(String groupId, String name, int bp) async =>
      (await api.post('shared/groups/$groupId/guests', {
            'name': name,
            'bp': bp,
          }))['userId']
          as String;

  @override
  Future<void> linkGuest(
    String groupId,
    String guestId,
    String email,
    ShareRole role,
  ) => api.post('shared/groups/$groupId/guests/$guestId/link', {
    'email': email,
    'role': role.name,
  });

  @override
  Future<String> createCategory(
    String groupId,
    String name,
    Map<String, int> p,
  ) async =>
      (await api.post('shared/groups/$groupId/categories', {
            'name': name,
            'percentages': p,
          }))['id']
          as String;

  @override
  Future<void> updateCategory(
    String id, {
    String? name,
    Map<String, int>? percentages,
    bool? archived,
  }) => api.patch('shared/categories/$id', {
    'name': ?name,
    'percentages': ?percentages,
    'archived': ?archived,
  });

  @override
  Future<int> recalculate(String groupId, {String? categoryId}) async =>
      ((await api.post('shared/groups/$groupId/recalculate', {
                'categoryId': ?categoryId,
              }))['updated']
              as num)
          .toInt();

  @override
  Future<String> upsertExpense(Map<String, Object?> body) async =>
      (await api.post('shared/expenses', body))['id'] as String;

  @override
  Future<void> upsertGroupCard(
    String groupId, {
    required String cardKey,
    required String name,
    int? color,
    DateTime? since,
  }) => api.put('shared/groups/$groupId/cards', {
    'cardKey': cardKey,
    'name': name,
    'color': color,
    'since': since == null ? null : Dates.toIso(since),
  });

  @override
  Future<void> removeGroupCard(String groupId, String cardKey) => api.delete(
    'shared/groups/$groupId/cards/${Uri.encodeComponent(cardKey)}',
  );

  @override
  Future<Map<String, Object?>> mergeGroup(String groupId, String intoId) =>
      api.post('shared/groups/$groupId/merge', {'into': intoId});

  @override
  Future<void> updateExpense(String id, Map<String, Object?> body) =>
      api.patch('shared/expenses/$id', body);

  @override
  Future<void> deleteExpense(String id) => api.delete('shared/expenses/$id');

  @override
  Future<void> addPayment(
    String expenseId, {
    required String userId,
    required int amount,
    required DateTime date,
    String note = '',
  }) => api.post('shared/expenses/$expenseId/payments', {
    'userId': userId,
    'amount': amount,
    'date': Dates.toIso(date),
    'note': note,
  });

  @override
  Future<void> deletePayment(String id) => api.delete('shared/payments/$id');

  @override
  Future<void> settle(
    String groupId, {
    required String fromUserId,
    required String toUserId,
    required int amount,
    required DateTime date,
    String note = '',
  }) => api.post('shared/groups/$groupId/settlements', {
    'fromUserId': fromUserId,
    'toUserId': toUserId,
    'amount': amount,
    'date': Dates.toIso(date),
    'note': note,
  });

  @override
  Future<void> deleteSettlement(String id) =>
      api.delete('shared/settlements/$id');

  @override
  Future<String> createRecurrence(Map<String, Object?> body) async =>
      (await api.post('shared/recurrences', body))['id'] as String;

  @override
  Future<void> updateRecurrence(String id, Map<String, Object?> body) =>
      api.patch('shared/recurrences/$id', body);

  @override
  Future<void> cancelRecurrence(String id, DateTime today, {DateTime? from}) =>
      api.delete(
        'shared/recurrences/$id?today=${Dates.toIso(today)}'
        '${from == null ? '' : '&from=${Dates.toIso(from)}'}',
      );
  @override
  Future<({String id, String? partnerName})> createJointAccount(
    String name,
    int initialBalance, {
    int? color,
    String? partnerEmail,
  }) async {
    final r = await api.post('shared/accounts', {
      'name': name,
      'initialBalance': initialBalance,
      'color': ?color,
      'partnerEmail': ?partnerEmail,
    });
    final partner = r['partner'] as Map?;
    return (id: r['id'] as String, partnerName: partner?['name'] as String?);
  }

  @override
  Future<void> updateJointAccount(
    String id, {
    String? name,
    int? initialBalance,
    int? color,
    bool? archived,
  }) => api.patch('shared/accounts/$id', {
    'name': ?name,
    'initialBalance': ?initialBalance,
    'color': ?color,
    'archived': ?archived,
  });

  @override
  Future<void> inviteJointPartner(String id, String email) =>
      api.post('shared/accounts/$id/members', {'email': email});

  @override
  Future<void> removeJointMember(String id, String userId) =>
      api.delete('shared/accounts/$id/members/$userId');

  @override
  Future<void> respondJointInvite(String id, bool accept) =>
      api.post('shared/accounts/$id/${accept ? 'accept' : 'reject'}');

  @override
  Future<String> addJointEntry(
    String accountId,
    Map<String, Object?> body,
  ) async =>
      (await api.post('shared/accounts/$accountId/entries', body))['id']
          as String;

  @override
  Future<void> updateJointEntry(String id, Map<String, Object?> body) =>
      api.patch('shared/account-entries/$id', body);

  @override
  Future<void> deleteJointEntry(String id) =>
      api.delete('shared/account-entries/$id');
}
