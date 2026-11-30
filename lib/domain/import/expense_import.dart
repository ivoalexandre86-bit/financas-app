import '../../core/dates.dart';
import '../../core/ids.dart';
import '../../core/money.dart';
import '../engine/billing_cycle.dart';
import '../engine/financial_engine.dart';
import '../engine/installments.dart';
import '../models/entities.dart';
import '../models/other_entry.dart';
import '../models/planning.dart';
import '../models/shared.dart';

/// Importação de despesas em massa a partir de uma planilha.
///
/// O fluxo é dividido em três etapas, todas puras (sem I/O), para que
/// possam ser testadas isoladamente:
///
/// 1. [ExpenseSheetParser.parse] recebe as linhas já lidas do arquivo
///    (valores de célula como `String`, `num`, `DateTime`, `bool` ou `null`),
///    lê o cabeçalho (e as linhas de configuração acima dele, como
///    "Cartão: CARTÃO CASA") e interpreta cada linha;
/// 2. [ExpenseImportPlanner.plan] resolve nomes (categoria, conta, cartão,
///    projeto, pessoas, grupo) contra os cadastros do usuário, valida e marca
///    possíveis duplicidades;
/// 3. [ExpenseImportPlan.build] / [ExpenseImportPlan.buildOther] geram os
///    registros a gravar.
///
/// Há vários layouts de planilha ([ImportLayout]); todos são lidos pelo mesmo
/// parser, que reconhece as colunas presentes.

/// Para onde vão as linhas importadas.
enum ImportTarget {
  expenses('Despesas', 'Lançamentos no orçamento, em conta ou cartão'),
  other('Outras despesas', 'Despesas diversas, com a parte de cada pessoa'),
  shared('Compartilhada', 'Lançamento no orçamento dividido com um grupo');

  final String label;
  final String hint;
  const ImportTarget(this.label, this.hint);

  static ImportTarget? parse(Object? v) {
    if (v == null) return null;
    final k = normalizeKey('$v');
    if (k.contains('compartilh')) return ImportTarget.shared;
    if (k.contains('outras') || k.contains('diversas')) {
      return ImportTarget.other;
    }
    if (k.contains('despesa') || k.contains('lancamento')) {
      return ImportTarget.expenses;
    }
    return null;
  }
}

/// Colunas reconhecidas. A ordem é a do modelo geral.
enum ImportColumn {
  date('Data', true, ['data', 'data da compra', 'data compra', 'dt']),
  description('Descrição', true, [
    'descricao',
    'historico',
    'estabelecimento',
    'lancamento',
  ]),
  amount('Valor', true, ['valor', 'valor (r\$)', 'valor r\$', 'valor total']),
  category('Categoria', false, ['categoria', 'subcategoria']),
  account('Conta', false, ['conta', 'conta bancaria']),
  card('Cartão', false, ['cartao', 'cartao de credito']),
  installments('Parcelas', false, ['parcelas', 'qtd parcelas', 'parcelado']),
  project('Projeto', false, ['projeto']),
  status('Status', false, ['status', 'situacao']),
  notes('Observações', false, ['observacoes', 'observacao', 'obs', 'notas']),
  payWith('Pago com', false, [
    'pago com',
    'forma de pagamento',
    'meio de pagamento',
    'conta/cartao',
    'conta ou cartao',
    'conta / cartao',
  ]),
  invoice('Fatura', false, [
    'fatura',
    'mes da fatura',
    'fatura (mes/ano)',
    'fatura (mm/aaaa)',
  ]),
  dueDate('Vencimento', false, ['vencimento', 'data de vencimento', 'venc']),
  month('Mês', false, [
    'mes',
    'mes de referencia',
    'mes (mm/aaaa)',
    'referencia',
    'competencia',
  ]),
  group('Grupo', false, ['grupo', 'grupo compartilhado']),
  day('Dia', false, ['dia', 'dia do mes', 'dia da compra']);

  final String header;
  final bool required;
  final List<String> aliases;
  const ImportColumn(this.header, this.required, this.aliases);
}

/// Normaliza textos para comparação: minúsculas, sem acentos e com espaços
/// simples.
String normalizeKey(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().trim().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ');
}

/// Configurações escritas acima do cabeçalho ("Cartão | CARTÃO CASA").
/// Valem para as linhas que não trazem o próprio valor.
class ImportMeta {
  final ImportTarget? target;
  final String card;
  final String account;
  final String group;
  final int? year;

  /// "Sim" em "Data = mês da fatura".
  final bool? dateIsInvoiceMonth;
  const ImportMeta({
    this.target,
    this.card = '',
    this.account = '',
    this.group = '',
    this.year,
    this.dateIsInvoiceMonth,
  });

  bool get isEmpty =>
      target == null &&
      card.isEmpty &&
      account.isEmpty &&
      group.isEmpty &&
      year == null &&
      dateIsInvoiceMonth == null;
}

/// Uma linha da planilha já interpretada (ainda sem vínculo com cadastros).
class ExpenseSheetRow {
  /// Identificador único na importação (no layout anual uma linha da
  /// planilha vira até 12 despesas).
  final int key;

  /// Número da linha no arquivo (1 = primeira linha), para mensagens.
  final int line;

  /// Mês da coluna, no layout anual ("Mar/27").
  final String monthLabel;
  final DateTime? date;
  final String description;
  final Money? amount;
  final String category;
  final String account;
  final String card;
  final String payWith;
  final int installments;
  final String project;
  final TransactionStatus? status;
  final String notes;
  final YearMonth? invoice;
  final YearMonth? month;
  final DateTime? dueDate;
  final String group;

  /// Percentual (0–100) de cada pessoa, pelo nome escrito no cabeçalho.
  final Map<String, double> percents;

  /// Problemas de formato encontrados ao ler a linha.
  final List<String> errors;

  const ExpenseSheetRow({
    int? key,
    required this.line,
    this.monthLabel = '',
    this.date,
    this.description = '',
    this.amount,
    this.category = '',
    this.account = '',
    this.card = '',
    this.payWith = '',
    this.installments = 1,
    this.project = '',
    this.status,
    this.notes = '',
    this.invoice,
    this.month,
    this.dueDate,
    this.group = '',
    this.percents = const {},
    this.errors = const [],
  }) : key = key ?? line;

  /// Cópia com os campos editados na prévia. Campos editados chegam já
  /// validados pela tela, então os erros de leitura saem (só os de formato
  /// dos campos não editados ficam, via [errors]).
  ExpenseSheetRow copyWith({
    Object? date = _keep,
    String? description,
    Object? amount = _keep,
    String? category,
    String? account,
    String? card,
    String? payWith,
    int? installments,
    Object? status = _keep,
    String? notes,
    Object? invoice = _keep,
    Map<String, double>? percents,
    List<String>? errors,
  }) => ExpenseSheetRow(
    key: key,
    line: line,
    monthLabel: monthLabel,
    date: date == _keep ? this.date : date as DateTime?,
    description: description ?? this.description,
    amount: amount == _keep ? this.amount : amount as Money?,
    category: category ?? this.category,
    account: account ?? this.account,
    card: card ?? this.card,
    payWith: payWith ?? this.payWith,
    installments: installments ?? this.installments,
    project: project,
    status: status == _keep ? this.status : status as TransactionStatus?,
    notes: notes ?? this.notes,
    invoice: invoice == _keep ? this.invoice : invoice as YearMonth?,
    month: month,
    dueDate: dueDate,
    group: group,
    percents: percents ?? this.percents,
    errors: errors ?? this.errors,
  );

  String get lineLabel =>
      monthLabel.isEmpty ? 'Linha $line' : 'Linha $line · $monthLabel';
}

class ExpenseSheetParseResult {
  final List<ExpenseSheetRow> rows;

  /// Erro que impede a leitura do arquivo inteiro (ex.: sem cabeçalho).
  final String? fatalError;

  /// Colunas do arquivo que não foram reconhecidas (apenas informativo).
  final List<String> ignoredColumns;

  /// Pessoas com coluna de percentual ("% Ana"), na ordem do arquivo.
  final List<String> percentPeople;

  /// Planilha no layout anual (uma coluna por mês).
  final bool monthly;
  final ImportMeta meta;

  const ExpenseSheetParseResult({
    this.rows = const [],
    this.fatalError,
    this.ignoredColumns = const [],
    this.percentPeople = const [],
    this.monthly = false,
    this.meta = const ImportMeta(),
  });

  /// Destino sugerido pela planilha.
  ImportTarget get suggestedTarget {
    if (meta.target != null) return meta.target!;
    if (rows.any((r) => r.group.isNotEmpty) || meta.group.isNotEmpty) {
      return ImportTarget.shared;
    }
    return ImportTarget.expenses;
  }
}

class ExpenseSheetParser {
  ExpenseSheetParser._();

  /// Linhas além deste limite são recusadas (proteção de memória/tempo).
  static const maxRows = 5000;

  static const _monthKeys = [
    ['jan', 'janeiro'],
    ['fev', 'fevereiro'],
    ['mar', 'marco'],
    ['abr', 'abril'],
    ['mai', 'maio'],
    ['jun', 'junho'],
    ['jul', 'julho'],
    ['ago', 'agosto'],
    ['set', 'setembro'],
    ['out', 'outubro'],
    ['nov', 'novembro'],
    ['dez', 'dezembro'],
  ];

  static ImportColumn? _columnFor(Object? cell) {
    if (cell == null || cell is! String) return null;
    var key = normalizeKey(cell).replaceAll('*', '').trim();
    if (key.endsWith(':')) key = key.substring(0, key.length - 1).trim();
    if (key.isEmpty) return null;
    for (final c in ImportColumn.values) {
      if (normalizeKey(c.header) == key || c.aliases.contains(key)) return c;
    }
    return null;
  }

  /// Nome de mês ("jan", "Março", "Jan/27", "janeiro 2027") → (mês, ano?).
  static (int, int?)? monthHeader(Object? cell) {
    if (cell is DateTime) return (cell.month, cell.year);
    if (cell is! String) return null;
    final m = RegExp(r'^([a-z]+)\.?(?:\s*[/\-\s]\s*(\d{2}|\d{4}))?$')
        .firstMatch(normalizeKey(cell));
    if (m == null) return null;
    for (var i = 0; i < 12; i++) {
      if (_monthKeys[i].contains(m.group(1))) {
        final y = m.group(2) == null ? null : int.parse(m.group(2)!);
        return (i + 1, y == null ? null : (y < 100 ? 2000 + y : y));
      }
    }
    return null;
  }

  /// "% Ana", "Ana %", "Ana (%)", "Percentual Ana" → "Ana".
  static String? percentHeader(Object? cell) {
    if (cell is! String) return null;
    final s = cell.trim().replaceAll(RegExp(r'\s+'), ' ');
    for (final re in [
      RegExp(r'^%\s*(?:de\s+)?(.+)$', caseSensitive: false),
      RegExp(r'^(.+?)\s*\(%\)$'),
      RegExp(r'^(.+?)\s*%$'),
      RegExp(r'^percentual\s+(?:de\s+|d[oa]\s+)?(.+)$', caseSensitive: false),
    ]) {
      final m = re.firstMatch(s);
      if (m != null && m.group(1)!.trim().isNotEmpty) {
        return m.group(1)!.trim();
      }
    }
    return null;
  }

  static ImportMeta _meta(List<List<Object?>> rows) {
    ImportTarget? target;
    var card = '', account = '', group = '';
    int? year;
    bool? invoiceMonth;
    for (final row in rows) {
      final cells = [
        for (final c in row)
          if (c != null && '$c'.trim().isNotEmpty) c,
      ];
      if (cells.length < 2 || cells.first is! String) continue;
      var k = normalizeKey(cells.first as String);
      if (k.endsWith(':')) k = k.substring(0, k.length - 1).trim();
      final v = cells[1];
      final text = _text(v);
      switch (k) {
        case 'tipo' || 'importar como' || 'destino':
          target = ImportTarget.parse(v) ?? target;
        case 'cartao' || 'cartao de credito':
          card = text;
        case 'conta' || 'conta bancaria':
          account = text;
        case 'grupo' || 'grupo compartilhado':
          group = text;
        case 'ano':
          final n = v is num ? v.toInt() : int.tryParse(text);
          if (n != null && n >= 1900 && n <= 2200) year = n;
        case 'data = mes da fatura' || 'data e o mes da fatura':
          final t = normalizeKey(text);
          invoiceMonth = t == 'sim' || t == 's' || t == 'x' || t == 'true';
      }
    }
    return ImportMeta(
      target: target,
      card: card,
      account: account,
      group: group,
      year: year,
      dateIsInvoiceMonth: invoiceMonth,
    );
  }

  static ExpenseSheetParseResult parse(
    List<List<Object?>> table, {
    DateTime? today,
  }) {
    // Cabeçalho: primeira linha (entre as 15 primeiras) com Descrição, uma
    // coluna de data (Data, Mês ou Fatura) e uma de valor — ou as colunas
    // dos meses (layout anual).
    int? headerIdx;
    Map<ImportColumn, int> cols = {};
    final percentCols = <int, String>{};
    final monthCols = <int, (int, int?)>{};
    final ignored = <String>[];
    for (var i = 0; i < table.length && i < 15; i++) {
      final found = <ImportColumn, int>{};
      final pct = <int, String>{};
      final months = <int, (int, int?)>{};
      final unknown = <String>[];
      final row = table[i];
      for (var c = 0; c < row.length; c++) {
        final col = _columnFor(row[c]);
        if (col != null) {
          found.putIfAbsent(col, () => c);
          continue;
        }
        final m = monthHeader(row[c]);
        if (m != null) {
          months[c] = m;
          continue;
        }
        final p = percentHeader(row[c]);
        if (p != null) {
          pct[c] = p;
          continue;
        }
        if (row[c] != null && '${row[c]}'.trim().isNotEmpty) {
          unknown.add('${row[c]}'.trim());
        }
      }
      final hasDate =
          found.containsKey(ImportColumn.date) ||
          found.containsKey(ImportColumn.month) ||
          found.containsKey(ImportColumn.invoice) ||
          months.isNotEmpty;
      final hasValue =
          found.containsKey(ImportColumn.amount) || months.isNotEmpty;
      if (found.containsKey(ImportColumn.description) && hasDate && hasValue) {
        headerIdx = i;
        cols = found;
        percentCols.addAll(pct);
        monthCols.addAll(months);
        ignored.addAll(unknown);
        break;
      }
    }
    if (headerIdx == null) {
      return const ExpenseSheetParseResult(
        fatalError:
            'Não encontramos o cabeçalho com as colunas Data, Descrição e '
            'Valor. Use um dos modelos de importação.',
      );
    }
    final meta = _meta(table.sublist(0, headerIdx));
    final now = today ?? DateTime.now();

    final rows = <ExpenseSheetRow>[];
    for (var i = headerIdx + 1; i < table.length; i++) {
      final raw = table[i];
      Object? at(int? idx) {
        if (idx == null || idx >= raw.length) return null;
        final v = raw[idx];
        if (v is String && v.trim().isEmpty) return null;
        return v;
      }

      Object? cell(ImportColumn c) => at(cols[c]);

      final used = [...cols.values, ...percentCols.keys, ...monthCols.keys];
      if (used.every((idx) => at(idx) == null)) continue; // linha vazia
      if (rows.length >= maxRows) {
        return ExpenseSheetParseResult(
          fatalError:
              'O arquivo tem mais de $maxRows linhas. Divida-o em arquivos '
              'menores.',
        );
      }
      final errors = <String>[];

      final description = _text(cell(ImportColumn.description));
      if (description.isEmpty) errors.add('Descrição não informada');

      YearMonth? monthOf(ImportColumn c, String label) {
        final v = cell(c);
        if (v == null) return null;
        final m = parseMonth(v);
        if (m == null) errors.add('$label inválido: "$v" (use mm/aaaa)');
        return m;
      }

      final invoice = monthOf(ImportColumn.invoice, 'Mês da fatura');
      final month = monthOf(ImportColumn.month, 'Mês');

      final dateCell = cell(ImportColumn.date);
      final date = parseDate(dateCell);
      if (dateCell != null && date == null) {
        errors.add('Data inválida: "$dateCell" (use dd/mm/aaaa)');
      } else if (dateCell == null &&
          invoice == null &&
          month == null &&
          monthCols.isEmpty) {
        errors.add('Data não informada');
      }

      DateTime? dueDate;
      final dueCell = cell(ImportColumn.dueDate);
      if (dueCell != null) {
        dueDate = parseDate(dueCell);
        if (dueDate == null) {
          // "10" = dia do vencimento no mês da despesa.
          final d = dueCell is num ? dueCell.toInt() : int.tryParse('$dueCell');
          final base = month ?? (date == null ? null : YearMonth.of(date));
          if (d != null && d >= 1 && d <= 31 && base != null) {
            dueDate = Dates.clampedDate(base.year, base.month, d);
          } else {
            errors.add('Vencimento inválido: "$dueCell" (use dd/mm/aaaa)');
          }
        }
      }

      var installments = 1;
      final instCell = cell(ImportColumn.installments);
      if (instCell != null) {
        final n = parseInstallments(instCell);
        if (n == null) {
          errors.add(
            'Parcelas inválidas: "$instCell" (use um número de 1 a 120)',
          );
        } else {
          installments = n;
        }
      }

      TransactionStatus? status;
      final statusCell = cell(ImportColumn.status);
      if (statusCell != null) {
        status = parseStatus(statusCell);
        if (status == null) {
          errors.add(
            'Status inválido: "$statusCell" (use Concluída, Pendente, '
            'Planejada ou Cancelada)',
          );
        }
      }

      // Percentuais por pessoa. Células no formato % do Excel chegam como
      // fração (0,4 = 40%).
      final percents = <String, double>{};
      for (final e in percentCols.entries) {
        final v = at(e.key);
        if (v == null) continue;
        final p = parsePercent(v);
        if (p == null || p < 0) {
          errors.add('Percentual inválido para ${e.value}: "$v"');
        } else if (p > 0) {
          percents[e.value] = p;
        }
      }
      if (percents.isNotEmpty) {
        final sum = percents.values.fold(0.0, (a, b) => a + b);
        if (sum <= 1.0001) {
          percents.updateAll((_, v) => v * 100);
        }
      }

      ExpenseSheetRow make({
        required Money? amount,
        required DateTime? date,
        String monthLabel = '',
        List<String> errors = const [],
      }) => ExpenseSheetRow(
        key: rows.length,
        line: i + 1,
        monthLabel: monthLabel,
        date: date,
        description: description,
        amount: amount,
        category: _text(cell(ImportColumn.category)),
        account: _text(cell(ImportColumn.account)),
        card: _text(cell(ImportColumn.card)),
        payWith: _text(cell(ImportColumn.payWith)),
        installments: installments,
        project: _text(cell(ImportColumn.project)),
        status: status,
        notes: _text(cell(ImportColumn.notes)),
        invoice: invoice,
        month: month,
        dueDate: dueDate,
        group: _text(cell(ImportColumn.group)),
        percents: percents,
        errors: errors,
      );

      Money? amountOf(Object? amountCell, List<String> errors) {
        var amount = parseAmount(amountCell);
        if (amount == null) {
          errors.add('Valor inválido: "$amountCell"');
          return null;
        }
        // Extratos costumam trazer despesas negativas: usamos o módulo.
        amount = amount.abs();
        if (amount.isZero) errors.add('O valor deve ser maior que zero');
        return amount;
      }

      // Layout anual: uma despesa por mês preenchido.
      var monthly = 0;
      if (monthCols.isNotEmpty) {
        final dayCell = cell(ImportColumn.day);
        int? day;
        if (dayCell != null) {
          day = dayCell is num ? dayCell.toInt() : int.tryParse('$dayCell');
          if (day == null || day < 1 || day > 31) {
            errors.add('Dia inválido: "$dayCell" (use 1 a 31)');
            day = null;
          }
        }
        for (final e in monthCols.entries) {
          final v = at(e.key);
          if (v == null) continue;
          final mErrors = [...errors];
          final amount = amountOf(v, mErrors);
          if (amount != null && amount.isZero) continue;
          final (m, y) = e.value;
          final year = y ?? meta.year ?? date?.year ?? now.year;
          final ym = YearMonth(year, m);
          rows.add(
            make(
              amount: amount,
              date: Dates.clampedDate(year, m, day ?? date?.day ?? 1),
              monthLabel: ym.shortLabel,
              errors: mErrors,
            ),
          );
          monthly++;
        }
        if (monthly > 0) continue;
      }

      final amountCell = cell(ImportColumn.amount);
      Money? amount;
      if (amountCell == null) {
        errors.add(
          monthCols.isEmpty
              ? 'Valor não informado'
              : 'Nenhum valor preenchido nos meses',
        );
      } else {
        amount = amountOf(amountCell, errors);
      }
      rows.add(make(amount: amount, date: date, errors: errors));
    }
    return ExpenseSheetParseResult(
      rows: rows,
      ignoredColumns: ignored,
      percentPeople: percentCols.values.toList(),
      monthly: monthCols.isNotEmpty,
      meta: meta,
    );
  }

  static String _text(Object? v) {
    if (v == null) return '';
    if (v is double && v == v.roundToDouble()) return v.toInt().toString();
    return '$v'.trim();
  }

  /// Datas: `DateTime` da célula, número serial do Excel, "dd/mm/aaaa",
  /// "dd/mm/aa", "dd-mm-aaaa" ou ISO "aaaa-mm-dd".
  static DateTime? parseDate(Object? v) {
    if (v == null) return null;
    if (v is DateTime) return Dates.dateOnly(v);
    if (v is num) {
      // Número serial do Excel (dias desde 30/12/1899). Faixa: 1955–2119.
      if (v < 20000 || v > 80000) return null;
      return Dates.dateOnly(
        DateTime(1899, 12, 30).add(Duration(days: v.floor())),
      );
    }
    final s = '$v'.trim();
    final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
    if (iso != null) {
      return _valid(
        int.parse(iso.group(1)!),
        int.parse(iso.group(2)!),
        int.parse(iso.group(3)!),
      );
    }
    final br = RegExp(r'^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{2}|\d{4})(?:\s.*)?$')
        .firstMatch(s);
    if (br != null) {
      var year = int.parse(br.group(3)!);
      if (year < 100) year += 2000;
      return _valid(year, int.parse(br.group(2)!), int.parse(br.group(1)!));
    }
    final serial = num.tryParse(s);
    return serial == null ? null : parseDate(serial);
  }

  /// Mês: data (usa o mês), "mm/aaaa", "mm/aa", "aaaa-mm", "Jan/2027" ou
  /// "janeiro 2027".
  static YearMonth? parseMonth(Object? v) {
    if (v == null) return null;
    if (v is DateTime) return YearMonth.of(v);
    final s = '$v'.trim();
    final mm = RegExp(r'^(\d{1,2})[/.\-](\d{2}|\d{4})$').firstMatch(s);
    if (mm != null) {
      final m = int.parse(mm.group(1)!);
      var y = int.parse(mm.group(2)!);
      if (y < 100) y += 2000;
      return m >= 1 && m <= 12 ? YearMonth(y, m) : null;
    }
    final iso = RegExp(r'^(\d{4})-(\d{1,2})$').firstMatch(s);
    if (iso != null) {
      final m = int.parse(iso.group(2)!);
      return m >= 1 && m <= 12 ? YearMonth(int.parse(iso.group(1)!), m) : null;
    }
    final named = monthHeader(s);
    if (named != null && named.$2 != null) {
      return YearMonth(named.$2!, named.$1);
    }
    final d = parseDate(v);
    return d == null ? null : YearMonth.of(d);
  }

  /// Percentual: 40, "40%", "40,5", 0.4 (formato % do Excel; a fração é
  /// convertida considerando a linha toda).
  static double? parsePercent(Object? v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    final s = '$v'.trim().replaceAll('%', '').replaceAll(' ', '');
    final n = double.tryParse(s.replaceAll(',', '.'));
    return n;
  }

  static DateTime? _valid(int y, int m, int d) {
    if (y < 1900 || y > 2200 || m < 1 || m > 12) return null;
    if (d < 1 || d > Dates.daysInMonth(y, m)) return null;
    return DateTime(y, m, d);
  }

  /// Valores: número da célula ou texto no padrão brasileiro
  /// ("1.234,56", "R$ 55,90", "-10"). Aceita também "1234.56".
  static Money? parseAmount(Object? v) {
    if (v == null) return null;
    if (v is int) return Money(v * 100);
    if (v is double) {
      if (v.isNaN || v.isInfinite) return null;
      return Money((v * 100).round());
    }
    var s = '$v'.trim();
    // "(10,00)" = negativo em alguns extratos.
    if (s.startsWith('(') && s.endsWith(')')) {
      s = '-${s.substring(1, s.length - 1)}';
    }
    final direct = Money.tryParse(s);
    if (direct != null) return direct;
    // Formato com ponto decimal (ex.: "1234.56" ou "-R$ 1,234.56").
    final m = RegExp(
      r'^(-?)\s*(?:R\$)?\s*(-?)(\d{1,3}(?:,\d{3})+|\d+)\.(\d{1,2})$',
    ).firstMatch(s);
    if (m != null) {
      final reais = int.parse(m.group(3)!.replaceAll(',', ''));
      final cents = reais * 100 + int.parse(m.group(4)!.padRight(2, '0'));
      final neg = m.group(1)!.isNotEmpty || m.group(2)!.isNotEmpty;
      return Money(neg ? -cents : cents);
    }
    return null;
  }

  /// "3", "3x", "3 x", 3, 3.0. 1 = à vista.
  static int? parseInstallments(Object? v) {
    if (v == null) return 1;
    int? n;
    if (v is num) {
      if (v != v.roundToDouble()) return null;
      n = v.toInt();
    } else {
      final m = RegExp(r'^(\d{1,3})\s*x?$').firstMatch(normalizeKey('$v'));
      n = m == null ? null : int.parse(m.group(1)!);
    }
    if (n == null || n < 1 || n > 120) return null;
    return n;
  }

  static TransactionStatus? parseStatus(Object? v) {
    final k = normalizeKey('$v');
    switch (k) {
      case 'concluida' || 'concluido' || 'paga' || 'pago' || 'ok' || 'sim':
        return TransactionStatus.completed;
      case 'pendente' || 'a pagar' || 'em aberto' || 'aberto' || 'nao':
        return TransactionStatus.pending;
      case 'planejada' || 'planejado' || 'prevista' || 'previsto':
        return TransactionStatus.planned;
      case 'cancelada' || 'cancelado':
        return TransactionStatus.cancelled;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Planejamento (vínculo com cadastros + validação)

/// Uma linha pronta para conferência na tela de prévia.
class ExpenseImportItem {
  final ExpenseSheetRow row;

  /// Data efetiva do lançamento (pode vir do mês da fatura).
  final DateTime? date;
  final String? categoryId;

  /// Nome da categoria que será criada (quando não existe no cadastro).
  final String? newCategoryName;
  final String? accountId;
  final String? cardId;
  final String? projectId;
  final TransactionStatus status;

  /// Fatura em que a compra (ou a 1ª parcela) entra.
  final YearMonth? invoice;

  /// Outras despesas: mês de referência e divisão (pessoa → %; pessoas
  /// novas aparecem pelo nome em [newPeople]).
  final YearMonth? month;
  final Map<String, double> personPercents;
  final List<String> newPeople;

  /// Compartilhada: grupo, categoria do grupo e divisão (userId → pontos
  /// base; nulo = divisão padrão da categoria).
  final String? groupId;
  final String? shareCategoryId;
  final Map<String, int>? shareOverride;

  final List<String> errors;
  final List<String> warnings;

  /// Já existe lançamento com mesma data, valor e descrição.
  final bool possibleDuplicate;

  /// Se a linha será importada (o usuário pode desmarcar).
  bool selected;

  ExpenseImportItem({
    required this.row,
    this.date,
    this.categoryId,
    this.newCategoryName,
    this.accountId,
    this.cardId,
    this.projectId,
    required this.status,
    this.invoice,
    this.month,
    this.personPercents = const {},
    this.newPeople = const [],
    this.groupId,
    this.shareCategoryId,
    this.shareOverride,
    this.errors = const [],
    this.warnings = const [],
    this.possibleDuplicate = false,
  }) : selected = errors.isEmpty && !possibleDuplicate;

  bool get isValid => errors.isEmpty;
  bool get isInstallment => row.installments > 1;
}

class ExpenseImportOptions {
  final ImportTarget target;

  /// Conta usada nas linhas sem conta e sem cartão.
  final String? defaultAccountId;

  /// Cartão usado nas linhas sem conta e sem cartão (tem prioridade sobre a
  /// conta padrão).
  final String? defaultCardId;

  /// Grupo das compartilhadas sem a coluna Grupo.
  final String? defaultGroupId;

  /// No cartão, a Data informa o mês da fatura (ex.: 01/12 = fatura de
  /// dezembro), e não o dia da compra.
  final bool dateIsInvoiceMonth;

  /// Cria categorias de despesa que não existem no cadastro. Se `false`,
  /// essas linhas vão para "Outras despesas".
  final bool createMissingCategories;

  const ExpenseImportOptions({
    this.target = ImportTarget.expenses,
    this.defaultAccountId,
    this.defaultCardId,
    this.defaultGroupId,
    this.dateIsInvoiceMonth = false,
    this.createMissingCategories = true,
  });

  ExpenseImportOptions copyWith({
    ImportTarget? target,
    Object? defaultAccountId = _keep,
    Object? defaultCardId = _keep,
    Object? defaultGroupId = _keep,
    bool? dateIsInvoiceMonth,
    bool? createMissingCategories,
  }) => ExpenseImportOptions(
    target: target ?? this.target,
    defaultAccountId: defaultAccountId == _keep
        ? this.defaultAccountId
        : defaultAccountId as String?,
    defaultCardId: defaultCardId == _keep
        ? this.defaultCardId
        : defaultCardId as String?,
    defaultGroupId: defaultGroupId == _keep
        ? this.defaultGroupId
        : defaultGroupId as String?,
    dateIsInvoiceMonth: dateIsInvoiceMonth ?? this.dateIsInvoiceMonth,
    createMissingCategories:
        createMissingCategories ?? this.createMissingCategories,
  );

  /// Opções iniciais a partir das configurações da planilha (linhas acima
  /// do cabeçalho), com [fallback] para o que a planilha não diz.
  static ExpenseImportOptions fromSheet(
    ExpenseSheetParseResult parsed,
    FinanceData data, {
    List<ShareGroup> groups = const [],
    ExpenseImportOptions fallback = const ExpenseImportOptions(),
  }) {
    final meta = parsed.meta;
    final card = meta.card.isEmpty
        ? null
        : ExpenseImportPlanner.findCard(data, meta.card);
    final account = meta.account.isEmpty
        ? null
        : ExpenseImportPlanner.findAccount(data, meta.account);
    final group = meta.group.isEmpty
        ? null
        : groups
              .where((g) => normalizeKey(g.name) == normalizeKey(meta.group))
              .firstOrNull;
    return ExpenseImportOptions(
      target: parsed.suggestedTarget,
      defaultCardId: card?.id,
      defaultAccountId: card != null
          ? null
          : account?.id ?? fallback.defaultAccountId,
      defaultGroupId:
          group?.id ??
          fallback.defaultGroupId ??
          (groups.length == 1 ? groups.first.id : null),
      dateIsInvoiceMonth:
          meta.dateIsInvoiceMonth ?? fallback.dateIsInvoiceMonth,
      createMissingCategories: fallback.createMissingCategories,
    );
  }
}

const _keep = Object();

class ExpenseImportPlanner {
  ExpenseImportPlanner._();

  /// Chave de categoria: "Pai > Filho", "Pai/Filho" e "Pai - Filho" são
  /// equivalentes.
  static String _catKey(String s) =>
      normalizeKey(s).replaceAll(RegExp(r'\s*[>/:]\s*|\s+-\s+'), '>');

  static const fallbackCategoryId = 'cat_other_expense';

  static Map<String, CreditCard> _cardIndex(FinanceData data) {
    final cardByName = <String, CreditCard>{};
    for (final c in data.cards) {
      cardByName[normalizeKey(c.name)] = c;
      if (c.lastFour.isNotEmpty) {
        cardByName.putIfAbsent(c.lastFour, () => c);
        cardByName.putIfAbsent(
          normalizeKey('${c.name} (${c.lastFour})'),
          () => c,
        );
        cardByName.putIfAbsent(
          normalizeKey('${c.name} ${c.lastFour}'),
          () => c,
        );
      }
    }
    return cardByName;
  }

  static CreditCard? findCard(FinanceData data, String name) =>
      _cardIndex(data)[normalizeKey(name)];

  static Account? findAccount(FinanceData data, String name) => data.accounts
      .where((a) => normalizeKey(a.name) == normalizeKey(name))
      .firstOrNull;

  /// Nomes que indicam o próprio usuário numa coluna de percentual.
  static const meNames = {'eu', 'eu mesmo', 'meu', 'minha parte', 'mim'};

  static ExpenseImportPlan plan(
    List<ExpenseSheetRow> rows,
    FinanceData data,
    ExpenseImportOptions options, {
    DateTime? today,
    List<CategoryRule> rules = const [],
    List<Person> people = const [],
    List<OtherEntry> otherEntries = const [],
    List<ShareGroup> groups = const [],
    String sharedUserId = '',
  }) {
    final now = Dates.dateOnly(today ?? DateTime.now());
    final target = options.target;

    // Índices de busca por nome normalizado.
    final expenseCats = data.categories
        .where((c) => c.kind == CategoryKind.expense)
        .toList();
    final catByName = <String, FinCategory>{};
    for (final c in expenseCats) {
      final parent = data.categoryById[c.parentId];
      if (parent != null) {
        catByName.putIfAbsent(_catKey('${parent.name} > ${c.name}'), () => c);
      }
    }
    // Nome simples: categorias principais têm prioridade sobre subcategorias
    // homônimas.
    for (final c in [
      ...expenseCats.where((c) => c.parentId == null),
      ...expenseCats.where((c) => c.parentId != null),
    ]) {
      catByName.putIfAbsent(_catKey(c.name), () => c);
    }

    final accByName = {for (final a in data.accounts) normalizeKey(a.name): a};
    final cardByName = _cardIndex(data);
    final projByName = {for (final p in data.projects) normalizeKey(p.name): p};
    final personByName = <String, Person>{};
    for (final p in people) {
      personByName.putIfAbsent(normalizeKey(p.name), () => p);
    }
    final me = people.where((p) => p.isMe).firstOrNull;
    final groupByName = {for (final g in groups) normalizeKey(g.name): g};
    final groupById = {for (final g in groups) g.id: g};

    // Chaves de duplicidade dos lançamentos existentes.
    String dupKey(DateTime d, Money m, String desc) =>
        '${Dates.toIso(d)}|${m.cents}|${normalizeKey(desc)}';
    String otherKey(YearMonth m, int cents, String desc) =>
        '${m.key}|$cents|${normalizeKey(desc)}';
    final existing = <String>{
      for (final t in data.transactions)
        if (t.type == TransactionType.expense &&
            t.status != TransactionStatus.cancelled &&
            t.installmentGroupId == null)
          dupKey(t.date, t.amount, t.description),
      for (final g in data.installmentGroups)
        dupKey(g.purchaseDate, g.totalAmount, g.description),
      for (final e in otherEntries)
        if (!e.isDeleted && !e.isIncome)
          otherKey(e.month, e.amount, e.description),
    };

    final hasFallback = data.categoryById.containsKey(fallbackCategoryId);
    final defaultAccount = data.accountById[options.defaultAccountId];
    final defaultCard = data.cardById[options.defaultCardId];

    final items = <ExpenseImportItem>[];
    for (final r in rows) {
      final errors = [...r.errors];
      final warnings = <String>[];
      final isOther = target == ImportTarget.other;

      // Categoria
      String? categoryId;
      String? newCategoryName;
      if (isOther) {
        // Outras despesas não têm categoria própria.
      } else if (r.category.isEmpty) {
        // Sem categoria na planilha: as regras de categorização decidem.
        categoryId =
            CategoryRule.categoryFor(
              rules,
              r.description,
              allowed: (id) =>
                  data.categoryById[id]?.kind == CategoryKind.expense,
            ) ??
            (hasFallback ? fallbackCategoryId : null);
      } else {
        final c = catByName[_catKey(r.category)];
        if (c != null) {
          categoryId = c.id;
        } else if (options.createMissingCategories) {
          newCategoryName = r.category.trim();
        } else {
          categoryId = hasFallback ? fallbackCategoryId : null;
          warnings.add(
            'Categoria "${r.category}" não existe: será usada '
            '"Outras despesas"',
          );
        }
      }

      // Conta / cartão
      String? accountId;
      String? cardId;
      if (!isOther) {
        if (r.account.isNotEmpty && r.card.isNotEmpty) {
          errors.add('Informe conta ou cartão, não ambos');
        } else if (r.card.isNotEmpty) {
          final c = cardByName[normalizeKey(r.card)];
          if (c == null) {
            errors.add('Cartão "${r.card}" não encontrado');
          } else {
            cardId = c.id;
          }
        } else if (r.account.isNotEmpty) {
          final a = accByName[normalizeKey(r.account)];
          if (a == null) {
            errors.add('Conta "${r.account}" não encontrada');
          } else {
            accountId = a.id;
          }
        } else if (r.payWith.isNotEmpty) {
          final c = cardByName[normalizeKey(r.payWith)];
          final a = accByName[normalizeKey(r.payWith)];
          if (c != null) {
            cardId = c.id;
          } else if (a != null) {
            accountId = a.id;
          } else {
            errors.add('"${r.payWith}" não é uma conta nem um cartão');
          }
        } else if (defaultCard != null) {
          cardId = defaultCard.id;
        } else if (defaultAccount != null) {
          accountId = defaultAccount.id;
        } else {
          errors.add(
            'Sem conta ou cartão (escolha uma conta ou cartão padrão)',
          );
        }
        final card = data.cardById[cardId];
        final acc = data.accountById[accountId];
        if (card != null && !card.active) {
          warnings.add('Cartão "${card.name}" está inativo');
        }
        if (acc != null && !acc.active) {
          warnings.add('Conta "${acc.name}" está inativa');
        }
      }

      // Data efetiva e fatura
      var date = r.date;
      YearMonth? invoice;
      final card = data.cardById[cardId];
      if (card != null) {
        final wanted =
            r.invoice ??
            (options.dateIsInvoiceMonth && date != null
                ? YearMonth.of(date)
                : null);
        if (wanted != null &&
            (date == null || BillingCycle.invoiceFor(card, date) != wanted)) {
          // Último dia de compra que ainda entra na fatura pedida.
          date = BillingCycle.lastPurchaseDay(card, wanted);
        } else {
          date ??= r.month == null
              ? null
              : DateTime(r.month!.year, r.month!.month);
        }
        if (date != null) invoice = BillingCycle.invoiceFor(card, date);
      } else {
        final m = r.invoice ?? r.month;
        date ??= m == null ? null : DateTime(m.year, m.month);
      }
      final month = isOther
          ? (r.month ?? r.invoice ?? (date == null ? null : YearMonth.of(date)))
          : null;
      if (date == null && month == null && r.errors.isEmpty) {
        errors.add('Data não informada');
      }

      // Projeto
      String? projectId;
      if (r.project.isNotEmpty && !isOther) {
        projectId = projByName[normalizeKey(r.project)]?.id;
        if (projectId == null) {
          warnings.add('Projeto "${r.project}" não encontrado: ignorado');
        }
      }

      // Status: o mesmo padrão do formulário (futuro = planejada).
      final status =
          r.status ??
          (date != null && date.isAfter(now) && cardId == null
              ? TransactionStatus.planned
              : TransactionStatus.completed);

      if (r.installments > 1 &&
          r.amount != null &&
          r.amount!.cents < r.installments) {
        errors.add('Valor insuficiente para ${r.installments} parcelas');
      }

      // Divisão por pessoa
      final personPercents = <String, double>{};
      final newPeople = <String>[];
      String? groupId;
      String? shareCategoryId;
      Map<String, int>? shareOverride;
      final pctSum = r.percents.values.fold(0.0, (a, b) => a + b);
      switch (target) {
        case ImportTarget.expenses:
          if (r.percents.isNotEmpty) {
            warnings.add(
              'Percentuais ignorados: importe como Compartilhada ou Outras '
              'despesas para dividir',
            );
          }
        case ImportTarget.other:
          if (r.installments > 1) {
            errors.add(
              'Parcelas não se aplicam a Outras despesas: use uma linha por mês',
            );
          }
          if (pctSum > 100.0001) {
            errors.add('A soma dos percentuais passa de 100%');
          }
          for (final e in r.percents.entries) {
            final k = normalizeKey(e.key);
            final p = meNames.contains(k) ? me : personByName[k];
            if (p != null) {
              personPercents[p.id] = (personPercents[p.id] ?? 0) + e.value;
            } else {
              personPercents['new:${e.key}'] = e.value;
              newPeople.add(e.key);
            }
          }
          if (newPeople.isNotEmpty) {
            warnings.add(
              'Pessoa nova será cadastrada: ${newPeople.join(', ')}',
            );
          }
        case ImportTarget.shared:
          final g = r.group.isNotEmpty
              ? groupByName[normalizeKey(r.group)]
              : groupById[options.defaultGroupId];
          if (groups.isEmpty) {
            errors.add(
              'Compartilhadas precisam do login na nuvem e de um grupo',
            );
          } else if (g == null) {
            errors.add(
              r.group.isNotEmpty
                  ? 'Grupo "${r.group}" não encontrado'
                  : 'Escolha o grupo da divisão',
            );
          } else {
            groupId = g.id;
            final cats = g.activeCategories;
            shareCategoryId =
                g.categoryMap[categoryId] ??
                cats
                    .where(
                      (c) =>
                          r.category.isNotEmpty &&
                          _catKey(c.name) == _catKey(r.category),
                    )
                    .firstOrNull
                    ?.id ??
                cats.firstOrNull?.id;
            if (shareCategoryId == null) {
              errors.add('O grupo "${g.name}" não tem categoria de divisão');
            }
            if (r.percents.isNotEmpty) {
              final split = g.splitIds;
              final byName = <String, String>{};
              for (final id in split) {
                final m = g.member(id);
                if (m == null) continue;
                byName.putIfAbsent(normalizeKey(m.name), () => id);
                final first = normalizeKey(m.name).split(' ').first;
                byName.putIfAbsent(first, () => id);
                if (m.email != null) {
                  byName.putIfAbsent(normalizeKey(m.email!), () => id);
                }
              }
              final bp = <String, int>{};
              for (final e in r.percents.entries) {
                final k = normalizeKey(e.key);
                final id = meNames.contains(k) && sharedUserId.isNotEmpty
                    ? sharedUserId
                    : byName[k];
                if (id == null || !split.contains(id)) {
                  errors.add('${e.key} não participa do grupo "${g.name}"');
                  continue;
                }
                bp[id] = (bp[id] ?? 0) + (e.value * 100).round();
              }
              if ((pctSum - 100).abs() > 0.01) {
                errors.add(
                  'A soma dos percentuais deve ser 100% (está em '
                  '${_pct(pctSum)})',
                );
              } else if (bp.isNotEmpty) {
                // Ajusta o arredondamento na maior parte.
                final diff = 10000 - bp.values.fold<int>(0, (a, b) => a + b);
                if (diff != 0) {
                  final top = bp.entries
                      .reduce((a, b) => a.value >= b.value ? a : b)
                      .key;
                  bp[top] = bp[top]! + diff;
                }
                shareOverride = bp;
              }
            }
          }
      }

      final dup =
          errors.isEmpty &&
          (isOther
              ? existing.contains(
                  otherKey(month!, r.amount!.cents, r.description),
                )
              : existing.contains(dupKey(date!, r.amount!, r.description)));
      if (dup) {
        warnings.add('Possível duplicada: já existe lançamento igual');
      }

      items.add(
        ExpenseImportItem(
          row: r,
          date: date,
          categoryId: categoryId,
          newCategoryName: newCategoryName,
          accountId: accountId,
          cardId: cardId,
          projectId: projectId,
          status: status,
          invoice: invoice,
          month: month,
          personPercents: personPercents,
          newPeople: newPeople,
          groupId: groupId,
          shareCategoryId: shareCategoryId,
          shareOverride: shareOverride,
          errors: errors,
          warnings: warnings,
          possibleDuplicate: dup,
        ),
      );
    }
    return ExpenseImportPlan(items, target: target);
  }

  static String _pct(double v) =>
      '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2).replaceAll('.', ',')}%';
}

/// Registros gerados por uma importação.
class ExpenseImportBatch {
  final List<FinCategory> categories;
  final List<InstallmentGroup> groups;
  final List<FinTransaction> transactions;

  /// Compartilhadas: lançamento → linha (grupo, categoria e divisão).
  final List<(FinTransaction, ExpenseImportItem)> shares;

  /// Outras despesas.
  final List<Person> people;
  final List<OtherEntry> otherEntries;

  /// Quantidade de linhas da planilha importadas.
  final int rowCount;

  const ExpenseImportBatch({
    this.categories = const [],
    this.groups = const [],
    this.transactions = const [],
    this.shares = const [],
    this.people = const [],
    this.otherEntries = const [],
    this.rowCount = 0,
  });
}

class ExpenseImportPlan {
  final List<ExpenseImportItem> items;
  final ImportTarget target;
  ExpenseImportPlan(this.items, {this.target = ImportTarget.expenses});

  Iterable<ExpenseImportItem> get valid => items.where((i) => i.isValid);
  Iterable<ExpenseImportItem> get invalid => items.where((i) => !i.isValid);
  Iterable<ExpenseImportItem> get selected =>
      items.where((i) => i.isValid && i.selected);
  Iterable<ExpenseImportItem> get duplicates =>
      items.where((i) => i.possibleDuplicate);

  Money get selectedTotal => selected.map((i) => i.row.amount!).sum();

  /// Nomes das categorias que serão criadas pelas linhas selecionadas.
  List<String> get newCategoryNames {
    final seen = <String, String>{};
    for (final i in selected) {
      final n = i.newCategoryName;
      if (n != null) seen.putIfAbsent(normalizeKey(n), () => n);
    }
    return seen.values.toList();
  }

  /// Pessoas que serão cadastradas (Outras despesas).
  List<String> get newPeopleNames {
    final seen = <String, String>{};
    for (final i in selected) {
      for (final n in i.newPeople) {
        seen.putIfAbsent(normalizeKey(n), () => n);
      }
    }
    return seen.values.toList();
  }

  /// Categorias novas. "Pai > Filho" vira subcategoria de "Pai" (criado se
  /// também não existir).
  static Map<String, FinCategory> _newCategories(
    List<String> names,
    List<FinCategory> existing,
  ) {
    final out = <String, FinCategory>{};
    final roots = <String, FinCategory>{
      for (final c in existing)
        if (c.kind == CategoryKind.expense && c.parentId == null)
          normalizeKey(c.name): c,
    };
    final created = <FinCategory>[];
    for (final name in names) {
      final parts = name.split(RegExp(r'\s*>\s*'));
      if (parts.length >= 2 &&
          parts.first.trim().isNotEmpty &&
          parts.sublist(1).join(' > ').trim().isNotEmpty) {
        final parentName = parts.first.trim();
        final parent = roots.putIfAbsent(normalizeKey(parentName), () {
          final p = FinCategory(
            id: newId('cat_'),
            name: parentName,
            kind: CategoryKind.expense,
            icon: 'other',
            color: 0xFF64748B,
          );
          created.add(p);
          return p;
        });
        out[normalizeKey(name)] = FinCategory(
          id: newId('cat_'),
          name: parts.sublist(1).join(' > ').trim(),
          kind: CategoryKind.expense,
          parentId: parent.id,
          icon: parent.icon,
          color: parent.color,
        );
      } else {
        out[normalizeKey(name)] = FinCategory(
          id: newId('cat_'),
          name: name,
          kind: CategoryKind.expense,
          icon: 'other',
          color: 0xFF64748B,
        );
      }
    }
    for (final p in created) {
      out['__parent__${p.id}'] = p;
    }
    return out;
  }

  /// Gera categorias novas, compras parceladas e lançamentos das linhas
  /// selecionadas (Despesas e Compartilhadas).
  ExpenseImportBatch build({
    DateTime? today,
    List<FinCategory> existingCategories = const [],
  }) {
    const notesSuffix = 'Importado de planilha';
    final newCats = _newCategories(newCategoryNames, existingCategories);
    final groups = <InstallmentGroup>[];
    final txs = <FinTransaction>[];
    final shares = <(FinTransaction, ExpenseImportItem)>[];
    var count = 0;
    for (final i in selected) {
      count++;
      final r = i.row;
      final categoryId = i.newCategoryName != null
          ? newCats[normalizeKey(i.newCategoryName!)]!.id
          : i.categoryId;
      final notes = r.notes.isEmpty ? notesSuffix : '${r.notes}\n$notesSuffix';
      final made = <FinTransaction>[];
      if (i.isInstallment) {
        final g = InstallmentGroup(
          id: newId('ig_'),
          description: r.description,
          totalAmount: r.amount!,
          count: r.installments,
          purchaseDate: i.date!,
          accountId: i.accountId,
          cardId: i.cardId,
          categoryId: categoryId,
          projectId: i.projectId,
          notes: notes,
        );
        groups.add(g);
        made.addAll(Installments.build(g, firstStatus: i.status, today: today));
      } else {
        made.add(
          FinTransaction(
            id: newId('tx_'),
            type: TransactionType.expense,
            amount: r.amount!,
            description: r.description,
            categoryId: categoryId,
            date: i.date!,
            dueDate: i.cardId == null ? r.dueDate : null,
            accountId: i.accountId,
            cardId: i.cardId,
            projectId: i.projectId,
            notes: notes,
            status: i.status,
          ),
        );
      }
      txs.addAll(made);
      if (target == ImportTarget.shared && i.groupId != null) {
        for (final t in made) {
          shares.add((t, i));
        }
      }
    }
    return ExpenseImportBatch(
      categories: newCats.values.toList(),
      groups: groups,
      transactions: txs,
      shares: shares,
      rowCount: count,
    );
  }

  static const _personColors = [
    0xFF1565C0,
    0xFF2E7D32,
    0xFFC62828,
    0xFF6A1B9A,
    0xFFEF6C00,
    0xFF00838F,
    0xFFAD1457,
    0xFF4E342E,
  ];

  /// Gera as Outras despesas (e as pessoas novas) das linhas selecionadas.
  ExpenseImportBatch buildOther({List<Person> existingPeople = const []}) {
    final newPeople = <String, Person>{};
    var color = existingPeople.length;
    for (final name in newPeopleNames) {
      newPeople[normalizeKey(name)] = Person(
        id: newId('pp_'),
        name: name,
        color: _personColors[color++ % _personColors.length],
      );
    }
    final entries = <OtherEntry>[];
    for (final i in selected) {
      final r = i.row;
      final allocations = <Allocation>[];
      for (final e in i.personPercents.entries) {
        final id = e.key.startsWith('new:')
            ? newPeople[normalizeKey(e.key.substring(4))]!.id
            : e.key;
        allocations.add(
          Allocation(
            id,
            AllocMode.percent,
            double.parse(e.value.toStringAsFixed(4)),
          ),
        );
      }
      entries.add(
        OtherEntry(
          id: newId('oe_'),
          type: TransactionType.expense,
          description: r.description,
          amount: r.amount!.cents,
          month: i.month!,
          dueDate: r.dueDate ?? r.date,
          notes: r.notes,
          settled: i.row.status == TransactionStatus.completed,
          allocations: allocations,
        ).withHistory('Importado de planilha'),
      );
    }
    return ExpenseImportBatch(
      people: newPeople.values.toList(),
      otherEntries: entries,
      rowCount: entries.length,
    );
  }
}

// ---------------------------------------------------------------------------
// Importações já feitas (para desfazer)

/// Marca gravada nas observações de tudo o que vem de planilha.
const importedNoteMark = 'Importado de planilha';

/// Um lote de lançamentos gravados por uma mesma importação.
class ImportedBatch {
  final DateTime importedAt;
  final List<FinTransaction> transactions;

  /// Compras parceladas criadas pela importação (excluídas junto).
  final Set<String> installmentGroupIds;
  const ImportedBatch(
    this.importedAt,
    this.transactions,
    this.installmentGroupIds,
  );

  String get key => importedAt.toIso8601String();
  Money get total => transactions.map((t) => t.amount).sum();
  DateTime get firstDate =>
      transactions.map((t) => t.date).reduce((a, b) => a.isBefore(b) ? a : b);
  DateTime get lastDate =>
      transactions.map((t) => t.date).reduce((a, b) => a.isAfter(b) ? a : b);

  /// Importações encontradas nos lançamentos: os gravados de uma vez ficam
  /// no mesmo lote (até 2 minutos entre um e outro). Mais recente primeiro.
  static List<ImportedBatch> find(
    FinanceData data, {
    Duration gap = const Duration(minutes: 2),
  }) {
    final groups = {
      for (final g in data.installmentGroups)
        if (g.notes.contains(importedNoteMark)) g.id,
    };
    final txs = [
      for (final t in data.transactions)
        if (!t.isVirtual &&
            t.type == TransactionType.expense &&
            (t.notes.contains(importedNoteMark) ||
                groups.contains(t.installmentGroupId)))
          t,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final out = <ImportedBatch>[];
    var current = <FinTransaction>[];
    void flush() {
      if (current.isEmpty) return;
      out.add(
        ImportedBatch(current.first.createdAt, current, {
          for (final t in current)
            if (groups.contains(t.installmentGroupId)) t.installmentGroupId!,
        }),
      );
      current = [];
    }

    for (final t in txs) {
      if (current.isNotEmpty &&
          t.createdAt.difference(current.last.createdAt) > gap) {
        flush();
      }
      current.add(t);
    }
    flush();
    return out.reversed.toList();
  }
}
