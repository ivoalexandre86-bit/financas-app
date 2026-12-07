import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';

/// [SharedController] do app, ou null fora dele (ex.: testes sem o grupo).
SharedController? sharedControllerOf(
  BuildContext context, {
  bool listen = false,
}) {
  try {
    return Provider.of<SharedController>(context, listen: listen);
  } on ProviderNotFoundException {
    return null;
  }
}

/// Grupos (que eu gerencio) em que o cartão [cardId] é o "cartão do grupo".
Set<String> sharedGroupsOfCard(FinanceController fc, String? cardId) => {
  if (cardId != null)
    for (final e in fc.data.settings.sharedGroupCards.entries)
      if (e.value == cardId) e.key,
};

/// Grava a escolha do formulário do cartão: vincula o cartão aos grupos de
/// [selected] e desvincula dos que saíram. Devolve os grupos que mudaram.
Future<List<String>> saveCardSharedGroups(
  SharedController sc,
  String cardId,
  Set<String> selected,
) async {
  final fc = sc.finance;
  final before = sharedGroupsOfCard(fc, cardId);
  final changed = <String>[];
  for (final g in sc.managedGroups) {
    final want = selected.contains(g.id);
    if (want == before.contains(g.id)) continue;
    await sc.setGroupCard(g.id, want ? cardId : null);
    changed.add(g.id);
  }
  return changed;
}

/// Seção "Despesas compartilhadas" do formulário do cartão: escolhe os
/// grupos em que o cartão é usado (ex.: "Cartão casa" → grupo Casa).
class CardSharedGroupsField extends StatelessWidget {
  final String? cardId;
  final Set<String> value;
  final ValueChanged<Set<String>> onChanged;

  const CardSharedGroupsField({
    super.key,
    required this.cardId,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final sc = sharedControllerOf(context, listen: true);
    if (sc == null) return const SizedBox.shrink();
    final fc = context.watch<FinanceController>();
    final groups = sc.managedGroups.where((g) => !g.archived).toList();
    final small = context.text.bodySmall?.copyWith(color: context.fin.subtle);

    Widget hint(String text) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(text, style: small),
    );

    return Padding(
      key: const ValueKey('card-shared-groups'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Despesas compartilhadas', style: context.text.titleSmall),
          hint(
            'Use este cartão nas compras de um grupo (ex.: cartão casa). Toda '
            'compra dele entra no grupo com a divisão da categoria, uma única '
            'vez na sua fatura, e ele já vem marcado ao lançar uma despesa '
            'compartilhada.',
          ),
          if (!sc.available)
            hint(
              'Disponível ao entrar com a sua conta na nuvem: as despesas '
              'compartilhadas ficam no servidor.',
            )
          else if (groups.isEmpty)
            hint(
              sc.loaded
                  ? 'Você ainda não gerencia nenhum grupo. Crie um em '
                        'Lançamentos > Movimentações > Compartilhadas e volte '
                        'aqui para vincular o cartão.'
                  : 'Carregando os seus grupos…',
            )
          else
            for (final g in groups) _groupTile(context, fc, g),
        ],
      ),
    );
  }

  Widget _groupTile(BuildContext context, FinanceController fc, ShareGroup g) {
    final on = value.contains(g.id);
    final otherId = fc.data.settings.sharedGroupCards[g.id];
    final other = otherId == null || otherId == cardId
        ? null
        : fc.data.cardById[otherId];
    final String subtitle;
    if (on && other != null) {
      subtitle = 'Substitui o ${other.name} como cartão do grupo';
    } else if (on && otherId == cardId && cardId != null) {
      final iso = fc.data.settings.sharedGroupCardSince[g.id];
      final since = iso == null ? null : Dates.fromIso(iso);
      subtitle = since == null
          ? 'Cartão do grupo'
          : 'Cartão do grupo: compras das faturas pagas desde '
                '${DateFormat('MMMM/yyyy', 'pt_BR').format(since)}';
    } else if (on) {
      subtitle = 'Entram as compras das faturas pagas a partir deste mês';
    } else if (other != null) {
      subtitle = 'Hoje o cartão do grupo é o ${other.name}';
    } else {
      subtitle = '${g.splitIds.length} pessoas · sem cartão vinculado';
    }
    return CheckboxListTile(
      key: ValueKey('card-shared-${g.id}'),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: on,
      title: Text('Usar no grupo ${g.name}'),
      subtitle: Text(subtitle),
      onChanged: (v) =>
          onChanged(v == true ? {...value, g.id} : ({...value}..remove(g.id))),
    );
  }
}

/// Nomes dos grupos em que [card] é o cartão do grupo ("Casa, Viagem").
String sharedGroupNames(BuildContext context, CreditCard card) {
  final sc = sharedControllerOf(context, listen: true);
  if (sc == null) return '';
  final fc = context.read<FinanceController>();
  return [
    for (final id in sharedGroupsOfCard(fc, card.id))
      if (sc.group(id) case final g? when !g.archived) g.name,
  ].join(', ');
}
