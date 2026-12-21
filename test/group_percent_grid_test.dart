import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/shared/group_grids.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

void main() {
  setUpAll(() async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
  });

  testWidgets(
    'grid de % do grupo mostra a categoria do orçamento vinculada',
    (tester) async {
      final fc = FinanceController(MemoryRepo());
      await tester.runAsync(fc.load);
      // Uma categoria de despesa (raiz) do orçamento padrão.
      final catA = fc.data.categories
          .firstWhere(
            (c) => c.kind == CategoryKind.expense && c.parentId == null,
          )
          .id;

      final g = ShareGroup(
        id: 'g1',
        name: 'Casa',
        ownerId: ana,
        myRole: ShareRole.owner,
        members: const [
          ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
          ShareMember(userId: bia, name: 'Bia'),
        ],
        categories: const [
          ShareCategory(
            id: 'gc',
            name: 'Moradia',
            percentages: {ana: 5000, bia: 5000},
          ),
        ],
        // Orçamento → categoria do grupo.
        categoryMap: {catA: 'gc'},
      );
      final sc = SharedController(
        FakeSharedApi(SharedState(userId: ana, groups: [g])),
        fc,
      );
      await tester.runAsync(sc.refresh);

      await tester.binding.setSurfaceSize(const Size(1000, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: MultiProvider(
              providers: [
                ChangeNotifierProvider.value(value: fc),
                ChangeNotifierProvider<SharedController>.value(value: sc),
              ],
              child: SingleChildScrollView(
                child: PercentGrid(group: g, editable: true),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // A linha da categoria do grupo mostra o vínculo com o orçamento.
      expect(find.byKey(const ValueKey('cat-budget-gc')), findsOneWidget);
      expect(find.text(fc.engine.categoryLabel(catA)), findsWidgets);
    },
  );
}
