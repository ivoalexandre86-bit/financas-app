import 'package:financas_app/core/money.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/shared/invoice_split.dart'
    show plannedSplitOfPurchase;
import 'package:flutter_test/flutter_test.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', bia = 'u-bia';

ShareGroup _group(Map<String, int> pct, Map<String, String> map) => ShareGroup(
  id: 'g1',
  name: 'Casa',
  ownerId: ana,
  myRole: ShareRole.owner,
  members: const [
    ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
    ShareMember(userId: bia, name: 'Bia'),
  ],
  categories: [ShareCategory(id: 'gc', name: 'Moradia', percentages: pct)],
  categoryMap: map,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(SharedController, String)> setup(Map<String, int> pct) async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    final catA = fc.data.categories
        .firstWhere((c) => c.kind == CategoryKind.expense && c.parentId == null)
        .id;
    await fc.saveCard(
      CreditCard(id: 'card', name: 'CASA', closingDay: 5, dueDay: 12),
    );
    await fc.saveSharedGroupCard('g1', 'card');
    final sc = SharedController(
      FakeSharedApi(
        SharedState(userId: ana, groups: [_group(pct, {catA: 'gc'})]),
      ),
      fc,
    );
    await sc.refresh();
    return (sc, catA);
  }

  // Ocorrência prevista (id não derivado 'sh_').
  FinTransaction tx(String catId, {String cardId = 'card'}) => FinTransaction(
    id: 'r:rule:2027-01-10',
    type: TransactionType.expense,
    amount: const Money(10000),
    description: 'Prestação',
    date: DateTime(2027, 1, 10),
    cardId: cardId,
    categoryId: catId,
  );

  test('projeta a divisão da compra prevista pela % da categoria', () async {
    final (sc, catA) = await setup({ana: 3000, bia: 7000});
    final planned = plannedSplitOfPurchase(sc, tx(catA));
    expect(planned, isNotNull);
    expect(planned!.$1.id, 'g1');
    int amt(String u) =>
        planned.$2.where((a) => a.userId == u).firstOrNull?.amount ?? 0;
    expect(amt(ana), 3000);
    expect(amt(bia), 7000);
  });

  test('percentuais que não somam 100% → sem projeção', () async {
    final (sc, catA) = await setup({ana: 3000, bia: 3000});
    expect(plannedSplitOfPurchase(sc, tx(catA)), isNull);
  });

  test('cartão sem grupo vinculado → sem projeção', () async {
    final (sc, catA) = await setup({ana: 3000, bia: 7000});
    expect(plannedSplitOfPurchase(sc, tx(catA, cardId: 'outro')), isNull);
  });
}
