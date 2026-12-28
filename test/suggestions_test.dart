import 'dart:convert';

import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/data/cloud/api_client.dart';
import 'package:financas_app/data/cloud/suggestion_api.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/ui/app_shell.dart';
import 'package:financas_app/ui/screens/admin/suggestions_admin_screen.dart';
import 'package:financas_app/ui/screens/suggestions/suggestions_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// Servidor de mentira: guarda as sugestões em memória.
class _FakeApi implements SuggestionApi {
  final items = <Suggestion>[];
  final sent = <(String, SuggestionKind?)>[];
  final updates = <(String, SuggestionStatus?, String?)>[];
  final taught = <(bool?, String?)>[];
  SuggestionStatus? lastFilter;
  int _n = 0;

  @override
  Future<List<Suggestion>> mine() async => [...items];

  @override
  Future<Suggestion> send(String message, {SuggestionKind? kind}) async {
    sent.add((message, kind));
    final s = Suggestion(
      id: 's${++_n}',
      message: message,
      kind: kind,
      createdAt: DateTime(2026, 12, 9),
    );
    items.insert(0, s);
    return s;
  }

  @override
  Future<List<Suggestion>> all({SuggestionStatus? status}) async {
    lastFilter = status;
    return [
      for (final s in items)
        if (status == null || s.status == status) s,
    ];
  }

  @override
  Future<Suggestion> update(
    String id, {
    SuggestionStatus? status,
    String? reply,
    bool? teach,
    String? teachQuestion,
  }) async {
    taught.add((teach, teachQuestion));
    updates.add((id, status, reply));
    final i = items.indexWhere((s) => s.id == id);
    final old = items[i];
    final s = Suggestion(
      id: old.id,
      message: old.message,
      kind: old.kind,
      status: status ?? old.status,
      reply: reply == null ? old.reply : (reply.isEmpty ? null : reply),
      createdAt: old.createdAt,
      userName: old.userName,
      userEmail: old.userEmail,
    );
    items[i] = s;
    return s;
  }
}

Widget _app(Widget home) => ChangeNotifierProvider(
  create: (_) => AuthController(LocalAuthService()),
  child: MaterialApp(theme: AppTheme.light(), home: home),
);

void main() {
  test('Suggestion.fromJson lê tipo, situação, resposta e quem enviou', () {
    final s = Suggestion.fromJson({
      'id': 'a',
      'kind': 'problema',
      'message': 'Trava',
      'status': 'em_analise',
      'reply': 'Vendo',
      'repliedAt': '2026-12-09T12:00:00Z',
      'createdAt': '2026-12-08T12:00:00Z',
      'user': {'id': 'u', 'name': 'Ana', 'email': 'ana@ex.com'},
    });
    expect(s.kind, SuggestionKind.problema);
    expect(s.status, SuggestionStatus.emAnalise);
    expect(s.hasReply, isTrue);
    expect(s.userName, 'Ana');
    expect(s.userEmail, 'ana@ex.com');
    expect(s.createdAt, isNotNull);

    final bare = Suggestion.fromJson({
      'id': 'b',
      'kind': null,
      'message': 'Oi',
      'status': 'xx',
    });
    expect(bare.kind, isNull);
    expect(bare.status, SuggestionStatus.nova);
    expect(bare.hasReply, isFalse);
    expect(bare.userName, isNull);
  });

  test('HttpSuggestionApi chama as rotas do servidor', () async {
    final calls = <String>[];
    final bodies = <Object?>[];
    Map<String, Object?> one(String status) => {
      'id': 'x1',
      'kind': 'melhoria',
      'message': 'PDF',
      'status': status,
      'createdAt': '2026-12-09T10:00:00Z',
    };
    final api = HttpSuggestionApi(
      ApiClient(
        'https://api.test',
        client: MockClient((req) async {
          calls.add(
            '${req.method} ${req.url.path}${req.url.hasQuery ? '?${req.url.query}' : ''}',
          );
          if (req.body.isNotEmpty) bodies.add(jsonDecode(req.body));
          final Object body = switch ('${req.method} ${req.url.path}') {
            'GET /suggestions' || 'GET /admin/suggestions' => {
              'suggestions': [one('nova')],
            },
            'POST /suggestions' => {'suggestion': one('nova')},
            'PATCH /admin/suggestions/x1' => {'suggestion': one('feita')},
            _ => {'error': 'rota'},
          };
          return http.Response(
            jsonEncode(body),
            req.method == 'POST' ? 201 : 200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    expect((await api.mine()).single.message, 'PDF');
    await api.send('PDF', kind: SuggestionKind.melhoria);
    await api.send('Sem tipo');
    await api.all();
    await api.all(status: SuggestionStatus.emAnalise);
    final u = await api.update(
      'x1',
      status: SuggestionStatus.feita,
      reply: 'Feito',
    );
    expect(u.status, SuggestionStatus.feita);
    await api.update('x1', reply: '');
    expect(calls, [
      'GET /suggestions',
      'POST /suggestions',
      'POST /suggestions',
      'GET /admin/suggestions',
      'GET /admin/suggestions?status=em_analise',
      'PATCH /admin/suggestions/x1',
      'PATCH /admin/suggestions/x1',
    ]);
    expect(bodies, [
      {'message': 'PDF', 'kind': 'melhoria'},
      {'message': 'Sem tipo'},
      {'status': 'feita', 'reply': 'Feito'},
      {'reply': ''},
    ]);
  });

  test('menu: Sugerir melhoria para todos; Sugestões recebidas só admin', () {
    final settings = menuGroups.firstWhere((g) => g.id == 'settings-group');
    expect([for (final d in settings.items) d.id], contains('suggestions'));
    // "Sugestões recebidas" (admin) fica na seção Administração.
    final admin = menuGroups.firstWhere((g) => g.id == 'admin');
    expect([for (final d in admin.items) d.id], contains('suggestions-admin'));
    expect(menuDest('suggestions')!.adminOnly, isFalse);
    expect(menuDest('suggestions')!.label, 'Sugerir melhoria');
    expect(menuDest('suggestions-admin')!.adminOnly, isTrue);
  });

  testWidgets('modo local: avisa que o envio exige conta na nuvem', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const SuggestionsScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Envio exige conta na nuvem'), findsOneWidget);
    expect(find.byKey(const ValueKey('suggestion-send')), findsNothing);
  });

  testWidgets('envia com tipo, confirma e lista com a situação', (
    tester,
  ) async {
    final api = _FakeApi();
    await tester.pumpWidget(_app(SuggestionsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Nenhuma sugestão enviada'), findsOneWidget);

    // Sem texto: não envia.
    await tester.tap(find.byKey(const ValueKey('suggestion-send')));
    await tester.pumpAndSettle();
    expect(find.text('Escreva a sua sugestão'), findsOneWidget);
    expect(api.sent, isEmpty);

    await tester.tap(find.byKey(const ValueKey('suggestion-kind-melhoria')));
    await tester.enterText(
      find.byKey(const ValueKey('suggestion-text')),
      '  Exportar para PDF ',
    );
    await tester.tap(find.byKey(const ValueKey('suggestion-send')));
    await tester.pumpAndSettle();

    // Confirmação: cancelar não envia.
    expect(find.text('Enviar sugestão?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);

    await tester.tap(find.byKey(const ValueKey('suggestion-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Enviar').last);
    await tester.pumpAndSettle();
    expect(api.sent, [('Exportar para PDF', SuggestionKind.melhoria)]);
    expect(find.text('Sugestão enviada. Obrigado!'), findsOneWidget);

    // Lista atualizada, campo limpo e tipo desmarcado.
    expect(find.byKey(const ValueKey('suggestion-s1')), findsOneWidget);
    expect(find.text('Exportar para PDF'), findsOneWidget);
    expect(find.text('Nova'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('suggestion-text')),
    );
    expect(field.controller!.text, isEmpty);
    final chip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('suggestion-kind-melhoria')),
    );
    expect(chip.selected, isFalse);
  });

  testWidgets('mostra a situação e a resposta do administrador', (
    tester,
  ) async {
    final api = _FakeApi()
      ..items.addAll([
        Suggestion(
          id: 'a',
          message: 'Tela de faturas lenta',
          kind: SuggestionKind.problema,
          status: SuggestionStatus.feita,
          reply: 'Corrigido na versão 2.3',
          repliedAt: DateTime(2026, 12, 8),
          createdAt: DateTime(2026, 12, 1),
        ),
        const Suggestion(
          id: 'b',
          message: 'Modo escuro',
          status: SuggestionStatus.recusada,
        ),
      ]);
    await tester.pumpWidget(_app(SuggestionsScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Feita'), findsOneWidget);
    expect(find.text('Recusada'), findsOneWidget);
    expect(find.text('Corrigido na versão 2.3'), findsOneWidget);
    expect(find.text('Resposta do administrador · 08/12/2026'), findsOneWidget);
    expect(find.text('Problema · 01/12/2026'), findsOneWidget);
  });

  testWidgets('admin filtra, muda a situação e responde', (tester) async {
    final api = _FakeApi()
      ..items.addAll([
        const Suggestion(
          id: 'a',
          message: 'Exportar para PDF',
          kind: SuggestionKind.melhoria,
          userName: 'Ana',
          userEmail: 'ana@ex.com',
        ),
        const Suggestion(
          id: 'b',
          message: 'Como importo?',
          kind: SuggestionKind.duvida,
          status: SuggestionStatus.feita,
          userName: 'Bia',
        ),
      ]);
    await tester.pumpWidget(_app(SuggestionsAdminScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Exportar para PDF'), findsOneWidget);
    expect(find.text('Como importo?'), findsOneWidget);
    expect(find.text('Melhoria · Ana'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('suggestion-filter-nova')));
    await tester.pumpAndSettle();
    expect(api.lastFilter, SuggestionStatus.nova);
    expect(find.text('Como importo?'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('suggestion-a')));
    await tester.pumpAndSettle();
    expect(find.text('Sugestão de Ana'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('suggestion-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Em análise').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('suggestion-reply')),
      'Vamos fazer!',
    );
    await tester.tap(find.byKey(const ValueKey('suggestion-save')));
    await tester.pumpAndSettle();
    expect(api.updates, [('a', SuggestionStatus.emAnalise, 'Vamos fazer!')]);
    expect(find.text('Sugestão atualizada'), findsOneWidget);

    // O filtro "Nova" já não mostra a que foi para análise.
    expect(find.text('Exportar para PDF'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('suggestion-filter-em_analise')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Exportar para PDF'), findsOneWidget);
    expect(find.text('Vamos fazer!'), findsOneWidget);
  });

  testWidgets('dúvida do Ivo: admin ensina a resposta', (tester) async {
    final api = _FakeApi()
      ..items.add(
        Suggestion.fromJson(const {
          'id': 'a',
          'message': 'Como mudo a cor, Ana?',
          'kind': 'duvida',
          'origin': 'ivo',
          'asks': 3,
        }),
      );
    await tester.pumpWidget(_app(SuggestionsAdminScreen(api: api)));
    await tester.pumpAndSettle();
    expect(
      find.text('Dúvida · pelo Ivo · perguntada 3 vezes'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('suggestion-a')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('suggestion-reply')),
      'Ainda não dá.',
    );
    await tester.tap(find.byKey(const ValueKey('suggestion-teach')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('suggestion-teach-question')),
      'Como mudo a cor?',
    );
    await tester.tap(find.byKey(const ValueKey('suggestion-save')));
    await tester.pumpAndSettle();
    expect(api.taught, [(true, 'Como mudo a cor?')]);
  });

  testWidgets('admin sem nuvem vê o aviso', (tester) async {
    await tester.pumpWidget(_app(const SuggestionsAdminScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Disponível com a conta na nuvem'), findsOneWidget);
  });
}
