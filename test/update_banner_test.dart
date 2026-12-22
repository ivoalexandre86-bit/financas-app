import 'package:financas_app/ui/widgets/update_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(resetUpdateNavForTest);

  test('troca de página aplica a versão nova pendente, uma vez só', () {
    var reloads = 0;
    navigationReload = () => reloads++;
    // Sem versão nova: navegar não recarrega.
    applyUpdateOnNavigation();
    expect(reloads, 0);
    // Com versão nova pendente: a primeira troca de página recarrega, e só uma.
    updatePending.value = true;
    applyUpdateOnNavigation();
    applyUpdateOnNavigation();
    expect(reloads, 1);
  });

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

  testWidgets('interruptor ligado: recarrega sozinho, sem o usuário agir', (
    tester,
  ) async {
    var reloads = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => UpdateBanner(
          current: 'abc',
          fetch: () async => 'def',
          forceFetch: () async => true,
          onReload: () => reloads++,
          child: child!,
        ),
        home: const Scaffold(body: Text('app')),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(reloads, 1);
  });

  testWidgets('sem interruptor: mostra o banner e não recarrega sozinho', (
    tester,
  ) async {
    var reloads = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => UpdateBanner(
          current: 'abc',
          fetch: () async => 'def',
          forceFetch: () async => false,
          onReload: () => reloads++,
          child: child!,
        ),
        home: const Scaffold(body: Text('app')),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('update-banner')), findsOneWidget);
    expect(reloads, 0);
    // Tocar em "Atualizar" aplica na hora.
    await tester.tap(find.byKey(const ValueKey('update-now')));
    await tester.pump();
    expect(reloads, 1);
  });
}
