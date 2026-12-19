import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/establishment.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/category_icons.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import '../../app_shell.dart';

/// Resumo das compras de um estabelecimento.
class EstablishmentStats {
  final int count;
  final Money total;
  final DateTime? last;
  const EstablishmentStats(this.count, this.total, this.last);

  static EstablishmentStats of(FinanceController fc, String id) {
    final list = fc.establishmentTransactions(id);
    return EstablishmentStats(
      list.length,
      list.fold(Money.zero, (a, t) => a + t.amount),
      list.firstOrNull?.date,
    );
  }
}

/// Cadastro de estabelecimentos: lojas lidas das notas, cupons, áudios e do
/// WhatsApp, cada uma com a categoria que as próximas compras recebem.
class EstablishmentsScreen extends StatefulWidget {
  /// Embutida como aba de uma central: sem Scaffold/AppBar/FAB próprios.
  final bool embedded;
  const EstablishmentsScreen({super.key, this.embedded = false});

  @override
  State<EstablishmentsScreen> createState() => _EstablishmentsScreenState();
}

class _EstablishmentsScreenState extends State<EstablishmentsScreen> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final q = Establishment.normalizeName(query);
    final digits = Cnpj.digits(query);
    final list = [
      for (final e in fc.establishments)
        if (q.isEmpty ||
            Establishment.normalizeName(e.name).contains(q) ||
            e.aliases.any((a) => Establishment.normalizeName(a).contains(q)) ||
            (digits.length >= 3 && (e.cnpj ?? '').contains(digits)))
          e,
    ];
    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              leading: ShellMenuButton.maybe(context),
              title: const Text('Estabelecimentos'),
            ),
      floatingActionButton: FloatingActionButton.extended(
        isExtended: !isPhone(context),
        heroTag: 'fab-establishment',
        onPressed: () => showEstablishmentDialog(context),
        icon: const Icon(Icons.add),
        label: const Text('Novo'),
      ),
      body: fc.establishments.isEmpty
          ? EmptyState(
              icon: Icons.storefront_outlined,
              title: 'Nenhum estabelecimento ainda',
              message:
                  'Ao lançar por foto da nota, áudio ou WhatsApp, a loja entra '
                  'aqui com a categoria escolhida. As próximas compras nela já '
                  'vêm classificadas. Também dá para cadastrar à mão.',
              actionLabel: 'Cadastrar',
              onAction: () => showEstablishmentDialog(context),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                TextField(
                  key: const ValueKey('establishments-search'),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Buscar por nome, apelido ou CNPJ',
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
                const SizedBox(height: 12),
                EstablishmentsGrid(list: list),
              ],
            ),
    );
  }
}

class EstablishmentsGrid extends StatelessWidget {
  final List<Establishment> list;
  const EstablishmentsGrid({super.key, required this.list});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final stats = {for (final e in list) e.id: EstablishmentStats.of(fc, e.id)};
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    FinCategory? cat(Establishment e) => fc.data.categoryById[e.categoryId];
    String label(Establishment e) => e.categoryId == null
        ? 'Sem categoria'
        : fc.engine.categoryLabel(e.categoryId);
    Color color(Establishment e) {
      final c = cat(e);
      return c == null ? context.fin.subtle : Color(c.color);
    }

    return SortGrid<Establishment>(
      keyPrefix: 'establishments',
      noun: ('estabelecimento', 'estabelecimentos'),
      rows: list,
      rowId: (e) => e.id,
      accent: (context, e) => color(e),
      onOpen: (e) => showEstablishmentDialog(context, establishment: e),
      initialSort: 'name',
      tieBreak: (a, b) => text(a.name, b.name),
      columns: [
        SortCol(
          id: 'name',
          label: 'Estabelecimento',
          width: 220,
          minWidth: 140,
          flexible: true,
          fill: true,
          text: (e) => e.name,
          compare: (a, b) => text(a.name, b.name),
          cell: (context, e) => GridCell(
            child: Text(
              e.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        SortCol(
          id: 'cnpj',
          label: 'CNPJ',
          width: 160,
          text: (e) => Cnpj.format(e.cnpj),
          compare: (a, b) => (a.cnpj ?? '').compareTo(b.cnpj ?? ''),
          cell: (context, e) => GridCell(
            child: Text(
              e.cnpj == null ? '—' : Cnpj.format(e.cnpj),
              style: context.text.bodySmall,
            ),
          ),
        ),
        SortCol(
          id: 'category',
          label: 'Categoria',
          width: 220,
          minWidth: 140,
          flexible: true,
          text: label,
          compare: (a, b) => text(label(a), label(b)),
          cell: (context, e) => GridCell(
            child: Row(
              children: [
                Icon(categoryIcon(cat(e)?.icon), size: 18, color: color(e)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label(e),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ),
        SortCol(
          id: 'count',
          label: 'Compras',
          width: 90,
          right: true,
          text: (e) => '${stats[e.id]!.count}',
          compare: (a, b) => stats[a.id]!.count.compareTo(stats[b.id]!.count),
          cell: (context, e) =>
              GridCell(right: true, child: Text('${stats[e.id]!.count}')),
        ),
        SortCol(
          id: 'total',
          label: 'Total',
          width: 120,
          right: true,
          text: (e) => stats[e.id]!.total.format(),
          compare: (a, b) =>
              stats[a.id]!.total.cents.compareTo(stats[b.id]!.total.cents),
          cell: (context, e) =>
              GridCell(right: true, child: Text(stats[e.id]!.total.format())),
        ),
        SortCol(
          id: 'last',
          label: 'Última',
          width: 110,
          text: (e) => stats[e.id]!.last == null
              ? '—'
              : Dates.format(stats[e.id]!.last!),
          compare: (a, b) => (stats[a.id]!.last ?? DateTime(1900)).compareTo(
            stats[b.id]!.last ?? DateTime(1900),
          ),
          cell: (context, e) => GridCell(
            child: Text(
              stats[e.id]!.last == null
                  ? '—'
                  : Dates.format(stats[e.id]!.last!),
              style: context.text.bodySmall,
            ),
          ),
        ),
      ],
      compactRow: (context, e) => Row(
        children: [
          Icon(categoryIcon(cat(e)?.icon), size: 20, color: color(e)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  e.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '${label(e)}'
                  '${e.cnpj == null ? '' : ' · ${Cnpj.format(e.cnpj)}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtle,
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(stats[e.id]!.total.format()),
              Text('${stats[e.id]!.count} compras', style: subtle),
            ],
          ),
        ],
      ),
      footerLabel: (context, l) => Text(
        '${l.length} ${l.length == 1 ? 'estabelecimento' : 'estabelecimentos'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gridFooterLabelStyle(context),
      ),
      compactFooter: (context, l) => const SizedBox.shrink(),
    );
  }
}

/// Cria ou edita um estabelecimento; ao trocar a categoria, oferece passar
/// a nova para as compras já lançadas nele.
Future<void> showEstablishmentDialog(
  BuildContext context, {
  Establishment? establishment,
}) async {
  final fc = context.read<FinanceController>();
  final saved = await showDialog<Establishment>(
    context: context,
    builder: (_) => _EstablishmentDialog(fc: fc, establishment: establishment),
  );
  if (saved == null || !context.mounted) return;
  final n = fc.establishmentCandidates(saved).length;
  if (n == 0) return;
  final apply = await confirmDialog(
    context,
    title: 'Aplicar aos lançamentos?',
    message:
        '$n ${n == 1 ? 'compra' : 'compras'} em ${saved.name} '
        '${n == 1 ? 'está' : 'estão'} em outra categoria. Mover para '
        '${fc.engine.categoryLabel(saved.categoryId)}?',
    confirm: 'Aplicar',
  );
  if (!apply || !context.mounted) return;
  await runAction(
    context,
    () => fc.applyEstablishmentCategory(saved),
    success:
        '$n ${n == 1 ? 'lançamento atualizado' : 'lançamentos atualizados'}',
  );
}

class _EstablishmentDialog extends StatefulWidget {
  final FinanceController fc;
  final Establishment? establishment;
  const _EstablishmentDialog({required this.fc, this.establishment});

  @override
  State<_EstablishmentDialog> createState() => _EstablishmentDialogState();
}

class _EstablishmentDialogState extends State<_EstablishmentDialog> {
  late final e = widget.establishment;
  late final name = TextEditingController(text: e?.name ?? '');
  late final cnpj = TextEditingController(
    text: e?.cnpj == null ? '' : Cnpj.format(e!.cnpj),
  );
  late final aliases = TextEditingController(
    text: (e?.aliases ?? const []).join('\n'),
  );
  late String? categoryId = e?.categoryId;
  late bool useRoot = e?.useCnpjRoot ?? true;
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    name.dispose();
    cnpj.dispose();
    aliases.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final fc = widget.fc;
    final c = Cnpj.valid(cnpj.text);
    final al = [
      for (final a in aliases.text.split('\n'))
        if (a.trim().isNotEmpty) a.trim(),
    ];
    final saved =
        (e ??
                Establishment(
                  id: newId('est_'),
                  name: name.text.trim(),
                  source: 'manual',
                ))
            .copyWith(
              name: name.text.trim(),
              cnpj: c,
              aliases: al,
              categoryId: categoryId,
              useCnpjRoot: useRoot,
            );
    final ok = await runAction(
      context,
      () => fc.saveEstablishment(saved),
      success: e == null
          ? 'Estabelecimento cadastrado'
          : 'Estabelecimento salvo',
    );
    if (ok && mounted) Navigator.pop(context, saved);
  }

  Future<void> _merge() async {
    final fc = widget.fc;
    final others = fc.establishments.where((x) => x.id != e!.id).toList();
    final into = await showDialog<Establishment>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Juntar "${e!.name}" com…'),
        children: [
          for (final o in others)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, o),
              child: Text(o.name),
            ),
        ],
      ),
    );
    if (into == null || !mounted) return;
    final ok = await runAction(
      context,
      () => fc.mergeEstablishments(e!, into),
      success: 'Juntado com ${into.name}',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final go = await confirmDialog(
      context,
      title: 'Excluir estabelecimento?',
      message:
          'Os lançamentos continuam; só deixam de estar ligados a ele. As '
          'próximas notas desta loja não virão mais classificadas.',
      confirm: 'Excluir',
    );
    if (!go || !mounted) return;
    final ok = await runAction(
      context,
      () => widget.fc.deleteEstablishment(e!),
      success: 'Estabelecimento excluído',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final fc = widget.fc;
    final recent = e == null
        ? const <FinTransaction>[]
        : fc.establishmentTransactions(e!.id).take(5).toList();
    return AlertDialog(
      title: Text(
        e == null ? 'Novo estabelecimento' : 'Editar estabelecimento',
      ),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const ValueKey('est-name'),
                  controller: name,
                  autofocus: e == null,
                  decoration: const InputDecoration(
                    labelText: 'Nome usado nos lançamentos',
                  ),
                  validator: (v) =>
                      (v ?? '').trim().length < 2 ? 'Informe o nome' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('est-cnpj'),
                  controller: cnpj,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'CNPJ (opcional)',
                    hintText: '00.000.000/0000-00',
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty || Cnpj.valid(v) != null
                      ? null
                      : 'CNPJ inválido',
                ),
                const SizedBox(height: 12),
                CategoryDropdown(
                  fc: fc,
                  kind: CategoryKind.expense,
                  value: categoryId,
                  onChanged: (v) => setState(() => categoryId = v),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('est-aliases'),
                  controller: aliases,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Outros nomes (um por linha)',
                    helperText:
                        'Como aparece na nota ou como você fala no áudio',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: useRoot,
                  onChanged: (v) => setState(() => useRoot = v),
                  title: const Text('Valer para outras filiais'),
                  subtitle: const Text(
                    'Mesma empresa (os 8 primeiros dígitos do CNPJ)',
                  ),
                ),
                if (recent.isNotEmpty) ...[
                  const Divider(),
                  Text('Últimas compras', style: context.text.titleSmall),
                  for (final t in recent)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${Dates.format(t.date)} · ${t.description}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall,
                            ),
                          ),
                          Text(
                            t.amount.format(),
                            style: context.text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        if (e != null) ...[
          IconButton(
            tooltip: 'Excluir',
            icon: const Icon(Icons.delete_outline),
            onPressed: _delete,
          ),
          if (fc.establishments.length > 1)
            TextButton(onPressed: _merge, child: const Text('Juntar com…')),
        ],
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('est-save'),
          onPressed: _save,
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}
