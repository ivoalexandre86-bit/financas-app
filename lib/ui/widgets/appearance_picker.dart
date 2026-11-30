import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../state/finance_controller.dart';
import '../appearance.dart';
import '../theme.dart';

/// Grava a aparência no usuário e aplica na hora.
void _save(
  BuildContext context, {
  String? mode,
  String? palette,
  Color? primary,
  Color? accent,
  bool reset = false,
}) {
  final fc = context.read<FinanceController>();
  final s = fc.data.settings.copyWith(
    themeMode: mode,
    themePalette: palette,
    themePrimary: primary?.toARGB32(),
    themeAccent: accent?.toARGB32(),
    resetThemeColors: reset,
  );
  appearance.value = Appearance.fromSettings(s);
  fc.saveSettings(s);
}

/// Escolha de estilo (Claro/Escuro/Automático) e cores (paletas prontas ou
/// cor principal e de realce próprias), como no sistema de cadastros de
/// logística. Muda na hora e fica salvo no usuário.
class AppearancePicker extends StatelessWidget {
  final bool compact;
  const AppearancePicker({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final look = Appearance.fromSettings(fc.data.settings);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final resolved = look.resolve(dark: dark);
    final hint = styleOptions.firstWhere(
      (o) => o.value == look.mode,
      orElse: () => styleOptions.last,
    );
    final label = context.text.labelLarge?.copyWith(
      fontWeight: FontWeight.w700,
      color: context.colors.onSurfaceVariant,
    );

    void setCustom({Color? primary, Color? accent}) => _save(
      context,
      palette: 'custom',
      primary: primary ?? resolved.primary,
      accent: accent ?? resolved.accent,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Estilo', style: label),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final o in styleOptions) ...[
              if (o != styleOptions.first) const SizedBox(width: 8),
              Expanded(
                child: _StyleCard(
                  key: ValueKey('style-${o.value}'),
                  option: o,
                  selected: look.mode == o.value,
                  look: look,
                  onTap: () => _save(context, mode: o.value),
                ),
              ),
            ],
          ],
        ),
        if (!compact) ...[
          const SizedBox(height: 6),
          Text(hint.hint, style: context.text.bodySmall),
        ],
        const SizedBox(height: 16),
        Text('Cores', style: label),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in palettes)
              _Swatch(
                key: ValueKey('palette-${p.value}'),
                palette: p,
                selected: resolved.palette == p.value,
                onTap: () => _save(
                  context,
                  palette: p.value,
                  primary: p.primary,
                  accent: p.accent,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        _ColorRow(
          key: const ValueKey('custom-primary'),
          color: resolved.primary,
          title: 'Cor principal',
          subtitle: 'menu, botões e destaques',
          onPick: (c) => setCustom(primary: c),
        ),
        _ColorRow(
          key: const ValueKey('custom-accent'),
          color: resolved.accent,
          title: 'Cor de realce',
          subtitle: 'selos e indicadores',
          onPick: (c) => setCustom(accent: c),
        ),
        if (look.palette != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('appearance-reset'),
              icon: const Icon(Icons.restart_alt, size: 18),
              label: const Text('Voltar às cores padrão do estilo'),
              onPressed: () => _save(context, reset: true),
            ),
          ),
        Text(
          'Fica salvo no seu usuário (vale no celular e no computador).',
          style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
        ),
      ],
    );
  }
}

/// Painel "Aparência" aberto pelo menu lateral.
Future<void> showAppearanceSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 520),
  builder: (ctx) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Aparência', style: ctx.text.titleLarge),
          const SizedBox(height: 12),
          const AppearancePicker(compact: true),
        ],
      ),
    ),
  ),
);

class _StyleCard extends StatelessWidget {
  final StyleOption option;
  final bool selected;
  final Appearance look;
  final VoidCallback onTap;
  const _StyleCard({
    super.key,
    required this.option,
    required this.selected,
    required this.look,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: cs.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? cs.primary : cs.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              children: [
                AspectRatio(
                  aspectRatio: 1.6,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: switch (option.value) {
                      'light' => _Preview(dark: false, look: look),
                      'dark' => _Preview(dark: true, look: look),
                      _ => Stack(
                        fit: StackFit.expand,
                        children: [
                          _Preview(dark: false, look: look),
                          ClipPath(
                            clipper: _Diagonal(),
                            child: _Preview(dark: true, look: look),
                          ),
                        ],
                      ),
                    },
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(option.icon, size: 16),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        option.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Miniatura do estilo: fundo, menu lateral e um cartão.
class _Preview extends StatelessWidget {
  final bool dark;
  final Appearance look;
  const _Preview({required this.dark, required this.look});

  @override
  Widget build(BuildContext context) {
    final t = dark ? AppTheme.dark(look) : AppTheme.light(look);
    final fin = t.extension<FinColors>()!;
    final cs = t.colorScheme;
    return ColoredBox(
      color: cs.surface,
      child: Row(
        children: [
          FractionallySizedBox(
            heightFactor: 1,
            child: Container(width: 14, color: fin.sidebarBg),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: cs.outlineVariant),
                ),
                padding: const EdgeInsets.all(4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(height: 4, width: 28, color: cs.primary),
                    const SizedBox(height: 3),
                    Container(height: 4, width: 14, color: fin.accent),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Diagonal extends CustomClipper<Path> {
  @override
  Path getClip(Size s) => Path()
    ..moveTo(s.width, 0)
    ..lineTo(s.width, s.height)
    ..lineTo(0, s.height)
    ..close();
  @override
  bool shouldReclip(_Diagonal old) => false;
}

class _Swatch extends StatelessWidget {
  final Palette palette;
  final bool selected;
  final VoidCallback onTap;
  const _Swatch({
    super.key,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colors;
    return Tooltip(
      message: palette.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          width: 72,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? cs.primary : cs.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            children: [
              Container(
                height: 26,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: const [0.55, 0.55],
                    colors: [palette.primary, palette.accent],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                palette.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.labelSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColorRow extends StatelessWidget {
  final Color color;
  final String title;
  final String subtitle;
  final ValueChanged<Color> onPick;
  const _ColorRow({
    super.key,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: context.colors.outlineVariant),
        ),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle),
      trailing: Text(_hex(color), style: context.text.bodySmall),
      onTap: () async {
        final c = await showDialog<Color>(
          context: context,
          builder: (_) => _ColorDialog(title: title, initial: color),
        );
        if (c != null) onPick(c);
      },
    );
  }
}

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

Color? _parseHex(String s) {
  final t = s.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(t)) return null;
  return Color(0xFF000000 | int.parse(t, radix: 16));
}

/// Seletor de cor: cores sugeridas + código hexadecimal.
class _ColorDialog extends StatefulWidget {
  final String title;
  final Color initial;
  const _ColorDialog({required this.title, required this.initial});

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  static const _suggested = [
    0xFF1F5C45, 0xFF1F8F4E, 0xFF15803D, 0xFF65A30D, 0xFFA3E635, //
    0xFF22D3EE, 0xFF0EA5E9, 0xFF0D9488, 0xFF1D4ED8, 0xFF2457D6,
    0xFF4338CA, 0xFF6D28D9, 0xFFA855F7, 0xFFDB2777, 0xFFE11D48,
    0xFFDC2626, 0xFFC2410C, 0xFFEA580C, 0xFFCA8A04, 0xFFEAB308,
    0xFF78350F, 0xFF334155, 0xFF475569, 0xFF111827, 0xFF9CA3AF,
  ];
  late Color color = widget.initial;
  late final hex = TextEditingController(text: _hex(widget.initial));

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  void _set(Color c) => setState(() {
    color = c;
    hex.text = _hex(c);
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in _suggested)
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _set(Color(v)),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Color(v),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: color.toARGB32() == v
                              ? context.colors.onSurface
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const ValueKey('color-hex'),
                    controller: hex,
                    decoration: const InputDecoration(
                      labelText: 'Código da cor',
                      hintText: '#1F5C45',
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                        RegExp(r'[#0-9a-fA-F]'),
                      ),
                      LengthLimitingTextInputFormatter(7),
                    ],
                    onChanged: (v) {
                      final c = _parseHex(v);
                      if (c != null) setState(() => color = c);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('color-ok'),
          onPressed: () => Navigator.pop(context, color),
          child: const Text('Usar esta cor'),
        ),
      ],
    );
  }
}
