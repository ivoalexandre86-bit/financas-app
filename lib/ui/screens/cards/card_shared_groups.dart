import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../domain/models/entities.dart';
import '../../../domain/models/shared.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../nav.dart';
import '../shared/group_screen.dart' show GroupScreen, createGroupFlow;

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

/// Grupos em que o cartão [cardId] é um dos cartões do grupo.
Set<String> sharedGroupsOfCard(FinanceController fc, String? cardId) =>
    fc.sharedGroupsOfCard(cardId);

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
    // Os outros cartões do grupo continuam (ex.: o cartão casa de cada um).
    await sc.linkGroupCard(g.id, cardId, want);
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
          if (sc.available)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('card-shared-new-group'),
                icon: const Icon(Icons.group_add_outlined, size: 18),
                label: const Text('Criar grupo (novo ou replicando um)'),
                onPressed: () async {
                  final id = await createGroupFlow(context);
                  if (id != null) onChanged({...value, id});
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _groupTile(BuildContext context, FinanceController fc, ShareGroup g) {
    final on = value.contains(g.id);
    final others = [
      for (final c in fc.sharedGroupCardList(g.id))
        if (c.id != cardId) c.name,
    ];
    final linked =
        cardId != null && fc.sharedGroupsOfCard(cardId).contains(g.id);
    final String subtitle;
    if (on && linked) {
      final since = fc.sharedGroupCardSinceOf(g.id, cardId!);
      subtitle =
          'No grupo${since == null ? '' : ': compras das faturas pagas desde '
                    '${DateFormat('MMMM/yyyy', 'pt_BR').format(since)}'}'
          '${others.isEmpty ? '' : ' · junto com ${others.join(', ')}'}';
    } else if (on) {
      subtitle =
          'Entram as compras das faturas pagas a partir deste mês'
          '${others.isEmpty ? '' : ' · ${others.join(', ')} continua no grupo'}';
    } else if (others.isNotEmpty) {
      subtitle =
          'Cartões do grupo: ${others.join(', ')}. Marque para somar este '
          'também (os dois ficam)';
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

/// Cartão de outra pessoa usado num grupo de que eu participo.
typedef SharedGroupCardEntry = ({ShareGroup group, ShareCard card});

/// Cartões dos grupos de que participo vinculados por outras pessoas
/// (ex.: o "Cartão casa" do Robson no grupo Casa).
List<SharedGroupCardEntry> sharedGroupCardsOf(BuildContext context) {
  final sc = sharedControllerOf(context, listen: true);
  if (sc == null || !sc.loaded) return const [];
  return [
    for (final g in sc.state.groups)
      if (!g.archived)
        for (final c in g.cards)
          if (c.ownerId != sc.me) (group: g, card: c),
  ];
}

/// Seção "Cartões compartilhados comigo" em Cartões de crédito: o cartão é
/// de outra pessoa (a fatura é dela); aqui aparece com a minha parte nas
/// compras do mês. Abre a tela do grupo.
class SharedGroupCardsSection extends StatelessWidget {
  final List<SharedGroupCardEntry> entries;
  const SharedGroupCardsSection({super.key, required this.entries});

  @override
  Widget build(BuildContext context) {
    final sc = sharedControllerOf(context, listen: true);
    final me = sc?.me;
    final month = YearMonth.now();
    final small = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return Padding(
      key: const ValueKey('cards-shared-with-me'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Cartões compartilhados comigo',
            style: context.text.titleMedium,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
              'Cartões de outras pessoas usados nos seus grupos. A fatura é de '
              'quem tem o cartão; a sua parte em cada compra entra no seu '
              'orçamento.',
              style: small,
            ),
          ),
          for (final x in entries)
            Card(
              key: ValueKey('cards-shared-${x.card.id}'),
              child: ListTile(
                leading: Icon(
                  Icons.credit_card,
                  color: x.card.color == null ? null : Color(x.card.color!),
                ),
                title: Text(x.card.name),
                subtitle: Text(_subtitle(x, me, month)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => push(context, GroupScreen(groupId: x.group.id)),
              ),
            ),
        ],
      ),
    );
  }

  static String _subtitle(SharedGroupCardEntry x, String? me, YearMonth m) {
    final owner = x.card.ownerName.isEmpty
        ? x.group.nameOf(x.card.ownerId)
        : x.card.ownerName;
    final list = [
      for (final e in x.group.expensesOfCard(x.card.id))
        if (e.month == m) e,
    ];
    final mine = me == null
        ? 0
        : list.fold(0, (a, e) => a + (e.allocationOf(me)?.amount ?? 0));
    final buys = list.isEmpty
        ? 'nenhuma compra em ${m.longLabel.toLowerCase()}'
        : '${list.length} ${list.length == 1 ? 'compra' : 'compras'} em '
              '${m.longLabel.toLowerCase()} · sua parte ${Money(mine).format()}';
    return 'De $owner · grupo ${x.group.name} · $buys';
  }
}
