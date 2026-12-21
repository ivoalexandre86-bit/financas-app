import 'dart:convert';

import 'package:financas_app/data/cloud/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  // Mesmo valor compilado no ApiClient: o teste funciona com ou sem
  // --dart-define=BUILD_ID.
  const buildId = String.fromEnvironment('BUILD_ID');

  test('toda requisição carrega plataforma e (quando há) o build', () async {
    Map<String, String>? seen;
    final api = ApiClient(
      'https://api.test',
      client: MockClient((req) async {
        seen = {
          for (final e in req.headers.entries) e.key.toLowerCase(): e.value,
        };
        return http.Response(jsonEncode(const {'ok': true}), 200);
      }),
    );

    await api.get('me');

    expect(seen, isNotNull);
    expect(seen!['x-app-platform'], isNotNull);
    expect(seen!['x-app-platform'], isNotEmpty);
    if (buildId.isEmpty) {
      // Sem build definido, não manda o cabeçalho vazio.
      expect(seen!.containsKey('x-app-build'), isFalse);
    } else {
      expect(seen!['x-app-build'], buildId);
    }
  });
}
