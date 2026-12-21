import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/domain/models/shared.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/state/shared_controller.dart';
import 'package:financas_app/ui/screens/cards/invoice_purchases.dart'
    show invoicePeople;
import 'package:flutter_test/flutter_test.dart';

import 'controller_test.dart' show MemoryRepo;
import 'shared_test.dart' show FakeSharedApi;

const ana = 'u-ana', el1 = 'u-elida-1', el2 = 'u-elida-2';

/// Grupo com a Ana (dona) e uma "Elida" (userId próprio de cada grupo).
ShareGroup _g(String id, String name, String elidaId) => ShareGroup(
  id: id,
  name: name,
  ownerId: ana,
  myRole: ShareRole.owner,
  members: [
    const ShareMember(userId: ana, name: 'Ana', role: ShareRole.owner),
    ShareMember(userId: elidaId, name: 'Elida'),
  ],
  categories: const [ShareCategory(id: 'gc', name: 'Casa', percentages: {})],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fatura do cartão só lista pessoas do grupo vinculado', () async {
    final fc = FinanceController(MemoryRepo());
    await fc.load();
    await fc.saveCard(
      CreditCard(id: 'card', name: 'CASA', closingDay: 5, dueDay: 12),
    );
    // Cartão vinculado só ao g1.
    await fc.saveSharedGroupCard('g1', 'card');
    final sc = SharedController(
      FakeSharedApi(
        SharedState(
          userId: ana,
          groups: [_g('g1', 'Casa A', el1), _g('g2', 'Casa B', el2)],
        ),
      ),
      fc,
    );
    await sc.refresh();

    // Com o cartão: só o grupo vinculado → uma única "Elida".
    final scoped = invoicePeople(sc, cardId: 'card');
    expect(scoped.containsKey(el1), isTrue);
    expect(scoped.containsKey(el2), isFalse);
    expect(scoped.values.where((n) => n == 'Elida').length, 1);

    // Sem cartão: todas as pessoas dos grupos gerenciados (duas "Elida").
    final all = invoicePeople(sc);
    expect(all.containsKey(el1), isTrue);
    expect(all.containsKey(el2), isTrue);
    expect(all.values.where((n) => n == 'Elida').length, 2);
  });
}
