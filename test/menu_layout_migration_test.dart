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

  test('padrão antigo (4 seções) salvo adota o novo padrão de categorias', () {
    final old = <Object?>[
      {
        'id': 'entries',
        'items': [
          'transactions',
          'receipt-capture',
          'recurring',
          'installments',
          'invoices',
          'calendar',
          'whatsapp',
          'open-finance',
        ],
      },
      {
        'id': 'wallet',
        'items': ['wallet-manage', 'networth', 'fgts'],
      },
      {
        'id': 'planning',
        'items': [
          'projection',
          'assistant',
          'budgets',
          'goals',
          'subscriptions',
          'debts',
          'calculator',
          'calculators',
          'projects',
          'simulations',
          'dashboards',
          'import',
          'export',
        ],
      },
      {
        'id': 'settings-group',
        'items': [
          'settings',
          'account-members',
          'categories',
          'rules',
          'establishments',
          'suggestions',
          'users',
          'business',
          'suggestions-admin',
        ],
      },
    ];
    // Exatamente o padrão antigo ⇒ descarta para adotar as 8 categorias.
    expect(MenuLayout.migrateToCategories(old), isNull);
  });

  test('layout personalizado antigo preserva a escolha (ids renomeados)', () {
    final saved = <Object?>[
      {
        'id': 'entries',
        'label': 'Meu dia',
        'items': ['invoices', 'transactions'],
      },
      {
        'id': 'wallet',
        'items': ['networth'],
      },
      {
        'id': 'planning',
        'items': ['projection'],
      },
    ];
    final out = MenuLayout.migrateToCategories(saved)!;
    expect((out[0] as Map)['id'], 'finance'); // entries → finance
    expect((out[0] as Map)['label'], 'Meu dia');
    expect((out[0] as Map)['items'], ['invoices', 'transactions']);
    expect((out[1] as Map)['id'], 'patrimony'); // wallet → patrimony
    expect((out[1] as Map)['items'], ['networth']);
    expect((out[2] as Map)['id'], 'planning'); // mantém o id
  });

  test('só reordenar seções do padrão não é tratado como padrão', () {
    // Mesmos itens do padrão, mas wallet antes de entries ⇒ personalização.
    final saved = <Object?>[
      {
        'id': 'wallet',
        'items': ['wallet-manage', 'networth', 'fgts'],
      },
      {
        'id': 'entries',
        'items': ['transactions'],
      },
    ];
    expect(MenuLayout.migrateToCategories(saved), isNotNull);
  });
}
