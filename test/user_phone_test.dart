import 'package:financas_app/core/phone.dart';
import 'package:financas_app/data/auth_service.dart';
import 'package:financas_app/state/auth_controller.dart';
import 'package:financas_app/ui/screens/users/users_screen.dart';
import 'package:financas_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  group('BrPhone', () {
    test('normaliza, formata e valida', () {
      expect(BrPhone.normalize('(47) 99189-2931'), '5547991892931');
      expect(BrPhone.normalize('+55 47 99189-2931'), '5547991892931');
      expect(BrPhone.normalize('4732418582'), '554732418582');
      expect(BrPhone.normalize('+1 415 555 0100'), '14155550100');
      expect(BrPhone.normalize('123'), isNull);
      expect(BrPhone.format('5547991892931'), '+55 (47) 99189-2931');
      expect(BrPhone.format('554732418582'), '+55 (47) 3241-8582');
      expect(BrPhone.editText('5547991892931'), '(47) 99189-2931');
      expect(BrPhone.validate(''), 'Informe o telefone de contato');
      expect(BrPhone.validate('', required: false), isNull);
      expect(BrPhone.validate('(47) 9'), isNotNull);
      expect(BrPhone.validate('(47) 99189-2931'), isNull);
    });

    test('máscara enquanto digita', () {
      final f = BrPhoneInputFormatter();
      String type(String text) => f
          .formatEditUpdate(
            TextEditingValue.empty,
            TextEditingValue(text: text),
          )
          .text;
      expect(type('4'), '(4');
      expect(type('479'), '(47) 9');
      expect(type('4799189'), '(47) 9918-9');
      expect(type('4799189293'), '(47) 9918-9293');
      expect(type('47991892931'), '(47) 99189-2931');
      expect(type('5547991892931'), '(47) 99189-2931');
      expect(type('+1 415'), '+1 415');
    });
  });

  group('LocalAuthService', () {
    late Database db;
    LocalAuthService service() =>
        LocalAuthService(open: () async => db, deleteUserData: (_) async {});
    setUp(() async {
      db = await newDatabaseFactoryMemory().openDatabase('auth.db');
    });

    test('guarda, troca e apaga o telefone', () async {
      final s = service();
      final ivo = await s.register(
        'Ivo',
        'ivo@x.com',
        'senha1234',
        phone: '(47) 99189-2931',
      );
      expect(ivo.phone, '5547991892931');
      expect(ivo.phoneStatus, PhoneStatus.pending);
      final ana = await s.createUser(
        'Ana',
        'ana@x.com',
        'abcd1234',
        phone: '47 98888-7777',
      );
      expect(ana.phoneLabel, '+55 (47) 98888-7777');
      // Sem informar o telefone na edição: não mexe.
      final kept = await s.updateUser(
        ana.id,
        name: 'Ana S',
        email: 'ana@x.com',
        isAdmin: false,
      );
      expect(kept.phone, '5547988887777');
      final cleared = await s.updateUser(
        ana.id,
        name: 'Ana S',
        email: 'ana@x.com',
        isAdmin: false,
        phone: '',
      );
      expect(cleared.phoneStatus, PhoneStatus.none);
      await expectLater(
        s.updateUser(
          ana.id,
          name: 'Ana S',
          email: 'ana@x.com',
          isAdmin: false,
          phone: '12',
        ),
        throwsA(isA<AuthException>()),
      );
      final me = await s.updateMyPhone('(11) 91234-5678');
      expect(me.phone, '5511912345678');
      expect((await s.restoreSession())!.phone, '5511912345678');
    });
  });

  group('tela', () {
    late Database db;
    late LocalAuthService s;
    setUp(() async {
      db = await newDatabaseFactoryMemory().openDatabase('auth.db');
      s = LocalAuthService(open: () async => db, deleteUserData: (_) async {});
    });

    Widget app(Widget home) => ChangeNotifierProvider(
      create: (_) => AuthController(s),
      child: MaterialApp(theme: AppTheme.dark(), home: home),
    );

    testWidgets('novo usuário exige o telefone', (tester) async {
      await tester.runAsync(
        () => s.register('Ivo', 'ivo@x.com', 'senha1234', phone: '47991892931'),
      );
      await tester.pumpWidget(app(const UserFormScreen()));
      await tester.enterText(find.byKey(const ValueKey('user-name')), 'Bia');
      await tester.enterText(
        find.byKey(const ValueKey('user-email')),
        'bia@x.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('user-password')),
        'abcd1234',
      );
      await tester.enterText(
        find.byKey(const ValueKey('user-confirm')),
        'abcd1234',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('user-save')));
      await tester.tap(find.byKey(const ValueKey('user-save')));
      await tester.pump();
      expect(find.text('Informe o telefone de contato'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('user-phone')),
        '47988887777',
      );
      await tester.pump();
      expect(find.text('(47) 98888-7777'), findsOneWidget);
    });

    testWidgets('usuário antigo pode ficar sem telefone', (tester) async {
      const old = AppUser(id: 'u9', name: 'Zé', email: 'ze@x.com');
      await tester.pumpWidget(app(const UserFormScreen(user: old)));
      expect(
        find.text('Telefone de contato (WhatsApp) (opcional)'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('phone-status')), findsNothing);
    });

    testWidgets('mostra se o telefone está confirmado', (tester) async {
      const u = AppUser(
        id: 'u9',
        name: 'Zé',
        email: 'ze@x.com',
        phone: '5547991892931',
      );
      await tester.pumpWidget(app(const UserFormScreen(user: u)));
      expect(find.textContaining('Não confirmado'), findsOneWidget);
      expect(find.text('Telefone de contato (WhatsApp)'), findsOneWidget);
    });
  });
}
