import '../../domain/models/entities.dart';
import 'api_client.dart';

/// Categorias que o administrador deixa disponíveis para todos os usuários.
abstract class GlobalCategoryApi {
  /// Cria ou altera a categoria de todos.
  Future<void> publish(FinCategory c);

  /// Deixa de ser de todos: continua com o administrador e com quem já usa.
  Future<void> unpublish(String id);
}

class HttpGlobalCategoryApi implements GlobalCategoryApi {
  final ApiClient api;
  HttpGlobalCategoryApi(this.api);

  @override
  Future<void> publish(FinCategory c) =>
      api.put('admin/categories/${c.id}', {'data': c.toJson()});

  @override
  Future<void> unpublish(String id) => api.delete('admin/categories/$id');
}
