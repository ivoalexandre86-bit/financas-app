import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/auth_service.dart';
import '../data/cloud/api_client.dart';
import '../data/cloud/cloud_auth_service.dart';

/// Estado de autenticação do app.
class AuthController extends ChangeNotifier {
  final AuthService service;
  AuthController(this.service);

  AppUser? user;

  /// Primeiro acesso no dispositivo: o cadastro aberto cria o administrador.
  bool canRegister = false;
  bool initializing = true;
  bool busy = false;

  /// Entrou agora com a senha (não é uma sessão restaurada): o app não pede
  /// o PIN de bloqueio.
  bool freshLogin = false;
  String? error;

  Future<void> init() async {
    try {
      user = await service.restoreSession();
      // Só consulta o servidor quando vai mostrar o login.
      if (user == null) canRegister = await service.canRegister();
      // Renovações e compras feitas em outro aparelho.
      if (user?.access != null) unawaited(_refreshQuietly());
      // Entrou/saiu de uma conta compartilhada em outro aparelho, ou o
      // dono a removeu: troca os dados em uso.
      if (user != null && !user!.isDemo) unawaited(reloadUser());
    } catch (e) {
      error = 'Não foi possível restaurar a sessão';
    }
    initializing = false;
    notifyListeners();
  }

  Future<bool> _run(Future<AppUser> Function() op) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      user = await op();
      canRegister = false;
      freshLogin = true;
      return true;
    } on AuthException catch (e) {
      error = e.message;
      return false;
    } on OfflineException catch (e) {
      error = e.toString();
      return false;
    } catch (e) {
      error = 'Erro inesperado: $e';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> login(String email, String password) =>
      _run(() => service.login(email, password));

  Future<bool> register(
    String name,
    String email,
    String password, {
    String phone = '',
  }) => _run(() => service.register(name, email, password, phone: phone));

  /// Senha nova com o código do e-mail; se der certo, já entra na conta.
  /// Só na nuvem ([CloudAuthService]).
  Future<bool> recoverPassword(String email, String code, String password) =>
      _run(
        () => (service as CloudAuthService).recoverPassword(
          email,
          code,
          password,
        ),
      );

  /// Esquece o último erro (ao trocar de tela).
  void clearError() {
    if (error == null) return;
    error = null;
    notifyListeners();
  }

  Future<bool> enterDemo() => _run(service.demoUser);

  bool get isAdmin => user?.isAdmin ?? false;

  /// Plano em vigor. Contas locais e a demonstração não têm assinatura e
  /// usam tudo.
  String get plan => user?.access?.currentPlan ?? 'premium';
  bool get isGratis => plan == 'gratis';
  bool get isPremium => plan == 'premium';

  /// Relê a conta no servidor (conta em uso, convites). Sem internet,
  /// mantém a situação atual.
  Future<void> reloadUser() async {
    final s = service;
    if (s is! CloudAuthService || user == null || user!.isDemo) return;
    try {
      final u = await s.reloadMe();
      if (u == null || user == null || u.id != user!.id) return;
      user = u;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _refreshQuietly() async {
    try {
      await refreshSubscription();
    } catch (_) {
      // Sem internet: vale a situação guardada.
    }
  }

  /// Confere a assinatura no servidor (após compra/restauração).
  Future<void> refreshSubscription() async {
    final u = await service.refreshSubscription();
    if (u != null) {
      user = u;
      notifyListeners();
    }
  }

  /// O servidor recusou a sessão (expirada ou conta removida).
  Future<void> sessionExpired() async {
    if (user == null || user!.isDemo) return;
    await service.logout();
    user = null;
    error = 'Sua sessão expirou. Entre novamente.';
    canRegister = await service.canRegister();
    notifyListeners();
  }

  Future<void> logout() async {
    await service.logout();
    user = null;
    error = null;
    canRegister = await service.canRegister();
    notifyListeners();
  }

  /// Lança [AuthException] se a conta não puder ser excluída (por exemplo,
  /// único administrador com outros usuários cadastrados).
  Future<void> deleteAccount() async {
    final u = user;
    if (u == null) return;
    await service.deleteAccount(u.id);
    user = null;
    canRegister = await service.canRegister();
    notifyListeners();
  }

  Future<void> changePassword(String current, String newPassword) =>
      service.changePassword(current, newPassword);

  /// Telefone de contato da própria pessoa.
  Future<void> updateMyPhone(String phone) async {
    final u = await service.updateMyPhone(phone);
    if (user != null && u.id == user!.id) {
      // Mantém conta/assinatura já carregadas (a resposta local não traz).
      user = AppUser(
        id: user!.id,
        name: user!.name,
        email: user!.email,
        isDemo: user!.isDemo,
        isAdmin: user!.isAdmin,
        access: user!.access,
        accountId: user!.accountId,
        accountOwnerName: user!.accountOwnerName,
        pendingInvites: user!.pendingInvites,
        phone: u.phone,
        phoneVerified: u.phoneVerified,
        adminScreens: user!.adminScreens,
      );
      notifyListeners();
    }
  }

  // Gestão de usuários (somente administradores).

  Future<List<AppUser>> listUsers() => service.listUsers();

  Future<AppUser> createUser(
    String name,
    String email,
    String password, {
    bool isAdmin = false,
    String phone = '',
  }) =>
      service.createUser(name, email, password, isAdmin: isAdmin, phone: phone);

  Future<AppUser> updateUser(
    String id, {
    required String name,
    required String email,
    required bool isAdmin,
    String? phone,
  }) async {
    final u = await service.updateUser(
      id,
      name: name,
      email: email,
      isAdmin: isAdmin,
      phone: phone,
    );
    if (u.id == user?.id) {
      user = u;
      notifyListeners();
    }
    return u;
  }

  Future<void> resetPassword(String id, String newPassword) =>
      service.resetPassword(id, newPassword);

  Future<void> deleteUser(String id) => service.deleteUser(id);
}
