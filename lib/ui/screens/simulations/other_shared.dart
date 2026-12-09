import 'package:flutter/material.dart' hide Simulation;
import 'package:provider/provider.dart';

import '../../../domain/engine/other_entries_engine.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/other_entry.dart';
import '../../../domain/models/shared.dart';

import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';

/// De onde vem uma linha da tela "Outras despesas".
enum OtherSource {
  other('Outras despesas', 'Outra despesa', Icons.call_split),
  shared('Compartilhadas', 'Compartilhada', Icons.groups_outlined);

  /// Nome no filtro e nome de uma linha (coluna "Tipo").
  final String label;
  final String single;
  final IconData icon;
  const OtherSource(this.label, this.single, this.icon);
}

/// Despesa compartilhada (do grupo, no servidor) mostrada como linha da
/// grade de "Outras despesas", do ponto de vista de quem está logado.
class SharedRowMeta {
  final SharedExpense expense;
  final String groupName;

  /// Fui eu quem pagou a conta (os outros me devem).
  final bool iPaid;
  final int myOwed;

  /// Quanto eu ainda devo a quem pagou (só quando outra pessoa pagou).
  final int iOwe;

  /// Pendente/Pago: reembolsos dos outros (paguei) ou a minha parte.
  final PayStatus status;
  final String payerName;

  /// Linha da série (recorrência ou parcelas) a que a despesa pertence no
  /// "Mês a mês"; nulo = linha própria.
  final String? seriesKey;

  /// "Recorrente" ou "Parcelada", quando faz parte de uma série.
  final String? seriesLabel;

  const SharedRowMeta({
    required this.expense,
    required this.groupName,
    required this.iPaid,
    required this.myOwed,
    required this.iOwe,
    required this.status,
    required this.payerName,
    this.seriesKey,
    this.seriesLabel,
  });

  /// Parte das outras pessoas, recebido e a receber (só quando paguei).
  int get assigned => iPaid ? expense.total - myOwed : expense.total - myOwed;
  int get received => iPaid
      ? expense.shares
            .where((s) => !s.isPayer)
            .fold(0, (a, s) => a + s.paid.clamp(0, s.owed))
      : 0;
  int get toReceive => iPaid ? expense.outstanding : 0;
}

/// Linhas compartilhadas convertidas, com os nomes das pessoas.
class OtherExtras {
  final Map<String, SharedRowMeta> shared;

  /// Pessoa sintética ("sh~userId") → nome no grupo.
  final Map<String, String> names;

  /// Pessoa sintética ("sh~userId") → e-mail do usuário, quando há.
  final Map<String, String> emails;

  /// Quem sou eu nas linhas compartilhadas.
  final Set<String> meIds;

  const OtherExtras({
    this.shared = const {},
    this.names = const {},
    this.emails = const {},
    this.meIds = const {},
  });

  static const none = OtherExtras();

  SharedRowMeta? meta(OtherEntry e) => shared[e.id];
  bool isShared(OtherEntry e) => shared.containsKey(e.id);
  OtherSource sourceOf(OtherEntry e) =>
      isShared(e) ? OtherSource.shared : OtherSource.other;
  String? name(String personId) => names[personId];

  /// Linha do "Mês a mês" (por lançamento) de [e]: despesas da mesma
  /// recorrência ou parcelamento ficam numa linha só.
  String rowKeyOf(OtherEntry e) => meta(e)?.seriesKey ?? e.seriesId ?? e.id;

  /// Id da linha que representa a despesa compartilhada.
  static String rowId(String expenseId) => 'sh:$expenseId';
  static String personId(String userId) => 'sh~$userId';
  static String? userIdOf(String personId) =>
      personId.startsWith('sh~') ? personId.substring(3) : null;

  /// Converte as despesas dos grupos (inclui excluídas, para o filtro
  /// "Excluídos").
  static (List<OtherEntry>, OtherExtras) fromShared(SharedState st) {
    final me = st.userId;
    final entries = <OtherEntry>[];
    final meta = <String, SharedRowMeta>{};
    final names = <String, String>{};
    final emails = <String, String>{};
    for (final g in st.groups) {
      for (final m in g.members) {
        names[personId(m.userId)] = m.userId == me ? 'Eu' : m.name;
        final mail = m.email?.trim();
        if (mail != null && mail.isNotEmpty) emails[personId(m.userId)] = mail;
      }
      final series = seriesOf(g);
      for (final e in g.expenses) {
        final id = rowId(e.id);
        final mine = e.shareOf(me);
        final iPaid = e.ownerId == me;
        meta[id] = SharedRowMeta(
          expense: e,
          groupName: g.name,
          iPaid: iPaid,
          myOwed: mine?.owed ?? 0,
          iOwe: iPaid ? 0 : (mine?.outstanding ?? 0),
          status: iPaid ? e.status : (mine?.status ?? PayStatus.paid),
          payerName: iPaid ? 'você' : g.nameOf(e.ownerId),
          seriesKey: series[e.id]?.$1,
          seriesLabel: series[e.id]?.$2,
        );
        entries.add(
          OtherEntry(
            id: id,
            type: TransactionType.expense,
            description: e.description,
            amount: e.total,
            month: e.month,
            dueDate: e.cashDate,
            notes: e.notes,
            linked: true,
            allocations: [
              for (final a in e.allocations)
                Allocation(personId(a.userId), AllocMode.fixed, a.amount),
            ],
            payments: [
              for (final s in e.shares)
                if (s.settled > 0)
                  OtherPayment(
                    id: '${e.id}-${s.userId}',
                    personId: personId(s.userId),
                    amount: s.settled,
                    date: e.cashDate,
                  ),
            ],
            deletedAt: e.deletedAt,
            createdAt: e.date,
            updatedAt: e.date,
          ),
        );
      }
    }
    return (
      entries,
      OtherExtras(
        shared: meta,
        names: names,
        emails: emails,
        meIds: {personId(me)},
      ),
    );
  }
}

String _norm(String s) => s.trim().toLowerCase();

/// Séries das despesas de um grupo: id da despesa → (chave da linha,
/// "Recorrente"/"Parcelada").
/// * Ocorrências de uma recorrência compartilhada, mais a despesa avulsa
///   que a originou (mesmo dono e descrição, até a 1ª ocorrência), por
///   exemplo uma despesa que foi tornada recorrente depois.
/// * Despesas avulsas do mesmo dono e descrição, com o mesmo valor (até
///   1 centavo de diferença) e cada uma num mês: parcelas de uma compra.
Map<String, (String, String)> seriesOf(ShareGroup g) {
  final out = <String, (String, String)>{};
  final live = g.expenses.where((e) => !e.isDeleted).toList();
  // Recorrências: chave + primeira ocorrência, por dono e descrição.
  final recs = <String, (String, DateTime)>{};
  for (final e in live) {
    final rec = e.recurrenceId;
    if (rec == null) continue;
    out[e.id] = ('shr:$rec', 'Recorrente');
    final k = '${e.ownerId}|${_norm(e.description)}';
    final cur = recs[k];
    if (cur == null || e.date.isBefore(cur.$2)) recs[k] = ('shr:$rec', e.date);
  }
  final singles = <String, List<SharedExpense>>{};
  for (final e in live) {
    if (e.recurrenceId != null) continue;
    final k = '${e.ownerId}|${_norm(e.description)}';
    final rec = recs[k];
    if (rec != null && !e.date.isAfter(rec.$2)) {
      out[e.id] = (rec.$1, 'Recorrente');
      continue;
    }
    (singles[k] ??= []).add(e);
  }
  for (final list in singles.values) {
    if (list.length < 2) continue;
    final totals = list.map((e) => e.total);
    final min = totals.reduce((a, b) => a < b ? a : b);
    final max = totals.reduce((a, b) => a > b ? a : b);
    final months = list.map((e) => e.month).toSet();
    if (max - min > 1 || months.length != list.length) continue;
    list.sort((a, b) => a.cashDate.compareTo(b.cashDate));
    for (final e in list) {
      out[e.id] = ('shi:${list.first.id}', 'Parcelada');
    }
  }
  return out;
}

/// Junta numa pessoa só os cadastros que são a mesma pessoa real: quem é
/// "eu" (marcado "Sou eu" ou eu mesmo num grupo compartilhado), pessoas de
/// "Outras despesas" vinculadas a um usuário do sistema e os participantes
/// dos grupos com esse mesmo usuário (ou o mesmo e-mail). Sem vínculo, só
/// junta quem tem exatamente o mesmo nome.
class PersonUnifier {
  final Map<String, String> _key;
  final Map<String, String> _label;
  final Map<String, int> _color;
  final Set<String> _mine;

  PersonUnifier._(this._key, this._label, this._color, this._mine);

  static const meKey = 'me';

  factory PersonUnifier.of(List<Person> people, OtherExtras x) {
    // Cada cadastro gera "fichas" (eu, usuário, e-mail, nome); cadastros que
    // dividem uma ficha são a mesma pessoa (union-find).
    final parent = <String, String>{};
    String find(String a) {
      var r = a;
      while (parent[r] != null && parent[r] != r) {
        r = parent[r]!;
      }
      return r;
    }

    void union(String a, String b) {
      parent.putIfAbsent(a, () => a);
      parent.putIfAbsent(b, () => b);
      final ra = find(a), rb = find(b);
      if (ra != rb) parent[rb] = ra;
    }

    String norm(String s) => s.trim().toLowerCase();
    final myUserIds = {for (final id in x.meIds) ?OtherExtras.userIdOf(id)};
    void node(
      String id, {
      bool me = false,
      String? userId,
      String? email,
      String? name,
    }) {
      union('p:$id', 'p:$id');
      if (me || (userId != null && myUserIds.contains(userId))) {
        union('p:$id', 't:me');
      }
      if (userId != null && userId.isNotEmpty) union('p:$id', 'u:$userId');
      if (email != null && email.trim().isNotEmpty) {
        union('p:$id', 'e:${norm(email)}');
      }
      if (name != null && norm(name).isNotEmpty && norm(name) != 'eu') {
        union('p:$id', 'n:${norm(name)}');
      }
    }

    for (final p in people) {
      node(p.id, me: p.isMe, userId: p.userId, email: p.email, name: p.name);
    }
    final shared = {...x.names.keys, ...x.meIds};
    for (final id in shared) {
      node(
        id,
        me: x.meIds.contains(id),
        userId: OtherExtras.userIdOf(id),
        email: x.emails[id],
        name: x.meIds.contains(id) ? null : x.names[id],
      );
    }

    final meRoot = parent.containsKey('t:me') ? find('t:me') : null;
    final key = <String, String>{};
    final label = <String, String>{};
    final color = <String, int>{};
    final mine = <String>{};
    final byId = {for (final p in people) p.id: p};
    // Cadastros de "Outras despesas" primeiro: o nome e a cor escolhidos
    // ali valem para a pessoa toda.
    for (final id in [...byId.keys, ...shared]) {
      final root = find('p:$id');
      final k = root == meRoot ? meKey : 'k:$root';
      key[id] = k;
      if (k == meKey) {
        mine.add(id);
        label.putIfAbsent(k, () => 'Eu');
      }
      final p = byId[id];
      label.putIfAbsent(k, () => p?.name ?? x.names[id] ?? '?');
      if (p != null) color.putIfAbsent(k, () => p.color);
    }
    return PersonUnifier._(key, label, color, mine);
  }

  /// Chave da pessoa real de um cadastro ([personId] de "Outras despesas" ou
  /// "sh~userId" das compartilhadas).
  String keyOf(String personId) => _key[personId] ?? personId;
  String? labelOf(String key) => _label[key];
  int? colorOf(String key) => _color[key];
  bool isMe(String personId) => _mine.contains(personId);

  /// Mesma pessoa real?
  bool same(String a, String b) => keyOf(a) == keyOf(b);
}

/// Valores de uma linha (avulsa ou compartilhada) para grade e indicadores.
class OtherRowValues {
  final int assigned, received, outstanding, iOwe, myPart;
  final PayStatus? status;
  const OtherRowValues({
    required this.assigned,
    required this.received,
    required this.outstanding,
    required this.iOwe,
    required this.myPart,
    required this.status,
  });

  factory OtherRowValues.of(OtherEntry e, Set<String> me, OtherExtras x) {
    final m = x.meta(e);
    if (m != null) {
      return OtherRowValues(
        assigned: m.assigned,
        received: m.received,
        outstanding: m.toReceive,
        iOwe: m.iOwe,
        myPart: m.myOwed,
        status: m.status,
      );
    }
    final s = OtherSummary.of([e], me);
    return OtherRowValues(
      assigned: s.assigned,
      received: s.received,
      outstanding: s.outstanding,
      iOwe: 0,
      myPart: e.amount - s.assigned,
      status: e.status(me),
    );
  }
}

/// Níveis de agrupamento da grade de "Outras despesas" (tabela dinâmica):
/// o usuário escolhe quais e em que ordem; cada nível mostra subtotais.
enum OtherGroupBy {
  source('Tipo', Icons.category_outlined),
  payWith('Cartão/conta', Icons.credit_card),
  category('Categoria', Icons.label_outline),
  group('Grupo', Icons.groups_outlined),
  month('Mês', Icons.calendar_month_outlined),
  status('Situação', Icons.flag_outlined);

  final String label;
  final IconData icon;
  const OtherGroupBy(this.label, this.icon);
}

/// Cartão ou conta de onde saiu o dinheiro: nas compartilhadas que eu
/// paguei, o cartão/conta do lançamento de origem; pagas por outra pessoa,
/// "Pago por ..."; sem nada, o cartão do grupo, se houver. Devolve
/// (chave, nome).
(String, String) otherPayWithOf(
  OtherEntry e,
  OtherExtras x,
  FinanceController fc,
  SharedController? sc,
) {
  final meta = x.meta(e);
  if (meta == null) {
    final card = fc.data.cardById[e.cardId];
    if (card != null) return ('k:${card.id}', card.name);
    final acc = fc.data.accountById[e.accountId];
    if (acc != null) return ('c:${acc.id}', acc.name);
    return ('-', 'Sem cartão/conta');
  }
  if (sc == null) return ('-', 'Sem cartão/conta');
  final w = sc.paidWith(meta.expense);
  final card = fc.data.cardById[w?.cardId];
  if (card != null) return ('k:${card.id}', card.name);
  final acc = fc.data.accountById[w?.accountId];
  if (acc != null) return ('c:${acc.id}', acc.name);
  if (!meta.iPaid) {
    return ('p:${meta.expense.ownerId}', 'Pago por ${meta.payerName}');
  }
  final gc = sc.groupCard(meta.expense.groupId);
  if (gc != null) return ('k:${gc.id}', gc.name);
  return ('-', 'Sem cartão/conta');
}

/// Categoria: a do grupo nas compartilhadas; as outras ficam na escolhida
/// ou em "Outras despesas" (ou "Outras receitas").
String otherCategoryOf(OtherEntry e, OtherExtras x, FinanceController fc) =>
    x.meta(e)?.expense.categoryName ??
    fc.data.categoryById[e.categoryId]?.name ??
    (e.type == TransactionType.income ? 'Outras receitas' : 'Outras despesas');

/// Chave e nome do grupo de [e] no nível [by] (a chave ordena os grupos).
(String, String) otherGroupKeyOf(
  OtherGroupBy by,
  OtherEntry e,
  OtherExtras x,
  FinanceController fc,
  SharedController? sc,
  PayStatus? status,
) {
  switch (by) {
    case OtherGroupBy.source:
      final s = x.sourceOf(e);
      return ('${s.index}', s.label);
    case OtherGroupBy.payWith:
      final (k, name) = otherPayWithOf(e, x, fc, sc);
      // "Sem cartão/conta" por último.
      return (k == '-' ? '~' : name.toLowerCase(), name);
    case OtherGroupBy.category:
      final name = otherCategoryOf(e, x, fc);
      return (name.toLowerCase(), name);
    case OtherGroupBy.group:
      final g = x.meta(e)?.groupName;
      return g == null ? ('~', 'Sem grupo') : (g.toLowerCase(), g);
    case OtherGroupBy.month:
      return (e.month.key, e.month.shortLabel);
    case OtherGroupBy.status:
      return status == null
          ? ('~', 'Sem divisão')
          : ('${status.index}', status.label);
  }
}

/// Controlador de despesas compartilhadas, quando existe (testes e modo
/// local não têm).
SharedController? sharedControllerOf(
  BuildContext context, {
  bool listen = true,
}) {
  try {
    final sc = listen
        ? context.watch<SharedController>()
        : context.read<SharedController>();
    return sc.available ? sc : null;
  } on ProviderNotFoundException {
    return null;
  }
}
