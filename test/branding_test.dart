import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/ui/branding.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('identidade visual fica nas preferências do usuário', () {
    final s = const AppSettings().copyWith(
      brandLogo: 'AAAA',
      brandTitle: '  Casa Silva ',
      brandSubtitle: 'Orçamento',
    );
    final back = AppSettings.fromJson(s.toJson());
    expect(back.brandLogo, 'AAAA');
    expect(back.brandTitle, 'Casa Silva');
    expect(back.brandSubtitle, 'Orçamento');
    // Título vazio volta ao padrão; remover a logo apaga.
    final cleared = back.copyWith(brandTitle: '', removeBrandLogo: true);
    expect(cleared.brandTitle, isNull);
    expect(cleared.brandLogo, isNull);
    expect(Branding.fromSettings(cleared).shownTitle, defaultBrandTitle);
  });

  testWidgets('BrandMark mostra título e subtítulo', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BrandMark(
            branding: Branding(title: 'Casa Silva', subtitle: 'Orçamento'),
            textColor: Colors.black,
            badgeColor: Colors.green,
            badgeInk: Colors.white,
          ),
        ),
      ),
    );
    expect(find.text('Casa Silva'), findsOneWidget);
    expect(find.text('Orçamento'), findsOneWidget);
  });
}
