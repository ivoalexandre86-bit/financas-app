import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/help/help_sheet.dart';
import 'package:financas_app/ui/help/welcome_tour.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'controller_test.dart' show MemoryRepo;

const _title = 'Bem-vindo ao Finanças!';

void main() {
  late AuthController auth;
  late MemoryRepo repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = AuthController(LocalAuthService())
      ..user = const AppUser(id: 'u1', name: 'Bia', email: 'bia@exemplo.test');
    repo = MemoryRepo();
  });

  Future<FinanceController> open(
    WidgetTester tester, {
    bool synced = true,
  }) async {
    final fc = FinanceController(repo);
    await tester.runAsync(fc.load);
    fc.cloudSynced = synced;
    await tester.pumpWidget(
      MultiProvider(
        key: UniqueKey(),
        providers: [
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider.value(value: fc),
        ],
        child: MaterialApp(
          home: WelcomeTourGate(
            enabled: true,
            child: Scaffold(
              body: HelpButton(
                selectedId: 'home',
                onNavigate: (_) {},
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return fc;
  }

  testWidgets('aparece só na primeira vez, mesmo fechando a página no meio', (
    tester,
  ) async {
    await open(tester);
    expect(find.text(_title), findsOneWidget);
    // Página recarregada sem concluir o tour.
    await open(tester);
    expect(find.text(_title), findsNothing);
    // Outro navegador: vale o que ficou guardado na conta.
    SharedPreferences.setMockInitialValues({});
    await open(tester);
    expect(find.text(_title), findsNothing);
  });

  testWidgets('quem divide a conta também vê uma vez', (tester) async {
    await open(tester);
    SharedPreferences.setMockInitialValues({});
    auth.user = const AppUser(id: 'u2', name: 'Caio', email: 'c@exemplo.test');
    await open(tester);
    expect(find.text(_title), findsOneWidget);
  });

  testWidgets('espera a sincronização para saber se já viu', (tester) async {
    final fc = await open(tester, synced: false);
    expect(find.text(_title), findsNothing);
    fc.cloudSynced = true;
    await fc.markWelcomeSeen('u1');
    await tester.pumpAndSettle();
    expect(find.text(_title), findsNothing);
  });

  testWidgets('reabre pelo "Como fazer?"', (tester) async {
    SharedPreferences.setMockInitialValues({'welcome_tour_seen_v1': true});
    await open(tester);
    expect(find.text(_title), findsNothing);
    await tester.tap(find.byKey(const ValueKey('help-button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Apresentação inicial'));
    await tester.tap(find.text('Apresentação inicial'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ver apresentação'));
    await tester.pumpAndSettle();
    expect(find.text(_title), findsOneWidget);
  });

  test('quem já viu sobrevive ao salvar e abrir as configurações', () {
    const s = AppSettings(welcomeSeenBy: ['u1']);
    expect(AppSettings.fromJson(s.toJson()).welcomeSeenBy, ['u1']);
  });
}
