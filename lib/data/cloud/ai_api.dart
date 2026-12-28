import 'dart:convert';
import 'dart:typed_data';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/establishment.dart';
import 'api_client.dart';

/// Lançamento lido de um cupom, nota ou comprovante pela IA.
class AiReceipt {
  final TransactionType type;
  final Money amount;
  final String description;
  final DateTime date;
  final String? categoryId;
  final String? accountId;
  final String? cardId;
  final int installments;
  final String notes;

  /// Estabelecimento lido (nome e CNPJ) e, se já está no cadastro, o id e
  /// como foi achado ('cnpj', 'root' ou 'name').
  final String? merchantName;
  final String? merchantCnpj;
  final String? establishmentId;
  final String? matchedBy;

  /// Chave de acesso da NFC-e (44 dígitos) e itens do cupom.
  final String? receiptKey;
  final List<ReceiptLine> lines;

  /// O que foi entendido do áudio.
  final String? transcript;

  /// Lançamento já gravado com a mesma nota (chave de acesso).
  final Map<String, Object?>? duplicate;
  const AiReceipt({
    required this.type,
    required this.amount,
    required this.description,
    required this.date,
    this.categoryId,
    this.accountId,
    this.cardId,
    this.installments = 1,
    this.notes = '',
    this.merchantName,
    this.merchantCnpj,
    this.establishmentId,
    this.matchedBy,
    this.receiptKey,
    this.lines = const [],
    this.transcript,
    this.duplicate,
  });

  /// Rascunho do servidor mais o que vem junto na resposta.
  factory AiReceipt.fromResponse(Map<String, Object?> r) {
    final d = Map<String, Object?>.from(r['draft'] as Map);
    final m = d['merchant'] is Map
        ? Map<String, Object?>.from(d['merchant'] as Map)
        : const <String, Object?>{};
    return AiReceipt(
      type: d['type'] == 'income'
          ? TransactionType.income
          : TransactionType.expense,
      amount: Money((d['amount'] as num).toInt()),
      description: (d['description'] as String?) ?? '',
      date: _date(d['date']),
      categoryId: d['categoryId'] as String?,
      accountId: d['accountId'] as String?,
      cardId: d['cardId'] as String?,
      installments: (d['installments'] as num?)?.toInt() ?? 1,
      notes: (d['notes'] as String?) ?? '',
      merchantName: m['name'] as String?,
      merchantCnpj: m['cnpj'] as String?,
      establishmentId: m['establishmentId'] as String?,
      matchedBy: m['matchedBy'] as String?,
      receiptKey: d['receiptKey'] as String?,
      lines: [
        for (final l in (d['lineItems'] as List?) ?? const [])
          if (l is Map) ReceiptLine.fromJson(Map<String, Object?>.from(l)),
      ],
      transcript: r['transcript'] as String?,
      duplicate: r['duplicate'] is Map
          ? Map<String, Object?>.from(r['duplicate'] as Map)
          : null,
    );
  }

  bool get hasMerchant =>
      (merchantName?.trim().isNotEmpty ?? false) || merchantCnpj != null;

  factory AiReceipt.fromJson(Map<String, Object?> j) => AiReceipt(
    type: j['type'] == 'income'
        ? TransactionType.income
        : TransactionType.expense,
    amount: Money((j['amount'] as num).toInt()),
    description: (j['description'] as String?) ?? '',
    date: _date(j['date']),
    categoryId: j['categoryId'] as String?,
    accountId: j['accountId'] as String?,
    cardId: j['cardId'] as String?,
    installments: (j['installments'] as num?)?.toInt() ?? 1,
    notes: (j['notes'] as String?) ?? '',
  );
}

DateTime _date(Object? v) {
  try {
    return Dates.fromIso(v as String);
  } catch (_) {
    return Dates.dateOnly(DateTime.now());
  }
}

/// Uma fala da conversa com o assistente.
class AiTurn {
  final bool fromUser;
  final String text;
  const AiTurn(this.fromUser, this.text);
  Map<String, Object?> toJson() => {
    'role': fromUser ? 'user' : 'assistant',
    'text': text,
  };
}

/// Situação da resposta do Ivo.
enum IvoStatus {
  responde('responde'),
  naoSei('nao_sei'),
  foraDoAssunto('fora_do_assunto');

  final String code;
  const IvoStatus(this.code);
}

/// Resposta do Ivo, já conferida pelo servidor.
class IvoAnswer {
  final String text;
  final IvoStatus status;

  /// Seções do manual em que a resposta se baseou: (título, âncora).
  final List<(String, String)> sources;

  /// Passo a passo do catálogo que mostra na tela, se houver.
  final String? topicId;

  /// Sem passo a passo pronto: tela do app onde começa e os botões dela, na
  /// ordem, para mostrar na tela.
  final String? screenId;
  final List<String> buttons;
  const IvoAnswer(
    this.text, {
    this.status = IvoStatus.responde,
    this.sources = const [],
    this.topicId,
    this.screenId,
    this.buttons = const [],
  });

  factory IvoAnswer.fromJson(Map<String, Object?> j) => IvoAnswer(
    // A conversa mostra texto puro: tira o negrito do Markdown.
    ((j['answer'] as String?) ?? '').replaceAll('**', '').trim(),
    status: IvoStatus.values.firstWhere(
      (s) => s.code == j['status'],
      orElse: () => IvoStatus.responde,
    ),
    sources: [
      for (final s in (j['sources'] as List?) ?? const [])
        if (s is Map) ('${s['title']}', '${s['anchor']}'),
    ],
    topicId: j['topic'] as String?,
    screenId: j['screen'] as String?,
    buttons: [for (final b in (j['buttons'] as List?) ?? const []) '$b'],
  );
}

/// Dúvida que o Ivo não sabia e o administrador respondeu.
class IvoDoubt {
  final String id;
  final String question;
  final String answer;
  const IvoDoubt(this.id, this.question, this.answer);
}

/// IA do servidor: leitura de comprovantes e assistente financeiro.
abstract class AiService {
  Future<AiReceipt> readReceipt({
    Uint8List? bytes,
    String? mimeType,
    String? text,
    Uint8List? audio,
    String? audioType,
  });

  /// O servidor transcreve áudio (precisa da chave da OpenAI).
  Future<bool> audioEnabled();

  /// Guarda a foto/PDF do comprovante (id escolhido pelo app).
  Future<void> saveReceiptFile(String id, Uint8List bytes, String mimeType);

  /// Foto/PDF do comprovante: (bytes, tipo).
  Future<(Uint8List, String)> receiptFile(String id);

  /// Pergunta ao Ivo. [topics] são os passos a passo do app (id e título)
  /// que ele pode indicar; [screens], as telas (id e caminho no menu).
  Future<IvoAnswer> ask(
    String question,
    String snapshot,
    List<AiTurn> history, {
    Map<String, String> topics = const {},
    Map<String, String> screens = const {},
  });

  /// Dúvidas respondidas que a pessoa ainda não viu.
  Future<List<IvoDoubt>> answeredDoubts();
  Future<void> markDoubtsSeen(List<String> ids);

  /// Lê um contrato/extrato de empréstimo e devolve os campos encontrados
  /// (formato JSON do DebtContract, mais `fields` com o que foi lido).
  Future<Map<String, Object?>> readContract({
    Uint8List? bytes,
    String? mimeType,
    String? text,
  });
}

class HttpAiService implements AiService {
  final ApiClient api;
  HttpAiService(this.api);

  static const _slow = Duration(seconds: 90);

  @override
  Future<AiReceipt> readReceipt({
    Uint8List? bytes,
    String? mimeType,
    String? text,
    Uint8List? audio,
    String? audioType,
  }) async {
    final r = await api.post('ai/receipt', {
      if (bytes != null) 'media': base64Encode(bytes),
      if (bytes != null) 'mimeType': mimeType,
      if (audio != null) 'audio': base64Encode(audio),
      if (audio != null) 'audioType': audioType,
      if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
    }, _slow);
    return AiReceipt.fromResponse(Map<String, Object?>.from(r));
  }

  bool? _audio;

  @override
  Future<bool> audioEnabled() async {
    if (_audio != null) return _audio!;
    try {
      final r = await api.get('ai/status');
      // Só guarda o "sim": se o servidor ainda não tinha áudio (antes do
      // deploy), pergunta de novo na próxima vez que a tela abrir.
      final ok = r['audio'] == true;
      if (ok) _audio = true;
      return ok;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> saveReceiptFile(
    String id,
    Uint8List bytes,
    String mimeType,
  ) async {
    await api.put('receipt-files/$id', {
      'media': base64Encode(bytes),
      'mimeType': mimeType,
    }, _slow);
  }

  @override
  Future<(Uint8List, String)> receiptFile(String id) async {
    final r = await api.get('receipt-files/$id');
    return (
      base64Decode(r['media'] as String),
      (r['mimeType'] as String?) ?? 'image/jpeg',
    );
  }

  @override
  Future<Map<String, Object?>> readContract({
    Uint8List? bytes,
    String? mimeType,
    String? text,
  }) async {
    final r = await api.post('ai/contract', {
      if (bytes != null) 'media': base64Encode(bytes),
      if (bytes != null) 'mimeType': mimeType,
      if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
    }, _slow);
    return Map<String, Object?>.from(r['contract'] as Map);
  }

  @override
  Future<IvoAnswer> ask(
    String question,
    String snapshot,
    List<AiTurn> history, {
    Map<String, String> topics = const {},
    Map<String, String> screens = const {},
  }) async {
    final r = await api.post('ai/ask', {
      'question': question,
      'snapshot': snapshot,
      'history': [for (final t in history) t.toJson()],
      'topics': [
        for (final t in topics.entries) {'id': t.key, 'title': t.value},
      ],
      'screens': [
        for (final s in screens.entries) {'id': s.key, 'title': s.value},
      ],
    }, _slow);
    return IvoAnswer.fromJson(Map<String, Object?>.from(r));
  }

  @override
  Future<List<IvoDoubt>> answeredDoubts() async {
    final r = await api.get('ai/doubts');
    return [
      for (final d in (r['doubts'] as List?) ?? const [])
        IvoDoubt('${d['id']}', '${d['question']}', '${d['answer']}'),
    ];
  }

  @override
  Future<void> markDoubtsSeen(List<String> ids) =>
      api.post('ai/doubts/seen', {'ids': ids});
}
