import 'package:flutter/services.dart';

/// Telefone de contato no formato brasileiro.
///
/// Guardado só com dígitos e DDI (ex.: `5547999991234`), igual ao servidor
/// (backend/api/phone.js). Sem "+" e com DDD + número, vale o Brasil.
class BrPhone {
  BrPhone._();

  /// Dígitos com DDI, ou `null` se não for um número válido.
  static String? normalize(String raw) {
    final s = raw.trim();
    var d = s.replaceAll(RegExp(r'\D'), '');
    final intl = s.startsWith('+') || d.startsWith('00');
    if (d.startsWith('00')) d = d.substring(2);
    if (!intl && (d.length == 10 || d.length == 11)) d = '55$d';
    if (d.startsWith('55') && d.length != 12 && d.length != 13) return null;
    return d.length >= 11 && d.length <= 15 ? d : null;
  }

  /// "+55 (47) 99999-1234"; outros países: "+1 4155550100".
  static String format(String digits) {
    final m = RegExp(r'^55(\d{2})(\d{4,5})(\d{4})$').firstMatch(digits);
    if (m != null) return '+55 (${m[1]}) ${m[2]}-${m[3]}';
    return digits.isEmpty ? '' : '+$digits';
  }

  /// Texto para o campo de edição: "(47) 99999-1234" no Brasil.
  static String editText(String digits) {
    final m = RegExp(r'^55(\d{2})(\d{4,5})(\d{4})$').firstMatch(digits);
    if (m != null) return '(${m[1]}) ${m[2]}-${m[3]}';
    return digits.isEmpty ? '' : '+$digits';
  }

  /// Validador do campo. [required]: cadastros novos.
  static String? validate(String? v, {bool required = true}) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return required ? 'Informe o telefone de contato' : null;
    return normalize(s) == null
        ? 'Use DDD + número, ex.: (47) 99999-1234'
        : null;
  }
}

/// Máscara enquanto digita: "(47) 99999-1234". Começando com "+" (outro
/// país), deixa como está.
class BrPhoneInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (text.trimLeft().startsWith('+')) return newValue;
    var d = text.replaceAll(RegExp(r'\D'), '');
    // Colou com DDI 55: tira (o campo é do Brasil).
    if (d.length > 11 && d.startsWith('55')) d = d.substring(2);
    if (d.length > 11) d = d.substring(0, 11);
    final out = _mask(d);
    // Apagando um separador: deixa apagar sem a máscara voltar.
    if (newValue.text.length < oldValue.text.length && out == oldValue.text) {
      return newValue;
    }
    return TextEditingValue(
      text: out,
      selection: TextSelection.collapsed(offset: out.length),
    );
  }

  static String _mask(String d) {
    if (d.isEmpty) return '';
    if (d.length <= 2) return '($d';
    final ddd = d.substring(0, 2);
    final rest = d.substring(2);
    if (rest.length <= 4) return '($ddd) $rest';
    // Celular (9 dígitos) ou fixo (8).
    final split = rest.length == 9 ? 5 : 4;
    if (rest.length <= split) return '($ddd) $rest';
    return '($ddd) ${rest.substring(0, split)}-${rest.substring(split)}';
  }
}
