import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sembast/sembast.dart';

import '../core/ids.dart';
import '../core/phone.dart';
import 'db_factory.dart';

class AppUser {
  final String id;
  final String name;
  final String email;
  final bool isDemo;

  /// Administradores criam e gerenciam os demais usuários.
  final bool isAdmin;

  /// Assinatura (só contas na nuvem; local e demonstração não têm).
  final Access? access;

  /// Conta de outra pessoa em que o usuário entrou (nulo = a própria): os
  /// dados vistos e gravados são os dessa conta.
  final String? accountId;
  final String? accountOwnerName;

  /// Convites pendentes para entrar na conta de outra pessoa.
  final int pendingInvites;

  /// Telefone de contato (só dígitos com DDI; vazio = não informado).
  /// Obrigatório nos cadastros novos; contas antigas podem não ter.
  final String phone;

  /// Telefone confirmado pelo WhatsApp (hoje: é o número ligado ao bot).
  final bool phoneVerified;

  /// Telas que o administrador deixou só para ele (ids do menu).
  final Set<String> adminScreens;
  const AppUser({
    required this.id,
    required this.name,
    required this.email,
    this.isDemo = false,
    this.isAdmin = false,
    this.access,
    this.accountId,
    this.accountOwnerName,
    this.pendingInvites = 0,
    this.phone = '',
    this.phoneVerified = false,
    this.adminScreens = const {},
  });

  bool get hasPhone => phone.isNotEmpty;

  /// "+55 (47) 99999-1234" (vazio sem telefone).
  String get phoneLabel => BrPhone.format(phone);

  /// Situação do telefone.
  PhoneStatus get phoneStatus => !hasPhone
      ? PhoneStatus.none
      : phoneVerified
      ? PhoneStatus.verified
      : PhoneStatus.pending;

  /// Usa a conta de outra pessoa?
  bool get inSharedAccount => accountId != null && accountId != id;

  /// Chave dos dados no aparelho: muda ao entrar ou sair de uma conta.
  String get dataKey => inSharedAccount ? '${id}_$accountId' : id;
}

/// Telefone de contato: sem telefone, não confirmado ou confirmado pelo
/// WhatsApp.
enum PhoneStatus {
  none('Sem telefone'),
  pending('Não confirmado'),
  verified('Confirmado');

  final String label;
  const PhoneStatus(this.label);
}

/// Situação da assinatura vinda do servidor.
class Access {
  /// admin, free (cortesia), active (paga), trial (teste grátis), bonus
  /// (Premium ganho por indicação) ou expired.
  final String status;

  /// Plano liberado pelo servidor: premium (admin, cortesia, teste grátis e
  /// assinatura Premium), basico ou gratis (sem assinatura, com limites).
  final String plan;
  final DateTime? trialEndsAt;
  final DateTime? paidUntil;

  /// Fim dos dias de Premium ganhos por indicação.
  final DateTime? bonusUntil;

  /// Plano Premium (Open Finance).
  final bool premium;

  /// Plano vindo do dono da conta em que o usuário entrou.
  final String? sharedBy;
  const Access({
    required this.status,
    this.plan = 'basico',
    this.trialEndsAt,
    this.paidUntil,
    this.bonusUntil,
    this.premium = false,
    this.sharedBy,
  });

  /// Vencida agora (o teste ou a assinatura podem ter acabado depois da
  /// última consulta ao servidor).
  bool get expired {
    if (status == 'admin' || status == 'free') return false;
    final now = DateTime.now();
    bool future(DateTime? d) => d != null && d.isAfter(now);
    return !future(trialEndsAt) && !future(paidUntil) && !future(bonusUntil);
  }

  bool get trial => status == 'trial' && !expired;

  /// Plano em vigor agora: vencido vira Grátis mesmo antes de o servidor
  /// confirmar.
  String get currentPlan => expired ? 'gratis' : plan;
  bool get isGratis => currentPlan == 'gratis';
  bool get isPremium => currentPlan == 'premium';

  /// Dias que faltam no teste grátis (0 no último dia).
  int trialDaysLeft(DateTime now) {
    final end = trialEndsAt;
    if (end == null) return 0;
    final left = end.difference(now);
    return left.isNegative ? 0 : left.inDays;
  }

  static const plans = ['gratis', 'basico', 'premium'];

  static Access? fromJson(Object? json) {
    if (json is! Map) return null;
    DateTime? date(Object? v) => v is String ? DateTime.tryParse(v) : null;
    final status = (json['status'] as String?) ?? 'trial';
    final premium = json['premium'] == true;
    final plan = json['plan'];
    return Access(
      status: status,
      // Servidor antigo (sem `plan`): deduz pela situação.
      plan: plan is String && plans.contains(plan)
          ? plan
          : status == 'expired'
          ? 'gratis'
          : premium || status != 'active'
          ? 'premium'
          : 'basico',
      trialEndsAt: date(json['trialEndsAt']),
      paidUntil: date(json['paidUntil']),
      bonusUntil: date(json['bonusUntil']),
      premium: premium,
      sharedBy: json['sharedBy'] as String?,
    );
  }
}

class AuthException implements Exception {
  final String message;
  const AuthException(this.message);
  @override
  String toString() => message;
}

/// Contrato de autenticação. A versão local abaixo guarda usuários no
/// dispositivo; na fase 3 será trocada por [RemoteAuthService] (JWT via API).
///
/// Cada usuário tem o próprio orçamento (banco isolado). O primeiro usuário
/// criado é o administrador; depois disso, só administradores criam contas.
abstract class AuthService {
  Future<AppUser?> restoreSession();

  /// Se ainda não há nenhum usuário real (primeiro acesso no dispositivo).
  Future<bool> hasUsers();

  /// Se a tela de login oferece "Criar conta".
  Future<bool> canRegister();

  /// Confere a assinatura no servidor (depois de comprar ou restaurar).
  Future<AppUser?> refreshSubscription();

  /// Cadastro aberto: só permitido no primeiro acesso, e cria um admin.
  /// [phone]: telefone de contato (obrigatório nos cadastros novos).
  Future<AppUser> register(
    String name,
    String email,
    String password, {
    String phone = '',
  });
  Future<AppUser> login(String email, String password);
  Future<AppUser> demoUser();
  Future<void> logout();
  Future<void> deleteAccount(String userId);
  Future<void> changePassword(String current, String newPassword);

  /// A própria pessoa informa ou troca o telefone de contato ('' apaga).
  Future<AppUser> updateMyPhone(String phone);

  // Gestão de usuários (somente administradores).
  Future<List<AppUser>> listUsers();
  Future<AppUser> createUser(
    String name,
    String email,
    String password, {
    bool isAdmin = false,
    String phone = '',
  });

  /// [phone] nulo = não mexe; '' = sem telefone (contas antigas).
  Future<AppUser> updateUser(
    String id, {
    required String name,
    required String email,
    required bool isAdmin,
    String? phone,
  });
  Future<void> resetPassword(String id, String newPassword);
  Future<void> deleteUser(String id);
}

/// Autenticação local com senha protegida por PBKDF2-HMAC-SHA256 + salt
/// aleatório. A senha nunca é armazenada; a sessão é um token aleatório.
class LocalAuthService implements AuthService {
  static const _iterations = 20000;
  static const demoEmail = 'demo@exemplo.com.br';

  /// [open] e [deleteUserData] permitem testes com banco em memória.
  LocalAuthService({
    Future<Database> Function()? open,
    Future<void> Function(String userId)? deleteUserData,
  }) : _open = open ?? (() => openAppDatabase('financas_auth.db')),
       _deleteUserData =
           deleteUserData ??
           ((id) => deleteAppDatabase('financas_user_$id.db'));

  final Future<Database> Function() _open;
  final Future<void> Function(String userId) _deleteUserData;
  Future<Database>? _db;
  final _users = StoreRef<String, Map<String, Object?>>('users');
  final _session = StoreRef<String, Map<String, Object?>>('session');

  Future<Database> get db => _db ??= _open().then((d) async {
    await _ensureAdmin(d);
    return d;
  });

  /// Migração: bases criadas antes dos perfis não têm administrador. O
  /// usuário mais antigo passa a ser o administrador.
  static Future<void> _ensureAdmin(Database d) async {
    final real = await _realUsers(d);
    if (real.isEmpty || real.any((u) => u.value['isAdmin'] == true)) return;
    real.sort(
      (a, b) => ((a.value['createdAt'] as String?) ?? '').compareTo(
        (b.value['createdAt'] as String?) ?? '',
      ),
    );
    await _usersStore.record(real.first.key).update(d, {'isAdmin': true});
  }

  static final _usersStore = StoreRef<String, Map<String, Object?>>('users');

  static Future<List<RecordSnapshot<String, Map<String, Object?>>>> _realUsers(
    Database d,
  ) async => [
    for (final r in await _usersStore.find(d))
      if (r.value['isDemo'] != true) r,
  ];

  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  static String? validateEmail(String email) =>
      _emailRe.hasMatch(email.trim()) ? null : 'E-mail inválido';

  static String? validatePassword(String p) {
    if (p.length < 8) return 'A senha deve ter ao menos 8 caracteres';
    if (!RegExp(r'[A-Za-z]').hasMatch(p) || !RegExp(r'\d').hasMatch(p)) {
      return 'Use letras e números';
    }
    return null;
  }

  @override
  Future<AppUser?> restoreSession() async {
    final s = await _session.record('current').get(await db);
    if (s == null) return null;
    final expires = DateTime.tryParse(s['expiresAt'] as String? ?? '');
    if (expires == null || expires.isBefore(DateTime.now())) {
      await logout();
      return null;
    }
    final u = await _users.record(s['userId'] as String).get(await db);
    return u == null ? null : _toUser(u);
  }

  @override
  Future<bool> hasUsers() async => (await _realUsers(await db)).isNotEmpty;

  @override
  Future<bool> canRegister() async => !await hasUsers();

  @override
  Future<AppUser?> refreshSubscription() => restoreSession();

  /// Telefone digitado → dígitos com DDI ('' = sem telefone).
  static String _phone(String raw, {required bool required}) {
    final err = BrPhone.validate(raw, required: required);
    if (err != null) throw AuthException(err);
    return raw.trim().isEmpty ? '' : BrPhone.normalize(raw)!;
  }

  @override
  Future<AppUser> register(
    String name,
    String email,
    String password, {
    String phone = '',
  }) async {
    if (await hasUsers()) {
      throw const AuthException(
        'Novas contas são criadas pelo administrador, em Usuários.',
      );
    }
    final u = await _insert(name, email, password, isAdmin: true, phone: phone);
    await _startSession(u.id);
    return u;
  }

  Future<AppUser> _insert(
    String name,
    String email,
    String password, {
    required bool isAdmin,
    String phone = '',
  }) async {
    final normalized = email.trim().toLowerCase();
    final emailErr = validateEmail(normalized);
    if (emailErr != null) throw AuthException(emailErr);
    // Contas locais não exigem (testes e o 1º acesso antigo); o app pede
    // o telefone nos formulários de cadastro.
    final digits = _phone(phone, required: false);
    final pwErr = validatePassword(password);
    if (pwErr != null) throw AuthException(pwErr);
    if (name.trim().isEmpty) throw const AuthException('Informe o nome');
    final d = await db;
    await _checkEmailFree(d, normalized);
    final id = newId('u_');
    final record = {
      'id': id,
      'name': name.trim(),
      'email': normalized,
      ..._passwordFields(password),
      'isDemo': false,
      'isAdmin': isAdmin,
      if (digits.isNotEmpty) 'phone': digits,
      'createdAt': DateTime.now().toIso8601String(),
    };
    await _users.record(id).put(d, record);
    return _toUser(record);
  }

  Future<void> _checkEmailFree(
    Database d,
    String email, {
    String? except,
  }) async {
    final existing = await _users.findFirst(
      d,
      finder: Finder(filter: Filter.equals('email', email)),
    );
    if (existing != null && existing.key != except) {
      throw const AuthException('Já existe uma conta com este e-mail');
    }
  }

  static Map<String, Object?> _passwordFields(String password) {
    final salt = _randomBytes(16);
    return {
      'salt': base64Encode(salt),
      'iterations': _iterations,
      'hash': base64Encode(_pbkdf2(password, salt, _iterations)),
    };
  }

  static bool _checkPassword(Map<String, Object?> u, String password) {
    if (u['hash'] == null) return false;
    final hash = _pbkdf2(
      password,
      base64Decode(u['salt'] as String),
      u['iterations'] as int,
    );
    return _constantTimeEquals(hash, base64Decode(u['hash'] as String));
  }

  @override
  Future<AppUser> login(String email, String password) async {
    final d = await db;
    final rec = await _users.findFirst(
      d,
      finder: Finder(
        filter: Filter.equals('email', email.trim().toLowerCase()),
      ),
    );
    const invalid = AuthException('E-mail ou senha incorretos');
    if (rec == null || rec.value['isDemo'] == true) throw invalid;
    final u = rec.value;
    if (!_checkPassword(u, password)) throw invalid;
    await _startSession(u['id'] as String);
    return _toUser(u);
  }

  /// Confere e-mail e senha de uma conta deste aparelho sem entrar nela.
  /// Usado para levar os dados do aparelho para a nuvem.
  Future<AppUser> verify(String email, String password) async {
    final rec = await _users.findFirst(
      await db,
      finder: Finder(
        filter: Filter.equals('email', email.trim().toLowerCase()),
      ),
    );
    if (rec == null ||
        rec.value['isDemo'] == true ||
        !_checkPassword(rec.value, password)) {
      throw const AuthException('E-mail ou senha incorretos');
    }
    return _toUser(rec.value);
  }

  /// Usuário de demonstração, separado dos usuários reais (dados de exemplo
  /// ficam em um banco próprio).
  @override
  Future<AppUser> demoUser() async {
    final d = await db;
    const id = 'demo';
    var u = await _users.record(id).get(d);
    if (u == null) {
      u = {
        'id': id,
        'name': 'Conta de demonstração',
        'email': demoEmail,
        'isDemo': true,
        'createdAt': DateTime.now().toIso8601String(),
      };
      await _users.record(id).put(d, u);
    }
    await _startSession(id);
    return _toUser(u);
  }

  @override
  Future<void> logout() async => _session.record('current').delete(await db);

  @override
  Future<void> deleteAccount(String userId) async {
    final d = await db;
    await _checkNotLastAdmin(d, userId);
    await _users.record(userId).delete(d);
    await logout();
  }

  @override
  Future<void> changePassword(String current, String newPassword) async {
    final d = await db;
    final me = await _currentRecord(d);
    if (me == null || me['isDemo'] == true) {
      throw const AuthException('Sessão inválida');
    }
    if (!_checkPassword(me, current)) {
      throw const AuthException('Senha atual incorreta');
    }
    final pwErr = validatePassword(newPassword);
    if (pwErr != null) throw AuthException(pwErr);
    await _users
        .record(me['id'] as String)
        .update(d, _passwordFields(newPassword));
  }

  @override
  Future<AppUser> updateMyPhone(String phone) async {
    final d = await db;
    final me = await _currentRecord(d);
    if (me == null || me['isDemo'] == true) {
      throw const AuthException('Sessão inválida');
    }
    final updated = await _users.record(me['id'] as String).update(d, {
      'phone': _phone(phone, required: false),
    });
    return _toUser(updated!);
  }

  @override
  Future<List<AppUser>> listUsers() async {
    final d = await _requireAdmin();
    final list = [for (final r in await _realUsers(d)) _toUser(r.value)];
    list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  @override
  Future<AppUser> createUser(
    String name,
    String email,
    String password, {
    bool isAdmin = false,
    String phone = '',
  }) async {
    await _requireAdmin();
    return _insert(name, email, password, isAdmin: isAdmin, phone: phone);
  }

  @override
  Future<AppUser> updateUser(
    String id, {
    required String name,
    required String email,
    required bool isAdmin,
    String? phone,
  }) async {
    final d = await _requireAdmin();
    final rec = await _users.record(id).get(d);
    if (rec == null || rec['isDemo'] == true) {
      throw const AuthException('Usuário não encontrado');
    }
    if (name.trim().isEmpty) throw const AuthException('Informe o nome');
    final normalized = email.trim().toLowerCase();
    final emailErr = validateEmail(normalized);
    if (emailErr != null) throw AuthException(emailErr);
    await _checkEmailFree(d, normalized, except: id);
    if (!isAdmin) await _checkNotLastAdmin(d, id);
    final updated = await _users.record(id).update(d, {
      'name': name.trim(),
      'email': normalized,
      'isAdmin': isAdmin,
      if (phone != null) 'phone': _phone(phone, required: false),
    });
    return _toUser(updated!);
  }

  @override
  Future<void> resetPassword(String id, String newPassword) async {
    final d = await _requireAdmin();
    final pwErr = validatePassword(newPassword);
    if (pwErr != null) throw AuthException(pwErr);
    final rec = await _users.record(id).get(d);
    if (rec == null || rec['isDemo'] == true) {
      throw const AuthException('Usuário não encontrado');
    }
    await _users.record(id).update(d, _passwordFields(newPassword));
  }

  @override
  Future<void> deleteUser(String id) async {
    final d = await _requireAdmin();
    final me = await _currentRecord(d);
    if (me?['id'] == id) {
      throw const AuthException(
        'Para excluir a própria conta, use Configurações.',
      );
    }
    await _checkNotLastAdmin(d, id);
    await _users.record(id).delete(d);
    await _deleteUserData(id);
  }

  /// Impede que o dispositivo fique sem administrador enquanto houver
  /// outros usuários.
  Future<void> _checkNotLastAdmin(Database d, String id) async {
    final real = await _realUsers(d);
    final admins = real.where((r) => r.value['isAdmin'] == true).toList();
    if (admins.length == 1 && admins.first.key == id && real.length > 1) {
      throw const AuthException(
        'Este é o único administrador. Torne outro usuário administrador antes.',
      );
    }
  }

  Future<Map<String, Object?>?> _currentRecord(Database d) async {
    final s = await _session.record('current').get(d);
    if (s == null) return null;
    return _users.record(s['userId'] as String).get(d);
  }

  Future<Database> _requireAdmin() async {
    final d = await db;
    final me = await _currentRecord(d);
    if (me == null || me['isAdmin'] != true) {
      throw const AuthException('Somente administradores gerenciam usuários');
    }
    return d;
  }

  Future<void> _startSession(String userId) async {
    await _session.record('current').put(await db, {
      'userId': userId,
      'token': base64UrlEncode(_randomBytes(32)),
      'expiresAt': DateTime.now()
          .add(const Duration(days: 30))
          .toIso8601String(),
    });
  }

  AppUser _toUser(Map<String, Object?> u) => AppUser(
    id: u['id'] as String,
    name: u['name'] as String,
    email: u['email'] as String,
    isDemo: (u['isDemo'] as bool?) ?? false,
    isAdmin: (u['isAdmin'] as bool?) ?? false,
    // Sem WhatsApp no modo local: o telefone nunca fica confirmado.
    phone: (u['phone'] as String?) ?? '',
  );

  static Uint8List _randomBytes(int n) {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
  }

  /// PBKDF2-HMAC-SHA256 (RFC 8018), 32 bytes de saída.
  static List<int> _pbkdf2(String password, List<int> salt, int iterations) {
    final hmac = Hmac(sha256, utf8.encode(password));
    final block = [...salt, 0, 0, 0, 1];
    var u = hmac.convert(block).bytes;
    final out = List<int>.from(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < out.length; j++) {
        out[j] ^= u[j];
      }
    }
    return out;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
