import 'dart:async';

import 'package:sembast/sembast.dart';

import '../auth_service.dart';
import '../db_factory.dart';
import '../growth.dart';
import '../signup_invite.dart';
import 'api_client.dart';

/// Login pela API na nuvem: a mesma conta e os mesmos dados em qualquer
/// aparelho. A conta de demonstração continua local ([LocalAuthService]).
///
/// A sessão (token + dados do usuário) fica guardada no aparelho, então o
/// app abre mesmo sem internet com a última conta usada.
class CloudAuthService implements AuthService {
  final ApiClient api;
  final LocalAuthService local;

  CloudAuthService(
    this.api, {
    LocalAuthService? local,
    Future<Database> Function()? open,
  }) : local = local ?? LocalAuthService(),
       _open = open ?? (() => openAppDatabase('financas_cloud_session.db'));

  final Future<Database> Function() _open;
  Future<Database>? _db;
  Future<Database> get _database => _db ??= _open();
  final _session = StoreRef<String, Map<String, Object?>>('session');

  /// Usuário atual é a demonstração (local)?
  bool _demo = false;

  Future<AppUser> _start(Map<String, Object?> res) async {
    final token = res['token'] as String;
    final user = (res['user'] as Map).cast<String, Object?>();
    api.token = token;
    await _session.record('current').put(await _database, {
      'token': token,
      'user': user,
    });
    _demo = false;
    return _toUser(user);
  }

  static AppUser _toUser(Map<String, Object?> u) {
    final account = u['account'];
    return AppUser(
      id: u['id'] as String,
      name: u['name'] as String,
      email: u['email'] as String,
      isAdmin: (u['isAdmin'] as bool?) ?? false,
      access: Access.fromJson(u['access']),
      accountId: account is Map ? account['id'] as String? : null,
      accountOwnerName: account is Map ? account['ownerName'] as String? : null,
      pendingInvites: (u['pendingInvites'] as num?)?.toInt() ?? 0,
      phone: (u['phone'] as String?) ?? '',
      phoneVerified: u['phoneVerified'] == true,
      adminScreens: {
        if (u['adminScreens'] case final List l) ...l.whereType<String>(),
      },
    );
  }

  /// Consulta o servidor de novo (conta em uso, convites, assinatura).
  /// Sem conexão, devolve a conta guardada.
  Future<AppUser?> reloadMe() async {
    if (_demo) return null;
    final s = await _session.record('current').get(await _database);
    if (s == null) return null;
    return _refreshMe(s);
  }

  @override
  Future<AppUser?> refreshSubscription() async {
    if (_demo) return local.restoreSession();
    final s = await _session.record('current').get(await _database);
    if (s == null) return null;
    final res = await api.post('billing/refresh', const {});
    final user = {
      ...(s['user'] as Map).cast<String, Object?>(),
      'access': res['access'],
    };
    await _session.record('current').put(await _database, {...s, 'user': user});
    return _toUser(user);
  }

  @override
  Future<AppUser?> restoreSession() async {
    final s = await _session.record('current').get(await _database);
    if (s == null) {
      final demo = await local.restoreSession();
      _demo = demo?.isDemo ?? false;
      return _demo ? demo : null;
    }
    api.token = s['token'] as String;
    final cached = s['user'];
    if (cached is Map) {
      // Abre na hora com a conta guardada; confirma a sessão em segundo
      // plano (um 401 dispara onUnauthorized → sessão expirada).
      unawaited(_refreshMe(s));
      return _toUser(cached.cast<String, Object?>());
    }
    try {
      return await _refreshMe(s);
    } on OfflineException {
      return null;
    } on AuthException {
      await logout();
      return null;
    }
  }

  Future<AppUser> _refreshMe(Map<String, Object?> s) async {
    try {
      final me = await api.get('me');
      final user = (me['user'] as Map).cast<String, Object?>();
      await _session.record('current').put(await _database, {
        ...s,
        'user': user,
      });
      return _toUser(user);
    } catch (e) {
      if (s['user'] is Map) {
        return _toUser((s['user'] as Map).cast<String, Object?>());
      }
      rethrow;
    }
  }

  @override
  Future<bool> hasUsers() async {
    try {
      return (await api.get('auth/has-users'))['hasUsers'] == true;
    } on OfflineException {
      return true;
    }
  }

  /// Na nuvem o cadastro é aberto (app nas lojas); sem servidor, fechado.
  @override
  Future<bool> canRegister() async {
    try {
      final r = await api.get('auth/has-users');
      return r['openSignup'] == true || r['hasUsers'] != true;
    } on OfflineException {
      return false;
    }
  }

  @override
  Future<AppUser> register(
    String name,
    String email,
    String password, {
    String phone = '',
  }) async {
    final user = await _start(
      await api.post('auth/register', {
        'name': name,
        'email': email,
        'password': password,
        'phone': phone,
        // Canal de aquisição, convite e aparelho (funil e indicação).
        ...Growth.signupExtras(),
        // Convite pelo WhatsApp (link com ?cadastro=).
        if (SignupInvite.token != null) 'inviteToken': SignupInvite.token,
      }),
    );
    await Growth.clearRef();
    await SignupInvite.clear();
    return user;
  }

  @override
  Future<AppUser> login(String email, String password) async => _start(
    await api.post('auth/login', {'email': email, 'password': password}),
  );

  /// Pede o código de recuperação de senha por e-mail. A resposta é a mesma
  /// com ou sem conta. Devolve quantos segundos esperar para pedir outro.
  Future<int> requestPasswordReset(String email) async {
    final r = await api.post('auth/password/forgot', {'email': email.trim()});
    return (r['resendSeconds'] as num?)?.toInt() ?? 60;
  }

  /// Troca a senha com o código recebido por e-mail e já entra na conta.
  Future<AppUser> recoverPassword(
    String email,
    String code,
    String newPassword,
  ) async {
    final err = LocalAuthService.validatePassword(newPassword);
    if (err != null) throw AuthException(err);
    return _start(
      await api.post('auth/password/reset', {
        'email': email.trim(),
        'code': code,
        'password': newPassword,
      }),
    );
  }

  @override
  Future<AppUser> demoUser() async {
    await _clear();
    final u = await local.demoUser();
    _demo = true;
    return u;
  }

  Future<void> _clear() async {
    api.token = null;
    await _session.record('current').delete(await _database);
  }

  @override
  Future<void> logout() async {
    if (_demo) await local.logout();
    _demo = false;
    await _clear();
  }

  @override
  Future<void> deleteAccount(String userId) async {
    await api.delete('me');
    await _clear();
  }

  @override
  Future<void> changePassword(String current, String newPassword) async {
    final err = LocalAuthService.validatePassword(newPassword);
    if (err != null) throw AuthException(err);
    await api.post('me/password', {
      'current': current,
      'password': newPassword,
    });
  }

  /// Grava a conta devolvida pelo servidor na sessão guardada.
  Future<void> _cacheUser(Map<String, Object?> user) async {
    final s = await _session.record('current').get(await _database);
    if (s == null || (s['user'] as Map?)?['id'] != user['id']) return;
    await _session.record('current').put(await _database, {
      ...s,
      'user': {...(s['user'] as Map).cast<String, Object?>(), ...user},
    });
  }

  @override
  Future<AppUser> updateMyPhone(String phone) async {
    final user = ((await api.patch('me', {'phone': phone}))['user'] as Map)
        .cast<String, Object?>();
    await _cacheUser(user);
    return _toUser(user);
  }

  @override
  Future<List<AppUser>> listUsers() async => [
    for (final u in (await api.get('users'))['users'] as List)
      _toUser((u as Map).cast<String, Object?>()),
  ];

  @override
  Future<AppUser> createUser(
    String name,
    String email,
    String password, {
    bool isAdmin = false,
    String phone = '',
  }) async => _toUser(
    ((await api.post('users', {
              'name': name,
              'email': email,
              'password': password,
              'isAdmin': isAdmin,
              'phone': phone,
            }))['user']
            as Map)
        .cast<String, Object?>(),
  );

  @override
  Future<AppUser> updateUser(
    String id, {
    required String name,
    required String email,
    required bool isAdmin,
    String? phone,
  }) async {
    final user =
        ((await api.patch('users/$id', {
                  'name': name,
                  'email': email,
                  'isAdmin': isAdmin,
                  if (phone != null) 'phone': phone,
                }))['user']
                as Map)
            .cast<String, Object?>();
    await _cacheUser({
      for (final k in const [
        'id',
        'name',
        'email',
        'isAdmin',
        'phone',
        'phoneLabel',
        'phoneStatus',
        'phoneVerified',
      ])
        k: user[k],
    });
    return _toUser(user);
  }

  @override
  Future<void> resetPassword(String id, String newPassword) async {
    final err = LocalAuthService.validatePassword(newPassword);
    if (err != null) throw AuthException(err);
    await api.post('users/$id/password', {'password': newPassword});
  }

  @override
  Future<void> deleteUser(String id) async => api.delete('users/$id');
}
