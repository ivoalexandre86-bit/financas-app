import 'package:flutter/material.dart';

import '../domain/models/entities.dart' show AppSettings;

/// Estilos de aparência (os mesmos do sistema de cadastros de logística):
/// Claro ("Essencial", fundo creme), Escuro ("Neon", azul-marinho) e
/// Automático (segue o celular ou o computador). Os valores gravados
/// continuam `light`, `dark` e `system`.
class StyleOption {
  final String value;
  final String label;
  final IconData icon;
  final String hint;
  const StyleOption(this.value, this.label, this.icon, this.hint);
}

const styleOptions = [
  StyleOption(
    'light',
    'Claro',
    Icons.light_mode_outlined,
    'Fundo creme e menu lateral na cor principal.',
  ),
  StyleOption(
    'dark',
    'Escuro',
    Icons.dark_mode_outlined,
    'Fundo azul-marinho com destaques em neon.',
  ),
  StyleOption(
    'system',
    'Automático',
    Icons.brightness_auto_outlined,
    'Segue o modo do celular ou do computador.',
  ),
];

/// Paleta pronta: cor principal (menu, botões, destaques) e de realce
/// (selos e indicadores).
class Palette {
  final String value;
  final String label;
  final Color primary;
  final Color accent;
  const Palette(this.value, this.label, this.primary, this.accent);
}

const palettes = [
  Palette('floresta', 'Verde', Color(0xFF1F5C45), Color(0xFF1F8F4E)),
  Palette('neon', 'Ciano neon', Color(0xFF22D3EE), Color(0xFFA3E635)),
  Palette('oceano', 'Azul', Color(0xFF1D4ED8), Color(0xFF0EA5E9)),
  Palette('ametista', 'Roxo', Color(0xFF6D28D9), Color(0xFFDB2777)),
  Palette('terracota', 'Laranja', Color(0xFFC2410C), Color(0xFFCA8A04)),
  Palette('grafite', 'Grafite', Color(0xFF334155), Color(0xFF0D9488)),
];

/// Paleta de cada estilo quando o usuário não escolheu nenhuma.
const _defaultPalette = {false: 'floresta', true: 'neon'};

/// Cores efetivas de um estilo.
class ResolvedColors {
  final String palette; // valor da paleta ou 'custom'
  final Color primary;
  final Color accent;
  const ResolvedColors(this.palette, this.primary, this.accent);
}

/// Preferência de aparência: estilo + paleta (ou cores personalizadas).
@immutable
class Appearance {
  final String mode; // system | light | dark
  final String? palette; // null = padrão do estilo; 'custom' = cores próprias
  final Color? primary;
  final Color? accent;

  const Appearance({
    this.mode = 'system',
    this.palette,
    this.primary,
    this.accent,
  });

  factory Appearance.fromSettings(AppSettings s) => Appearance(
    mode: s.themeMode,
    palette: s.themePalette,
    primary: s.themePrimary == null ? null : Color(s.themePrimary!),
    accent: s.themeAccent == null ? null : Color(s.themeAccent!),
  );

  ThemeMode get themeMode => switch (mode) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  bool get isCustom => palette == 'custom';

  /// Cores no estilo claro ([dark] falso) ou escuro. Sem paleta escolhida,
  /// o claro usa Verde e o escuro, Ciano neon (como no sistema de cadastros).
  ResolvedColors resolve({required bool dark}) {
    final key = palette != null && palette != 'custom'
        ? palette!
        : _defaultPalette[dark]!;
    final pal = palettes.firstWhere(
      (p) => p.value == key,
      orElse: () => palettes.first,
    );
    if (isCustom) {
      return ResolvedColors(
        'custom',
        primary ?? pal.primary,
        accent ?? pal.accent,
      );
    }
    return ResolvedColors(pal.value, pal.primary, pal.accent);
  }

  @override
  bool operator ==(Object other) =>
      other is Appearance &&
      other.mode == mode &&
      other.palette == palette &&
      other.primary == primary &&
      other.accent == accent;

  @override
  int get hashCode => Object.hash(mode, palette, primary, accent);
}

/// Preferência compartilhada acima do [MaterialApp]; muda na hora.
final appearance = ValueNotifier<Appearance>(const Appearance());

/// Cor de texto que se lê sobre [bg] (mesma regra do sistema de cadastros).
Color inkOn(Color bg) =>
    bg.computeLuminance() > 0.42 ? const Color(0xFF0B1420) : Colors.white;

double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// Ajusta [c] na direção de [toward] até ter contraste [min] com [bg]
/// (cores escuras escolhidas continuam legíveis no fundo escuro e vice-versa).
Color readableOn(Color c, Color bg, Color toward, double min) {
  var out = c;
  for (var t = 0.1; contrast(out, bg) < min && t <= 1.0; t += 0.1) {
    out = Color.lerp(c, toward, t)!;
  }
  return out;
}
