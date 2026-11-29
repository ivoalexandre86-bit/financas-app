import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/ui/appearance.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sem paleta: Verde no claro, Ciano neon no escuro', () {
    const a = Appearance();
    expect(a.resolve(dark: false).palette, 'floresta');
    expect(a.resolve(dark: true).palette, 'neon');
    expect(AppTheme.light(a).colorScheme.surface, const Color(0xFFF7F4EC));
    expect(AppTheme.dark(a).colorScheme.surface, const Color(0xFF06101D));
  });

  test('paleta escolhida vale nos dois estilos', () {
    const a = Appearance(mode: 'dark', palette: 'ametista');
    expect(a.resolve(dark: false).primary, const Color(0xFF6D28D9));
    expect(a.resolve(dark: true).accent, const Color(0xFFDB2777));
    expect(a.themeMode, ThemeMode.dark);
  });

  test('cores personalizadas são gravadas e lidas das preferências', () {
    final s = const AppSettings().copyWith(
      themeMode: 'light',
      themePalette: 'custom',
      themePrimary: 0xFF123456,
      themeAccent: 0xFFABCDEF,
    );
    final back = AppSettings.fromJson(s.toJson());
    final a = Appearance.fromSettings(back);
    expect(a.isCustom, isTrue);
    expect(a.resolve(dark: false).primary, const Color(0xFF123456));
    expect(a.resolve(dark: false).accent, const Color(0xFFABCDEF));
    final reset = back.copyWith(resetThemeColors: true);
    expect(reset.themePalette, isNull);
    expect(reset.themePrimary, isNull);
    expect(reset.themeMode, 'light');
  });

  test('cor principal escura fica legível no estilo escuro', () {
    const a = Appearance(palette: 'grafite');
    final t = AppTheme.dark(a);
    expect(
      contrast(t.colorScheme.primary, t.colorScheme.surfaceContainerLowest),
      greaterThanOrEqualTo(4.5),
    );
    expect(t.extension<FinColors>()!.sidebarBg, const Color(0xFF081424));
  });
}
