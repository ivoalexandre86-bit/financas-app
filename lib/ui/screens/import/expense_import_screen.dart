import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../data/spreadsheet_io.dart';
import '../../../domain/engine/billing_cycle.dart';
import '../../../domain/import/expense_import.dart';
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
  const ExpenseImportScreen({super.key});

  @override
  State<ExpenseImportScreen> createState() => _ExpenseImportScreenState();
}

class _ExpenseImportScreenState extends State<ExpenseImportScreen> {
  String? fileName;
  ExpenseSheetParseResult? parsed;
  ExpenseImportPlan? plan;
  ExpenseImportOptions options = const ExpenseImportOptions();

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
      p.rows,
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
    return errors;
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
        appBar: AppBar(title: const Text('Importar despesas')),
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Importar despesas'),
        actions: [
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
      body: p == null ? _intro(context) : _preview(context, p),
      bottomNavigationBar: p == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: busy || p.selected.isEmpty ? null : _import,
                  icon: const Icon(Icons.download_done),
                  label: Text(
                    p.selected.isEmpty
                        ? 'Nenhuma despesa selecionada'
                        : 'Importar ${p.selected.length} · ${p.selectedTotal.format()}',
                  ),
                ),
              ),
            ),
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
  const _RowTile({
    required this.item,
    required this.fc,
    required this.groups,
    required this.onChanged,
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
