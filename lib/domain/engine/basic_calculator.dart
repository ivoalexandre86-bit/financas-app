import 'package:intl/intl.dart';

// Calculadora comum (fora dos valores em centavos): contas com + − × ÷,
// parênteses e %, números no formato brasileiro ("1.234,56").

/// Resultado de [expr], ou `null` quando a conta está incompleta/inválida.
///
/// O % segue as calculadoras de mesa: "200 + 10%" = 220, "200 - 10%" = 180,
/// "200 × 10%" = 20 e "10%" sozinho = 0,1.
double? evalCalc(String expr) {
  final s = expr
      .replaceAll('R\$', '')
      .replaceAll(RegExp(r'\s'), '')
      .replaceAll('−', '-');
  if (s.isEmpty) return null;
  final v = _CalcParser(s).parse();
  if (v == null || !v.isFinite) return null;
  return v == 0 ? 0 : v; // sem "-0"
}

final _fmt = NumberFormat('#,##0.##########', 'pt_BR');

/// "1.234,5" — até 10 casas decimais, sem zeros sobrando.
String formatCalc(double v) {
  if (!v.isFinite) return '—';
  if (v.abs() >= 1e15) return v.toStringAsExponential(6).replaceAll('.', ',');
  // Arredonda o ruído de ponto flutuante (0,1 + 0,2 = 0,3).
  final r = double.parse(v.toStringAsPrecision(15));
  return _fmt.format(r == 0 ? 0 : r);
}

/// Número no fim de uma linha de anotação ("Aluguel 1.500,00" → 1500).
/// Uma linha com "= valor" usa o que vem depois do último "=".
final _trailingNumber = RegExp(r'(?:^|[\s:=R$])(-?\d[\d.,]*)\s*$');

/// Soma dos valores no fim de cada linha de [text] — para planejar contas
/// numa anotação. [count] = quantas linhas tinham valor.
({double total, int count}) sumNoteLines(String text) {
  var total = 0.0;
  var count = 0;
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    final m = _trailingNumber.firstMatch(line);
    if (m == null) continue;
    final v = _CalcParser.number(m.group(1)!.replaceFirst('-', ''));
    if (v == null) continue;
    total += m.group(1)!.startsWith('-') ? -v : v;
    count++;
  }
  return (total: total, count: count);
}

class _CalcParser {
  final String src;
  int pos = 0;
  _CalcParser(this.src);

  double? parse() {
    final v = _expr();
    if (v == null || pos != src.length) return null;
    return v.value;
  }

  String? get _peek => pos < src.length ? src[pos] : null;

  _Val? _expr() {
    var v = _term();
    while (v != null && (_peek == '+' || _peek == '-')) {
      final op = src[pos++];
      final r = _term();
      if (r == null) return null;
      // "a + b%" soma b% de a.
      final rv = r.percent ? v.value * r.value : r.value;
      v = _Val(op == '+' ? v.value + rv : v.value - rv);
    }
    return v;
  }

  _Val? _term() {
    var v = _factor();
    while (v != null && const ['*', 'x', 'X', '×', '/', '÷'].contains(_peek)) {
      final op = src[pos++];
      final r = _factor();
      if (r == null) return null;
      if (op == '/' || op == '÷') {
        if (r.value == 0) return null;
        v = _Val(v.value / r.value);
      } else {
        v = _Val(v.value * r.value);
      }
    }
    return v;
  }

  _Val? _factor() {
    final c = _peek;
    if (c == null) return null;
    if (c == '-' || c == '+') {
      pos++;
      final v = _factor();
      if (v == null) return null;
      return c == '-' ? _Val(-v.value, percent: v.percent) : v;
    }
    double? v;
    if (c == '(') {
      pos++;
      final inner = _expr();
      if (inner == null || _peek != ')') return null;
      pos++;
      v = inner.value;
    } else {
      final m = RegExp(r'[\d.,]+').matchAsPrefix(src, pos);
      if (m == null) return null;
      pos = m.end;
      v = number(m.group(0)!);
      if (v == null) return null;
    }
    if (_peek == '%') {
      pos++;
      return _Val(v / 100, percent: true);
    }
    return _Val(v);
  }

  /// "1.234,56", "1234.5", "1.000" (milhar) → double.
  static double? number(String s) {
    var n = s;
    if (n.contains(',')) {
      n = n.replaceAll('.', '').replaceAll(',', '.');
    } else if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(n)) {
      n = n.replaceAll('.', '');
    }
    // Aceita ",3" (0,3) e "3," (3), como numa calculadora.
    if (!RegExp(r'^(\d+(\.\d*)?|\.\d+)$').hasMatch(n)) return null;
    return double.tryParse(n);
  }
}

class _Val {
  final double value;

  /// O número veio com % ("10%"): numa soma/subtração vale sobre o valor à
  /// esquerda.
  final bool percent;
  const _Val(this.value, {this.percent = false});
}
