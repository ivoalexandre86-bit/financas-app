import 'dart:io';

import 'package:financas_app/ui/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

/// O Ivo responde com base no manual: um caminho de menu antigo vira
/// resposta errada.
void main() {
  test('caminhos do manual existem no menu', () {
    final html = File('web/manual.html').readAsStringSync();
    final paths = RegExp('class="path">([^<]+)<').allMatches(html);
    expect(paths.length, greaterThan(30));
    for (final p in paths) {
      final parts = p[1]!.split(' › ');
      final group = menuGroups.where((g) => g.label == parts.first);
      expect(group, isNotEmpty, reason: p[1]);
      if (parts.length > 1) {
        expect(
          group.first.items.map((d) => d.label),
          contains(parts[1]),
          reason: p[1],
        );
      }
    }
  });
}
