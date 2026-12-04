import 'package:flutter/material.dart' hide Simulation;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../state/finance_controller.dart';
import '../../appearance.dart';
import '../../theme.dart';
import '../../widgets/appearance_picker.dart';
import '../../widgets/tx_grid.dart';

/// Aparência da grade "Mês a mês" escolhida pelo usuário (fica salva nas
/// preferências dele): altura das linhas, fonte, tamanho, linhas da grade,
/// cabeçalho e cor de destaque. O tema (claro/escuro/cores) é o do app.
class SheetLook {
  /// compact | normal | comfortable
  final String density;

  /// Multiplicador do texto (0.9, 1, 1.1, 1.25).
  final double fontScale;

  /// default | sans | serif | mono
  final String font;

  /// Faixas alternadas nas linhas.
  final bool zebra;

  /// Linhas verticais entre os meses.
  final bool vlines;

  /// dark | light | theme
  final String header;

  /// Cor de destaque da grade; nulo = a do tema.
  final int? accent;

  const SheetLook({
    this.density = 'normal',
    this.fontScale = 1,
    this.font = 'default',
    this.zebra = true,
    this.vlines = false,
    this.header = 'dark',
    this.accent,
  });

  static const key = 'oe-sheet-look';

  factory SheetLook.fromMap(Map<String, Object?>? m) {
    if (m == null) return const SheetLook();
    return SheetLook(
      density: m['density'] as String? ?? 'normal',
      fontScale: (m['fontScale'] as num?)?.toDouble() ?? 1,
      font: m['font'] as String? ?? 'default',
      zebra: m['zebra'] as bool? ?? true,
      vlines: m['vlines'] as bool? ?? false,
      header: m['header'] as String? ?? 'dark',
      accent: (m['accent'] as num?)?.toInt(),
    );
  }

  factory SheetLook.of(FinanceController fc) =>
      SheetLook.fromMap(fc.gridFilter(key));

  Map<String, Object?> toMap() => {
    'density': density,
    'fontScale': fontScale,
    'font': font,
    'zebra': zebra,
    'vlines': vlines,
    'header': header,
    'accent': ?accent,
  };

  SheetLook copyWith({
    String? density,
    double? fontScale,
    String? font,
    bool? zebra,
    bool? vlines,
    String? header,
    int? accent,
    bool resetAccent = false,
  }) => SheetLook(
    density: density ?? this.density,
    fontScale: fontScale ?? this.fontScale,
    font: font ?? this.font,
    zebra: zebra ?? this.zebra,
    vlines: vlines ?? this.vlines,
    header: header ?? this.header,
    accent: resetAccent ? null : (accent ?? this.accent),
  );

  bool get isDefault =>
      density == 'normal' &&
      fontScale == 1 &&
      font == 'default' &&
      zebra &&
      !vlines &&
      header == 'dark' &&
      accent == null;

  /// Altura extra (ou a menos) das linhas pela densidade e pela fonte.
  double rowHeight(double base) {
    final d = switch (density) {
      'compact' => -8.0,
      'comfortable' => 8.0,
      _ => 0.0,
    };
    return (base + d) * (fontScale > 1 ? fontScale : 1);
  }

  /// Cores da grade com o cabeçalho, o destaque e as linhas escolhidas.
  GridPalette palette(BuildContext context) {
    final base = GridPalette.base(context);
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final neon = accent == null ? base.neon : Color(accent!);
    return base.copyWith(
      neon: neon,
      valueBg: accent == null ? null : neon.withValues(alpha: 0.07),
      hover: accent == null ? null : neon.withValues(alpha: 0.08),
      zebra: zebra ? null : Colors.transparent,
      header: switch (header) {
        'light' =>
          dark
              ? [cs.surfaceContainerHigh, cs.surfaceContainerHighest]
              : [cs.surfaceContainerLow, cs.surfaceContainerHigh],
        'theme' => [cs.primary, Color.lerp(cs.primary, Colors.black, 0.25)!],
        _ => null,
      },
      headerText: switch (header) {
        'light' => cs.onSurface,
        'theme' => cs.onPrimary,
        _ => null,
      },
    );
  }

  /// Família da fonte (as opcionais são carregadas na 1ª vez).
  String? get fontFamily => sheetFonts[font]?.family;
}

/// Fontes opcionais das grades.
class SheetFont {
  final String label;
  final String family;
  final List<String> files;
  const SheetFont(this.label, this.family, this.files);
}

const sheetFonts = {
  'sans': SheetFont('Arial (Liberation)', 'GridSans', [
    'assets/fonts/LiberationSans-Regular.ttf',
    'assets/fonts/LiberationSans-Bold.ttf',
  ]),
  'serif': SheetFont('Serifada (Caladea)', 'GridSerif', [
    'assets/fonts/Caladea-Regular.ttf',
    'assets/fonts/Caladea-Bold.ttf',
  ]),
  'mono': SheetFont('Monoespaçada (JetBrains Mono)', 'GridMono', [
    'assets/fonts/JetBrainsMono-Regular.ttf',
    'assets/fonts/JetBrainsMono-Bold.ttf',
  ]),
};

final _loaded = <String>{};

/// Carrega a fonte [font] (uma vez). Retorna se ela está pronta.
Future<bool> loadSheetFont(String font) async {
  final f = sheetFonts[font];
  if (f == null || _loaded.contains(f.family)) return true;
  try {
    final loader = FontLoader(f.family);
    for (final file in f.files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
    _loaded.add(f.family);
    return true;
  } catch (_) {
    return false;
  }
}

bool sheetFontReady(String font) {
  final f = sheetFonts[font];
  return f == null || _loaded.contains(f.family);
}

/// Aplica o texto (fonte e tamanho) e as cores escolhidas em [child].
class SheetLookScope extends StatelessWidget {
  final SheetLook look;
  final Widget child;
  const SheetLookScope({super.key, required this.look, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final family = sheetFontReady(look.font) ? look.fontFamily : null;
    final text = theme.textTheme.apply(
      fontFamily: family,
      fontSizeFactor: look.fontScale,
    );
    return Theme(
      data: theme.copyWith(textTheme: text),
      child: GridPaletteScope(palette: look.palette(context), child: child),
    );
  }
}

const _accents = <int>[
  0xFF0891B2, // ciano
  0xFF7C3AED, // roxo
  0xFF16A34A, // verde
  0xFFEA580C, // laranja
  0xFFDB2777, // rosa
  0xFF2563EB, // azul
  0xFF475569, // grafite
];

/// Painel "Aparência da grade": tema do app (claro/escuro/automático e
/// cores) e as opções da grade. Tudo muda na hora e fica salvo no usuário.
Future<void> showSheetLook(BuildContext context, {VoidCallback? onChanged}) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (ctx) => _SheetLookPanel(onChanged: onChanged),
    );

class _SheetLookPanel extends StatefulWidget {
  final VoidCallback? onChanged;
  const _SheetLookPanel({this.onChanged});
  @override
  State<_SheetLookPanel> createState() => _SheetLookPanelState();
}

class _SheetLookPanelState extends State<_SheetLookPanel> {
  bool loadingFont = false;

  Future<void> _set(SheetLook look) async {
    final fc = context.read<FinanceController>();
    if (!sheetFontReady(look.font)) {
      setState(() => loadingFont = true);
      await loadSheetFont(look.font);
      if (!mounted) return;
      setState(() => loadingFont = false);
    }
    await fc.saveGridFilter(SheetLook.key, look.toMap());
    widget.onChanged?.call();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final look = SheetLook.of(fc);
    final mode = Appearance.fromSettings(fc.data.settings).mode;
    final title = context.text.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
    );
    Widget section(String label, Widget child) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: title),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
    Widget seg<T>(
      String keyName,
      T value,
      Map<T, String> options,
      ValueChanged<T> onChanged,
    ) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SegmentedButton<T>(
        key: ValueKey(keyName),
        showSelectedIcon: false,
        segments: [
          for (final e in options.entries)
            ButtonSegment(value: e.key, label: Text(e.value), tooltip: e.value),
        ],
        selected: {value},
        onSelectionChanged: (v) => onChanged(v.first),
      ),
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Aparência da grade',
                    style: context.text.titleLarge,
                  ),
                ),
                if (!look.isDefault)
                  TextButton.icon(
                    key: const ValueKey('sheet-look-reset'),
                    onPressed: () => _set(const SheetLook()),
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Padrão'),
                  ),
              ],
            ),
            section(
              'Tema do app',
              seg<String>(
                'sheet-look-mode',
                mode,
                const {
                  'light': 'Claro',
                  'dark': 'Escuro',
                  'system': 'Automático',
                },
                (v) {
                  final s = fc.data.settings.copyWith(themeMode: v);
                  appearance.value = Appearance.fromSettings(s);
                  fc.saveSettings(s);
                },
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('sheet-look-theme-more'),
                onPressed: () => showAppearanceSheet(context),
                icon: const Icon(Icons.palette_outlined),
                label: const Text('Cores e paletas (personalizado)...'),
              ),
            ),
            section(
              'Altura das linhas',
              seg<String>('sheet-look-density', look.density, const {
                'compact': 'Compacta',
                'normal': 'Normal',
                'comfortable': 'Confortável',
              }, (v) => _set(look.copyWith(density: v))),
            ),
            section(
              'Tamanho do texto',
              seg<double>('sheet-look-size', look.fontScale, {
                0.9: 'P',
                1.0: 'M',
                1.1: 'G',
                1.25: 'GG',
              }, (v) => _set(look.copyWith(fontScale: v))),
            ),
            section(
              'Fonte',
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (k, label) in [
                    ('default', 'Padrão do app'),
                    for (final e in sheetFonts.entries) (e.key, e.value.label),
                  ])
                    ChoiceChip(
                      key: ValueKey('sheet-look-font-$k'),
                      label: Text(
                        label,
                        style: TextStyle(fontFamily: sheetFonts[k]?.family),
                      ),
                      selected: look.font == k,
                      onSelected: (_) => _set(look.copyWith(font: k)),
                    ),
                  if (loadingFont)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                ],
              ),
            ),
            section(
              'Cabeçalho',
              seg<String>('sheet-look-header', look.header, const {
                'dark': 'Escuro',
                'light': 'Claro',
                'theme': 'Cor do tema',
              }, (v) => _set(look.copyWith(header: v))),
            ),
            section(
              'Cor de destaque',
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Swatch(
                    key: const ValueKey('sheet-look-accent-default'),
                    color: null,
                    selected: look.accent == null,
                    onTap: () => _set(look.copyWith(resetAccent: true)),
                  ),
                  for (final c in _accents)
                    _Swatch(
                      key: ValueKey('sheet-look-accent-$c'),
                      color: Color(c),
                      selected: look.accent == c,
                      onTap: () => _set(look.copyWith(accent: c)),
                    ),
                ],
              ),
            ),
            section(
              'Linhas da grade',
              Column(
                children: [
                  SwitchListTile(
                    key: const ValueKey('sheet-look-zebra'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Faixas alternadas (zebrado)'),
                    value: look.zebra,
                    onChanged: (v) => _set(look.copyWith(zebra: v)),
                  ),
                  SwitchListTile(
                    key: const ValueKey('sheet-look-vlines'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Linhas entre os meses'),
                    value: look.vlines,
                    onChanged: (v) => _set(look.copyWith(vlines: v)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Fica salvo no seu usuário. O tema vale para o app todo; o '
              'resto, para esta grade.',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color? color;
  final bool selected;
  final VoidCallback onTap;
  const _Swatch({
    super.key,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: color == null ? 'Do tema' : '',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color ?? cs.surfaceContainerHighest,
            border: Border.all(
              color: selected ? cs.onSurface : cs.outlineVariant,
              width: selected ? 3 : 1,
            ),
          ),
          child: color == null
              ? Icon(Icons.auto_awesome, size: 16, color: cs.onSurfaceVariant)
              : null,
        ),
      ),
    );
  }
}
