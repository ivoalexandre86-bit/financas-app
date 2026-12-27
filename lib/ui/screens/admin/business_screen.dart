import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/money.dart';
import '../../../data/cloud/api_client.dart';
import '../../../data/cloud/cloud_auth_service.dart';
import '../../../state/auth_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import '../../app_shell.dart';
import 'business_usage.dart';
import 'business_widgets.dart';
import 'force_update_card.dart';

/// Leitura e gravação do painel do negócio no servidor.
abstract class BusinessApi {
  Future<Map<String, Object?>> metrics(int days);

  /// Uso das telas e facilidade por usuário.
  Future<Map<String, Object?>> usage(int days, {bool admins = false});
  Future<void> saveSpend(String month, String channel, int cents);
}

class HttpBusinessApi implements BusinessApi {
  final ApiClient api;
  HttpBusinessApi(this.api);
  @override
  Future<Map<String, Object?>> metrics(int days) =>
      api.get('admin/metrics?days=$days&months=6');
  @override
  Future<Map<String, Object?>> usage(int days, {bool admins = false}) =>
      api.get('admin/usage?days=$days${admins ? '&admins=1' : ''}');
  @override
  Future<void> saveSpend(String month, String channel, int cents) => api.post(
    'admin/spend',
    {'month': month, 'channel': channel, 'amountCents': cents},
  );
}

/// Painel do negócio (administradores): indicadores do negócio e do uso do
/// app, telas mais usadas, facilidade por usuário, funil, retenção e receita
/// e CAC por mês e por canal.
class BusinessScreen extends StatefulWidget {
  final BusinessApi? api;
  const BusinessScreen({super.key, this.api});

  @override
  State<BusinessScreen> createState() => _BusinessScreenState();
}

class _BusinessScreenState extends State<BusinessScreen> {
  int days = 30;

  /// Conta também o uso dos administradores.
  bool admins = false;
  BusinessApi? _api;

  /// Cliente HTTP (para o interruptor "forçar atualização").
  ApiClient? _client;

  Map<String, Object?>? _metrics;
  Map<String, Object?>? _usage;
  Object? _error;
  Object? _usageError;
  bool _loading = false;

  /// Descarta a resposta de um período que já foi trocado.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _api = widget.api;
    if (_api == null) {
      final s = context.read<AuthController>().service;
      if (s is CloudAuthService) {
        _client = s.api;
        _api = HttpBusinessApi(s.api);
      }
    }
    _load();
  }

  /// Busca os números; os da tela ficam até os novos chegarem. Sem o uso das
  /// telas (ex.: servidor antigo), o resto do painel aparece assim mesmo.
  Future<void> _load() async {
    final api = _api;
    if (api == null) return;
    final id = ++_request;
    setState(() => _loading = true);
    Map<String, Object?>? metrics, usage;
    Object? error, usageError;
    await Future.wait([
      api
          .metrics(days)
          .then<void>((v) => metrics = v, onError: (Object e) => error = e),
      api
          .usage(days, admins: admins)
          .then<void>((v) => usage = v, onError: (Object e) => usageError = e),
    ]);
    if (!mounted || id != _request) return;
    setState(() {
      _loading = false;
      _error = error;
      _usageError = usageError;
      _metrics = metrics;
      _usage = usage;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: ShellMenuButton.maybe(context),
      title: const Text('Painel do negócio'),
      actions: [
        IconButton(
          tooltip: 'Atualizar',
          onPressed: _api == null || _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      bottom: _loading && _metrics != null
          ? const PreferredSize(
              preferredSize: Size.fromHeight(2),
              child: LinearProgressIndicator(minHeight: 2),
            )
          : null,
    ),
    body: _body(context),
  );

  Widget _body(BuildContext context) {
    if (_api == null) {
      return const EmptyState(
        icon: Icons.insights_outlined,
        title: 'Disponível com a conta na nuvem',
        message: 'Os números do negócio vêm do servidor.',
      );
    }
    if (_error != null) return ErrorState(message: '$_error', onRetry: _load);
    final metrics = _metrics;
    if (metrics == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final usage = _usage;
    const gap = SizedBox(height: 14);
    // Espaço no fim para o botão "Como fazer?" não cobrir o último quadro.
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _filters(context),
          gap,
          _kpis(metrics, usage),
          gap,
          if (usage == null)
            BusinessPanel(
              title: 'Uso do app',
              child: Text(
                'Não foi possível carregar o uso das telas: $_usageError',
              ),
            )
          else ...[
            BusinessPair(
              left: TopScreensPanel(usage: usage),
              right: UsageByDayPanel(usage: usage),
            ),
            gap,
            UserEasePanel(usage: usage),
          ],
          gap,
          BusinessPair(left: _funnel(metrics), right: _retention(metrics)),
          gap,
          _months(metrics),
          gap,
          _channels(metrics),
          if (_client != null) ...[
            gap,
            BusinessPanel(
              title: 'Ajustes do sistema',
              child: ForceUpdateCard(api: _client!),
            ),
          ],
          gap,
          Text(
            'MRR pelo preço de cada plano (Básico '
            '${_money(businessMap(metrics['prices'])['basico'])}, Premium '
            '${_money(businessMap(metrics['prices'])['premium'])}); receita '
            'bruta informada pelas lojas, antes da taxa.',
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
        ],
      ),
    );
  }

  Widget _filters(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 7, label: Text('7 dias')),
          ButtonSegment(value: 30, label: Text('30 dias')),
          ButtonSegment(value: 90, label: Text('90 dias')),
        ],
        selected: {days},
        onSelectionChanged: (s) {
          days = s.first;
          _load();
        },
      ),
      FilterChip(
        key: const ValueKey('business-admins'),
        label: const Text('Incluir uso dos administradores'),
        selected: admins,
        onSelected: (v) {
          admins = v;
          _load();
        },
      ),
    ],
  );

  Widget _kpis(Map<String, Object?> metrics, Map<String, Object?>? usage) {
    final k = businessMap(metrics['kpis']);
    final t = businessMap(usage?['totals']);
    final before = businessMap(usage?['previous']);
    final active = businessInt(t['activeUsers']);
    final opens = businessInt(t['opens']);
    final previousOpens = before['opens'];
    return BusinessKpiGrid(
      tiles: [
        BusinessKpi(
          key: const ValueKey('kpi-mrr'),
          title: 'MRR',
          value: _money(k['mrrCents']),
          hint: 'receita recorrente mensal',
          icon: Icons.payments_outlined,
        ),
        BusinessKpi(
          title: 'Assinantes',
          value: '${businessInt(k['paying'])}',
          hint:
              '${businessInt(k['premium'])} Premium · '
              '${businessInt(k['basico'])} Básico',
          icon: Icons.workspace_premium_outlined,
        ),
        if (usage != null) ...[
          BusinessKpi(
            key: const ValueKey('kpi-active'),
            title: 'Usuários ativos',
            value: '$active',
            hint:
                'de ${businessPlural(businessInt(t['users']), 'cadastrado', 'cadastrados')}',
            icon: Icons.group_outlined,
            current: active,
            previous: businessInt(before['activeUsers']),
          ),
          BusinessKpi(
            key: const ValueKey('kpi-opens'),
            title: 'Acessos às telas',
            value: '$opens',
            hint: active == 0
                ? 'em $days dias'
                : '${(opens / active).toStringAsFixed(1).replaceAll('.', ',')}'
                      ' por usuário ativo',
            icon: Icons.touch_app_outlined,
            current: opens,
            previous: previousOpens is num ? previousOpens.toInt() : null,
          ),
          BusinessKpi(
            key: const ValueKey('kpi-easy'),
            title: 'Com facilidade',
            value: '${businessInt(t['easy'])}',
            hint: businessPlural(
              businessInt(t['needHelp']),
              'precisa de ajuda',
              'precisam de ajuda',
            ),
            icon: Icons.sentiment_satisfied_alt_outlined,
          ),
        ],
        BusinessKpi(
          title: 'Conversão do teste',
          value: businessPct(k['trialConversion']),
          hint:
              '${businessInt(k['trialsEnded'])} testes terminaram em $days dias',
          icon: Icons.swap_horiz,
        ),
        BusinessKpi(
          title: 'Cancelamentos',
          value: businessPct(k['churn']),
          hint: '${businessInt(k['cancellations'])} em $days dias',
          icon: Icons.person_remove_outlined,
        ),
        BusinessKpi(
          title: 'Ticket médio',
          value: _money(k['arpuCents']),
          hint: 'por assinante',
          icon: Icons.receipt_long_outlined,
        ),
        BusinessKpi(
          title: 'CAC',
          value: _money(k['cacCents']),
          hint: 'investido ÷ novos assinantes (6 meses)',
          icon: Icons.campaign_outlined,
        ),
        BusinessKpi(
          title: 'Em teste',
          value: '${businessInt(k['trial'])}',
          hint: '${businessInt(k['bonus'])} com Premium por indicação',
          icon: Icons.hourglass_bottom,
        ),
        BusinessKpi(
          title: 'Grátis',
          value: '${businessInt(k['gratis'])}',
          hint: '${businessInt(k['courtesy'])} cortesias/admins fora da conta',
          icon: Icons.card_giftcard,
        ),
        _referrals(metrics),
      ],
    );
  }

  Widget _referrals(Map<String, Object?> metrics) {
    final r = businessMap(metrics['referrals']);
    return BusinessKpi(
      title: 'Indicações premiadas',
      value: '${businessInt(r['rewarded'])}',
      hint:
          '${businessInt(r['pending'])} aguardando a 1ª cobrança · '
          '${businessInt(r['rejected'])} recusadas pelo antifraude',
      icon: Icons.share_outlined,
    );
  }

  Widget _funnel(Map<String, Object?> metrics) {
    final funnel = businessList(metrics['funnel']);
    final max = funnel.fold<int>(1, (a, f) {
      final n = businessInt(f['count']);
      return n > a ? n : a;
    });
    return BusinessPanel(
      title: 'Funil',
      subtitle:
          'Da instalação à assinatura, nos últimos $days dias. '
          'Ao lado do nome, a % da etapa anterior.',
      child: Column(
        children: [
          for (final f in funnel)
            BusinessBar(
              label: '${f['label']}',
              detail: f['fromPrevious'] is num
                  ? businessPct(f['fromPrevious'])
                  : null,
              value: '${businessInt(f['count'])}',
              fraction: businessInt(f['count']) / max,
              tooltip:
                  '${f['label']}: ${businessInt(f['count'])}'
                  '${f['fromPrevious'] is num ? ' (${businessPct(f['fromPrevious'])} da etapa anterior)' : ''}',
            ),
        ],
      ),
    );
  }

  Widget _retention(Map<String, Object?> metrics) {
    final cohorts = businessList(metrics['cohorts']).reversed.toList();
    return BusinessPanel(
      title: 'Retenção por mês de cadastro',
      subtitle: '% de quem abriu o app em cada mês depois do cadastro.',
      child: cohorts.isEmpty
          ? const Text('Ainda sem dados.')
          : BusinessRetention(cohorts: cohorts, monthLabel: _monthLabel),
    );
  }

  Widget _months(Map<String, Object?> metrics) => BusinessPanel(
    title: 'Mês a mês',
    subtitle: 'Toque num mês para lançar o investimento em divulgação.',
    child: _moneyGrid(
      keyPrefix: 'business-months',
      noun: ('mês', 'meses'),
      rows: businessList(metrics['months']),
      id: 'month',
      label: 'Mês',
      name: (r) => _monthLabel('${r['month']}'),
      initialSort: 'month',
      counts: const [
        ('signups', 'Cadastros', 125),
        ('firstCharges', '1ª cobrança', 135),
        ('cancellations', 'Cancel.', 105),
      ],
      onOpen: (r) => _editSpend(forMonth: '${r['month']}'),
    ),
  );

  Widget _channels(Map<String, Object?> metrics) {
    final rows = businessList(metrics['channels']);
    return BusinessPanel(
      title: 'Por canal (6 meses)',
      subtitle:
          'O canal vem do utm_source do link (ex.: ?utm_source=instagram). '
          'Sem ele: indicação, loja ou orgânico.',
      action: TextButton.icon(
        onPressed: _editSpend,
        icon: const Icon(Icons.add),
        label: const Text('Investimento'),
      ),
      child: rows.isEmpty
          ? const Text('Ainda sem dados.')
          : _moneyGrid(
              keyPrefix: 'business-channels',
              noun: ('canal', 'canais'),
              rows: rows,
              id: 'channel',
              label: 'Canal',
              name: (r) => '${r['channel']}',
              initialSort: 'signups',
              counts: const [
                ('signups', 'Cadastros', 125),
                ('paying', 'Assinantes', 130),
              ],
              conversion: true,
              onOpen: (r) => _editSpend(forChannel: '${r['channel']}'),
            ),
    );
  }

  /// Grade de resultado (por mês ou canal): contagens, receita, investido e
  /// CAC, com totais.
  Widget _moneyGrid({
    required String keyPrefix,
    required (String, String) noun,
    required List<Map<String, Object?>> rows,
    required String id,
    required String label,
    required String Function(Map<String, Object?>) name,
    required String initialSort,
    required List<(String, String, double)> counts,
    required ValueChanged<Map<String, Object?>> onOpen,
    bool conversion = false,
  }) {
    int sum(List<Map<String, Object?>> l, String key) =>
        l.fold(0, (a, r) => a + businessInt(r[key]));
    SortCol<Map<String, Object?>> col(
      String key,
      String label,
      double width,
      String Function(Object?) format, {
      bool total = true,
    }) => SortCol(
      id: key,
      label: label,
      width: width,
      right: true,
      compare: (a, b) =>
          ((a[key] as num?) ?? -1).compareTo((b[key] as num?) ?? -1),
      cell: (_, r) => GridCell(right: true, child: Text(format(r[key]))),
      footer: total
          ? (_, l) => Text(
              format(sum(l, key)),
              style: const TextStyle(fontWeight: FontWeight.w700),
            )
          : null,
    );
    return SortGrid<Map<String, Object?>>(
      keyPrefix: keyPrefix,
      noun: noun,
      rows: rows,
      rowId: (r) => '${r[id]}',
      accent: (context, _) => context.fin.income,
      onOpen: onOpen,
      initialSort: initialSort,
      initialAscending: false,
      tieBreak: (a, b) => '${a[id]}'.compareTo('${b[id]}'),
      columns: [
        SortCol(
          id: id,
          label: label,
          width: 110,
          fill: true,
          compare: (a, b) => '${a[id]}'.compareTo('${b[id]}'),
          cell: (_, r) => GridCell(
            child: Text(
              name(r),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        for (final (key, title, width) in counts)
          col(key, title, width, (v) => '${businessInt(v)}'),
        if (conversion)
          col('conversion', 'Conversão', 125, businessPct, total: false),
        col('revenueCents', 'Receita', 120, _money),
        col('spendCents', 'Investido', 120, _money),
        col('cacCents', 'CAC', 100, _money, total: false),
      ],
      compactRow: (context, r) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name(r), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(
            [
              for (final (key, title, _) in counts)
                '$title: ${businessInt(r[key])}',
              if (conversion) 'Conversão: ${businessPct(r['conversion'])}',
              'Receita: ${_money(r['revenueCents'])}',
              'Investido: ${_money(r['spendCents'])}',
              'CAC: ${_money(r['cacCents'])}',
            ].join(' · '),
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
        ],
      ),
      footerLabel: (context, l) => Text(
        'Total',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gridFooterLabelStyle(context),
      ),
      compactFooter: (context, l) =>
          Text('Receita: ${_money(sum(l, 'revenueCents'))}'),
    );
  }

  Future<void> _editSpend({String? forMonth, String? forChannel}) async {
    final now = DateTime.now();
    final month = TextEditingController(
      text: forMonth ?? '${now.year}-${now.month.toString().padLeft(2, '0')}',
    );
    final channel = TextEditingController(text: forChannel);
    final value = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Investimento em divulgação'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: month,
              decoration: const InputDecoration(labelText: 'Mês (AAAA-MM)'),
            ),
            TextField(
              controller: channel,
              decoration: const InputDecoration(
                labelText: 'Canal',
                helperText: 'Igual ao utm_source do link (ex.: instagram)',
              ),
            ),
            TextField(
              controller: value,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Valor investido',
                helperText: '0 apaga o lançamento',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final cents = value.text.trim() == '0'
        ? 0
        : Money.tryParse(value.text)?.cents;
    if (cents == null) {
      showMessage(context, 'Valor inválido', error: true);
      return;
    }
    final saved = await runAction(
      context,
      () => _api!.saveSpend(month.text.trim(), channel.text.trim(), cents),
      success: 'Investimento salvo',
    );
    if (saved) _load();
  }
}

String _money(Object? cents) =>
    cents is num ? Money(cents.round()).formatVisible() : '—';
String _monthLabel(String ym) {
  const names = [
    'jan',
    'fev',
    'mar',
    'abr',
    'mai',
    'jun',
    'jul',
    'ago',
    'set',
    'out',
    'nov',
    'dez',
  ];
  final p = ym.split('-');
  if (p.length != 2) return ym;
  final m = int.tryParse(p[1]) ?? 1;
  return '${names[(m - 1).clamp(0, 11)]}/${p[0].substring(2)}';
}
