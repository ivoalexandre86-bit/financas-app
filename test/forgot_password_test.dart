import 'dart:convert';

import 'package:financas_app/data/cloud/api_client.dart';
import 'package:financas_app/data/cloud/cloud_auth_service.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/ui/screens/auth/login_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:sembast/sembast_memory.dart' hide Finder;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final calls = <(String, Map<String, Object?>)>[];
  late (int, Map<String, Object?>) Function(String path, Map body) answer;

  Future<AuthController> open(WidgetTester tester) async {
    calls.clear();
    final api = ApiClient(
      'https://api.test',
      client: MockClient((req) async {
        final body = (jsonDecode(req.body) as Map).cast<String, Object?>();
        calls.add((req.url.path, body));
        final (status, json) = answer(req.url.path, body);
        return http.Response(
          jsonEncode(json),
          status,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final auth = AuthController(
      CloudAuthService(
        api,
        open: () => newDatabaseFactoryMemory().openDatabase('sessao.db'),
      ),
    );
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: auth,
        child: MaterialApp(theme: AppTheme.light(), home: const LoginScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return auth;
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('pede o código, troca a senha e entra na conta', (tester) async {
    answer = (path, body) => switch (path) {
      '/auth/password/forgot' => (200, {'ok': true, 'resendSeconds': 60}),
      '/auth/password/reset' when body['code'] != '123456' => (
        400,
        {'error': 'Código inválido ou vencido.'},
      ),
      _ => (
        200,
        {
          'token': 't',
          'user': {'id': 'u1', 'name': 'Bia', 'email': 'bia@exemplo.test'},
        },
      ),
    };
    final auth = await open(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'E-mail'),
      'bia@exemplo.test',
    );
    await tester.ensureVisible(key('forgot-password'));
    await tester.tap(key('forgot-password'));
    await tester.pumpAndSettle();
    // O e-mail digitado na entrada já vem preenchido.
    await tester.tap(find.text('Enviar código'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls.single.$2, {'email': 'bia@exemplo.test'});
    expect(find.textContaining('Se houver uma conta'), findsOneWidget);
    expect(find.text('Enviar outro código em 60 s'), findsOneWidget);

    // Código incompleto e senha fraca não vão ao servidor.
    await tester.enterText(key('forgot-code'), '12');
    await tester.enterText(key('forgot-new-password'), 'curta');
    await tester.tap(find.text('Salvar e entrar'));
    await tester.pump();
    expect(find.text('Digite os 6 números do e-mail'), findsOneWidget);
    expect(calls, hasLength(1));

    await tester.enterText(key('forgot-code'), '654321');
    await tester.enterText(key('forgot-new-password'), 'Nova12345');
    await tester.tap(find.text('Salvar e entrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Código inválido ou vencido.'), findsOneWidget);
    expect(auth.user, isNull);

    await tester.enterText(key('forgot-code'), '123456');
    await tester.tap(find.text('Salvar e entrar'));
    await tester.pumpAndSettle();
    expect(calls.last.$2, {
      'email': 'bia@exemplo.test',
      'code': '123456',
      'password': 'Nova12345',
    });
    expect(auth.user?.email, 'bia@exemplo.test');
    expect(find.text('Recuperar senha'), findsNothing);
  });

  testWidgets('dá para pedir outro código depois da espera', (tester) async {
    answer = (_, _) => (200, {'ok': true, 'resendSeconds': 3});
    await open(tester);
    await tester.ensureVisible(key('forgot-password'));
    await tester.tap(key('forgot-password'));
    await tester.pumpAndSettle();
    await tester.enterText(key('forgot-email'), 'bia@exemplo.test');
    await tester.tap(find.text('Enviar código'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.text('Enviar outro código'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls, hasLength(2));
    await tester.tap(find.text('Usar outro e-mail'));
    await tester.pumpAndSettle();
    expect(key('forgot-email'), findsOneWidget);
  });

  testWidgets('servidor sem e-mail ligado: mostra o aviso', (tester) async {
    answer = (_, _) => (409, {'error': 'Peça uma senha nova.'});
    await open(tester);
    await tester.ensureVisible(key('forgot-password'));
    await tester.tap(key('forgot-password'));
    await tester.pumpAndSettle();
    await tester.enterText(key('forgot-email'), 'bia@exemplo.test');
    await tester.tap(find.text('Enviar código'));
    await tester.pumpAndSettle();
    expect(find.text('Peça uma senha nova.'), findsOneWidget);
    expect(key('forgot-code'), findsNothing);
  });
}
