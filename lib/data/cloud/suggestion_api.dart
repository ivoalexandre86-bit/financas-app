import 'api_client.dart';

/// Tipo opcional da sugestão.
enum SuggestionKind {
  melhoria('Melhoria'),
  problema('Problema'),
  duvida('Dúvida');

  final String label;
  const SuggestionKind(this.label);

  static SuggestionKind? fromName(Object? v) {
    for (final k in values) {
      if (k.name == v) return k;
    }
    return null;
  }
}

/// Situação da sugestão, definida pelo administrador.
enum SuggestionStatus {
  nova('nova', 'Nova'),
  emAnalise('em_analise', 'Em análise'),
  feita('feita', 'Feita'),
  recusada('recusada', 'Recusada');

  /// Valor gravado no servidor.
  final String code;
  final String label;
  const SuggestionStatus(this.code, this.label);

  static SuggestionStatus fromCode(Object? v) {
    for (final s in values) {
      if (s.code == v) return s;
    }
    return SuggestionStatus.nova;
  }
}

/// Mensagem do usuário ao administrador (melhoria, problema ou dúvida).
class Suggestion {
  final String id;
  final SuggestionKind? kind;
  final String message;
  final SuggestionStatus status;
  final String? reply;
  final DateTime? repliedAt;
  final DateTime? createdAt;

  /// Dúvida que o assistente Ivo não soube responder.
  final bool fromIvo;

  /// Quantas vezes a mesma pergunta foi registrada (administrador).
  final int asks;

  /// O Ivo aprendeu esta resposta, para a pergunta [teachQuestion].
  final bool teach;
  final String? teachQuestion;

  /// Quem enviou (só na lista do administrador).
  final String? userName;
  final String? userEmail;

  const Suggestion({
    required this.id,
    required this.message,
    this.kind,
    this.status = SuggestionStatus.nova,
    this.reply,
    this.repliedAt,
    this.createdAt,
    this.fromIvo = false,
    this.asks = 1,
    this.teach = false,
    this.teachQuestion,
    this.userName,
    this.userEmail,
  });

  bool get hasReply => (reply ?? '').trim().isNotEmpty;

  factory Suggestion.fromJson(Map<String, Object?> j) {
    final user = j['user'];
    final u = user is Map ? user.cast<String, Object?>() : null;
    return Suggestion(
      id: j['id'] as String,
      kind: SuggestionKind.fromName(j['kind']),
      message: (j['message'] as String?) ?? '',
      status: SuggestionStatus.fromCode(j['status']),
      reply: j['reply'] as String?,
      repliedAt: DateTime.tryParse('${j['repliedAt']}')?.toLocal(),
      createdAt: DateTime.tryParse('${j['createdAt']}')?.toLocal(),
      fromIvo: j['origin'] == 'ivo',
      asks: (j['asks'] as num?)?.toInt() ?? 1,
      teach: j['teach'] == true,
      teachQuestion: j['teachQuestion'] as String?,
      userName: u?['name'] as String?,
      userEmail: u?['email'] as String?,
    );
  }
}

/// Sugestões de melhoria no servidor: as do próprio usuário e, para
/// administradores, todas.
abstract class SuggestionApi {
  Future<List<Suggestion>> mine();
  Future<Suggestion> send(String message, {SuggestionKind? kind});

  /// Todas (administradores); [status] filtra pela situação.
  Future<List<Suggestion>> all({SuggestionStatus? status});

  /// Muda a situação e/ou a resposta (administradores). Resposta vazia apaga.
  /// [teach] ensina a resposta ao Ivo, para a pergunta [teachQuestion].
  Future<Suggestion> update(
    String id, {
    SuggestionStatus? status,
    String? reply,
    bool? teach,
    String? teachQuestion,
  });
}

class HttpSuggestionApi implements SuggestionApi {
  final ApiClient api;
  HttpSuggestionApi(this.api);

  List<Suggestion> _list(Map<String, Object?> r) => [
    for (final s in (r['suggestions'] as List? ?? const []))
      Suggestion.fromJson((s as Map).cast<String, Object?>()),
  ];

  Suggestion _one(Map<String, Object?> r) =>
      Suggestion.fromJson((r['suggestion'] as Map).cast<String, Object?>());

  @override
  Future<List<Suggestion>> mine() async => _list(await api.get('suggestions'));

  @override
  Future<Suggestion> send(String message, {SuggestionKind? kind}) async => _one(
    await api.post('suggestions', {
      'message': message,
      if (kind != null) 'kind': kind.name,
    }),
  );

  @override
  Future<List<Suggestion>> all({SuggestionStatus? status}) async => _list(
    await api.get(
      status == null
          ? 'admin/suggestions'
          : 'admin/suggestions?status=${status.code}',
    ),
  );

  @override
  Future<Suggestion> update(
    String id, {
    SuggestionStatus? status,
    String? reply,
    bool? teach,
    String? teachQuestion,
  }) async => _one(
    await api.patch('admin/suggestions/${Uri.encodeComponent(id)}', {
      if (status != null) 'status': status.code,
      'reply': ?reply,
      'teach': ?teach,
      'teachQuestion': ?teachQuestion,
    }),
  );
}
