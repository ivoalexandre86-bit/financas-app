import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../domain/engine/financial_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/transaction_tile.dart';
import '../projection/drilldown_screen.dart';
import '../transactions/transaction_details_screen.dart';
import 'project_entry_screen.dart';
import 'project_form_screen.dart';
import 'projects_screen.dart';

class ProjectDetailsScreen extends StatelessWidget {
  final String projectId;
  const ProjectDetailsScreen({super.key, required this.projectId});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final p = fc.data.projectById[projectId];
    if (p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(
          icon: Icons.flag_outlined,
          title: 'Projeto removido',
        ),
      );
    }
    final e = fc.engine;
    final s = e.projectSummary(p);
    final txs = e.projectTransactions(p);
    final today = e.today;
    final past = txs.where((t) => !t.date.isAfter(today)).toList();
    final future = txs.where((t) => t.date.isAfter(today)).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    return Scaffold(
      appBar: AppBar(
        title: Text(p.name),
        actions: [
          IconButton(
            tooltip: 'Editar',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => push(context, ProjectFormScreen(project: p)),
          ),
          IconButton(
            tooltip: 'Excluir',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await confirmDialog(
                context,
                title: 'Excluir projeto?',
                message: 'Os lançamentos serão mantidos, apenas desvinculados do projeto. O que estiver reservado fica livre na conta.',
                confirm: 'Excluir',
                destructive: true,
              );
              if (!ok || !context.mounted) return;
              final done = await runAction(
                context,
                () => fc.deleteProject(p),
                success: 'Projeto excluído',
              );
              if (done && context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        isExtended: !isPhone(context),
        heroTag: 'fab-prj-tx',
        onPressed: () => openProjectEntry(context, p),
        icon: const Icon(Icons.add),
        label: const Text('Investir no projeto'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (p.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                p.description,
                style: context.text.bodyMedium?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ),
          ProjectCard(summary: s),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Quanto já foi para o projeto',
            child: Column(
              children: [
                InfoRow('Já pago', MoneyText(s.actual)),
                InfoRow('Reservado na conta', MoneyText(s.reserved)),
                if (s.transferred.isPositive)
                  InfoRow('Guardado em outra conta', MoneyText(s.transferred)),
                InfoRow(
                  'Total dedicado',
                  MoneyText(
                    s.dedicated,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const Divider(),
                if (s.hasBudget) ...[
                  InfoRow('Orçamento', MoneyText(p.budget)),
                  InfoRow(
                    s.isOver ? 'Acima do orçamento' : 'Falta dedicar',
                    MoneyText(
                      s.remaining.abs(),
                      color: s.isOver ? context.fin.negative : null,
                    ),
                  ),
                ] else
                  InfoRow.text('Orçamento', 'Não definido'),
                if (s.monthlyNeeded(today) case final m?)
                  InfoRow('Por mês, até a data final', MoneyText(m)),
                if (!s.planned.isZero)
                  InfoRow('Gastos previstos', MoneyText(s.planned)),
                if (s.hasBudget && s.forecastDedicated != s.dedicated)
                  InfoRow(
                    'Saldo do orçamento após previstos',
                    MoneyText(s.forecastRemaining, colorize: true),
                  ),
                if (s.received.isPositive)
                  InfoRow('Recebido do projeto', MoneyText(s.received)),
                if (p.startDate != null)
                  InfoRow.text('Início', Dates.format(p.startDate!)),
                if (p.endDate != null)
                  InfoRow.text('Fim', Dates.format(p.endDate!)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.table_chart_outlined, size: 18),
              label: const Text('Ver despesas do projeto no mês atual'),
              onPressed: () => push(
                context,
                DrilldownScreen(
                  month: YearMonth.now(),
                  row: DrillRow.expenses,
                  filter: ProjectionFilter(projectIds: {p.id}),
                ),
              ),
            ),
          ),
          _ReservesCard(project: p),
          if (future.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
              child: Text(
                'Próximos lançamentos previstos',
                style: context.text.titleMedium,
              ),
            ),
            Card(
              child: Column(
                children: [
                  for (final t in future)
                    TransactionTile(
                      tx: t,
                      engine: e,
                      onTap: () =>
                          push(context, TransactionDetailsScreen(tx: t)),
                    ),
                ],
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
            child: Text('Lançamentos', style: context.text.titleMedium),
          ),
          if (past.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Nenhum lançamento realizado ainda.'),
            )
          else
            Card(
              child: Column(
                children: [
                  for (final t in past)
                    TransactionTile(
                      tx: t,
                      engine: e,
                      onTap: () =>
                          push(context, TransactionDetailsScreen(tx: t)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Reserva do projeto: quanto há em cada conta e o histórico do que foi
/// separado, usado e liberado.
class _ReservesCard extends StatelessWidget {
  final Project project;
  const _ReservesCard({required this.project});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final e = fc.engine;
    final p = project;
    final rows = [
      for (final r in p.reserves)
        if (r.txId == null || e.reserveUseOf(p, r) != null) r,
    ]..sort((a, b) => b.date.compareTo(a.date));
    if (rows.isEmpty) return const SizedBox.shrink();
    String account(String id) => fc.data.accountById[id]?.name ?? 'Conta';
    final held = e.projectReserves(p);

    String label(ProjectReserve r) {
      final tx = e.reserveUseOf(p, r);
      if (tx == null) return r.amount.isNegative ? 'Liberado' : 'Reservado';
      return '${e.isRealized(tx) ? 'Usado em' : 'Será usado em'} '
          '${tx.description}';
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SectionCard(
        title: 'Reservas',
        trailing: held.isEmpty
            ? null
            : TextButton(
                key: const ValueKey('project-release'),
                onPressed: () => showReleaseReserveDialog(context, p),
                child: const Text('Liberar'),
              ),
        child: Column(
          children: [
            for (final h in held.entries)
              InfoRow('Em ${account(h.key)}', MoneyText(h.value)),
            if (held.isNotEmpty) const Divider(),
            for (final r in rows)
              ListTile(
                key: ValueKey('project-reserve-${r.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(label(r)),
                subtitle: Text(
                  [
                    Dates.format(r.date),
                    account(r.accountId),
                    if (r.note.isNotEmpty) r.note,
                  ].join(' · '),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MoneyText(r.amount, colorize: true),
                    // A parte usada acompanha o lançamento: some com ele.
                    if (r.txId == null)
                      IconButton(
                        tooltip: 'Excluir registro',
                        icon: const Icon(Icons.close),
                        onPressed: () async {
                          if (!await confirmDialog(
                            context,
                            title: 'Excluir registro?',
                            message:
                                '${label(r)}: ${r.amount.abs().format()} em '
                                '${Dates.format(r.date)}. O saldo da conta '
                                'não muda.',
                            confirm: 'Excluir',
                            destructive: true,
                          )) {
                            return;
                          }
                          if (!context.mounted) return;
                          await runAction(
                            context,
                            () => fc.deleteProjectReserve(p.id, r.id),
                          );
                        },
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
