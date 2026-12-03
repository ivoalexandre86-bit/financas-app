/// Cadastro de estabelecimentos: cada loja lida de uma nota fiscal, cupom,
/// áudio ou do WhatsApp fica ligada a uma categoria, e as próximas compras
/// nela já entram classificadas. Mesmo formato e regras do servidor
/// (backend/api/whatsapp/establishments.js).
class Establishment {
  final String id;

  /// Nome usado nos lançamentos (o usuário pode trocar).
  final String name;

  /// CNPJ, só dígitos (nulo = sem CNPJ, ex.: lido de um áudio).
  final String? cnpj;

  /// Outros nomes que aparecem nas notas ("BOA VISTA SUPERMERCADOS LTDA").
  final List<String> aliases;
  final String? categoryId;

  /// Outras filiais da mesma empresa (raiz do CNPJ) usam este cadastro.
  final bool useCnpjRoot;
  final String notes;

  /// Onde foi aprendido: 'app', 'whatsapp' ou 'manual'.
  final String source;
  final DateTime createdAt;
  final DateTime updatedAt;

  Establishment({
    required this.id,
    required this.name,
    this.cnpj,
    this.aliases = const [],
    this.categoryId,
    this.useCnpjRoot = true,
    this.notes = '',
    this.source = 'app',
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  static const _unset = Object();

  Establishment copyWith({
    String? name,
    Object? cnpj = _unset,
    List<String>? aliases,
    Object? categoryId = _unset,
    bool? useCnpjRoot,
    String? notes,
  }) => Establishment(
    id: id,
    name: name ?? this.name,
    cnpj: identical(cnpj, _unset) ? this.cnpj : cnpj as String?,
    aliases: aliases ?? this.aliases,
    categoryId: identical(categoryId, _unset)
        ? this.categoryId
        : categoryId as String?,
    useCnpjRoot: useCnpjRoot ?? this.useCnpjRoot,
    notes: notes ?? this.notes,
    source: source,
    createdAt: createdAt,
    updatedAt: DateTime.now(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'cnpj': cnpj,
    'aliases': aliases,
    'categoryId': categoryId,
    'useCnpjRoot': useCnpjRoot,
    'notes': notes,
    'source': source,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory Establishment.fromJson(Map<String, Object?> j) => Establishment(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? '',
    cnpj: Cnpj.valid(j['cnpj'] as String?),
    aliases: [
      for (final a in (j['aliases'] as List?) ?? const [])
        if (a is String && a.trim().isNotEmpty) a,
    ],
    categoryId: j['categoryId'] as String?,
    useCnpjRoot: j['useCnpjRoot'] != false,
    notes: (j['notes'] as String?) ?? '',
    source: (j['source'] as String?) ?? 'app',
    createdAt: DateTime.tryParse('${j['createdAt']}') ?? DateTime.now(),
    updatedAt: DateTime.tryParse('${j['updatedAt']}') ?? DateTime.now(),
  );

  /// Nome comparável: sem acento, minúsculo, sem pontuação e sem sufixos
  /// de razão social (LTDA, ME, S.A.…).
  static String normalizeName(String? s) {
    const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
    const to = 'aaaaaeeeeiiiiooooouuuucn';
    final b = StringBuffer();
    for (final ch in (s ?? '').toLowerCase().split('')) {
      final i = from.indexOf(ch);
      b.write(i < 0 ? ch : to[i]);
    }
    return b
        .toString()
        .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
        .replaceAll(
          RegExp(r'\b(ltda|me|epp|eireli|s ?a|sa|cia|comercio|com)\b'),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Estabelecimento de [list] para o CNPJ e/ou nome lidos: CNPJ igual;
  /// depois outra filial da mesma empresa; depois o nome ou um apelido.
  static EstablishmentMatch? match(
    Iterable<Establishment> list, {
    String? cnpj,
    String? name,
  }) {
    final c = Cnpj.valid(cnpj);
    if (c != null) {
      for (final e in list) {
        if (e.cnpj == c) return EstablishmentMatch(e, MatchBy.cnpj);
      }
      for (final e in list) {
        if (e.cnpj != null &&
            e.useCnpjRoot &&
            e.cnpj!.substring(0, 8) == c.substring(0, 8)) {
          return EstablishmentMatch(e, MatchBy.root);
        }
      }
    }
    final n = normalizeName(name);
    if (n.length >= 3) {
      for (final e in list) {
        if (normalizeName(e.name) == n ||
            e.aliases.any((a) => normalizeName(a) == n)) {
          return EstablishmentMatch(e, MatchBy.name);
        }
      }
    }
    return null;
  }

  /// "SUPERMERCADO BOA VISTA" → "Supermercado Boa Vista".
  static String titleCase(String s) {
    final t = s.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty || t != t.toUpperCase()) return t;
    return t
        .toLowerCase()
        .split(' ')
        .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
        .join(' ');
  }
}

enum MatchBy {
  cnpj('pelo CNPJ'),
  root('pela empresa (outra filial)'),
  name('pelo nome');

  final String label;
  const MatchBy(this.label);
}

class EstablishmentMatch {
  final Establishment establishment;
  final MatchBy by;
  const EstablishmentMatch(this.establishment, this.by);
}

/// Item de um cupom ou nota (valor em centavos).
class ReceiptLine {
  final String description;
  final double quantity;
  final int total;
  const ReceiptLine(this.description, this.quantity, this.total);

  factory ReceiptLine.fromJson(Map<String, Object?> j) => ReceiptLine(
    (j['description'] as String?) ?? '',
    (j['quantity'] as num?)?.toDouble() ?? 1,
    (j['total'] as num?)?.toInt() ?? 0,
  );
}

/// CNPJ e chave de acesso da NFC-e / CF-e SAT.
abstract final class Cnpj {
  static String digits(String? s) => (s ?? '').replaceAll(RegExp(r'\D'), '');

  /// Só dígitos se os verificadores conferem; senão nulo.
  static String? valid(String? raw) {
    final d = digits(raw);
    if (d.length != 14 || RegExp(r'^(\d)\1+$').hasMatch(d)) return null;
    int dv(String base) {
      var sum = 0;
      var w = base.length - 7;
      for (final ch in base.split('')) {
        sum += int.parse(ch) * w;
        w = w == 2 ? 9 : w - 1;
      }
      final r = sum % 11;
      return r < 2 ? 0 : 11 - r;
    }

    final d1 = dv(d.substring(0, 12));
    final d2 = dv('${d.substring(0, 12)}$d1');
    return d.endsWith('$d1$d2') ? d : null;
  }

  /// "11.222.333/0001-81".
  static String format(String? raw) {
    final s = digits(raw);
    if (s.length != 14) return s;
    return '${s.substring(0, 2)}.${s.substring(2, 5)}.${s.substring(5, 8)}/'
        '${s.substring(8, 12)}-${s.substring(12)}';
  }

  /// Chave de acesso de 44 dígitos com o verificador certo.
  static bool validKey(String? raw) {
    final d = digits(raw);
    if (d.length != 44) return false;
    var sum = 0;
    var w = 2;
    for (var i = 42; i >= 0; i--) {
      sum += int.parse(d[i]) * w;
      w = w == 9 ? 2 : w + 1;
    }
    final r = sum % 11;
    return (r < 2 ? 0 : 11 - r) == int.parse(d[43]);
  }

  /// CNPJ do emitente que vem dentro da chave de acesso.
  static String? fromKey(String? key) =>
      validKey(key) ? valid(digits(key).substring(6, 20)) : null;
}
