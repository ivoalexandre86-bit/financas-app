import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:xml/xml.dart';

import '../domain/engine/financial_engine.dart';
import '../domain/import/expense_import.dart';
import '../domain/models/entities.dart';

/// Leitura e geração de planilhas (.xlsx e .csv) para a importação de
/// despesas. Código Dart puro: funciona igual na web, Android e iOS.
class SpreadsheetIO {
  SpreadsheetIO._();

  static const templateFileName = 'modelo-importacao-despesas.xlsx';
  static const dataSheet = 'Despesas';
  static const listsSheet = 'Listas';

  /// Lê o arquivo e devolve as linhas da aba de despesas como valores
  /// simples (`String`, `num`, `DateTime`, `bool` ou `null`).
  ///
  /// Em .xlsx usa a aba "Despesas" ou, na falta dela, a primeira aba cujo
  /// cabeçalho seja reconhecido.
  static List<List<Object?>> readTable(Uint8List bytes, String fileName) {
    final name = fileName.toLowerCase();
    if (name.endsWith('.csv') || name.endsWith('.txt')) {
      return parseCsv(_decodeText(bytes));
    }
    if (name.endsWith('.xls')) {
      throw const FormatException(
        'Arquivos .xls (Excel 97-2003) não são suportados. Salve como .xlsx.',
      );
    }
    final Map<String, List<List<Object?>>> sheets;
    try {
      sheets = XlsxReader.read(bytes);
    } catch (_) {
      throw const FormatException(
        'Não foi possível ler a planilha. Verifique se o arquivo é .xlsx.',
      );
    }
    final ordered = [
      if (sheets.containsKey(dataSheet)) dataSheet,
      ...sheets.keys.where((k) => k != dataSheet && k != listsSheet),
    ];
    List<List<Object?>>? first;
    for (final sheetName in ordered) {
      final rows = sheets[sheetName]!;
      first ??= rows;
      if (ExpenseSheetParser.parse(rows).fatalError == null) return rows;
    }
    return first ?? const [];
  }

  static String _decodeText(Uint8List bytes) {
    var b = bytes;
    if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) {
      b = b.sublist(3);
    }
    try {
      return utf8.decode(b);
    } on FormatException {
      return latin1.decode(b); // CSV salvo pelo Excel em Windows-1252
    }
  }

  /// CSV com separador detectado automaticamente (`;`, `,` ou tab) e
  /// suporte a campos entre aspas.
  static List<List<Object?>> parseCsv(String text) {
    final firstLine = text.split(RegExp(r'\r?\n')).first;
    final sep = [';', '\t', ',']
        .map((s) => (s, s.allMatches(firstLine).length))
        .reduce((a, b) => b.$2 > a.$2 ? b : a)
        .$1;
    final rows = <List<Object?>>[];
    var row = <Object?>[];
    final field = StringBuffer();
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (quoted) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          field.write(ch);
        }
      } else if (ch == '"') {
        quoted = true;
      } else if (ch == sep) {
        row.add(field.toString());
        field.clear();
      } else if (ch == '\n' || ch == '\r') {
        if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(field.toString());
        field.clear();
        rows.add(row);
        row = <Object?>[];
      } else {
        field.write(ch);
      }
    }
    if (field.isNotEmpty || row.isNotEmpty) {
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }

  // ---------------------------------------------------------------------------
  // Modelo

  static final _headerStyle = CellStyle(
    bold: true,
    fontColorHex: ExcelColor.white,
    backgroundColorHex: ExcelColor.fromHexString('#FF2457D6'),
    verticalAlign: VerticalAlign.Center,
  );
  static final _optionalHeaderStyle = CellStyle(
    bold: true,
    fontColorHex: ExcelColor.fromHexString('#FF1B2A4A'),
    backgroundColorHex: ExcelColor.fromHexString('#FFDCE6FB'),
    verticalAlign: VerticalAlign.Center,
  );
  static final _titleStyle = CellStyle(bold: true, fontSize: 14);
  static final _boldStyle = CellStyle(bold: true);
  static final _dateStyle = CellStyle(
    numberFormat: const CustomDateTimeNumFormat(formatCode: 'dd/mm/yyyy'),
  );
  static final _moneyStyle = CellStyle(
    numberFormat: const CustomNumericNumFormat(formatCode: '#,##0.00'),
  );

  /// Gera o modelo de importação no [layout] escolhido. As abas "Listas" e
  /// as listas suspensas trazem os cadastros do próprio usuário ([data]).
  ///
  /// Configurações do layout (cartão, conta, grupo, ano, tipo) ficam nas
  /// primeiras linhas da aba "Despesas", acima do cabeçalho, e podem ser
  /// alteradas na própria planilha.
  static Uint8List buildTemplate(
    FinanceData data, {
    DateTime? today,
    ImportLayout layout = ImportLayout.general,
    String? cardId,
    String? accountId,
    int? year,
    String groupName = '',
    List<String> people = const [],
  }) {
    final now = today ?? DateTime.now();
    final book = Excel.createExcel();
    final defaultName = book.getDefaultSheet()!;
    book.rename(defaultName, dataSheet);

    final cats = _categoryNames(data);
    final accounts = [
      for (final a in data.accounts)
        if (a.active) a.name,
    ];
    final cards = [
      for (final c in data.cards)
        if (c.active) c.name,
    ];
    final card =
        data.cardById[cardId]?.name ??
        (cards.isNotEmpty ? cards.first : 'Cartão principal');
    final account =
        data.accountById[accountId]?.name ??
        (accounts.isNotEmpty ? accounts.first : 'Conta corrente');
    final y = year ?? now.year;
    final names = people.isEmpty ? const ['Eu', 'Pessoa 2'] : people;

    // Configurações (acima do cabeçalho)
    final meta = <(String, Object, String)>[
      switch (layout) {
        ImportLayout.other => (
          'Tipo',
          ImportTarget.other.label,
          'Vai para Planejamento > Outras despesas',
        ),
        ImportLayout.shared => (
          'Tipo',
          ImportTarget.shared.label,
          'Lançamento no orçamento, dividido no grupo',
        ),
        _ => ('Tipo', ImportTarget.expenses.label, 'Lançamentos no orçamento'),
      },
      if (layout == ImportLayout.card) ...[
        ('Cartão', card, 'Todas as linhas vão para este cartão'),
        (
          'Data = mês da fatura',
          'Não',
          'Sim: a Data indica a fatura (01/12 = fatura de dezembro)',
        ),
      ],
      if (layout == ImportLayout.account)
        ('Conta', account, 'Todas as linhas vão para esta conta'),
      if (layout == ImportLayout.yearly)
        ('Ano', y, 'Ano das colunas Jan a Dez'),
      if (layout == ImportLayout.shared)
        ('Grupo', groupName.isEmpty ? 'Casa' : groupName, 'Grupo da divisão'),
    ];

    final columns = <_TplCol>[
      ...switch (layout) {
        ImportLayout.general => [
          for (final c in ImportColumn.values.take(10)) _TplCol.of(c),
        ],
        ImportLayout.card => [
          _TplCol.of(ImportColumn.date),
          _TplCol.of(ImportColumn.description),
          _TplCol.of(ImportColumn.amount),
          _TplCol.of(ImportColumn.category),
          _TplCol.of(ImportColumn.installments),
          _TplCol.of(ImportColumn.invoice),
          _TplCol.of(ImportColumn.status),
          _TplCol.of(ImportColumn.notes),
        ],
        ImportLayout.account => [
          _TplCol.of(ImportColumn.date),
          _TplCol.of(ImportColumn.description),
          _TplCol.of(ImportColumn.amount),
          _TplCol.of(ImportColumn.category),
          _TplCol.of(ImportColumn.dueDate),
          _TplCol.of(ImportColumn.installments),
          _TplCol.of(ImportColumn.status),
          _TplCol.of(ImportColumn.notes),
        ],
        ImportLayout.daily => [
          _TplCol.of(ImportColumn.date),
          _TplCol.of(ImportColumn.description),
          _TplCol.of(ImportColumn.amount),
          _TplCol.of(ImportColumn.payWith),
          _TplCol.of(ImportColumn.category),
          _TplCol.of(ImportColumn.notes),
        ],
        ImportLayout.yearly => [
          _TplCol.of(ImportColumn.description),
          _TplCol.of(ImportColumn.category),
          _TplCol.of(ImportColumn.payWith),
          _TplCol.of(ImportColumn.day),
          for (var m = 1; m <= 12; m++) _TplCol.month(m),
        ],
        ImportLayout.other => [
          _TplCol.of(ImportColumn.month),
          _TplCol.of(ImportColumn.description),
          _TplCol.of(ImportColumn.amount),
          _TplCol.of(ImportColumn.dueDate),
          for (final n in names) _TplCol.percent(n),
          _TplCol.of(ImportColumn.notes),
        ],
        ImportLayout.shared => [
          _TplCol.of(ImportColumn.date),
          _TplCol.of(ImportColumn.description),
          _TplCol.of(ImportColumn.amount),
          _TplCol.of(ImportColumn.category),
          _TplCol.of(ImportColumn.payWith),
          for (final n in names) _TplCol.percent(n),
          _TplCol.of(ImportColumn.notes),
        ],
      },
    ];
    final headerRow = meta.length + 1; // uma linha em branco antes

    void writeSheet(Sheet sheet, List<List<Object?>> rows) {
      for (var i = 0; i < meta.length; i++) {
        _put(sheet, 0, i, meta[i].$1, _boldStyle);
        _put(sheet, 1, i, meta[i].$2, _metaStyle);
        _put(sheet, 2, i, meta[i].$3, _noteStyle);
      }
      for (var c = 0; c < columns.length; c++) {
        final col = columns[c];
        _put(
          sheet,
          c,
          headerRow,
          col.header,
          col.required(layout) ? _headerStyle : _optionalHeaderStyle,
        );
        sheet.setColumnWidth(c, col.width);
      }
      sheet.setRowHeight(headerRow, 22);
      for (var r = 0; r < rows.length; r++) {
        for (var c = 0; c < rows[r].length; c++) {
          _put(sheet, c, headerRow + 1 + r, rows[r][c], columns[c].style);
        }
      }
    }

    writeSheet(book[dataSheet], const []);

    // Aba Exemplo
    String cat(String preferred) => cats.contains(preferred)
        ? preferred
        : (cats.isNotEmpty ? cats.first : '');
    final samples = [
      ('Supermercado', 412.37, cat('Alimentação > Mercado'), 1),
      ('Conta de luz', 189.90, cat('Moradia > Energia'), 5),
      ('Farmácia', 56.80, cat('Saúde'), 12),
    ];
    final first = DateTime(now.year, now.month, 1);
    final split = <List<double>>[
      [50, 50],
      [70, 30],
      [100, 0],
    ];
    final exRows = <List<Object?>>[
      for (var i = 0; i < samples.length; i++)
        [
          for (final col in columns)
            switch (col.kind) {
              _TplKind.month =>
                i == 1 || col.monthIndex <= 3 ? samples[i].$2 : null,
              _TplKind.percent => () {
                final k = names.indexOf(col.person);
                final p = split[i];
                if (names.length == 2) return k < 2 ? p[k] : null;
                return double.parse((100 / names.length).toStringAsFixed(2));
              }(),
              _TplKind.column => switch (col.column!) {
                ImportColumn.date => first.add(
                  Duration(days: samples[i].$4 - 1),
                ),
                ImportColumn.description => samples[i].$1,
                ImportColumn.amount => samples[i].$2,
                ImportColumn.category => samples[i].$3,
                ImportColumn.account => i == 1 ? account : '',
                ImportColumn.card => i == 1 ? '' : card,
                ImportColumn.payWith => i == 1 ? account : card,
                ImportColumn.installments => null,
                ImportColumn.status => i == 1 ? 'Pendente' : 'Concluída',
                ImportColumn.notes => i == 1 ? 'Vencimento dia 10' : '',
                ImportColumn.dueDate =>
                  i == 1 ? DateTime(now.year, now.month, 10) : null,
                ImportColumn.month =>
                  '${now.month.toString().padLeft(2, '0')}/${now.year}',
                ImportColumn.invoice => null,
                ImportColumn.day => samples[i].$4,
                ImportColumn.project || ImportColumn.group => '',
              },
            },
        ],
    ];
    writeSheet(book['Exemplo'], exRows);

    // Aba Instruções
    final help = book['Instruções'];
    help.setColumnWidth(0, 22);
    help.setColumnWidth(1, 14);
    help.setColumnWidth(2, 90);
    var row = 0;
    void line(List<Object?> cells, [CellStyle? style]) {
      for (var c = 0; c < cells.length; c++) {
        _put(help, c, row, cells[c], style);
      }
      row++;
    }

    line(['Importação de despesas · ${layout.label}'], _titleStyle);
    line([layout.hint]);
    line([
      'Preencha a aba "Despesas" (uma despesa por linha, abaixo do '
          'cabeçalho) e importe em Planejamento > Importar planilha.',
    ]);
    line([
      'Você confere tudo antes de gravar: linhas com erro são apontadas e '
          'possíveis duplicadas vêm desmarcadas.',
    ]);
    line([]);
    line(['Configuração', 'Valor', 'Para que serve'], _boldStyle);
    for (final m in meta) {
      line([m.$1, '${m.$2}', m.$3]);
    }
    line([]);
    line(['Coluna', 'Obrigatória', 'Como preencher'], _boldStyle);
    for (final c in columns.where((c) => c.kind != _TplKind.month)) {
      line([c.header, c.required(layout) ? 'Sim' : 'Não', c.help]);
    }
    if (layout == ImportLayout.yearly) {
      line([
        'Jan … Dez',
        'Sim',
        'Valor de cada mês. Cada mês preenchido vira uma despesa no dia '
            'informado (Dia) do ano da configuração "Ano".',
      ]);
    }
    line([]);
    line(['Dicas'], _boldStyle);
    line([
      'Não altere os nomes das colunas. A ordem pode mudar e colunas extras '
          'são ignoradas. As linhas de configuração acima do cabeçalho são '
          'opcionais.',
    ]);
    if (columns.any((c) => c.kind == _TplKind.percent)) {
      line([
        'Percentuais: uma coluna "% Nome" por pessoa. Pode digitar 40 ou '
            '40%. Na Compartilhada a soma deve dar 100%; vazio = divisão '
            'padrão do grupo. Em Outras despesas, "Eu" é você e nomes novos '
            'são cadastrados em Pessoas.',
      ]);
    }
    line([
      'Também é possível importar um arquivo .csv com as mesmas colunas '
          '(separado por ; ou ,).',
    ]);
    line([
      'Importar o mesmo arquivo duas vezes não duplica: lançamentos iguais '
          '(data, valor e descrição) vêm desmarcados.',
    ]);

    // Aba Listas
    final lists = book[listsSheet];
    final listCols = <String, List<String>>{
      'Categorias': cats,
      'Contas': accounts,
      'Cartões': cards,
      'Projetos': [
        for (final p in data.projects)
          if (!p.archived) p.name,
      ],
      'Status': [for (final s in TransactionStatus.values) s.label],
      'Pago com': [...cards, ...accounts],
    };
    var lc = 0;
    final letters = <String, String>{};
    for (final e in listCols.entries) {
      _put(lists, lc, 0, e.key, _headerStyle);
      for (var i = 0; i < e.value.length; i++) {
        _put(lists, lc, i + 1, e.value[i]);
      }
      lists.setColumnWidth(lc, 30);
      letters[e.key] = String.fromCharCode(65 + lc);
      lc++;
    }
    String? ref(String list) =>
        _listRef(letters[list]!, listCols[list]!.length);

    book.setDefaultSheet(dataSheet);
    final bytes = Uint8List.fromList(book.encode()!);
    final validations = <int, (String, String?, bool)>{};
    for (var c = 0; c < columns.length; c++) {
      final col = columns[c].column;
      final v = switch (col) {
        ImportColumn.category => (col!.header, ref('Categorias'), true),
        ImportColumn.account => (col!.header, ref('Contas'), false),
        ImportColumn.card => (col!.header, ref('Cartões'), false),
        ImportColumn.project => (col!.header, ref('Projetos'), false),
        ImportColumn.status => (col!.header, ref('Status'), false),
        ImportColumn.payWith => (col!.header, ref('Pago com'), false),
        _ => null,
      };
      if (v != null) validations[c] = v;
    }
    return _addValidations(bytes, validations, firstRow: headerRow + 2);
  }

  static final _metaStyle = CellStyle(
    bold: true,
    backgroundColorHex: ExcelColor.fromHexString('#FFFFF4CC'),
  );
  static final _noteStyle = CellStyle(
    italic: true,
    fontColorHex: ExcelColor.fromHexString('#FF6B7280'),
  );

  /// Nome do arquivo do modelo de cada layout.
  static String templateFileFor(ImportLayout layout) =>
      layout == ImportLayout.general
      ? templateFileName
      : 'modelo-importacao-${layout.slug}.xlsx';

  static String? _listRef(String col, int count) =>
      count == 0 ? null : '$listsSheet!\$$col\$2:\$$col\$${count + 1}';

  /// Categorias de despesa no formato usado na planilha.
  static List<String> _categoryNames(FinanceData data) {
    final out = <String>[];
    final expense = data.categories
        .where((c) => c.kind == CategoryKind.expense)
        .toList();
    for (final parent in expense.where((c) => c.parentId == null)) {
      out.add(parent.name);
      for (final child in expense.where((c) => c.parentId == parent.id)) {
        out.add('${parent.name} > ${child.name}');
      }
    }
    // Subcategorias órfãs (pai removido ou de outro tipo).
    for (final c in expense) {
      if (c.parentId != null &&
          !expense.any((p) => p.id == c.parentId && p.parentId == null)) {
        out.add(c.name);
      }
    }
    return out;
  }

  static void _put(
    Sheet sheet,
    int col,
    int row,
    Object? value, [
    CellStyle? style,
  ]) {
    final CellValue? v = switch (value) {
      null || '' => null,
      DateTime d => DateCellValue.fromDateTime(d),
      int i => IntCellValue(i),
      double x => DoubleCellValue(x),
      _ => TextCellValue('$value'),
    };
    if (v == null && style == null) return;
    sheet.updateCell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
      v,
      cellStyle:
          style ??
          switch (value) {
            DateTime() => _dateStyle,
            double() => _moneyStyle,
            _ => null,
          },
    );
  }

  /// O pacote `excel` não gera validação de dados; inserimos as listas
  /// suspensas diretamente no XML da aba "Despesas". [refs]: coluna →
  /// (título, referência da lista, aceita valor fora da lista).
  static Uint8List _addValidations(
    Uint8List xlsx,
    Map<int, (String, String?, bool)> refs, {
    int firstRow = 2,
  }) {
    try {
      final archive = ZipDecoder().decodeBytes(xlsx);
      final sheetPath = _sheetPath(archive, dataSheet);
      final file = sheetPath == null ? null : archive.findFile(sheetPath);
      if (file == null) return xlsx;
      var xml = utf8.decode(file.content as List<int>);
      if (xml.contains('<dataValidations')) return xlsx;
      final entries = refs.entries.where((e) => e.value.$2 != null).toList();
      if (entries.isEmpty) return xlsx;
      String colLetter(int i) => i < 26
          ? String.fromCharCode(65 + i)
          : String.fromCharCode(64 + i ~/ 26) +
                String.fromCharCode(65 + i % 26);
      final dv = StringBuffer('<dataValidations count="${entries.length}">');
      for (final e in entries) {
        final l = colLetter(e.key);
        // Categoria aceita nomes novos (aviso); as demais exigem item da lista.
        final style = e.value.$3 ? 'warning' : 'stop';
        dv.write(
          '<dataValidation type="list" allowBlank="1" showErrorMessage="1" '
          'errorStyle="$style" errorTitle="${e.value.$1}" '
          'error="Escolha um item da aba Listas." '
          'sqref="$l$firstRow:${l}5000"><formula1>${e.value.$2}</formula1>'
          '</dataValidation>',
        );
      }
      dv.write('</dataValidations>');
      // Ordem do schema: dataValidations vem depois de sheetData/mergeCells/
      // conditionalFormatting e antes de hyperlinks/printOptions/pageMargins.
      final anchors = [
        '<hyperlinks',
        '<printOptions',
        '<pageMargins',
        '<pageSetup',
        '<headerFooter',
        '<drawing',
        '<legacyDrawing',
        '<tableParts',
        '<extLst',
        '</worksheet>',
      ];
      final at = anchors
          .map(xml.indexOf)
          .where((i) => i >= 0)
          .fold<int>(-1, (a, b) => a < 0 || b < a ? b : a);
      if (at < 0) return xlsx;
      xml = xml.substring(0, at) + dv.toString() + xml.substring(at);

      final out = Archive();
      for (final f in archive.files) {
        if (f.name == sheetPath) {
          final data = utf8.encode(xml);
          out.addFile(ArchiveFile(f.name, data.length, data));
        } else {
          out.addFile(f);
        }
      }
      return Uint8List.fromList(ZipEncoder().encode(out)!);
    } catch (_) {
      return xlsx; // sem listas suspensas, mas o modelo continua válido
    }
  }

  static String? _sheetPath(Archive archive, String sheetName) {
    final wb = archive.findFile('xl/workbook.xml');
    final rels = archive.findFile('xl/_rels/workbook.xml.rels');
    if (wb == null || rels == null) return null;
    final wbXml = utf8.decode(wb.content as List<int>);
    final relsXml = utf8.decode(rels.content as List<int>);
    final sheetTag = RegExp(
      '<sheet [^>]*name="${RegExp.escape(sheetName)}"[^>]*>',
    ).firstMatch(wbXml)?.group(0);
    final rid = sheetTag == null
        ? null
        : RegExp(r'r:id="([^"]+)"').firstMatch(sheetTag)?.group(1);
    if (rid == null) return null;
    final rel = RegExp('<Relationship [^>]*Id="${RegExp.escape(rid)}"[^>]*>')
        .firstMatch(relsXml)
        ?.group(0);
    final target = rel == null
        ? null
        : RegExp(r'Target="([^"]+)"').firstMatch(rel)?.group(1);
    if (target == null) return null;
    return target.startsWith('/') ? target.substring(1) : 'xl/$target';
  }
}

/// Leitor mínimo de .xlsx (Office Open XML).
///
/// Lemos o XML diretamente em vez de usar o pacote `excel`, que falha com
/// arquivos válidos gerados por outras ferramentas (ex.: caminhos absolutos
/// nas relações). Devolvemos textos, números e booleanos; datas chegam como
/// número serial e são convertidas por [ExpenseSheetParser.parseDate].
class XlsxReader {
  XlsxReader._();

  static const _relNs =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

  /// Abas na ordem do arquivo → linhas (preenchidas até a última coluna).
  static Map<String, List<List<Object?>>> read(Uint8List bytes) {
    final zip = ZipDecoder().decodeBytes(bytes);
    String? text(String path) {
      final f = zip.findFile(path);
      return f == null ? null : utf8.decode(f.content as List<int>);
    }

    final wb = XmlDocument.parse(text('xl/workbook.xml')!);
    final rels = XmlDocument.parse(
      text('xl/_rels/workbook.xml.rels') ?? '<r/>',
    );
    final targets = <String, String>{
      for (final r in rels.findAllElements('Relationship'))
        r.getAttribute('Id')!: r.getAttribute('Target')!,
    };

    final shared = <String>[];
    final ss = text('xl/sharedStrings.xml');
    if (ss != null) {
      for (final si in XmlDocument.parse(ss).findAllElements('si')) {
        shared.add(_runText(si));
      }
    }

    final out = <String, List<List<Object?>>>{};
    for (final sheet in wb.findAllElements('sheet')) {
      final name = sheet.getAttribute('name') ?? 'Planilha';
      final rid =
          sheet.getAttribute('id', namespace: _relNs) ??
          sheet.getAttribute('r:id');
      var target = targets[rid];
      if (target == null) continue;
      target = target.startsWith('/')
          ? target.substring(1)
          : 'xl/${target.replaceFirst(RegExp(r'^\./'), '')}';
      final xml = text(target);
      if (xml == null) continue;
      out[name] = _rows(XmlDocument.parse(xml), shared);
    }
    return out;
  }

  static String _runText(XmlElement e) =>
      e.findAllElements('t').map((t) => t.innerText).join();

  static List<List<Object?>> _rows(XmlDocument doc, List<String> shared) {
    final rows = <List<Object?>>[];
    var nextRow = 0;
    for (final row in doc.findAllElements('row')) {
      final r = int.tryParse(row.getAttribute('r') ?? '');
      final rowIdx = r != null ? r - 1 : nextRow;
      nextRow = rowIdx + 1;
      if (rowIdx >= 20000) break;
      while (rows.length <= rowIdx) {
        rows.add([]);
      }
      final cells = rows[rowIdx];
      var nextCol = 0;
      for (final c in row.findElements('c')) {
        final ref = c.getAttribute('r');
        final col = ref == null ? nextCol : _colIndex(ref);
        nextCol = col + 1;
        if (col > 200) continue;
        final value = _cellValue(c, shared);
        if (value == null) continue;
        while (cells.length <= col) {
          cells.add(null);
        }
        cells[col] = value;
      }
    }
    return rows;
  }

  static int _colIndex(String ref) {
    var n = 0;
    for (final ch in ref.codeUnits) {
      if (ch < 65 || ch > 90) break; // até o primeiro dígito
      n = n * 26 + (ch - 64);
    }
    return n - 1;
  }

  static Object? _cellValue(XmlElement c, List<String> shared) {
    final type = c.getAttribute('t');
    final v = c.getElement('v')?.innerText;
    switch (type) {
      case 's':
        final i = int.tryParse(v ?? '');
        return i != null && i < shared.length ? shared[i] : null;
      case 'inlineStr':
        final isEl = c.getElement('is');
        return isEl == null ? null : _runText(isEl);
      case 'str':
        return v;
      case 'b':
        return v == '1';
      case 'e':
        return null;
      case 'd':
        return v == null ? null : DateTime.tryParse(v);
      default:
        if (v == null || v.isEmpty) return null;
        final n = num.tryParse(v);
        if (n == null) return v;
        return n is double && n == n.roundToDouble() && n.abs() < 1e15
            ? n.toInt()
            : n;
    }
  }
}

/// Layouts de planilha oferecidos para download.
enum ImportLayout {
  general(
    'Geral',
    'geral',
    'Todas as colunas: data, conta ou cartão, parcelas, projeto e status.',
  ),
  card(
    'Um cartão',
    'cartao',
    'Compras de um cartão. Informe a fatura (mm/aaaa) se quiser escolher em '
        'qual fatura cada compra entra.',
  ),
  account(
    'Uma conta',
    'conta',
    'Despesas de uma conta (Conta X, Conta Y…), com vencimento opcional.',
  ),
  daily(
    'Por dia',
    'por-dia',
    'Um diário de gastos: data, descrição, valor e com o que pagou.',
  ),
  yearly(
    'Ano inteiro (mês a mês)',
    'ano',
    'Uma linha por despesa e uma coluna por mês (Jan a Dez): importa o ano '
        'todo de uma vez.',
  ),
  other(
    'Despesas diversas',
    'outras-despesas',
    'Vai para Outras despesas, com o percentual de cada pessoa.',
  ),
  shared(
    'Compartilhada',
    'compartilhada',
    'Despesas divididas com um grupo, com o percentual de cada participante.',
  );

  final String label;
  final String slug;
  final String hint;
  const ImportLayout(this.label, this.slug, this.hint);
}

enum _TplKind { column, percent, month }

/// Uma coluna do modelo.
class _TplCol {
  final _TplKind kind;
  final ImportColumn? column;
  final String person;
  final int monthIndex;
  const _TplCol._(
    this.kind, {
    this.column,
    this.person = '',
    this.monthIndex = 0,
  });

  factory _TplCol.of(ImportColumn c) => _TplCol._(_TplKind.column, column: c);
  factory _TplCol.percent(String name) =>
      _TplCol._(_TplKind.percent, person: name);
  factory _TplCol.month(int m) => _TplCol._(_TplKind.month, monthIndex: m);

  static const _months = [
    'Jan',
    'Fev',
    'Mar',
    'Abr',
    'Mai',
    'Jun',
    'Jul',
    'Ago',
    'Set',
    'Out',
    'Nov',
    'Dez',
  ];

  String get header => switch (kind) {
    _TplKind.column => column!.header,
    _TplKind.percent => '% $person',
    _TplKind.month => _months[monthIndex - 1],
  };

  bool required(ImportLayout layout) => switch (kind) {
    _TplKind.month => true,
    _TplKind.percent => false,
    _TplKind.column => switch (column!) {
      ImportColumn.description => true,
      ImportColumn.date => layout != ImportLayout.other,
      ImportColumn.amount => true,
      ImportColumn.month => layout == ImportLayout.other,
      ImportColumn.payWith =>
        layout == ImportLayout.daily || layout == ImportLayout.yearly,
      _ => false,
    },
  };

  double get width => switch (kind) {
    _TplKind.month => 11,
    _TplKind.percent => 12,
    _TplKind.column => switch (column!) {
      ImportColumn.description || ImportColumn.notes => 34,
      ImportColumn.category => 26,
      ImportColumn.account ||
      ImportColumn.card ||
      ImportColumn.payWith ||
      ImportColumn.project => 22,
      ImportColumn.installments || ImportColumn.day => 10,
      _ => 13,
    },
  };

  CellStyle? get style => switch (kind) {
    _TplKind.month => SpreadsheetIO._moneyStyle,
    _ => null,
  };

  String get help => switch (kind) {
    _TplKind.percent => 'Percentual de $person (ex.: 40 ou 40%). Vazio = 0.',
    _TplKind.month => 'Valor do mês.',
    _TplKind.column => switch (column!) {
      ImportColumn.date =>
        'Data da compra/pagamento, no formato dd/mm/aaaa. No cartão, a fatura '
            'é definida pelo fechamento do cartão (ou pela coluna Fatura).',
      ImportColumn.description =>
        'Texto livre. Ex.: Supermercado, Conta de luz.',
      ImportColumn.amount =>
        'Valor em reais, ex.: 1234,56. Negativos são aceitos (o sinal é '
            'ignorado). Se for parcelado, informe o valor TOTAL da compra.',
      ImportColumn.category =>
        'Nome da categoria ou "Categoria > Subcategoria" (veja a aba Listas). '
            'Se não existir, será criada (opção na tela de importação). '
            'Vazio = Outras despesas.',
      ImportColumn.account =>
        'Nome da conta, exatamente como cadastrada no app. Preencha Conta OU '
            'Cartão. Se ambos ficarem vazios, é usada a conta ou cartão padrão '
            'escolhido na importação.',
      ImportColumn.card =>
        'Nome do cartão (ou os 4 últimos dígitos), como cadastrado no app.',
      ImportColumn.payWith =>
        'Nome do cartão ou da conta usada no pagamento (veja a aba Listas).',
      ImportColumn.installments =>
        'Número de parcelas (2 a 120). Vazio ou 1 = à vista. As parcelas são '
            'geradas como em uma compra parcelada.',
      ImportColumn.project => 'Nome de um projeto existente (opcional).',
      ImportColumn.status =>
        'Concluída, Pendente, Planejada ou Cancelada. Vazio = Concluída (ou '
            'Planejada se a data for futura, em conta).',
      ImportColumn.notes => 'Texto livre (opcional).',
      ImportColumn.invoice =>
        'Opcional. Mês da fatura (mm/aaaa, ex.: 12/2026). Se preenchido, a '
            'compra entra nessa fatura; sem Data, usa o último dia de compra '
            'dela.',
      ImportColumn.dueDate =>
        'Opcional. Data de vencimento (dd/mm/aaaa) ou só o dia (ex.: 10).',
      ImportColumn.month => 'Mês de referência (mm/aaaa, ex.: 12/2026).',
      ImportColumn.group => 'Nome do grupo compartilhado.',
      ImportColumn.day =>
        'Dia do mês em que a despesa acontece (1 a 31). Vazio = dia 1.',
    },
  };
}
