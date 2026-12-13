import 'api_client.dart';

/// Suporte do administrador: consulta, só leitura, dos dados de um usuário
/// e dos lançamentos que parecem duplicados. Cada consulta fica registrada
/// no servidor.
abstract class SupportApi {
  Future<Map<String, Object?>> overview(String userId);
  Future<Map<String, Object?>> duplicates(String userId);
}

class HttpSupportApi implements SupportApi {
  final ApiClient api;
  HttpSupportApi(this.api);

  @override
  Future<Map<String, Object?>> overview(String userId) =>
      api.get('admin/users/${Uri.encodeComponent(userId)}/overview');

  @override
  Future<Map<String, Object?>> duplicates(String userId) =>
      api.get('admin/users/${Uri.encodeComponent(userId)}/duplicates');
}
