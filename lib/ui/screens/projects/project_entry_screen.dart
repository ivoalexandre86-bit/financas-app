import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import '../transactions/transaction_form_screen.dart';

/// De que forma o dinheiro vai para o projeto.
enum ProjectEntryMode {
  spend(
    'Tirar da conta',
    'O valor sai do saldo e entra como despesa do projeto.',
    Icons.payments_outlined,
  ),
  reserve(
    'Só reservar',
    'O dinheiro continua na conta, separado para o projeto.',
    Icons.savings_outlined,
  ),
  transfer(
    'Transferir para outra conta minha',
    'Para aplicar em uma conta de investimento ou poupança.',
    Icons.swap_horiz,
  );

  final String label;
  final String help;
  final IconData icon;
  const ProjectEntryMode(this.label, this.help, this.icon);
}

/// "Investir no projeto": quanto, de qual conta e se o dinheiro sai da conta
/// ou fica reservado.
class ProjectEntryScreen extends StatefulWidget {
  final String projectId;
  const ProjectEntryScreen({super.key, required this.projectId});
  @override
  State<ProjectEntryScreen> createState() => _ProjectEntryScreenState();
}

class _ProjectEntryScreenState extends State<ProjectEntryScreen> {
  final _form = GlobalKey<FormState>();
  final amount = TextEditingController();
  final description = TextEditingController();
  ProjectEntryMode mode = ProjectEntryMode.spend;
  late DateTime date;
  String? accountId;
  String? destinationId;
  String? categoryId;
  bool useReserve = true;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    final fc = context.read<FinanceController>();
    date = fc.today;
    final accounts = fc.projectAccounts;
    if (accounts.length == 1) accountId = accounts.single.id;
  }

  @override
  void dispose() {
    amount.dispose();
    description.dispose();
    super.dispose();
  }

  Future<void> _save(FinanceController fc, Project p) async {
    if (!_form.currentState!.validate()) return;
    final value = Money.tryEval(amount.text)!;
    final text = description.text.trim();
    setState(() => saving = true);
    final ok = await runAction(
      context,
      () {
        if (mode == ProjectEntryMode.reserve) {
          return fc.reserveForProject(
            p.id,
            amount: value,
            accountId: accountId!,
            date: date,
            note: text,
          );
        }
        final spend = mode == ProjectEntryMode.spend;
        final reserve = fc.availableReserve(p, accountId);
        return fc.investInProject(
          p.id,
          FinTransaction(
            id: newId('tx_'),
            type: spend ? TransactionType.expense : TransactionType.transfer,
            amount: value,
            description: text.isEmpty ? p.name : text,
            categoryId: spend ? categoryId : null,
            date: date,
            accountId: accountId,
            destinationAccountId: spend ? null : destinationId,
            status: date.isAfter(fc.today)
                ? TransactionStatus.planned
                : TransactionStatus.completed,
          ),
          fromReserve: !spend || !useReserve
              ? Money.zero
              : reserve < value
              ? reserve
              : value,
        );
      },
      success: switch (mode) {
        ProjectEntryMode.spend => 'Lançado no projeto',
        ProjectEntryMode.reserve => 'Valor reservado para o projeto',
        ProjectEntryMode.transfer => 'Transferência lançada no projeto',
      },
    );
    if (!mounted) return;
    setState(() => saving = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final p = fc.data.projectById[widget.projectId];
    if (p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(
          icon: Icons.flag_outlined,
          title: 'Projeto removido',
        ),
      );
    }
    final accounts = fc.projectAccounts;
    final reserve = fc.availableReserve(p, accountId);
    final spend = mode == ProjectEntryMode.spend;
    final reserving = mode == ProjectEntryMode.reserve;
    return Scaffold(
      appBar: AppBar(title: Text('Investir em ${p.name}')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Text(
              'Como o dinheiro vai para o projeto?',
              style: context.text.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final m in ProjectEntryMode.values)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  key: ValueKey('project-entry-${m.name}'),
                  selected: mode == m,
                  leading: Icon(m.icon),
                  title: Text(m.label),
                  subtitle: Text(m.help),
                  trailing: Icon(
                    mode == m
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  onTap: () => setState(() => mode = m),
                ),
              ),
            const SizedBox(height: 8),
            MoneyField(controller: amount),
            const SizedBox(height: 12),
            DateField(
              value: date,
              onChanged: (d) => setState(() => date = d ?? date),
            ),
            if (date.isAfter(fc.today))
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(
                  reserving
                      ? 'A reserva vale a partir de hoje: escolha uma data que já passou ou a de hoje.'
                      : 'Data futura: fica como previsto e só sai do saldo quando você marcar como concluído.',
                  style: context.text.bodySmall?.copyWith(
                    color: reserving ? context.colors.error : null,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            _account(
              key: 'project-entry-account',
              label: reserving ? 'Conta onde o dinheiro está' : 'Sai da conta',
              accounts: accounts,
              value: accountId,
              onChanged: (v) => setState(() {
                accountId = v;
                if (destinationId == v) destinationId = null;
              }),
            ),
            if (accountId != null) _AccountRoom(fc: fc, accountId: accountId!),
            if (mode == ProjectEntryMode.transfer) ...[
              const SizedBox(height: 12),
              _account(
                key: 'project-entry-destination-$accountId',
                label: 'Vai para a conta',
                accounts: accounts.where((a) => a.id != accountId).toList(),
                value: destinationId,
                onChanged: (v) => setState(() => destinationId = v),
              ),
            ],
            if (spend && reserve.isPositive)
              SwitchListTile(
                key: const ValueKey('project-entry-use-reserve'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Usar o que já está reservado'),
                subtitle: Text(
                  '${reserve.format()} reservados nesta conta para o projeto',
                ),
                value: useReserve,
                onChanged: (v) => setState(() => useReserve = v),
              ),
            const SizedBox(height: 12),
            TextFormField(
              controller: description,
              decoration: InputDecoration(
                labelText: reserving
                    ? 'Observação (opcional)'
                    : 'Descrição (opcional)',
                hintText: reserving ? null : p.name,
              ),
            ),
            if (spend) ...[
              const SizedBox(height: 12),
              CategoryDropdown(
                fc: fc,
                kind: CategoryKind.expense,
                value: categoryId,
                onChanged: (v) => setState(() => categoryId = v),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              key: const ValueKey('project-entry-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: saving ? null : () => _save(fc, p),
              child: Text(reserving ? 'Reservar' : 'Lançar'),
            ),
            if (spend)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextButton(
                  onPressed: () => Navigator.pushReplacement(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          TransactionFormScreen(initialProjectId: p.id),
                    ),
                  ),
                  child: const Text(
                    'No cartão, parcelado ou recorrente: abrir lançamento completo',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _account({
    required String key,
    required String label,
    required List<Account> accounts,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) => DropdownButtonFormField<String>(
    key: ValueKey(key),
    initialValue: accounts.any((a) => a.id == value) ? value : null,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final a in accounts)
        DropdownMenuItem(value: a.id, child: Text(a.name)),
    ],
    validator: (x) => x == null ? 'Selecione uma conta' : null,
    onChanged: onChanged,
  );
}

/// Saldo da conta, quanto já está reservado em projetos e quanto está livre.
class _AccountRoom extends StatelessWidget {
  final FinanceController fc;
  final String accountId;
  const _AccountRoom({required this.fc, required this.accountId});

  @override
  Widget build(BuildContext context) {
    final balance = fc.engine.accountBalance(accountId);
    final reserved = fc.engine.reservedInAccount(accountId);
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 4),
      child: Text(
        [
          'Saldo ${balance.format()}',
          if (reserved.isPositive) ...[
            'reservado em projetos ${reserved.format()}',
            'livre ${(balance - reserved).format()}',
          ],
        ].join(' · '),
        style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
      ),
    );
  }
}

/// Devolve ao saldo livre o dinheiro reservado para o projeto.
Future<void> showReleaseReserveDialog(BuildContext context, Project p) async {
  final fc = context.read<FinanceController>();
  final available = fc.engine.projectReserves(p, includePlanned: true);
  if (available.isEmpty) {
    showMessage(
      context,
      'Toda a reserva já está em gastos previstos deste projeto.',
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => _ReleaseDialog(fc: fc, project: p, available: available),
  );
}

class _ReleaseDialog extends StatefulWidget {
  final FinanceController fc;
  final Project project;
  final Map<String, Money> available;
  const _ReleaseDialog({
    required this.fc,
    required this.project,
    required this.available,
  });
  @override
  State<_ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<_ReleaseDialog> {
  final _form = GlobalKey<FormState>();
  late String accountId = widget.available.keys.first;
  late final amount = TextEditingController(
    text: widget.available[accountId]!.formatPlain(),
  );

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Liberar reserva'),
    content: SizedBox(
      width: 380,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'O valor deixa de estar separado para o projeto. O saldo da '
              'conta não muda.',
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: accountId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Conta'),
              items: [
                for (final e in widget.available.entries)
                  DropdownMenuItem(
                    value: e.key,
                    child: Text(
                      '${widget.fc.data.accountById[e.key]?.name ?? 'Conta'}'
                      ' · ${e.value.format()}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() {
                accountId = v!;
                amount.text = widget.available[v]!.formatPlain();
              }),
            ),
            const SizedBox(height: 12),
            MoneyField(controller: amount),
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
        key: const ValueKey('project-release-save'),
        onPressed: () async {
          if (!_form.currentState!.validate()) return;
          final ok = await runAction(
            context,
            () => widget.fc.reserveForProject(
              widget.project.id,
              amount: -Money.tryEval(amount.text)!,
              accountId: accountId,
              date: widget.fc.today,
            ),
            success: 'Reserva liberada',
          );
          if (ok && context.mounted) Navigator.pop(context);
        },
        child: const Text('Liberar'),
      ),
    ],
  );
}

/// Abre "Investir no projeto", ou avisa que falta cadastrar uma conta.
void openProjectEntry(BuildContext context, Project p) {
  if (context.read<FinanceController>().projectAccounts.isEmpty) {
    showMessage(context, 'Cadastre uma conta sua para lançar no projeto.');
    return;
  }
  push(context, ProjectEntryScreen(projectId: p.id));
}
