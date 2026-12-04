import 'package:financas_app/ui/widgets/update_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('avisa quando há versão nova publicada', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => UpdateBanner(
          current: 'abc',
          fetch: () async => 'def',
          child: child!,
        ),
        home: const Scaffold(body: Text('app')),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('update-banner')), findsOneWidget);
    await tester.tap(find.text('Depois'));
    await tester.pump();
    expect(find.byKey(const ValueKey('update-banner')), findsNothing);
    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('mesma versão: nada aparece', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => UpdateBanner(
          current: 'abc',
          fetch: () async => 'abc',
          child: child!,
        ),
        home: const Scaffold(body: Text('app')),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('update-banner')), findsNothing);
  });
}
