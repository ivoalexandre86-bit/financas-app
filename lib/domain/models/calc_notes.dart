/// Anotação da calculadora (planejamentos, contas rápidas), salva nas
/// preferências do usuário ([AppSettings.calculatorNotes]).
class CalcNote {
  final String id;
  final String title;
  final String text;
  final DateTime updatedAt;
  const CalcNote({
    required this.id,
    required this.title,
    required this.text,
    required this.updatedAt,
  });

  /// Título para listas: o título ou a primeira linha do texto.
  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    final first = text.trim().split('\n').first.trim();
    return first.isEmpty ? 'Anotação sem título' : first;
  }

  CalcNote copyWith({String? title, String? text, DateTime? updatedAt}) =>
      CalcNote(
        id: id,
        title: title ?? this.title,
        text: text ?? this.text,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'text': text,
    'updatedAt': updatedAt.toIso8601String(),
  };

  static CalcNote? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return CalcNote(
      id: j['id'] as String,
      title: (j['title'] as String?) ?? '',
      text: (j['text'] as String?) ?? '',
      updatedAt:
          DateTime.tryParse((j['updatedAt'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  static List<CalcNote> listFrom(List<Object?>? raw) => [
    for (final j in raw ?? const []) ?fromJson(j),
  ];
}

/// Conta feita na calculadora ("200 + 10%" = "220").
class CalcHistoryEntry {
  final String expr;
  final String result;
  final DateTime at;
  const CalcHistoryEntry(this.expr, this.result, this.at);

  /// Quantas contas o histórico guarda.
  static const max = 50;

  Map<String, Object?> toJson() => {
    'expr': expr,
    'result': result,
    'at': at.toIso8601String(),
  };

  static CalcHistoryEntry? fromJson(Object? j) {
    if (j is! Map || j['expr'] is! String || j['result'] is! String) {
      return null;
    }
    return CalcHistoryEntry(
      j['expr'] as String,
      j['result'] as String,
      DateTime.tryParse((j['at'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  static List<CalcHistoryEntry> listFrom(List<Object?>? raw) => [
    for (final j in raw ?? const []) ?fromJson(j),
  ];
}
