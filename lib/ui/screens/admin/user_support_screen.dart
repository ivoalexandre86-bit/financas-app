import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/money.dart';
import '../../../data/cloud/cloud_auth_service.dart';
import '../../../data/cloud/support_api.dart';
import '../../../state/auth_controller.dart';

/// Cliente do suporte quando há login na nuvem (nulo na demonstração).
SupportApi? supportApiOf(BuildContext context) {
  final auth = context.read<AuthController>();
  final s = auth.service;
  if (s is! CloudAuthService || auth.user == null || auth.user!.isDemo) {
    return null;
  }
  return HttpSupportApi(s.api);
}

/// Suporte ao usuário (somente administradores): mostra, só para leitura,
/// cartões, contas, grupos, Open Finance e lançamentos que parecem
/// duplicados de um usuário. Nada é alterado e cada consulta fica
/// registrada.
class UserSupportScreen extends StatefulWidget {
  final String userId;
  final String userName;
  final SupportApi? api;
  const UserSupportScreen({
    super.key,
    required this.userId,
    required this.userName,
    this.api,
  });

  @override
  State<UserSupportScreen> createState() => _UserSupportScreenState();
}

class _UserSupportScreenState extends State<UserSupportScreen> {
  late final SupportApi? _api = widget.api ?? supportApiOf(context);
  Future<(Map<String, Object?>, Map<String, Object?>)>? _data;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final api = _api;
    if (api == null) return;
    final next = Future.wait([
      api.overview(widget.userId),
      api.duplicates(widget.userId),
    ]).then((r) => (r[0], r[1]));
    setState(() {
      _data = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Suporte: ${widget.userName}'),
        actions: [
          IconButton(
            tooltip: 'Atualizar',
            onPressed: _api == null ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _api == null
          ? const Center(child: Text('Disponível só com a conta na nuvem.'))
          : FutureBuilder(
              future: _data,
              builder: (context, snap) {
                if (snap.hasError) {
                  return Center(
                    child: Text('Não foi possível carregar: ${snap.error}'),
                  );
                }
                final d = snap.data;
                if (d == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return _Body(overview: d.$1, duplicates: d.$2);
              },
            ),
    );
  }
}

List<Map<String, Object?>> _list(Object? v) => [
  for (final e in (v is List ? v : const []))
    if (e is Map) e.cast<String, Object?>(),
];

String _money(Object? cents) =>
    Money(cents is num ? cents.toInt() : 0).formatVisible();

String _date(Object? v) {
  final s = '${v ?? ''}';
  if (s.length < 10) return s;
  return '${s.substring(8, 10)}/${s.substring(5, 7)}/${s.substring(0, 4)}';
}

class _Body extends StatelessWidget {
  final Map<String, Object?> overview;
  final Map<String, Object?> duplicates;
  const _Body({required this.overview, required this.duplicates});

  @override
  Widget build(BuildContext context) {
    final cards = _list(overview['cards']);
    final accounts = _list(overview['accounts']);
    final usage = _list(overview['usage']);
    final groups = _list(overview['groups']);
    final of = _list(overview['openFinance']);
    final txDup = _list(duplicates['transactions']);
    final shDup = _list(duplicates['shared']);
    final nameOf = {
      for (final c in [...cards, ...accounts])
        '${c['id']}': '${c['name'] ?? c['id']}',
    };
    int countFor(String key, String id) => usage
        .where((u) => u[key] == id)
        .fold(0, (s, u) => s + ((u['transactions'] as num?)?.toInt() ?? 0));
    int bankFor(String key, String id) => usage
        .where((u) => u[key] == id)
        .fold(0, (s, u) => s + ((u['fromBank'] as num?)?.toInt() ?? 0));

    Widget header(String t, {String? subtitle}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t, style: Theme.of(context).textTheme.titleMedium),
          if (subtitle != null)
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );

    return ListView(
      key: const ValueKey('support-body'),
      children: [
        const ListTile(
          leading: Icon(Icons.visibility_outlined),
          title: Text('Somente leitura'),
          subtitle: Text(
            'Nada é alterado nos dados do usuário. Esta consulta fica registrada.',
          ),
        ),
        header(
          'Possíveis duplicadas',
          subtitle:
              'Mesmo valor, mesmo cartão ou conta, até ${duplicates['days'] ?? 3} dias de diferença.',
        ),
        if (txDup.isEmpty && shDup.isEmpty)
          const ListTile(
            key: ValueKey('support-no-dups'),
            leading: Icon(Icons.check_circle_outline),
            title: Text('Nenhuma duplicada encontrada'),
          ),
        for (final p in txDup)
          ListTile(
            key: ValueKey('support-dup-tx-${(p['a'] as Map)['id']}'),
            leading: const Icon(Icons.content_copy),
            title: Text(
              '${(p['a'] as Map)['description']} · ${_money(p['amount'])}',
            ),
            subtitle: Text(
              '${_date((p['a'] as Map)['date'])} e ${_date((p['b'] as Map)['date'])}'
              ' · ${nameOf['${p['source']}'] ?? 'sem cartão/conta'}'
              '${(p['a'] as Map)['externalId'] != null || (p['b'] as Map)['externalId'] != null ? ' · uma veio do banco' : ''}',
            ),
          ),
        for (final p in shDup)
          ListTile(
            key: ValueKey('support-dup-shared-${(p['a'] as Map)['id']}'),
            leading: const Icon(Icons.groups_outlined),
            title: Text('${p['description']} · ${_money(p['total'])}'),
            subtitle: Text(
              '${_date((p['a'] as Map)['date'])} em ${(p['a'] as Map)['group']}'
              ' e ${_date((p['b'] as Map)['date'])} em ${(p['b'] as Map)['group']}'
              '${(p['a'] as Map)['groupId'] != (p['b'] as Map)['groupId'] ? ' (grupos diferentes)' : ''}',
            ),
          ),
        header('Cartões'),
        if (cards.isEmpty) const ListTile(title: Text('Nenhum cartão')),
        for (final c in cards)
          ListTile(
            leading: const Icon(Icons.credit_card),
            title: Text(
              '${c['name'] ?? 'Cartão'}${c['bank'] != null ? ' · ${c['bank']}' : ''}',
            ),
            subtitle: Text(
              '${countFor('cardId', '${c['id']}')} lançamento(s)'
              ' · ${bankFor('cardId', '${c['id']}')} do banco'
              '${c['active'] == false ? ' · inativo' : ''}',
            ),
          ),
        header('Contas'),
        if (accounts.isEmpty) const ListTile(title: Text('Nenhuma conta')),
        for (final a in accounts)
          ListTile(
            leading: const Icon(Icons.account_balance_outlined),
            title: Text('${a['name'] ?? 'Conta'}'),
            subtitle: Text(
              '${countFor('accountId', '${a['id']}')} lançamento(s)'
              ' · ${bankFor('accountId', '${a['id']}')} do banco',
            ),
          ),
        header('Grupos'),
        if (groups.isEmpty)
          const ListTile(title: Text('Não participa de grupos')),
        for (final g in groups)
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: Text(
              '${g['name']}${g['archived'] == true ? ' (arquivado)' : ''}',
            ),
            subtitle: Text(
              'Criado em ${_date(g['createdAt'])} · ${g['expenses']} despesa(s) · '
              '${_list(g['members']).map((m) => m['name']).join(', ')}'
              '${_list(g['cards']).isEmpty ? '' : ' · cartões: ${_list(g['cards']).map((c) => '${c['name']} (${c['owner']})').join(', ')}'}',
            ),
          ),
        header('Open Finance'),
        if (of.isEmpty)
          const ListTile(
            key: ValueKey('support-no-of'),
            leading: Icon(Icons.link_off),
            title: Text('Nenhuma conexão gravada no servidor'),
            subtitle: Text(
              'Se o usuário diz que conectou, a conexão não chegou a ser concluída.',
            ),
          ),
        for (final i in of)
          ListTile(
            leading: const Icon(Icons.account_balance),
            title: Text(
              '${i['institution'] ?? 'Banco'} · ${i['status'] ?? ''}',
            ),
            subtitle: Text(
              'Conectado em ${_date(i['createdAt'])} · ${i['transactions']} transação(ões)'
              '${i['error'] != null ? ' · erro: ${i['error']}' : ''}',
            ),
          ),
        const SizedBox(height: 24),
      ],
    );
  }
}
