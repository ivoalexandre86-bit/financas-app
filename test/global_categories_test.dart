import 'package:financas_app/data/cloud/global_category_api.dart';
import 'package:financas_app/data/finance_repository.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/categories/categories_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

class _FakeApi implements GlobalCategoryApi {
  final log = <String>[];
  @override
  Future<void> publish(FinCategory c) async => log.add('publish ${c.name}');
  @override
  Future<void> unpublish(String id) async => log.add('unpublish $id');
}

const _id = 'cat_abcdefghij12345678';
const _own = 'cat_abcdefghij87654321';

FinCategory _cat(
  String id,
  String name, {
  bool global = false,
  String? parent,
}) => FinCategory(
  id: id,
  name: name,
  kind: CategoryKind.expense,
  global: global,
  parentId: parent,
);

Future<FinanceController> _load({GlobalCategoryApi? api}) async {
  final repo = MemoryRepo();
  final fc = FinanceController(repo, globalCategories: api);
  await fc.load();
  await repo.write([
    WriteOp.put(
      Coll.categories,
      _id,
      _cat(_id, 'Aaa todos', global: true).toJson(),
    ),
    WriteOp.put(Coll.categories, _own, _cat(_own, 'Aab minha').toJson()),
  ]);
  await fc.load();
  return fc;
}

Future<void> _open(WidgetTester tester, FinanceController fc) async {
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: fc,
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const CategoriesScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('usuário comum usa, mas não altera a categoria de todos', () async {
    final fc = await _load();
    final c = fc.data.categoryById[_id]!;
    expect(c.global, isTrue);
    expect(fc.canEditCategory(c), isFalse);
    await expectLater(fc.saveCategory(c), throwsStateError);
    await expectLater(
      fc.saveCategory(c.copyWith(global: false)),
      throwsStateError,
    );
    await expectLater(fc.deleteCategory(c), throwsStateError);
    expect(fc.data.categoryById[_id], isNotNull);
    await fc.saveCategory(_cat(_own, 'Outra'));
    expect(fc.data.categoryById[_own]!.name, 'Outra');
  });

  test('administrador publica, retira e exclui', () async {
    final api = _FakeApi();
    final fc = await _load(api: api);
    await fc.saveCategory(_cat(_own, 'Minha'));
    expect(api.log, isEmpty);
    await fc.saveCategory(_cat(_own, 'Minha', global: true));
    await fc.saveCategory(_cat(_own, 'Minha'));
    await fc.deleteCategory(fc.data.categoryById[_id]!);
    expect(api.log, ['publish Minha', 'unpublish $_own', 'unpublish $_id']);
    expect(fc.data.categoryById[_id], isNull);
  });

  test('para todos, a principal precisa ser padrão ou de todos', () async {
    final api = _FakeApi();
    final fc = await _load(api: api);
    FinCategory sub(String parent) =>
        _cat('cat_subsubsub12345678', 'Sub', global: true, parent: parent);
    await expectLater(fc.saveCategory(sub(_own)), throwsArgumentError);
    expect(api.log, isEmpty);
    await fc.saveCategory(sub(_id));
    await fc.saveCategory(sub('cat_transport'));
    expect(api.log.length, 2);
  });

  testWidgets('usuário comum: sem editar a de todos nem a opção', (
    tester,
  ) async {
    final fc = (await tester.runAsync(_load))!;
    await _open(tester, fc);
    final mine = find.byKey(const ValueKey('cat-$_own'));
    final all = find.byKey(const ValueKey('cat-$_id'));
    Finder edit(Finder card) =>
        find.descendant(of: card, matching: find.byTooltip('Editar categoria'));
    expect(edit(all), findsNothing);
    expect(
      find.descendant(of: all, matching: find.textContaining('para todos')),
      findsOneWidget,
    );
    await tester.tap(edit(mine));
    await tester.pumpAndSettle();
    expect(find.text('Editar categoria'), findsOneWidget);
    expect(find.byKey(const ValueKey('category-audience')), findsNothing);
  });

  testWidgets('administrador escolhe para quem a categoria aparece', (
    tester,
  ) async {
    final api = _FakeApi();
    final fc = (await tester.runAsync(() => _load(api: api)))!;
    await _open(tester, fc);
    await tester.tap(find.text('Nova categoria'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nome'), 'Doações');
    expect(
      find.text('Só você e quem divide a conta com você veem.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Todos os usuários'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Salvar'));
    await tester.tap(find.text('Salvar'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(api.log, ['publish Doações']);
    expect(
      fc.data.categories.singleWhere((c) => c.name == 'Doações').global,
      isTrue,
    );
  });
}
