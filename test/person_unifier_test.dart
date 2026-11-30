import 'package:financas_app/domain/models/other_entry.dart';
import 'package:financas_app/ui/screens/simulations/other_shared.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cadastros vinculados ao mesmo usuário viram uma pessoa só', () {
    const people = [
      Person(id: 'ivo', name: 'Ivo', isMe: true, color: 1),
      Person(id: 'elis', name: 'Elis', userId: 'u-elis', color: 2),
      Person(id: 'eder', name: 'Eder', email: 'EDER@x.com', userId: 'u-x'),
      Person(id: 'ana', name: 'Ana'),
      Person(id: 'bia', name: 'Bia'),
    ];
    const x = OtherExtras(
      names: {
        'sh~u-ivo': 'Eu',
        'sh~u-elis': 'Elis Beraldo',
        'sh~u-eder': 'Seu Eder',
        'sh~g-ana': 'ana ',
        'sh~u-carla': 'Carla',
      },
      emails: {'sh~u-eder': 'eder@x.com'},
      meIds: {'sh~u-ivo'},
    );
    final who = PersonUnifier.of(people, x);

    // Eu: "Sou eu" + eu mesmo no grupo.
    expect(who.keyOf('ivo'), PersonUnifier.meKey);
    expect(who.keyOf('sh~u-ivo'), PersonUnifier.meKey);
    expect(who.labelOf(PersonUnifier.meKey), 'Eu');
    expect(who.isMe('ivo'), isTrue);

    // Vínculo pelo usuário; nome e cor do cadastro de Outras despesas.
    expect(who.same('elis', 'sh~u-elis'), isTrue);
    expect(who.labelOf(who.keyOf('sh~u-elis')), 'Elis');
    expect(who.colorOf(who.keyOf('sh~u-elis')), 2);

    // Vínculo pelo e-mail.
    expect(who.same('eder', 'sh~u-eder'), isTrue);

    // Sem vínculo: só o mesmo nome junta.
    expect(who.same('ana', 'sh~g-ana'), isTrue);
    expect(who.same('bia', 'sh~u-carla'), isFalse);
    expect(who.same('elis', 'eder'), isFalse);
    expect(who.labelOf(who.keyOf('sh~u-carla')), 'Carla');
  });

  test('pessoa vinculada ao meu usuário é "eu" mesmo sem "Sou eu"', () {
    const people = [Person(id: 'p', name: 'Ivo', userId: 'u-ivo')];
    const x = OtherExtras(names: {'sh~u-ivo': 'Eu'}, meIds: {'sh~u-ivo'});
    final who = PersonUnifier.of(people, x);
    expect(who.keyOf('p'), PersonUnifier.meKey);
  });
}
