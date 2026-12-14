import 'package:flutter/material.dart';

import '../../state/finance_controller.dart';
import '../theme.dart';

/// Com conta do casal cadastrada, todo lançamento em conta pergunta de
/// onde sai (ou para onde vai) o dinheiro: a minha conta ou a do casal.
/// Não vem marcado: a pessoa escolhe sempre. Sem conta do casal, não
/// aparece.
class JointChoiceField extends StatelessWidget {
  final FinanceController fc;

  /// Nulo = ainda não escolhido.
  final bool? value;
  final bool income;
  final ValueChanged<bool> onChanged;

  const JointChoiceField({
    super.key,
    required this.fc,
    required this.value,
    required this.onChanged,
    this.income = false,
  });

  /// Conta a usar para a escolha [joint]: mantém [current] se já for do
  /// lado escolhido; senão, a primeira daquele lado.
  static String? accountFor(FinanceController fc, bool joint, String? current) {
    final side = joint ? fc.jointAccounts : fc.personalAccounts;
    if (side.any((a) => a.id == current)) return current;
    return side.firstOrNull?.id;
  }

  /// Há escolha a fazer: contas do casal **e** contas só minhas.
  static bool asks(FinanceController fc) =>
      fc.jointAccounts.isNotEmpty && fc.personalAccounts.isNotEmpty;

  /// A conta [accountId] é do casal (nulo quando não há conta).
  static bool? isJoint(FinanceController fc, String? accountId) {
    if (accountId == null) return null;
    return fc.data.accounts.where((a) => a.id == accountId).firstOrNull?.joint;
  }

  @override
  Widget build(BuildContext context) {
    if (!asks(fc)) return const SizedBox.shrink();
    return FormField<bool>(
      key: const ValueKey('joint-choice'),
      validator: (_) => value == null
          ? (income
                ? 'Escolha onde entra: na sua conta ou na do casal'
                : 'Escolha de onde sai: da sua conta ou da do casal')
          : null,
      builder: (state) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              income ? 'Creditar em' : 'Debitar de',
              style: context.text.labelLarge,
            ),
            const SizedBox(height: 6),
            SegmentedButton<bool>(
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: false,
                  icon: Icon(Icons.person_outline),
                  label: Text('Minha conta', key: ValueKey('joint-mine')),
                ),
                ButtonSegment(
                  value: true,
                  icon: Icon(Icons.favorite_border),
                  label: Text('Conta do casal', key: ValueKey('joint-ours')),
                ),
              ],
              selected: {?value},
              onSelectionChanged: (s) {
                if (s.isEmpty) return;
                onChanged(s.first);
                state.didChange(s.first);
              },
            ),
            if (state.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(
                  state.errorText!,
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
