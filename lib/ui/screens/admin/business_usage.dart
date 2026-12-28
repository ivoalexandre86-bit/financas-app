import 'package:flutter/material.dart';

import 'package:provider/provider.dart';

import '../../../state/auth_controller.dart';
import '../../app_shell.dart' show menuPaths;
import '../../theme.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import 'business_widgets.dart';

/// Nome da tela [id] como aparece no menu (o id, se ela não existe mais).
String businessScreenName(String id) =>
    (menuPaths(isAdmin: true)[id] ?? id).split(' › ').last;

/// Nível de facilidade: nome e cor.
(String, Color) businessLevel(BuildContext context, Object? level) =>
    switch (level) {
      'facilidade' => ('Com facilidade', context.fin.positive),
      'adaptacao' => ('Em adaptação', context.fin.warning),
      'ajuda' => ('Precisa de ajuda', context.fin.negative),
      _ => ('Sem uso', context.fin.subtle),
    };

/// Pessoas usando o app e acessos às telas, dia a dia.
class UsageByDayPanel extends StatelessWidget {
  final Map<String, Object?> usage;
  const UsageByDayPanel({super.key, required this.usage});

  @override
  Widget build(BuildContext context) {
    final daily = businessList(usage['daily']);
    final since = usage['measuredSince'];
    List<(String, int)> of(String key) => [
      for (final d in daily) ('${d['day']}', businessInt(d[key])),
    ];
    return BusinessPanel(
      title: 'Uso por dia',
      subtitle: since == null
          ? 'Os acessos às telas ainda não começaram a ser contados.'
          : 'Acessos às telas contados desde ${businessDay(since)}.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BusinessDayBars(
            title: 'Pessoas que usaram o app',
            days: of('users'),
            noun: ('pessoa', 'pessoas'),
          ),
          const SizedBox(height: 18),
          BusinessDayBars(
            title: 'Acessos às telas',
            days: of('opens'),
            noun: ('acesso', 'acessos'),
          ),
        ],
      ),
    );
  }
}

/// Telas mais usadas, com acessos e pessoas, e as que ninguém abriu.
class TopScreensPanel extends StatefulWidget {
  final Map<String, Object?> usage;
  const TopScreensPanel({super.key, required this.usage});

  @override
  State<TopScreensPanel> createState() => _TopScreensPanelState();
}

class _TopScreensPanelState extends State<TopScreensPanel> {
  static const _short = 8;
  bool all = false;

  @override
  Widget build(BuildContext context) {
    final screens = businessList(widget.usage['screens']);
    final total = screens.fold<int>(0, (a, s) => a + businessInt(s['opens']));
    final max = screens.isEmpty ? 1 : businessInt(screens.first['opens']);
    final used = {for (final s in screens) s['screen']};
    // Telas do usuário comum: as que só o administrador vê não entram.
    final adminScreens = context.watch<AuthController?>()?.user?.adminScreens;
    final unused = {
      for (final e in menuPaths(
        isAdmin: false,
        adminScreens: adminScreens ?? const {},
      ).entries)
        if (!used.contains(e.key)) e.value.split(' › ').last,
    }.toList();
    final muted = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return BusinessPanel(
      title: 'Telas mais usadas',
      subtitle: 'Quantas vezes cada tela foi aberta e por quantas pessoas.',
      action: screens.length > _short
          ? TextButton(
              onPressed: () => setState(() => all = !all),
              child: Text(all ? 'Ver menos' : 'Ver todas'),
            )
          : null,
      child: screens.isEmpty
          ? const Text('Nenhum acesso registrado neste período.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in all ? screens : screens.take(_short))
                  _bar(s, total, max < 1 ? 1 : max),
                if (unused.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Sem nenhum acesso (${unused.length}): '
                    '${unused.join(', ')}.',
                    style: muted,
                  ),
                ],
              ],
            ),
    );
  }

  Widget _bar(Map<String, Object?> s, int total, int max) {
    final opens = businessInt(s['opens']);
    final name = businessScreenName('${s['screen']}');
    final people = businessPlural(businessInt(s['users']), 'pessoa', 'pessoas');
    final share = businessPct(total == 0 ? 0 : opens * 100 / total);
    return BusinessBar(
      key: ValueKey('screen-${s['screen']}'),
      label: name,
      detail: people,
      value: '$opens',
      fraction: opens / max,
      tooltip:
          '$name: ${businessPlural(opens, 'acesso', 'acessos')} ($share) por '
          '$people. Último em ${businessDay(s['last'])}.',
    );
  }
}

/// Quem usa com facilidade: nota, situação e o que levou a ela.
class UserEasePanel extends StatelessWidget {
  final Map<String, Object?> usage;
  const UserEasePanel({super.key, required this.usage});

  static int _score(Map<String, Object?> u) =>
      businessInt(businessMap(u['ease'])['score']);

  static String _top(Map<String, Object?> u) {
    final top = businessList(u['topScreens']);
    return top.isEmpty ? '—' : businessScreenName('${top.first['screen']}');
  }

  static String _last(Map<String, Object?> u) =>
      u['lastSeen'] == null ? 'nunca' : businessDay(u['lastSeen']);

  @override
  Widget build(BuildContext context) {
    final users = businessList(usage['users']);
    final muted = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    SortCol<Map<String, Object?>> number(
      String id,
      String label,
      double width, {
      bool sum = false,
    }) => SortCol(
      id: id,
      label: label,
      width: width,
      right: true,
      compare: (a, b) => businessInt(a[id]).compareTo(businessInt(b[id])),
      cell: (_, u) => GridCell(right: true, child: Text('${u[id] ?? 0}')),
      footer: sum
          ? (_, l) => Text(
              '${l.fold<int>(0, (a, u) => a + businessInt(u[id]))}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            )
          : null,
    );

    return BusinessPanel(
      title: 'Usuários: quem usa com mais facilidade',
      subtitle:
          'Nota de 0 a 100: frequência de uso (40), dias com lançamentos (40) '
          'e poucas dúvidas (20). Toque numa pessoa para ver os detalhes.',
      child: users.isEmpty
          ? const Text('Nenhum usuário neste período.')
          : SortGrid<Map<String, Object?>>(
              keyPrefix: 'business-users',
              noun: ('usuário', 'usuários'),
              rows: users,
              rowId: (u) => '${u['id']}',
              accent: (context, u) =>
                  businessLevel(context, businessMap(u['ease'])['level']).$2,
              onOpen: (u) => showDialog<void>(
                context: context,
                builder: (_) => _UserDialog(user: u),
              ),
              initialSort: 'score',
              initialAscending: false,
              tieBreak: (a, b) => '${a['name']}'.compareTo('${b['name']}'),
              columns: [
                SortCol(
                  id: 'name',
                  label: 'Usuário',
                  width: 200,
                  minWidth: 140,
                  flexible: true,
                  fill: true,
                  text: (u) => '${u['name']}',
                  compare: (a, b) => '${a['name']}'.toLowerCase().compareTo(
                    '${b['name']}'.toLowerCase(),
                  ),
                  cell: (context, u) => GridCell(
                    child: Text(
                      '${u['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                SortCol(
                  id: 'level',
                  label: 'Situação',
                  width: 160,
                  text: (u) => businessLevel(
                    context,
                    businessMap(u['ease'])['level'],
                  ).$1,
                  compare: (a, b) => _score(a).compareTo(_score(b)),
                  cell: (context, u) => GridCell(child: _status(context, u)),
                ),
                SortCol(
                  id: 'score',
                  label: 'Nota',
                  width: 90,
                  right: true,
                  highlight: true,
                  compare: (a, b) => _score(a).compareTo(_score(b)),
                  cell: (_, u) => GridCell(
                    right: true,
                    child: Text(
                      '${_score(u)}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                number('activeDays', 'Dias de uso', 120),
                number('opens', 'Acessos', 110, sum: true),
                number('screens', 'Telas', 90),
                number('entries', 'Lançamentos', 135, sum: true),
                number('doubts', 'Dúvidas', 110, sum: true),
                SortCol(
                  id: 'top',
                  label: 'Tela preferida',
                  width: 170,
                  minWidth: 130,
                  flexible: true,
                  text: _top,
                  compare: (a, b) => _top(a).compareTo(_top(b)),
                  cell: (_, u) => GridCell(
                    child: Text(
                      _top(u),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                SortCol(
                  id: 'last',
                  label: 'Último uso',
                  width: 120,
                  compare: (a, b) => '${a['lastSeen'] ?? ''}'.compareTo(
                    '${b['lastSeen'] ?? ''}',
                  ),
                  cell: (_, u) => GridCell(child: Text(_last(u))),
                ),
              ],
              compactRow: (context, u) => Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${u['name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${businessPlural(businessInt(u['activeDays']), 'dia', 'dias')}'
                          ' · ${businessPlural(businessInt(u['opens']), 'acesso', 'acessos')}'
                          ' · último uso: ${_last(u)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${_score(u)}',
                        style: context.text.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      _status(context, u),
                    ],
                  ),
                ],
              ),
              footerLabel: (context, l) => Text(
                'Total · ${businessPlural(l.length, 'usuário', 'usuários')}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gridFooterLabelStyle(context),
              ),
              compactFooter: (context, l) => Text(
                businessPlural(
                  l.fold<int>(0, (a, u) => a + businessInt(u['opens'])),
                  'acesso',
                  'acessos',
                ),
              ),
            ),
    );
  }

  static Widget _status(BuildContext context, Map<String, Object?> u) {
    final (label, color) = businessLevel(
      context,
      businessMap(u['ease'])['level'],
    );
    return NeonStatus(label: label, color: color);
  }
}

/// Detalhe de uma pessoa: de onde vem a nota e as telas que ela mais abre.
class _UserDialog extends StatelessWidget {
  final Map<String, Object?> user;
  const _UserDialog({required this.user});

  @override
  Widget build(BuildContext context) {
    final ease = businessMap(user['ease']);
    final top = businessList(user['topScreens']);
    final max = top.isEmpty ? 1 : businessInt(top.first['opens']);
    final muted = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    Widget part(String label, String key, int full, String detail) {
      final n = businessInt(ease[key]);
      return BusinessBar(
        label: label,
        detail: detail,
        value: '$n de $full',
        fraction: n / full,
        tooltip: '$label: $n de $full pontos',
      );
    }

    return AlertDialog(
      title: Text('${user['name']}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${user['email'] ?? ''}', style: muted),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    'Nota ${businessInt(ease['score'])}',
                    style: context.text.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(child: UserEasePanel._status(context, user)),
                ],
              ),
              const SizedBox(height: 8),
              part(
                'Frequência',
                'frequency',
                40,
                '${businessPlural(businessInt(user['activeDays']), 'dia', 'dias')} de uso',
              ),
              part(
                'Lançamentos',
                'tasks',
                40,
                '${businessPlural(businessInt(user['entryDays']), 'dia', 'dias')}'
                    ' com lançamento',
              ),
              part(
                'Poucas dúvidas',
                'help',
                20,
                businessPlural(
                  businessInt(user['doubts']),
                  'dúvida ou problema',
                  'dúvidas ou problemas',
                ),
              ),
              if (user['sharedAccount'] == true)
                Text(
                  'Usa a conta de outra pessoa: os lançamentos são os da '
                  'conta toda.',
                  style: muted,
                ),
              const SizedBox(height: 14),
              Text('Telas que mais abre', style: context.text.titleSmall),
              if (top.isEmpty)
                Text('Nenhum acesso registrado neste período.', style: muted)
              else
                for (final s in top)
                  BusinessBar(
                    label: businessScreenName('${s['screen']}'),
                    value: '${businessInt(s['opens'])}',
                    fraction: businessInt(s['opens']) / (max < 1 ? 1 : max),
                    tooltip: businessPlural(
                      businessInt(s['opens']),
                      'acesso',
                      'acessos',
                    ),
                  ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}
