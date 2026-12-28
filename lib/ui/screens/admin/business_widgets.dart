import 'package:flutter/material.dart';

import '../../theme.dart';

/// Peças do painel do negócio: indicador, quadro, barras e retenção.

String businessPct(Object? v) =>
    v is num ? '${v.toStringAsFixed(1).replaceAll('.', ',')}%' : '—';

int businessInt(Object? v) => v is num ? v.toInt() : 0;

Map<String, Object?> businessMap(Object? v) =>
    v is Map ? v.cast<String, Object?>() : const {};

List<Map<String, Object?>> businessList(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, Object?>(),
];

/// "2026-12-27" → "27/12".
String businessDay(Object? ymd) {
  final p = '$ymd'.split('-');
  return p.length == 3 ? '${p[2]}/${p[1]}' : '—';
}

String businessPlural(int n, String one, String many) =>
    '$n ${n == 1 ? one : many}';

/// Indicadores em colunas iguais: 6 por linha na tela larga, 3 na média e 2
/// no celular.
class BusinessKpiGrid extends StatelessWidget {
  final List<Widget> tiles;
  const BusinessKpiGrid({super.key, required this.tiles});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final perRow = c.maxWidth >= 1150
          ? 6
          : c.maxWidth >= 640
          ? 3
          : 2;
      const gap = 10.0;
      return Column(
        children: [
          for (var i = 0; i < tiles.length; i += perRow)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + perRow; j++) ...[
                      if (j > i) const SizedBox(width: gap),
                      Expanded(
                        child: j < tiles.length
                            ? tiles[j]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Um indicador: ícone, nome, valor, detalhe e a variação sobre o período
/// anterior ([previous] nulo = sem comparação).
class BusinessKpi extends StatelessWidget {
  final String title;
  final String value;
  final String hint;
  final IconData icon;
  final int? current;
  final int? previous;
  const BusinessKpi({
    super.key,
    required this.title,
    required this.value,
    required this.hint,
    required this.icon,
    this.current,
    this.previous,
  });

  @override
  Widget build(BuildContext context) {
    final primary = context.colors.primary;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _box(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.labelMedium?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: context.text.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (current != null && previous != null) _delta(context),
          Text(
            hint,
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
        ],
      ),
    );
  }

  Widget _delta(BuildContext context) {
    final diff = current! - previous!;
    final (icon, color) = diff > 0
        ? (Icons.trending_up, context.fin.positive)
        : diff < 0
        ? (Icons.trending_down, context.fin.negative)
        : (Icons.trending_flat, context.fin.subtle);
    return Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            diff == 0
                ? 'igual ao período anterior'
                : '${diff > 0 ? '+' : ''}$diff ante o período anterior',
            style: context.text.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

BoxDecoration _box(BuildContext context) => BoxDecoration(
  color: context.colors.surfaceContainerLow,
  borderRadius: BorderRadius.circular(14),
  border: Border.all(color: context.colors.outlineVariant),
);

/// Quadro do painel, com título, explicação curta e ação opcional.
class BusinessPanel extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? action;
  final Widget child;
  const BusinessPanel({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: _box(context),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: context.text.bodySmall?.copyWith(
                        color: context.fin.subtle,
                      ),
                    ),
                ],
              ),
            ),
            ?action,
          ],
        ),
        const SizedBox(height: 14),
        child,
      ],
    ),
  );
}

/// Dois quadros lado a lado, da mesma altura, na tela larga; um embaixo do
/// outro no resto. Não serve para grades (a altura delas não é calculável).
class BusinessPair extends StatelessWidget {
  final Widget left;
  final Widget right;
  const BusinessPair({super.key, required this.left, required this.right});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => c.maxWidth >= 1000
        ? IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: left),
                const SizedBox(width: 14),
                Expanded(child: right),
              ],
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 14), right],
          ),
  );
}

/// Barra horizontal com nome, valor e detalhe (telas mais usadas e funil).
class BusinessBar extends StatelessWidget {
  final String label;
  final String? detail;
  final String value;
  final double fraction;
  final String tooltip;
  const BusinessBar({
    super.key,
    required this.label,
    required this.value,
    required this.fraction,
    required this.tooltip,
    this.detail,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: label,
                    children: [
                      if (detail != null)
                        TextSpan(
                          text: '  $detail',
                          style: context.text.bodySmall?.copyWith(
                            color: context.fin.subtle,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                value,
                style: context.text.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            height: 8,
            decoration: BoxDecoration(
              color: context.fin.gridLine.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(4),
            ),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: fraction.clamp(0.0, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  color: context.fin.income,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Colunas por dia, com o dia e o valor ao passar o mouse ou tocar.
class BusinessDayBars extends StatelessWidget {
  final String title;

  /// Dia (AAAA-MM-DD) e valor.
  final List<(String, int)> days;

  /// Singular e plural do que se conta.
  final (String, String) noun;
  const BusinessDayBars({
    super.key,
    required this.title,
    required this.days,
    required this.noun,
  });

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(0, (a, d) => d.$2 > a ? d.$2 : a);
    final muted = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: context.text.labelLarge)),
            Text('pico: $max', style: muted),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: 120,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.fin.gridLine)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (day, n) in days)
                Expanded(
                  child: Tooltip(
                    message:
                        '${businessDay(day)}: '
                        '${businessPlural(n, noun.$1, noun.$2)}',
                    child: Container(
                      color: Colors.transparent,
                      alignment: Alignment.bottomCenter,
                      padding: EdgeInsets.symmetric(
                        horizontal: days.length > 45 ? 0.5 : 1,
                      ),
                      child: FractionallySizedBox(
                        heightFactor: max == 0 ? 0 : n / max,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 28),
                          decoration: BoxDecoration(
                            color: context.fin.income,
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(days.length > 45 ? 1 : 4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        if (days.isNotEmpty)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(businessDay(days.first.$1), style: muted),
              Text(businessDay(days.last.$1), style: muted),
            ],
          ),
      ],
    );
  }
}

/// Retenção por mês de cadastro: quanto mais forte a cor, mais gente voltou.
class BusinessRetention extends StatelessWidget {
  final List<Map<String, Object?>> cohorts;
  final String Function(String ym) monthLabel;
  const BusinessRetention({
    super.key,
    required this.cohorts,
    required this.monthLabel,
  });

  @override
  Widget build(BuildContext context) {
    final muted = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    Widget box(Widget child, {Color? color}) => Container(
      height: 34,
      margin: const EdgeInsets.all(1),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: FittedBox(fit: BoxFit.scaleDown, child: child),
    );
    return Table(
      columnWidths: const {0: FlexColumnWidth(1.3), 1: FlexColumnWidth(1.2)},
      children: [
        TableRow(
          children: [
            for (final h in [
              'Cadastro',
              'Pessoas',
              for (var i = 0; i < 6; i++) 'Mês $i',
            ])
              box(Text(h, style: muted)),
          ],
        ),
        for (final c in cohorts)
          TableRow(
            children: [
              box(Text(monthLabel('${c['month']}'))),
              box(Text('${businessInt(c['size'])}')),
              for (var i = 0; i < 6; i++)
                if (_at(c['retention'], i) case final num r)
                  box(
                    Text(businessPct(r), style: context.text.bodySmall),
                    color: context.fin.income.withValues(
                      alpha: 0.06 + 0.44 * (r / 100).clamp(0.0, 1.0),
                    ),
                  )
                else
                  box(const Text('')),
            ],
          ),
      ],
    );
  }

  static Object? _at(Object? list, int i) =>
      list is List && i < list.length ? list[i] : null;
}
