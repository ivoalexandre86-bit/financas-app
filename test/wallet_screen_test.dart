import 'package:financas_app/core/money.dart';
import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/data/cloud/account_api.dart';
import 'package:financas_app/domain/models/entities.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/state/finance_controller.dart';
import 'package:financas_app/ui/screens/wallet/shared_access_pane.dart';
import 'package:financas_app/ui/screens/wallet/wallet_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'controller_test.dart' show MemoryRepo;

/// Servidor falso: Ivo é o dono; registra invite/setScope para conferência.
class _FakeApi implements AccountApi {
  final List<AccountMember> members;
  final calls = <String>[];
  _FakeApi(this.members);

  AccountState get _s => AccountState(
    accountId: 'ivo',
    ownerName: 'Ivo',
    ownerEmail: 'ivo@x.com',
    isOwner: true,
    members: [
      const AccountMember(
        id: null,
        userId: 'ivo',
        name: 'Ivo',
        email: 'ivo@x.com',
        status: 'owner',
      ),
      ...members,
    ],
    invites: const [],
  );

  @override
  Future<AccountState> state() async => _s;

  @override
  Future<AccountState> invite(String email, {AccessScope? scope}) async {
    calls.add('invite $email cards=${scope?.cards ?? []} accounts=${scope?.accounts ?? []}');
    return _s;
  }

  @override
  Future<AccountState> setScope(String memberId, AccessScope? scope) async {
    calls.add(
      'scope $memberId cards=${scope?.cards ?? 'all'} accounts=${scope?.accounts ?? 'all'}',
    );
    final i = members.indexWhere((m) => m.id == memberId);
    final m = members[i];
    members[i] = AccountMember(
      id: m.id,
      userId: m.userId,
      name: m.name,
      email: m.email,
      status: m.status,
      scope: scope,
    );
    return _s;
  }

  @override
  Future<AccountState> remove(String memberId) async {
    calls.add('remove $memberId');
    return _s;
  }

  @override
  Future<List<KnownPerson>> people() async => const [];
  @override
  Future<AccountState> leave() async => _s;
  @override
  Future<AccountState> accept(String inviteId) async => _s;
  @override
  Future<AccountState> reject(String inviteId) async => _s;
}

void main() {
  Future<FinanceController> setup(WidgetTester tester) async {
    Intl.defaultLocale = 'pt_BR';
    await initializeDateFormatting('pt_BR');
    final fc = FinanceController(MemoryRepo());
    await tester.runAsync(() async {
      await fc.load();
      await fc.saveAccount(
        Account(id: 'nu', name: 'Nubank', initialBalance: const Money(100000)),
      );
      await fc.saveCard(
        CreditCard(
          id: 'c6',
          name: 'C6',
          closingDay: 25,
          dueDay: 5,
          limit: const Money(500000),
        ),
      );
    });
    return fc;
  }

  Widget shell(FinanceController fc, Widget home) => MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: fc),
      ChangeNotifierProvider(create: (_) => AuthController(LocalAuthService())),
    ],
    child: MaterialApp(theme: AppTheme.dark(), home: home),
  );

  Widget solo(FinanceController fc, Widget home) =>
      ChangeNotifierProvider.value(
        value: fc,
        child: MaterialApp(theme: AppTheme.dark(), home: home),
      );

  testWidgets('WalletScreen: três abas, FAB por aba e aviso sem nuvem', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fc = await setup(tester);
    await tester.pumpWidget(shell(fc, const WalletScreen()));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(Tab, 'Contas'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Cartões'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Compartilhados'), findsOneWidget);

    // Aba Contas: FAB "Nova conta" e a conta listada.
    expect(find.text('Nova conta'), findsOneWidget);
    expect(find.text('Nubank'), findsOneWidget);

    // Aba Cartões: FAB "Novo cartão".
    await tester.tap(find.widgetWithText(Tab, 'Cartões'));
    await tester.pumpAndSettle();
    expect(find.text('Novo cartão'), findsOneWidget);

    // Aba Compartilhados sem conta na nuvem: aviso, sem FAB.
    await tester.tap(find.widgetWithText(Tab, 'Compartilhados'));
    await tester.pumpAndSettle();
    expect(find.text('Disponível com a conta na nuvem'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Compartilhados lista contas e cartões com quem tem acesso', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fc = await setup(tester);
    final api = _FakeApi([
      const AccountMember(
        id: 'm0',
        userId: 'ana',
        name: 'Ana',
        email: 'ana@x.com',
        status: 'active',
        scope: AccessScope(accounts: ['nu']),
      ),
    ]);
    await tester.pumpWidget(solo(fc, SharedAccessPane(api: api)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('shared-manage-people')), findsOneWidget);
    expect(find.byKey(const ValueKey('shared-account-nu')), findsOneWidget);
    expect(find.byKey(const ValueKey('shared-card-c6')), findsOneWidget);
    // Ana tem acesso só à conta nu, não ao cartão.
    expect(find.textContaining('Ana'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tela de acesso do cartão liga o acesso de uma pessoa', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fc = await setup(tester);
    final api = _FakeApi([
      const AccountMember(
        id: 'm0',
        userId: 'ana',
        name: 'Ana',
        email: 'ana@x.com',
        status: 'active',
        scope: AccessScope(accounts: ['nu']),
      ),
    ]);
    await tester.pumpWidget(
      solo(fc, ItemAccessScreen(card: fc.data.cards.first, api: api)),
    );
    await tester.pumpAndSettle();

    final sw = find.byKey(const ValueKey('item-member-ana@x.com'));
    expect(sw, findsOneWidget);
    await tester.ensureVisible(sw);
    await tester.pumpAndSettle();
    await tester.tap(sw);
    await tester.pumpAndSettle();

    expect(
      api.calls.any((c) => c.startsWith('scope m0') && c.contains('c6')),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
