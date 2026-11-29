import 'package:financas_app/ui/menu_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'menu salvo antigo: Open Finance vai de Configurações a Lançamentos',
    () {
      final saved = <Object?>[
        {
          'id': 'entries',
          'items': ['transactions'],
        },
        {
          'id': 'settings-group',
          'label': 'Ajustes',
          'items': ['settings', 'open-finance'],
        },
      ];
      final out = MenuLayout.migrateOpenFinanceToEntries(saved)!;
      expect((out[0] as Map)['items'], ['transactions', 'open-finance']);
      expect((out[1] as Map)['items'], ['settings']);
      expect((out[1] as Map)['label'], 'Ajustes');
    },
  );

  test('menu salvo depois do WhatsApp no menu fica como o usuário deixou', () {
    final saved = <Object?>[
      {
        'id': 'entries',
        'items': ['transactions', 'whatsapp'],
      },
      {
        'id': 'settings-group',
        'items': ['open-finance'],
      },
    ];
    expect(MenuLayout.migrateOpenFinanceToEntries(saved), same(saved));
  });
}
