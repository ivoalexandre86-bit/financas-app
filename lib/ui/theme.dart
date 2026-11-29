import 'package:flutter/material.dart';

import 'appearance.dart';

/// Cores semânticas adicionais (receita, despesa, superfícies de tabela,
/// menu lateral).
@immutable
class FinColors extends ThemeExtension<FinColors> {
  final Color income;
  final Color expense;
  final Color positive;
  final Color negative;
  final Color warning;
  final Color subtle;
  final Color gridLine;
  final Color stickyColumn;

  /// Menu lateral: fundo, texto, divisórias e item ativo.
  final Color sidebarBg;
  final Color sidebarFg;
  final Color sidebarLine;
  final Color sidebarActive;

  /// Cor de realce escolhida na Aparência (selos e indicadores).
  final Color accent;

  const FinColors({
    required this.income,
    required this.expense,
    required this.positive,
    required this.negative,
    required this.warning,
    required this.subtle,
    required this.gridLine,
    required this.stickyColumn,
    this.sidebarBg = const Color(0xFF343A40),
    this.sidebarFg = const Color(0xFFC2C7D0),
    this.sidebarLine = const Color(0xFF4B545C),
    this.sidebarActive = const Color(0x1AFFFFFF),
    this.accent = const Color(0xFF1F8F4E),
  });

  // Paleta das séries validada para daltonismo (ΔE ≥ 28) e contraste.
  static const light = FinColors(
    income: Color(0xFF2457D6),
    expense: Color(0xFFE8710A),
    positive: Color(0xFF15803D),
    negative: Color(0xFFC62828),
    warning: Color(0xFFB45309),
    subtle: Color(0xFF69736B),
    gridLine: Color(0xFFE6DFD0),
    stickyColumn: Color(0xFFFFFDF8),
  );

  static const dark = FinColors(
    income: Color(0xFF5B85F0),
    expense: Color(0xFFD9771F),
    positive: Color(0xFF4ADE80),
    negative: Color(0xFFF87171),
    warning: Color(0xFFFBBF24),
    subtle: Color(0xFF8BA0B9),
    gridLine: Color(0xFF1A2F4B),
    stickyColumn: Color(0xFF0B1829),
  );

  FinColors withAppearance({
    required Color sidebarBg,
    required Color sidebarFg,
    required Color sidebarLine,
    required Color sidebarActive,
    required Color accent,
  }) => FinColors(
    income: income,
    expense: expense,
    positive: positive,
    negative: negative,
    warning: warning,
    subtle: subtle,
    gridLine: gridLine,
    stickyColumn: stickyColumn,
    sidebarBg: sidebarBg,
    sidebarFg: sidebarFg,
    sidebarLine: sidebarLine,
    sidebarActive: sidebarActive,
    accent: accent,
  );

  @override
  FinColors copyWith() => this;

  @override
  FinColors lerp(ThemeExtension<FinColors>? other, double t) =>
      t < 0.5 ? this : (other as FinColors? ?? this);
}

extension FinThemeX on BuildContext {
  FinColors get fin => Theme.of(this).extension<FinColors>()!;
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
}

class AppTheme {
  /// Cores dos estilos (iguais às do sistema de cadastros de logística).
  static const _lightBg = Color(0xFFF7F4EC);
  static const _lightSurface = Color(0xFFFFFDF8);
  static const _lightSurface2 = Color(0xFFF2EEE3);
  static const _lightLine = Color(0xFFE6DFD0);
  static const _lightInk = Color(0xFF17231E);
  static const _darkBg = Color(0xFF06101D);
  static const _darkSurface = Color(0xFF0B1829);
  static const _darkSurface2 = Color(0xFF0F2036);
  static const _darkLine = Color(0xFF1A2F4B);
  static const _darkInk = Color(0xFFE6EEF8);

  /// Tema claro/escuro com as cores da [Appearance] (padrão: Verde no claro,
  /// Ciano neon no escuro).
  static ThemeData light([Appearance a = const Appearance()]) =>
      _build(Brightness.light, a.resolve(dark: false));
  static ThemeData dark([Appearance a = const Appearance()]) =>
      _build(Brightness.dark, a.resolve(dark: true));

  static ThemeData _build(Brightness b, ResolvedColors c) {
    final isDark = b == Brightness.dark;
    final surface = isDark ? _darkSurface : _lightSurface;
    // Texto e ícones na cor principal: clareados no escuro e escurecidos no
    // claro quando a cor escolhida não teria contraste.
    final primary = isDark
        ? readableOn(c.primary, surface, Colors.white, 4.5)
        : readableOn(c.primary, surface, Colors.black, 3.0);
    final accent = isDark
        ? readableOn(c.accent, surface, Colors.white, 3.0)
        : readableOn(c.accent, surface, Colors.black, 3.0);
    final ink = isDark ? _darkInk : _lightInk;
    final scheme = ColorScheme.fromSeed(
      seedColor: c.primary,
      brightness: b,
      primary: primary,
      onPrimary: inkOn(primary),
      secondary: accent,
      onSecondary: inkOn(accent),
      tertiary: accent,
      onTertiary: inkOn(accent),
      surface: isDark ? _darkBg : _lightBg,
      onSurface: ink,
      onSurfaceVariant: isDark
          ? const Color(0xFF8BA0B9)
          : const Color(0xFF69736B),
      surfaceContainerLowest: surface,
      surfaceContainerLow: surface,
      surfaceContainer: isDark ? _darkSurface2 : _lightSurface2,
      outlineVariant: isDark ? _darkLine : _lightLine,
    );
    final fin = (isDark ? FinColors.dark : FinColors.light).withAppearance(
      sidebarBg: isDark
          ? const Color(0xFF081424)
          : Color.lerp(const Color(0xFF021009), c.primary, 0.78)!,
      sidebarFg: isDark
          ? const Color(0xFF8BA0B9)
          : const Color(0xFFEEF4F0).withValues(alpha: 0.72),
      sidebarLine: isDark ? _darkLine : Colors.white.withValues(alpha: 0.14),
      sidebarActive: isDark
          ? primary.withValues(alpha: 0.16)
          : Colors.white.withValues(alpha: 0.13),
      accent: accent,
    );
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: b,
      scaffoldBackgroundColor: scheme.surface,
      extensions: [fin],
    );
    const tabular = [FontFeature.tabularFigures()];
    final text = base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        fontFeatures: tabular,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(fontFeatures: tabular),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(fontFeatures: tabular),
    );
    return base.copyWith(
      textTheme: text,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        indicatorColor: scheme.primary.withValues(alpha: 0.12),
        surfaceTintColor: Colors.transparent,
        height: 68,
        labelTextStyle: WidgetStatePropertyAll(
          text.labelSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }
}
