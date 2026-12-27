import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../domain/models/asset.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/form_fields.dart';
import '../../widgets/plan_upsell.dart';

/// Bens e dívidas que o plano Grátis permite.
const gratisAssetLimit = 2;

bool _assetLimitReached(BuildContext context) =>
    isGratisPlan(context, listen: false) &&
    context.read<FinanceController>().assets.where((a) => !a.isFgts).length >=
        gratisAssetLimit;

/// No limite do plano Grátis, explica e devolve `false`.
bool canAddAsset(BuildContext context) {
  if (!_assetLimitReached(context)) return true;
  showPlanUpsell(
    context,
    feature:
        'No plano Grátis você pode registrar $gratisAssetLimit bens, '
        'investimentos ou dívidas. Assine o Básico para acompanhar todo o '
        'seu patrimônio.',
  );
  return false;
}

/// Abre "Lançar investimento". Com [target], já vem com ele escolhido.
void openInvestmentEntry(BuildContext context, {Asset? target}) {
  final fc = context.read<FinanceController>();
  final hasTarget =
      fc.assets.any((a) => a.isInvestment) ||
      (fc.investmentAccounts.isNotEmpty && fc.investmentSources.isNotEmpty);
  if (!hasTarget && !canAddAsset(context)) return;
  push(
    context,
    InvestmentEntryScreen(
      assetId: target?.id,
      allowNew: !_assetLimitReached(context),
    ),
  );
}

/// "Lançar investimento": onde, quanto e se o dinheiro saiu de uma conta.
class InvestmentEntryScreen extends StatefulWidget {
  final String? assetId;

  /// Pode criar um investimento novo (limite do plano Grátis).
  final bool allowNew;
  const InvestmentEntryScreen({super.key, this.assetId, this.allowNew = true});
  @override
  State<InvestmentEntryScreen> createState() => _InvestmentEntryScreenState();
}

class _InvestmentEntryScreenState extends State<InvestmentEntryScreen> {
  static const _new = 'new';
  final _form = GlobalKey<FormState>();
  final name = TextEditingController();
  final amount = TextEditingController();

  /// `new`, `asset:<id>` ou `account:<id>`.
  String? target;
  bool fromAccount = true;
  String? accountId;
  late DateTime date;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    final fc = context.read<FinanceController>();
    date = fc.today;
    final sources = fc.investmentSources;
    fromAccount = sources.isNotEmpty;
    if (widget.assetId != null) {
      target = 'asset:${widget.assetId}';
    } else if (widget.allowNew && _targets(fc).isEmpty) {
      target = _new;
    }
    if (sources.length == 1) accountId = sources.single.id;
    amount.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    name.dispose();
    amount.dispose();
    super.dispose();
  }

  /// Investimentos já cadastrados e contas do tipo Investimentos.
  Map<String, String> _targets(FinanceController fc) => {
    for (final a in fc.assets)
      if (a.isInvestment) 'asset:${a.id}': a.name,
    if (fc.investmentSources.isNotEmpty)
      for (final a in fc.investmentAccounts)
        if (fc.investmentSources.any((s) => s.id == a.id))
          'account:${a.id}': '${a.name} (conta)',
  };

  String? get _targetAccountId => (target?.startsWith('account:') ?? false)
      ? target!.substring('account:'.length)
      : null;

  Future<void> _save(FinanceController fc) async {
    if (!_form.currentState!.validate()) return;
    final value = Money.tryEval(amount.text)!;
    final toAccount = _targetAccountId;
    setState(() => saving = true);
    final ok = await runAction(context, () {
      if (toAccount != null) {
        return fc.transferToInvestment(
          fc.data.accountById[toAccount]!,
          amount: value,
          date: date,
          accountId: accountId!,
        );
      }
      final asset = target == _new
          ? Asset(
              id: newId('asset_'),
              name: name.text.trim(),
              kind: AssetKind.investment,
              value: Money.zero,
            )
          : fc.assets.firstWhere((a) => 'asset:${a.id}' == target);
      return fc.addInvestment(
        asset,
        amount: value,
        date: date,
        accountId: fromAccount ? accountId : null,
      );
    }, success: 'Investimento lançado');
    if (!mounted) return;
    setState(() => saving = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final targets = _targets(fc);
    final toAccount = _targetAccountId;
    final sources = fc.investmentSources
        .where((a) => a.id != toAccount)
        .toList();
    final debits = toAccount != null || fromAccount;
    final future = date.isAfter(fc.today);
    return Scaffold(
      appBar: AppBar(title: const Text('Lançar investimento')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            if (targets.isNotEmpty) ...[
              DropdownButtonFormField<String>(
                key: const ValueKey('investment-target'),
                initialValue: target,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Onde você investiu?',
                ),
                items: [
                  if (widget.allowNew)
                    const DropdownMenuItem(
                      value: _new,
                      child: Text('+ Novo investimento'),
                    ),
                  for (final e in targets.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                validator: (v) => v == null ? 'Escolha o investimento' : null,
                onChanged: (v) => setState(() {
                  target = v;
                  if (accountId == _targetAccountId) accountId = null;
                }),
              ),
              const SizedBox(height: 12),
            ],
            if (target == _new) ...[
              TextFormField(
                key: const ValueKey('investment-name'),
                controller: name,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Nome do investimento',
                  hintText: 'Ex.: Tesouro Selic, CDB, Ações',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Informe o nome' : null,
              ),
              const SizedBox(height: 12),
            ],
            MoneyField(
              key: const ValueKey('investment-amount'),
              controller: amount,
              label: 'Quanto você investiu?',
            ),
            const SizedBox(height: 12),
            DateField(
              value: date,
              onChanged: (d) => setState(() => date = d ?? date),
            ),
            if (future)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(
                  'Escolha a data de hoje ou uma que já passou.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.error,
                  ),
                ),
              ),
            if (toAccount == null && sources.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('De onde veio o dinheiro?', style: context.text.titleMedium),
              const SizedBox(height: 8),
              _option(
                key: 'investment-from-account',
                value: true,
                icon: Icons.account_balance_outlined,
                title: 'Saiu de uma conta',
                help: 'O app desconta do saldo da conta.',
              ),
              _option(
                key: 'investment-existing',
                value: false,
                icon: Icons.trending_up,
                title: 'Já estava investido',
                help: 'Só registra o valor. Nenhum saldo muda.',
              ),
            ],
            if (debits) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('investment-account-$toAccount'),
                initialValue: sources.any((a) => a.id == accountId)
                    ? accountId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Sai da conta'),
                items: [
                  for (final a in sources)
                    DropdownMenuItem(
                      value: a.id,
                      child: Text(a.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                validator: (v) => v == null ? 'Selecione uma conta' : null,
                onChanged: (v) => setState(() => accountId = v),
              ),
            ],
            const SizedBox(height: 16),
            _summary(context, fc, debits: debits),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('investment-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: saving || future ? null : () => _save(fc),
              child: const Text('Salvar investimento'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _option({
    required String key,
    required bool value,
    required IconData icon,
    required String title,
    required String help,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: ListTile(
      key: ValueKey(key),
      selected: fromAccount == value,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(help),
      trailing: Icon(
        fromAccount == value
            ? Icons.radio_button_checked
            : Icons.radio_button_off,
      ),
      onTap: () => setState(() => fromAccount = value),
    ),
  );

  /// O que vai acontecer ao salvar, em uma frase.
  Widget _summary(
    BuildContext context,
    FinanceController fc, {
    required bool debits,
  }) {
    final v = Money.tryEval(amount.text);
    final account = fc.data.accountById[accountId];
    if (v == null || !v.isPositive || (debits && account == null)) {
      return const SizedBox.shrink();
    }
    final text = !debits
        ? 'Seus investimentos aumentam ${v.format()}. Nenhum saldo muda.'
        : _targetAccountId != null
        ? '${v.format()} saem de ${account!.name} e entram nos investimentos, '
              'como transferência.'
        : '${v.format()} saem de ${account!.name} e entram nos investimentos. '
              'Em Movimentações aparece como despesa de Investimentos em '
              '${Dates.format(date)}.';
    return Text(
      text,
      key: const ValueKey('investment-summary'),
      style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
    );
  }
}
