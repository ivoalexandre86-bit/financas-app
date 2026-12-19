import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../data/spreadsheet_io.dart';
import '../../../domain/engine/billing_cycle.dart';
import '../../../domain/import/expense_import.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../app_shell.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/plan_upsell.dart';
import '../cards/invoice_details_screen.dart';

enum _RowFilter { all, selected, issues }

SharedController? _sharedOf(BuildContext context) {
  try {
    return Provider.of<SharedController>(context, listen: false);
  } catch (_) {
    return null;
  }
}

/// Importação de despesas em massa a partir de uma planilha (.xlsx/.csv):
/// baixar um modelo (vários layouts) → selecionar o arquivo → conferir a
/// prévia → importar como Despesas, Outras despesas ou Compartilhadas.
class ExpenseImportScreen extends StatefulWidget {
  /// Embutida como aba de uma central: sem Scaffold AppBar próprio.
  final bool embedded;
  const ExpenseImportScreen({super.key, this.embedded = false});

  @override
  State<ExpenseImportScreen> createState() => _ExpenseImportScreenState();
}

class _ExpenseImportScreenState extends State<ExpenseImportScreen> {
  String? fileName;
  ExpenseSheetParseResult? parsed;
  ExpenseImportPlan? plan;
  ExpenseImportOptions options = const ExpenseImportOptions();

  /// Linhas da planilha, com as edições feitas na prévia.
  List<ExpenseSheetRow> rows = [];

  /// Seleções feitas pelo usuário (linha → marcada), preservadas quando as
  /// opções mudam e a prévia é recalculada.
  final Map<int, bool> overrides = {};
  _RowFilter filter = _RowFilter.all;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final fc = context.read<FinanceController>();
    options = ExpenseImportOptions(
      defaultAccountId: fc.activeAccounts.firstOrNull?.id,
    );
  }

  List<ShareGroup> get _groups => _sharedOf(context)?.groups ?? const [];

  void _replan() {
    final p = parsed;
    if (p == null || p.fatalError != null) {
      plan = null;
      return;
    }
    final fc = context.read<FinanceController>();
    final shared = _sharedOf(context);
    final newPlan = ExpenseImportPlanner.plan(
      rows,
      fc.data,
      options,
      today: fc.engine.today,
      rules: fc.categoryRules,
      people: fc.people,
      otherEntries: fc.otherEntries,
      groups: _groups,
      sharedUserId: shared?.me ?? '',
    );
    for (final i in newPlan.items) {
      final o = overrides[i.row.key];
      if (o != null && i.isValid) i.selected = o;
    }
    plan = newPlan;
  }

  void _setOptions(ExpenseImportOptions o) => setState(() {
    options = o;
    _replan();
  });

  Future<void> _downloadTemplate() async {
    final fc = context.read<FinanceController>();
    final req = await showDialog<_TemplateRequest>(
      context: context,
      builder: (_) => _TemplateDialog(
        fc: fc,
        groups: _groups,
        me: _sharedOf(context)?.me ?? '',
      ),
    );
    if (req == null || !mounted) return;
    setState(() => busy = true);
    try {
      final bytes = SpreadsheetIO.buildTemplate(
        fc.data,
        today: fc.engine.today,
        layout: req.layout,
        cardId: req.cardId,
        accountId: req.accountId,
        year: req.year,
        groupName: req.groupName,
        people: req.people,
      );
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Salvar modelo de importação',
        fileName: SpreadsheetIO.templateFileFor(req.layout),
        bytes: bytes,
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
      );
      if (mounted && uri != null) showMessage(context, 'Modelo salvo');
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          'Não foi possível salvar o modelo: $e',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickFile() async {
    setState(() => busy = true);
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: 'Selecione a planilha de despesas',
        type: FileType.custom,
        allowedExtensions: const ['xlsx', 'csv'],
      );
      if (file == null || !mounted) return;
      final bytes = await file.xFile.readAsBytes();
      final rows = SpreadsheetIO.readTable(bytes, file.name);
      if (!mounted) return;
      final fc = context.read<FinanceController>();
      overrides.clear();
      filter = _RowFilter.all;
      fileName = file.name;
      parsed = ExpenseSheetParser.parse(rows, today: fc.engine.today);
      this.rows = [...parsed!.rows];
      if (parsed!.fatalError == null) {
        options = ExpenseImportOptions.fromSheet(
          parsed!,
          fc.data,
          groups: _groups,
          fallback: ExpenseImportOptions(
            defaultAccountId: fc.activeAccounts.firstOrNull?.id,
            dateIsInvoiceMonth: options.dateIsInvoiceMonth,
            createMissingCategories: options.createMissingCategories,
          ),
        );
      }
      _replan();
    } on FormatException catch (e) {
      fileName = null;
      parsed = null;
      plan = null;
      if (mounted) showMessage(context, e.message, error: true);
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          'Não foi possível abrir o arquivo: $e',
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Abandona a importação: nada é gravado e volta ao início.
  Future<void> _cancel() async {
    final edited = overrides.isNotEmpty;
    if (plan != null) {
      final ok = await confirmDialog(
        context,
        title: 'Cancelar a importação?',
        message:
            'Nada desta planilha será gravado'
            '${edited ? ' e as edições feitas aqui serão perdidas' : ''}.',
        confirm: 'Cancelar importação',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      fileName = null;
      parsed = null;
      plan = null;
      rows = [];
      overrides.clear();
      filter = _RowFilter.all;
    });
  }

  /// Nomes para os campos de percentual (participantes do grupo ou
  /// pessoas cadastradas).
  List<String> _peopleFor(ExpenseImportItem? item) {
    final fc = context.read<FinanceController>();
    final names = <String>[];
    switch (options.target) {
      case ImportTarget.shared:
        final gid = item?.groupId ?? options.defaultGroupId;
        final g = _groups.where((g) => g.id == gid).firstOrNull;
        final me = _sharedOf(context)?.me;
        if (g != null) {
          for (final id in g.splitIds) {
            names.add(id == me ? 'Eu' : g.nameOf(id));
          }
        }
      case ImportTarget.other:
        for (final p in fc.people) {
          names.add(p.isMe ? 'Eu' : p.name);
        }
      case ImportTarget.expenses:
        break;
    }
    for (final n in parsed?.percentPeople ?? const <String>[]) {
      if (!names.any((x) => normalizeKey(x) == normalizeKey(n)) &&
          !(ExpenseImportPlanner.meNames.contains(normalizeKey(n)) &&
              names.contains('Eu'))) {
        names.add(n);
      }
    }
    return names;
  }

  void _replaceRows(Map<int, ExpenseSheetRow> changed) => setState(() {
    rows = [for (final r in rows) changed[r.key] ?? r];
    for (final k in changed.keys) {
      overrides[k] = true;
    }
    _replan();
  });

  Future<void> _editRow(ExpenseImportItem item) async {
    final fc = context.read<FinanceController>();
    final edited = await showDialog<ExpenseSheetRow>(
      context: context,
      builder: (_) => _RowEditDialog(
        row: item.row,
        fc: fc,
        target: options.target,
        people: _peopleFor(item),
        usesCard: item.cardId != null || options.defaultCardId != null,
      ),
    );
    if (edited == null || !mounted) return;
    _replaceRows({edited.key: edited});
  }

  /// Define os percentuais de várias linhas de uma vez.
  Future<void> _bulkPercents() async {
    final p = plan;
    if (p == null) return;
    final people = _peopleFor(null);
    final withError = {
      for (final i in p.items)
        if (i.errors.any((e) => e.toLowerCase().contains('percentua')))
          i.row.key,
    };
    final r = await showDialog<(Map<String, double>, bool)>(
      context: context,
      builder: (_) => _BulkPercentDialog(
        people: people,
        errorCount: withError.length,
        total: rows.length,
        mustSum100: options.target == ImportTarget.shared,
      ),
    );
    if (r == null || !mounted) return;
    final (pct, onlyErrors) = r;
    _replaceRows({
      for (final row in rows)
        if (!onlyErrors || withError.contains(row.key))
          row.key: row.copyWith(
            percents: pct,
            errors: [
              for (final e in row.errors)
                if (!e.startsWith('Percentual inválido')) e,
            ],
          ),
    });
  }

  Future<void> _import() async {
    final p = plan;
    if (p == null) return;
    final count = p.selected.length;
    final newCats = p.newCategoryNames;
    final newPeople = p.newPeopleNames;
    final where = switch (p.target) {
      ImportTarget.expenses => '',
      ImportTarget.other => ' em Outras despesas',
      ImportTarget.shared => ' como compartilhadas',
    };
    final ok = await confirmDialog(
      context,
      title: 'Importar $count ${count == 1 ? 'despesa' : 'despesas'}$where?',
      message:
          'Total de ${p.selectedTotal.format()}.'
          '${newCats.isEmpty ? '' : '\nCategorias novas: ${newCats.join(', ')}.'}'
          '${newPeople.isEmpty ? '' : '\nPessoas novas: ${newPeople.join(', ')}.'}'
          '\nVocê pode editar ou excluir os lançamentos depois.',
      confirm: 'Importar',
    );
    if (!ok || !mounted) return;
    setState(() => busy = true);
    final fc = context.read<FinanceController>();
    final shared = _sharedOf(context);
    try {
      final ExpenseImportBatch batch;
      var shareErrors = <String>[];
      if (p.target == ImportTarget.other) {
        batch = await fc.importOtherEntries(p);
      } else {
        batch = await fc.importExpenses(p);
        if (p.target == ImportTarget.shared && shared != null) {
          shareErrors = await _share(shared, batch);
        }
      }
      if (!mounted) return;
      setState(() => busy = false);
      await _showSummary(fc, batch, p.target, shareErrors);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        showMessage(
          context,
          e is ArgumentError ? '${e.message}' : 'Falha ao importar: $e',
          error: true,
        );
      }
    }
  }

  /// Compartilha cada lançamento importado no grupo da sua linha.
  Future<List<String>> _share(
    SharedController shared,
    ExpenseImportBatch batch,
  ) async {
    final errors = <String>[];
    for (final (tx, item) in batch.shares) {
      final g = shared.group(item.groupId);
      final cat = g?.category(item.shareCategoryId);
      if (g == null || cat == null) {
        errors.add('${tx.description}: grupo não encontrado');
        continue;
      }
      try {
        await shared.shareTransaction(
          tx,
          group: g,
          category: cat,
          override: item.shareOverride,
        );
      } catch (e) {
        errors.add('${tx.description}: ${e is ArgumentError ? e.message : e}');
      }
    }
    // Compras no cartão vinculado ao grupo entram sozinhas no grupo com a
    // divisão padrão; nesse caso o servidor mantém a divisão já gravada.
    // Aplica agora os % da planilha onde ficaram diferentes.
    errors.addAll(
      await _applySplits(shared, [
        for (final (tx, item) in batch.shares)
          if (item.shareOverride != null) (tx, item.shareOverride!),
      ]),
    );
    return errors;
  }

  static bool _sameSplit(SharedExpense e, Map<String, int> want) {
    final have = {
      for (final a in e.allocations)
        if (a.bp > 0) a.userId: a.bp,
    };
    final w = {
      for (final x in want.entries)
        if (x.value > 0) x.key: x.value,
    };
    return have.length == w.length &&
        w.entries.every((x) => have[x.key] == x.value);
  }

  /// Grava a divisão [want] nas despesas compartilhadas dos lançamentos.
  Future<List<String>> _applySplits(
    SharedController shared,
    List<(FinTransaction, Map<String, int>)> list,
  ) async {
    if (list.isEmpty) return const [];
    final errors = <String>[];
    await shared.refresh();
    for (final (tx, want) in list) {
      final e = shared.expenseForTx(tx);
      if (e == null) {
        errors.add('${tx.description}: não entrou no grupo');
        continue;
      }
      if (_sameSplit(e, want)) continue;
      try {
        await shared.updateExpense(e, override: want);
      } catch (err) {
        errors.add(
          '${tx.description}: ${err is ArgumentError ? err.message : err}',
        );
      }
    }
    return errors;
  }

  /// Lançamentos já gravados iguais às linhas duplicadas (compartilhadas com
  /// % na planilha), para corrigir a divisão deles.
  List<(FinTransaction, Map<String, int>)> _existingSplits(
    ExpenseImportPlan p,
  ) {
    final fc = context.read<FinanceController>();
    final shared = _sharedOf(context);
    if (shared == null || p.target != ImportTarget.shared) return const [];
    final out = <(FinTransaction, Map<String, int>)>[];
    final used = <String>{};
    for (final i in p.items) {
      final want = i.shareOverride;
      if (!i.possibleDuplicate || want == null || i.date == null) continue;
      final tx = fc.data.transactions
          .where(
            (t) =>
                !used.contains(t.id) &&
                t.type == TransactionType.expense &&
                t.status != TransactionStatus.cancelled &&
                t.installmentGroupId == null &&
                Dates.dateOnly(t.date) == i.date &&
                t.amount == i.row.amount &&
                normalizeKey(t.description) == normalizeKey(i.row.description),
          )
          .firstOrNull;
      if (tx == null) continue;
      final e = shared.expenseForTx(tx);
      if (e != null && _sameSplit(e, want)) continue;
      used.add(tx.id);
      out.add((tx, want));
    }
    return out;
  }

  Future<void> _fixExistingSplits(
    List<(FinTransaction, Map<String, int>)> list,
  ) async {
    final shared = _sharedOf(context);
    if (shared == null) return;
    final ok = await confirmDialog(
      context,
      title: 'Corrigir a divisão de ${list.length} já importadas?',
      message:
          'As despesas compartilhadas desses lançamentos passam a usar os % '
          'da planilha (como estão nesta prévia).',
      confirm: 'Corrigir',
    );
    if (!ok || !mounted) return;
    setState(() => busy = true);
    final errors = await _applySplits(shared, list);
    if (!mounted) return;
    setState(() => busy = false);
    showMessage(
      context,
      errors.isEmpty
          ? 'Divisão corrigida em ${list.length} despesas'
          : '${list.length - errors.length} corrigidas; ${errors.length} com '
                'erro: ${errors.take(3).join('; ')}',
      error: errors.isNotEmpty,
    );
  }

  /// Onde as despesas foram parar (cartões e faturas, contas e meses).
  Future<void> _showSummary(
    FinanceController fc,
    ExpenseImportBatch batch,
    ImportTarget target,
    List<String> shareErrors,
  ) async {
    final data = fc.data;
    final lines = <String>[];
    final invoiceLinks = <(String, YearMonth, String)>[];
    String range(List<YearMonth> ms) {
      ms.sort();
      return ms.first == ms.last
          ? ms.first.shortLabel
          : '${ms.first.shortLabel} a ${ms.last.shortLabel}';
    }

    if (target == ImportTarget.other) {
      final months = [for (final e in batch.otherEntries) e.month];
      lines.add(
        '${batch.otherEntries.length} em Outras despesas · ${range(months)}',
      );
    } else {
      final byCard = <String, List<YearMonth>>{};
      final byAccount = <String, List<YearMonth>>{};
      for (final t in batch.transactions) {
        final card = data.cardById[t.cardId];
        if (card != null) {
          byCard
              .putIfAbsent(card.id, () => [])
              .add(BillingCycle.invoiceForTransaction(card, t));
        } else if (t.accountId != null) {
          byAccount
              .putIfAbsent(t.accountId!, () => [])
              .add(YearMonth.of(t.date));
        }
      }
      for (final e in byCard.entries) {
        final card = data.cardById[e.key]!;
        final n = e.value.length;
        final first = ([...e.value]..sort()).first;
        lines.add(
          '${card.name}: $n ${n == 1 ? 'compra' : 'compras'} · '
          '${e.value.toSet().length == 1 ? 'fatura' : 'faturas'} ${range(e.value)}',
        );
        invoiceLinks.add((card.id, first, card.name));
      }
      for (final e in byAccount.entries) {
        final n = e.value.length;
        lines.add(
          '${data.accountById[e.key]?.name ?? 'Conta'}: $n '
          '${n == 1 ? 'despesa' : 'despesas'} · ${range(e.value)}',
        );
      }
      if (target == ImportTarget.shared) {
        final ok = batch.shares.length - shareErrors.length;
        lines.add(
          '$ok ${ok == 1 ? 'compartilhada' : 'compartilhadas'} no grupo',
        );
      }
    }
    if (!mounted) return;
    final open = await showDialog<(String, YearMonth, String)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          '${batch.rowCount} ${batch.rowCount == 1 ? 'despesa importada' : 'despesas importadas'}',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('• $l'),
                ),
              if (invoiceLinks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Compras no cartão aparecem na fatura do mês acima (em '
                    'Faturas, escolha o mês no filtro).',
                    style: context.text.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                  ),
                ),
              for (final e in shareErrors.take(5))
                _Issue(e, Icons.error_outline, context.colors.error),
              if (shareErrors.length > 5)
                Text('… e mais ${shareErrors.length - 5} com erro'),
            ],
          ),
        ),
        actions: [
          for (final l in invoiceLinks.take(2))
            TextButton(
              onPressed: () => Navigator.pop(context, l),
              child: Text('Abrir fatura ${l.$2.shortLabel}'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (open != null) {
      nav.pushReplacement(
        MaterialPageRoute(
          builder: (_) => InvoiceDetailsScreen(cardId: open.$1, month: open.$2),
        ),
      );
      return;
    }
    // Aberta pelo menu lateral não há para onde voltar.
    if (nav.canPop()) {
      nav.pop();
    } else {
      AppShell.goTo(
        context,
        target == ImportTarget.other
            ? 'other-entries'
            : target == ImportTarget.shared
            ? 'shared'
            : invoiceLinks.isNotEmpty
            ? 'invoices'
            : 'transactions',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isGratisPlan(context)) {
      return Scaffold(
        appBar: widget.embedded
            ? null
            : AppBar(
                leading: ShellMenuButton.maybe(context),
                title: const Text('Importar despesas'),
              ),
        body: EmptyState(
          icon: Icons.workspace_premium_outlined,
          title: 'Importar planilha é do plano Básico',
          message:
              'Lance dezenas de despesas de uma vez a partir de uma planilha '
              '(.xlsx ou .csv). No plano Grátis, os lançamentos são feitos um '
              'a um no app.',
          actionLabel: 'Ver planos',
          onAction: () => openSubscription(context),
        ),
      );
    }
    final p = plan;
    final body = p == null ? _intro(context) : _preview(context, p);
    final bottomBar = p == null
        ? null
        : SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    key: const ValueKey('import-cancel-bottom'),
                    onPressed: busy ? null : _cancel,
                    icon: const Icon(Icons.close),
                    label: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: busy || p.selected.isEmpty ? null : _import,
                      icon: const Icon(Icons.download_done),
                      label: Text(
                        p.selected.isEmpty
                            ? 'Nenhuma despesa selecionada'
                            : 'Importar ${p.selected.length} · ${p.selectedTotal.format()}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
    if (widget.embedded) {
      // Embutida: a central já fornece AppBar/TabBar. As ações (cancelar,
      // trocar arquivo) e o progresso de carregamento viram controles inline
      // no topo; a barra Importar/Cancelar continua como bottomNavigationBar.
      return Scaffold(
        body: Column(
          children: [
            if (busy) const LinearProgressIndicator(minHeight: 2),
            if (parsed != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      key: const ValueKey('import-cancel'),
                      tooltip: 'Cancelar importação',
                      icon: const Icon(Icons.close),
                      onPressed: busy ? null : _cancel,
                    ),
                    IconButton(
                      tooltip: 'Escolher outro arquivo',
                      icon: const Icon(Icons.upload_file),
                      onPressed: busy ? null : _pickFile,
                    ),
                  ],
                ),
              ),
            Expanded(child: body),
          ],
        ),
        bottomNavigationBar: bottomBar,
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Importar despesas'),
        actions: [
          if (parsed != null)
            IconButton(
              key: const ValueKey('import-cancel'),
              tooltip: 'Cancelar importação',
              icon: const Icon(Icons.close),
              onPressed: busy ? null : _cancel,
            ),
          if (parsed != null)
            IconButton(
              tooltip: 'Escolher outro arquivo',
              icon: const Icon(Icons.upload_file),
              onPressed: busy ? null : _pickFile,
            ),
        ],
        bottom: busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: body,
      bottomNavigationBar: bottomBar,
    );
  }

  // ---------------------------------------------------------------------------
  // Passo 1: instruções

  Widget _intro(BuildContext context) {
    final fatal = parsed?.fatalError;
    Widget step(int n, String title, String text, [Widget? action]) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: context.colors.primaryContainer,
            child: Text('$n', style: context.text.labelLarge),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: context.text.titleSmall),
                const SizedBox(height: 2),
                Text(
                  text,
                  style: context.text.bodySmall?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
                if (action != null) ...[const SizedBox(height: 8), action],
              ],
            ),
          ),
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        if (fatal != null) ...[
          _Banner(
            icon: Icons.error_outline,
            color: context.colors.error,
            text: '${fileName ?? 'Arquivo'}: $fatal',
          ),
          const SizedBox(height: 12),
        ],
        SectionCard(
          title: 'Como funciona',
          child: Column(
            children: [
              step(
                1,
                'Baixe um modelo',
                'Escolha o layout: geral, um cartão, uma conta, por dia, ano '
                    'inteiro (mês a mês), despesas diversas ou compartilhada '
                    '(com o % de cada um). A planilha vem com listas das suas '
                    'categorias, contas e cartões, instruções e exemplos.',
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    onPressed: busy ? null : _downloadTemplate,
                    icon: const Icon(Icons.file_download_outlined),
                    label: const Text('Baixar modelo (.xlsx)'),
                  ),
                ),
              ),
              step(
                2,
                'Preencha uma despesa por linha',
                'Na aba "Despesas", abaixo do cabeçalho. As linhas de '
                    'configuração no topo (cartão, conta, grupo, ano) valem '
                    'para todas as linhas.',
              ),
              step(
                3,
                'Selecione o arquivo e confira',
                'Aceita .xlsx ou .csv. Você revisa cada linha antes de gravar '
                    'e vê em qual fatura cada compra no cartão vai entrar.',
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: busy ? null : _pickFile,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Selecionar arquivo'),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SectionCard(
          title: 'Layouts',
          child: Column(
            children: [
              for (final l in ImportLayout.values)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 140,
                        child: Text(
                          l.label,
                          style: context.text.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          l.hint,
                          style: context.text.bodySmall?.copyWith(
                            color: context.fin.subtle,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const _ImportHistory(),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Passo 2: prévia

  Widget _preview(BuildContext context, ExpenseImportPlan p) {
    final fc = context.watch<FinanceController>();
    final invalid = p.invalid.length;
    final dups = p.duplicates.length;
    final newCats = p.newCategoryNames;
    final items = switch (filter) {
      _RowFilter.all => p.items,
      _RowFilter.selected => p.selected.toList(),
      _RowFilter.issues =>
        p.items.where((i) => !i.isValid || i.warnings.isNotEmpty).toList(),
    };
    final issues = p.items
        .where((i) => !i.isValid || i.warnings.isNotEmpty)
        .length;
    final selectable = p.valid.toList();
    final allSelected =
        selectable.isNotEmpty && selectable.every((i) => i.selected);
    final target = options.target;
    final groups = _groups;
    final usesCard =
        target != ImportTarget.other &&
        (options.defaultCardId != null || p.items.any((i) => i.cardId != null));
    final sourceValue = options.defaultCardId != null
        ? 'card:${options.defaultCardId}'
        : options.defaultAccountId != null
        ? 'acc:${options.defaultAccountId}'
        : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        SectionCard(
          title: fileName,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  Pill(
                    '${p.items.length} ${p.items.length == 1 ? 'despesa' : 'despesas'}',
                    color: context.colors.primary,
                    icon: Icons.table_rows_outlined,
                  ),
                  Pill(
                    '${p.valid.length} válidas',
                    color: context.fin.positive,
                    icon: Icons.check_circle_outline,
                  ),
                  if (invalid > 0)
                    Pill(
                      '$invalid com erro',
                      color: context.colors.error,
                      icon: Icons.error_outline,
                    ),
                  if (dups > 0)
                    Pill(
                      '$dups possíveis duplicadas',
                      color: context.fin.warning,
                      icon: Icons.content_copy,
                    ),
                  if (parsed!.monthly)
                    Pill(
                      'Mês a mês',
                      color: context.colors.secondary,
                      icon: Icons.calendar_view_month,
                    ),
                ],
              ),
              if (p.items.isEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Nenhuma despesa encontrada. Preencha a aba "Despesas" '
                  'abaixo do cabeçalho.',
                  style: context.text.bodyMedium,
                ),
              ],
              if (_existingSplits(p) case final fix when fix.isNotEmpty) ...[
                const SizedBox(height: 12),
                _Banner(
                  icon: Icons.call_split,
                  color: context.colors.primary,
                  text:
                      '${fix.length} já importadas estão com a divisão '
                      'diferente da planilha.',
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('import-fix-splits'),
                    onPressed: busy ? null : () => _fixExistingSplits(fix),
                    icon: const Icon(Icons.percent),
                    label: Text('Corrigir a divisão das ${fix.length}'),
                  ),
                ),
              ],
              if (parsed!.ignoredColumns.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Colunas ignoradas: ${parsed!.ignoredColumns.join(', ')}',
                  style: context.text.bodySmall?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text('Importar como', style: context.text.labelLarge),
              const SizedBox(height: 6),
              SegmentedButton<ImportTarget>(
                showSelectedIcon: false,
                segments: [
                  for (final t in ImportTarget.values)
                    ButtonSegment(value: t, label: Text(t.label)),
                ],
                selected: {target},
                onSelectionChanged: (s) =>
                    _setOptions(options.copyWith(target: s.first)),
              ),
              const SizedBox(height: 4),
              Text(
                target.hint,
                style: context.text.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
              const SizedBox(height: 12),
              if (target != ImportTarget.other)
                DropdownButtonFormField<String?>(
                  initialValue: sourceValue,
                  key: ValueKey('src-$sourceValue'),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText:
                        'Cartão ou conta (linhas sem conta e sem cartão)',
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Nenhum')),
                    for (final c in fc.data.cards.where((c) => c.active))
                      DropdownMenuItem(
                        value: 'card:${c.id}',
                        child: Text('Cartão · ${c.name}'),
                      ),
                    for (final a in fc.activeAccounts)
                      DropdownMenuItem(
                        value: 'acc:${a.id}',
                        child: Text('Conta · ${a.name}'),
                      ),
                  ],
                  onChanged: (v) => _setOptions(
                    options.copyWith(
                      defaultCardId: v != null && v.startsWith('card:')
                          ? v.substring(5)
                          : null,
                      defaultAccountId: v != null && v.startsWith('acc:')
                          ? v.substring(4)
                          : null,
                    ),
                  ),
                ),
              if (target == ImportTarget.shared) ...[
                const SizedBox(height: 8),
                if (groups.isEmpty)
                  _Banner(
                    icon: Icons.group_off_outlined,
                    color: context.fin.warning,
                    text:
                        'Compartilhadas precisam do login na nuvem e de um '
                        'grupo. Crie o grupo em Compartilhadas.',
                  )
                else
                  DropdownButtonFormField<String?>(
                    initialValue: options.defaultGroupId,
                    key: ValueKey('grp-${options.defaultGroupId}'),
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Grupo (linhas sem a coluna Grupo)',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Escolha…'),
                      ),
                      for (final g in groups)
                        DropdownMenuItem(value: g.id, child: Text(g.name)),
                    ],
                    onChanged: (v) =>
                        _setOptions(options.copyWith(defaultGroupId: v)),
                  ),
              ],
              if (usesCard)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('No cartão, a Data é o mês da fatura'),
                  subtitle: const Text(
                    'Ex.: 01/12 = fatura de dezembro. A compra é lançada no '
                    'último dia que ainda entra nessa fatura.',
                  ),
                  value: options.dateIsInvoiceMonth,
                  onChanged: (v) =>
                      _setOptions(options.copyWith(dateIsInvoiceMonth: v)),
                ),
              if (target != ImportTarget.other)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Criar categorias que não existem'),
                  subtitle: Text(
                    newCats.isEmpty
                        ? 'Se desligado, essas linhas vão para "Outras despesas"'
                        : 'Serão criadas: ${newCats.join(', ')}',
                  ),
                  value: options.createMissingCategories,
                  onChanged: (v) =>
                      _setOptions(options.copyWith(createMissingCategories: v)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (f, label) in [
              (_RowFilter.all, 'Todas (${p.items.length})'),
              (_RowFilter.selected, 'Selecionadas (${p.selected.length})'),
              (_RowFilter.issues, 'Atenção ($issues)'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: filter == f,
                showCheckmark: false,
                onSelected: (_) => setState(() => filter = f),
              ),
            if (target != ImportTarget.expenses)
              TextButton.icon(
                key: const ValueKey('import-bulk-percent'),
                onPressed: _bulkPercents,
                icon: const Icon(Icons.percent, size: 18),
                label: const Text('Definir % de várias linhas'),
              ),
            if (selectable.isNotEmpty)
              TextButton(
                onPressed: () => setState(() {
                  for (final i in selectable) {
                    i.selected = !allSelected;
                    overrides[i.row.key] = !allSelected;
                  }
                }),
                child: Text(allSelected ? 'Desmarcar todas' : 'Marcar todas'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (final i in items)
          _RowTile(
            item: i,
            fc: fc,
            groups: groups,
            onEdit: () => _editRow(i),
            onChanged: (v) {
              setState(() {
                i.selected = v;
                overrides[i.row.key] = v;
              });
            },
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Escolha do layout do modelo

class _TemplateRequest {
  final ImportLayout layout;
  final String? cardId;
  final String? accountId;
  final int? year;
  final String groupName;
  final List<String> people;
  const _TemplateRequest(
    this.layout, {
    this.cardId,
    this.accountId,
    this.year,
    this.groupName = '',
    this.people = const [],
  });
}

class _TemplateDialog extends StatefulWidget {
  final FinanceController fc;
  final List<ShareGroup> groups;
  final String me;
  const _TemplateDialog({
    required this.fc,
    required this.groups,
    required this.me,
  });

  @override
  State<_TemplateDialog> createState() => _TemplateDialogState();
}

class _TemplateDialogState extends State<_TemplateDialog> {
  ImportLayout layout = ImportLayout.general;
  String? cardId;
  String? accountId;
  String? groupId;
  late int year;

  @override
  void initState() {
    super.initState();
    final fc = widget.fc;
    cardId = fc.data.cards.where((c) => c.active).firstOrNull?.id;
    accountId = fc.activeAccounts.firstOrNull?.id;
    groupId = widget.groups.firstOrNull?.id;
    year = fc.engine.today.year;
  }

  _TemplateRequest _request() {
    final fc = widget.fc;
    switch (layout) {
      case ImportLayout.other:
        final people = [...fc.people]
          ..sort((a, b) => (b.isMe ? 1 : 0) - (a.isMe ? 1 : 0));
        return _TemplateRequest(
          layout,
          people: [for (final p in people) p.name],
        );
      case ImportLayout.shared:
        final g = widget.groups.where((g) => g.id == groupId).firstOrNull;
        return _TemplateRequest(
          layout,
          groupName: g?.name ?? '',
          people: g == null
              ? const []
              : [
                  for (final id in g.splitIds)
                    id == widget.me ? 'Eu' : g.nameOf(id),
                ],
        );
      default:
        return _TemplateRequest(
          layout,
          cardId: cardId,
          accountId: accountId,
          year: year,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = widget.fc;
    final cards = fc.data.cards.where((c) => c.active).toList();
    final accounts = fc.activeAccounts;
    return AlertDialog(
      title: const Text('Baixar modelo'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RadioGroup<ImportLayout>(
                groupValue: layout,
                onChanged: (v) => setState(() => layout = v ?? layout),
                child: Column(
                  children: [
                    for (final l in ImportLayout.values)
                      RadioListTile<ImportLayout>(
                        value: l,
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(l.label),
                        subtitle: Text(l.hint),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (layout == ImportLayout.card)
                DropdownButtonFormField<String?>(
                  initialValue: cardId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Cartão'),
                  items: [
                    for (final c in cards)
                      DropdownMenuItem(value: c.id, child: Text(c.name)),
                  ],
                  onChanged: (v) => setState(() => cardId = v),
                ),
              if (layout == ImportLayout.account)
                DropdownButtonFormField<String?>(
                  initialValue: accountId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Conta'),
                  items: [
                    for (final a in accounts)
                      DropdownMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  onChanged: (v) => setState(() => accountId = v),
                ),
              if (layout == ImportLayout.yearly)
                DropdownButtonFormField<int>(
                  initialValue: year,
                  decoration: const InputDecoration(labelText: 'Ano'),
                  items: [
                    for (
                      var y = fc.engine.today.year - 1;
                      y <= fc.engine.today.year + 2;
                      y++
                    )
                      DropdownMenuItem(value: y, child: Text('$y')),
                  ],
                  onChanged: (v) => setState(() => year = v ?? year),
                ),
              if (layout == ImportLayout.shared)
                widget.groups.isEmpty
                    ? Text(
                        'Você ainda não tem grupo compartilhado (precisa do '
                        'login na nuvem). O modelo virá com "% Eu" e '
                        '"% Pessoa 2" para você ajustar.',
                        style: context.text.bodySmall,
                      )
                    : DropdownButtonFormField<String?>(
                        initialValue: groupId,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Grupo'),
                        items: [
                          for (final g in widget.groups)
                            DropdownMenuItem(value: g.id, child: Text(g.name)),
                        ],
                        onChanged: (v) => setState(() => groupId = v),
                      ),
              if (layout == ImportLayout.other)
                Text(
                  fc.people.isEmpty
                      ? 'O modelo virá com "% Eu" e "% Pessoa 2"; nomes novos '
                            'são cadastrados em Pessoas ao importar.'
                      : 'Uma coluna de % para cada pessoa cadastrada '
                            '(${fc.people.map((p) => p.name).join(', ')}).',
                  style: context.text.bodySmall,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, _request()),
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('Baixar'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------

class _RowTile extends StatelessWidget {
  final ExpenseImportItem item;
  final FinanceController fc;
  final List<ShareGroup> groups;
  final ValueChanged<bool> onChanged;
  final VoidCallback onEdit;
  const _RowTile({
    required this.item,
    required this.fc,
    required this.groups,
    required this.onChanged,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final r = item.row;
    final data = fc.data;
    final isOther =
        item.month != null && item.cardId == null && item.accountId == null;
    final category = isOther
        ? null
        : item.newCategoryName != null
        ? '${item.newCategoryName} (nova)'
        : data.categoryById[item.categoryId]?.name ?? 'Sem categoria';
    final where = item.cardId != null
        ? data.cardById[item.cardId]?.name
        : data.accountById[item.accountId]?.name;
    final meta = [
      if (isOther)
        'Mês ${item.month!.shortLabel}'
      else if (item.date != null)
        Dates.format(item.date!),
      ?category,
      ?where,
      if (r.installments > 1)
        '${r.installments}x de ${r.amount == null ? '?' : r.amount!.split(r.installments).first.format()}',
      if (item.isValid && !isOther) item.status.label,
    ].join(' · ');
    final card = data.cardById[item.cardId];
    final invoice = item.isValid && card != null && item.invoice != null
        ? 'Fatura ${item.invoice!.shortLabel} · vence '
              '${Dates.format(BillingCycle.dueDate(card, item.invoice!))}'
        : null;
    String pct(num v) =>
        '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1).replaceAll('.', ',')}%';
    String? split;
    if (item.personPercents.isNotEmpty) {
      split = [
        for (final e in item.personPercents.entries)
          '${e.key.startsWith('new:') ? e.key.substring(4) : fc.personById(e.key)?.name ?? '?'} ${pct(e.value)}',
      ].join(' · ');
    } else if (item.groupId != null) {
      final g = groups.where((g) => g.id == item.groupId).firstOrNull;
      final o = item.shareOverride;
      split =
          '${g?.name ?? 'Grupo'}: '
          '${o == null ? 'divisão padrão' : [for (final e in o.entries) '${g?.nameOf(e.key) ?? '?'} ${pct(e.value / 100)}'].join(' · ')}';
    }
    final small = context.text.bodySmall;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: item.isValid ? () => onChanged(!item.selected) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: item.isValid && item.selected,
                onChanged: item.isValid ? (v) => onChanged(v ?? false) : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            r.description.isEmpty
                                ? '(sem descrição)'
                                : r.description,
                            style: context.text.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (r.amount != null)
                          MoneyText(
                            r.amount!,
                            style: context.text.titleSmall,
                            color: context.fin.expense,
                          ),
                        IconButton(
                          key: ValueKey('import-edit-${r.key}'),
                          tooltip: 'Editar linha',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: onEdit,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${r.lineLabel} · $meta',
                      style: small?.copyWith(color: context.fin.subtle),
                    ),
                    if (invoice != null)
                      Text(
                        invoice,
                        style: small?.copyWith(
                          color: context.colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (split != null)
                      Text(
                        split,
                        style: small?.copyWith(color: context.fin.subtle),
                      ),
                    for (final e in item.errors)
                      _Issue(e, Icons.error_outline, context.colors.error),
                    for (final w in item.warnings)
                      _Issue(
                        w,
                        Icons.warning_amber_rounded,
                        context.fin.warning,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Issue extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color color;
  const _Issue(this.text, this.icon, this.color);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            text,
            style: context.text.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    ),
  );
}

class _Banner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  const _Banner({required this.icon, required this.color, required this.text});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// Importações já feitas, com a opção de desfazer (excluir tudo o que a
/// importação gravou).
class _ImportHistory extends StatelessWidget {
  const _ImportHistory();

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final batches = ImportedBatch.find(fc.data);
    if (batches.isEmpty) return const SizedBox.shrink();
    final data = fc.data;
    return SectionCard(
      title: 'Importações feitas',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Importou errado? Exclua a importação inteira e importe de novo.',
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
          for (final b in batches)
            Builder(
              builder: (context) {
                final where = {
                  for (final t in b.transactions)
                    data.cardById[t.cardId]?.name ??
                        data.accountById[t.accountId]?.name ??
                        '?',
                }.join(', ');
                final n = b.transactions.length;
                final names = {for (final t in b.transactions) t.description}
                    .take(6)
                    .join(', ');
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Importada em ${Dates.format(b.importedAt)} '
                              '${b.importedAt.hour.toString().padLeft(2, '0')}:'
                              '${b.importedAt.minute.toString().padLeft(2, '0')}'
                              ' · $n ${n == 1 ? 'lançamento' : 'lançamentos'}',
                              style: context.text.titleSmall,
                            ),
                            Text(
                              '${b.total.format()} · $where · '
                              '${Dates.format(b.firstDate)} a ${Dates.format(b.lastDate)}',
                              style: context.text.bodySmall,
                            ),
                            Text(
                              names,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall?.copyWith(
                                color: context.fin.subtle,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: ValueKey('import-undo-${b.key}'),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Excluir'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: context.colors.error,
                        ),
                        onPressed: () async {
                          final ok = await confirmDialog(
                            context,
                            title: 'Excluir esta importação?',
                            message:
                                'Serão excluídos $n lançamentos '
                                '(${b.total.format()}) em $where, de '
                                '${Dates.format(b.firstDate)} a '
                                '${Dates.format(b.lastDate)}. Não dá para '
                                'desfazer; depois é só importar a planilha '
                                'de novo.',
                            confirm: 'Excluir',
                          );
                          if (!ok || !context.mounted) return;
                          try {
                            await fc.deleteImportedBatch(b);
                            if (context.mounted) {
                              showMessage(context, '$n lançamentos excluídos');
                            }
                          } catch (e) {
                            if (context.mounted) {
                              showMessage(
                                context,
                                'Não foi possível excluir: $e',
                                error: true,
                              );
                            }
                          }
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Edição na prévia

String _pctText(double v) => v == v.roundToDouble()
    ? '${v.toInt()}'
    : v.toStringAsFixed(2).replaceAll('.', ',');

/// Campos de percentual por pessoa, com a soma.
class _PercentFields extends StatelessWidget {
  final List<String> people;
  final Map<String, TextEditingController> ctrls;
  final bool mustSum100;
  final VoidCallback onChanged;
  const _PercentFields({
    required this.people,
    required this.ctrls,
    required this.mustSum100,
    required this.onChanged,
  });

  static Map<String, double> read(Map<String, TextEditingController> c) => {
    for (final e in c.entries)
      if ((ExpenseSheetParser.parsePercent(e.value.text) ?? 0) > 0)
        e.key: ExpenseSheetParser.parsePercent(e.value.text)!,
  };

  @override
  Widget build(BuildContext context) {
    final sum = read(ctrls).values.fold(0.0, (a, b) => a + b);
    final ok = mustSum100
        ? (sum - 100).abs() < 0.01 || sum == 0
        : sum <= 100.0001;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final n in people)
              SizedBox(
                width: 140,
                child: TextField(
                  key: ValueKey('pct-$n'),
                  controller: ctrls[n],
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: '% $n',
                    suffixText: '%',
                    isDense: true,
                  ),
                  onChanged: (_) => onChanged(),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          sum == 0
              ? (mustSum100
                    ? 'Vazio = divisão padrão do grupo'
                    : 'Vazio = tudo seu')
              : 'Soma: ${_pctText(sum)}%'
                    '${ok
                        ? ''
                        : mustSum100
                        ? ' (deve dar 100%)'
                        : ' (passa de 100%)'}',
          style: context.text.bodySmall?.copyWith(
            color: ok ? context.fin.subtle : context.colors.error,
          ),
        ),
      ],
    );
  }
}

class _RowEditDialog extends StatefulWidget {
  final ExpenseSheetRow row;
  final FinanceController fc;
  final ImportTarget target;
  final List<String> people;
  final bool usesCard;
  const _RowEditDialog({
    required this.row,
    required this.fc,
    required this.target,
    required this.people,
    required this.usesCard,
  });

  @override
  State<_RowEditDialog> createState() => _RowEditDialogState();
}

class _RowEditDialogState extends State<_RowEditDialog> {
  late final TextEditingController desc;
  late final TextEditingController amount;
  late final TextEditingController date;
  late final TextEditingController installments;
  late final TextEditingController invoice;
  late final TextEditingController notes;
  late String category;
  late String payWith;
  TransactionStatus? status;
  late final List<String> people;
  final pct = <String, TextEditingController>{};
  late final List<String> categories;
  late final List<String> payOptions;
  String? error;

  @override
  void initState() {
    super.initState();
    final r = widget.row;
    final data = widget.fc.data;
    desc = TextEditingController(text: r.description);
    amount = TextEditingController(text: r.amount?.abs().format() ?? '');
    date = TextEditingController(
      text: r.date == null ? '' : Dates.format(r.date!),
    );
    installments = TextEditingController(
      text: r.installments > 1 ? '${r.installments}' : '',
    );
    invoice = TextEditingController(
      text: r.invoice == null
          ? ''
          : '${r.invoice!.month.toString().padLeft(2, '0')}/${r.invoice!.year}',
    );
    notes = TextEditingController(text: r.notes);
    categories = SpreadsheetIO.categoryNames(data);
    category = r.category;
    payOptions = [
      for (final c in data.cards)
        if (c.active) c.name,
      for (final a in data.accounts)
        if (a.active) a.name,
    ];
    final current = [
      r.card,
      r.account,
      r.payWith,
    ].firstWhere((x) => x.isNotEmpty, orElse: () => '');
    payWith =
        payOptions
            .where((o) => normalizeKey(o) == normalizeKey(current))
            .firstOrNull ??
        current;
    status = r.status;
    people = [...widget.people];
    for (final k in r.percents.keys) {
      final isMe = ExpenseImportPlanner.meNames.contains(normalizeKey(k));
      final match = people.any(
        (n) =>
            normalizeKey(n) == normalizeKey(k) ||
            (isMe && normalizeKey(n) == 'eu'),
      );
      if (!match) people.add(k);
    }
    for (final n in people) {
      final v = r.percents.entries
          .where(
            (e) =>
                normalizeKey(e.key) == normalizeKey(n) ||
                (normalizeKey(n) == 'eu' &&
                    ExpenseImportPlanner.meNames.contains(normalizeKey(e.key))),
          )
          .firstOrNull
          ?.value;
      pct[n] = TextEditingController(text: v == null ? '' : _pctText(v));
    }
  }

  @override
  void dispose() {
    for (final c in [
      desc,
      amount,
      date,
      installments,
      invoice,
      notes,
      ...pct.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final d = desc.text.trim();
    final m = ExpenseSheetParser.parseAmount(amount.text.trim())?.abs();
    final dt = date.text.trim().isEmpty
        ? null
        : ExpenseSheetParser.parseDate(date.text.trim());
    final inv = invoice.text.trim().isEmpty
        ? null
        : ExpenseSheetParser.parseMonth(invoice.text.trim());
    final n = installments.text.trim().isEmpty
        ? 1
        : ExpenseSheetParser.parseInstallments(installments.text.trim());
    final percents = _PercentFields.read(pct);
    final sum = percents.values.fold(0.0, (a, b) => a + b);
    String? err;
    if (d.isEmpty) {
      err = 'Informe a descrição';
    } else if (m == null || m.isZero) {
      err = 'Valor inválido';
    } else if (date.text.trim().isNotEmpty && dt == null) {
      err = 'Data inválida (use dd/mm/aaaa)';
    } else if (invoice.text.trim().isNotEmpty && inv == null) {
      err = 'Fatura inválida (use mm/aaaa)';
    } else if (dt == null && inv == null && widget.row.month == null) {
      err = 'Informe a data';
    } else if (n == null) {
      err = 'Parcelas: use um número de 1 a 120';
    } else if (widget.target == ImportTarget.shared &&
        sum > 0 &&
        (sum - 100).abs() > 0.01) {
      err = 'A soma dos percentuais deve ser 100%';
    } else if (sum > 100.0001) {
      err = 'A soma dos percentuais passa de 100%';
    }
    if (err != null) {
      setState(() => error = err);
      return;
    }
    Navigator.pop(
      context,
      widget.row.copyWith(
        description: d,
        amount: m,
        date: dt,
        invoice: inv,
        installments: n,
        category: category,
        card: '',
        account: '',
        payWith: payWith,
        status: status,
        notes: notes.text.trim(),
        percents: percents,
        errors: const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final catItems = [
      if (category.isNotEmpty && !categories.contains(category)) category,
      ...categories,
    ];
    final payItems = [
      if (payWith.isNotEmpty && !payOptions.contains(payWith)) payWith,
      ...payOptions,
    ];
    final isOther = widget.target == ImportTarget.other;
    return AlertDialog(
      title: Text('Editar ${r.lineLabel.toLowerCase()}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('edit-desc'),
                controller: desc,
                decoration: const InputDecoration(labelText: 'Descrição'),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('edit-amount'),
                      controller: amount,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Valor (R\$)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('edit-date'),
                      controller: date,
                      decoration: const InputDecoration(
                        labelText: 'Data (dd/mm/aaaa)',
                      ),
                    ),
                  ),
                ],
              ),
              if (!isOther) ...[
                DropdownButtonFormField<String>(
                  initialValue: category,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Categoria'),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('(automática)'),
                    ),
                    for (final c in catItems)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (v) => setState(() => category = v ?? ''),
                ),
                DropdownButtonFormField<String>(
                  initialValue: payWith,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Cartão ou conta',
                  ),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('(padrão)')),
                    for (final c in payItems)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (v) => setState(() => payWith = v ?? ''),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: installments,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Parcelas',
                          hintText: 'à vista',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('edit-invoice'),
                        controller: invoice,
                        decoration: InputDecoration(
                          labelText: 'Fatura (mm/aaaa)',
                          helperText: widget.usesCard ? 'Só no cartão' : null,
                        ),
                      ),
                    ),
                  ],
                ),
                DropdownButtonFormField<TransactionStatus?>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('(automático)'),
                    ),
                    for (final s in TransactionStatus.values)
                      DropdownMenuItem(value: s, child: Text(s.label)),
                  ],
                  onChanged: (v) => setState(() => status = v),
                ),
              ],
              TextField(
                controller: notes,
                decoration: const InputDecoration(labelText: 'Observações'),
              ),
              if (widget.target != ImportTarget.expenses) ...[
                const SizedBox(height: 16),
                Text('Divisão', style: context.text.titleSmall),
                const SizedBox(height: 8),
                _PercentFields(
                  people: people,
                  ctrls: pct,
                  mustSum100: widget.target == ImportTarget.shared,
                  onChanged: () => setState(() {}),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 8),
                _Issue(error!, Icons.error_outline, context.colors.error),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('edit-save'),
          onPressed: _save,
          child: const Text('Salvar linha'),
        ),
      ],
    );
  }
}

class _BulkPercentDialog extends StatefulWidget {
  final List<String> people;
  final int errorCount;
  final int total;
  final bool mustSum100;
  const _BulkPercentDialog({
    required this.people,
    required this.errorCount,
    required this.total,
    required this.mustSum100,
  });

  @override
  State<_BulkPercentDialog> createState() => _BulkPercentDialogState();
}

class _BulkPercentDialogState extends State<_BulkPercentDialog> {
  late final Map<String, TextEditingController> pct = {
    for (final n in widget.people) n: TextEditingController(),
  };
  late bool onlyErrors = widget.errorCount > 0;
  String? error;

  @override
  void dispose() {
    for (final c in pct.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Definir % de várias linhas'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.people.isEmpty)
                const Text(
                  'Escolha o grupo (ou cadastre pessoas) para dividir.',
                )
              else
                _PercentFields(
                  people: widget.people,
                  ctrls: pct,
                  mustSum100: widget.mustSum100,
                  onChanged: () => setState(() {}),
                ),
              const SizedBox(height: 12),
              RadioGroup<bool>(
                groupValue: onlyErrors,
                onChanged: (v) => setState(() => onlyErrors = v ?? onlyErrors),
                child: Column(
                  children: [
                    RadioListTile<bool>(
                      value: true,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      enabled: widget.errorCount > 0,
                      title: Text(
                        'Só nas linhas com erro de % (${widget.errorCount})',
                      ),
                    ),
                    RadioListTile<bool>(
                      value: false,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('Em todas as linhas (${widget.total})'),
                    ),
                  ],
                ),
              ),
              if (error != null)
                _Issue(error!, Icons.error_outline, context.colors.error),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('bulk-apply'),
          onPressed: widget.people.isEmpty
              ? null
              : () {
                  final p = _PercentFields.read(pct);
                  final sum = p.values.fold(0.0, (a, b) => a + b);
                  if (widget.mustSum100 &&
                      sum > 0 &&
                      (sum - 100).abs() > 0.01) {
                    setState(() => error = 'A soma deve dar 100%');
                    return;
                  }
                  if (sum > 100.0001) {
                    setState(() => error = 'A soma passa de 100%');
                    return;
                  }
                  Navigator.pop(context, (p, onlyErrors));
                },
          child: const Text('Aplicar'),
        ),
      ],
    );
  }
}
