import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/shared/group_screen.dart';
import 'package:financas_app/ui/screens/transactions/transaction_form_screen.dart';
import 'package:financas_app/ui/widgets/form_fields.dart' show CategoryDropdown;
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

ShareGroup _group(String id, String name) => ShareGroup(
  id: id,
  name: name,
  ownerId: ana,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
    ShareMember(userId: bia, name: 'Bia'),
  ],
  categories: const [
    ShareCategory(id: 'gc', name: 'Casa', percentages: {ana: 5000, bia: 5000}),
  ],
);

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  /// Duas categorias de despesa (raiz) do orçamento padrão.
  (String, String) _twoExpenses(FinanceController fc) {
    final exp = fc.data.categories
        .where((c) => c.kind == CategoryKind.expense && c.parentId == null)
        .toList();
    return (exp[0].id, exp[1].id);
  }

  Future<(FinanceController, SharedController, String)> setup(
    WidgetTester tester, {
    required bool withCats,
  }) async {
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(fc.load);
    final (catA, catB) = _twoExpenses(fc);
    await tester.runAsync(() async {
      await fc.saveCard(
        CreditCard(
          id: 'together',
          name: 'Cartão Together',
          closingDay: 5,
          dueDay: 12,
          whatsappCategories: withCats
              ? [
                  CardWhatsCategory(
                    categoryId: catA,
                    groupId: 'g1',
                    shareCategoryId: 'gc',
                  ),
                  CardWhatsCategory(categoryId: catB),
                ]
              : const [],
        ),
      );
      await fc.saveSharedGroupCard('g1', 'together');
    });
    final sc = SharedController(
      FakeSharedApi(SharedState(userId: ana, groups: [_group('g1', 'Casa')])),
      fc,
    );
    await tester.runAsync(sc.refresh);
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    return (fc, sc, catA);
  }

  Widget _app(FinanceController fc, SharedController sc, Widget home) =>
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: fc),
          ChangeNotifierProvider<SharedController>.value(value: sc),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: home),
      );

  testWidgets('tela do grupo: grid de categorias vinculadas ao cartão', (
    tester,
  ) async {
    final (fc, sc, catA) = await setup(tester, withCats: true);
    final (a, b) = _twoExpenses(fc);
    await tester.pumpWidget(_app(fc, sc, const GroupScreen(groupId: 'g1')));
    await tester.pumpAndSettle();

    // O cartão do grupo aparece com suas categorias vinculadas.
    expect(find.byKey(const ValueKey('group-card-together')), findsOneWidget);
    expect(
      find.byKey(ValueKey('group-card-cat-together-$a')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('group-card-cat-together-$b')),
      findsOneWidget,
    );
    // Divisão da categoria compartilhada.
    expect(find.textContaining('Casa › Casa'), findsOneWidget);
    // Botão para vincular mais.
    expect(
      find.byKey(const ValueKey('group-card-cat-add-together')),
      findsOneWidget,
    );

    // Tirar uma categoria do cartão pelo grid do grupo.
    await tester.tap(find.byKey(ValueKey('group-card-cat-del-together-$b')));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    // Deixa o aviso de sucesso (snackbar) sumir para não deixar timer pendente.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(fc.data.cardById['together']!.whatsappCategories.length, 1);
    expect(
      fc.data.cardById['together']!.whatsappCategories.single.categoryId,
      catA,
    );
  });

  testWidgets('tela do grupo sem categorias: mostra convite para vincular', (
    tester,
  ) async {
    final (fc, sc, _) = await setup(tester, withCats: false);
    await tester.pumpWidget(_app(fc, sc, const GroupScreen(groupId: 'g1')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('group-card-cat-add-together')),
      findsOneWidget,
    );
    expect(find.textContaining('Nenhuma categoria vinculada'), findsOneWidget);
  });

  testWidgets('lançar no cartão: só as categorias vinculadas aparecem', (
    tester,
  ) async {
    final (fc, sc, _) = await setup(tester, withCats: true);
    await tester.pumpWidget(
      _app(fc, sc, const TransactionFormScreen(initialCardId: 'together')),
    );
    await tester.pumpAndSettle();
    // Seletor restrito ao cartão, não o seletor normal de categorias.
    expect(
      find.byKey(const ValueKey('card-category-together')),
      findsOneWidget,
    );
    expect(find.byType(CategoryDropdown), findsNothing);
    expect(
      find.text('Só as categorias deste cartão. Cada uma já lança com a '
          'divisão configurada.'),
      findsOneWidget,
    );
  });

  testWidgets('lançar em cartão sem categorias: seletor normal', (
    tester,
  ) async {
    final (fc, sc, _) = await setup(tester, withCats: false);
    await tester.pumpWidget(
      _app(fc, sc, const TransactionFormScreen(initialCardId: 'together')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('card-category-together')), findsNothing);
    expect(find.byType(CategoryDropdown), findsOneWidget);
  });
}
