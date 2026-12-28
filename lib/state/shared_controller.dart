import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/dates.dart';
import '../core/money.dart';
import '../data/cloud/shared_api.dart';
import '../domain/engine/financial_engine.dart';
import '../domain/engine/shared_engine.dart';
import '../domain/models/entities.dart';
import '../domain/models/shared.dart';
import 'finance_controller.dart';
import 'joint_accounts.dart';

/// Diferença máxima de datas para tratar duas compras do mesmo valor, de
/// pessoas diferentes, como a mesma (igual à conciliação do banco).
const _samePurchaseDays = 3;

/// Estado das despesas compartilhadas do usuário logado.
///
/// O servidor é a fonte da verdade (grupos, divisões, pagamentos). Este
/// controlador:
/// * baixa o estado ([refresh]);
/// * envia ao servidor o que mudou nas despesas que eu compartilhei
///   (valor/data editados, lançamento excluído, ocorrências recorrentes);
/// * alinha o meu orçamento ([FinanceController.applyShared]).
class SharedController extends ChangeNotifier implements JointWriter {
  final SharedApi? api;
  final FinanceController finance;

  SharedController(this.api, this.finance) {
    if (api != null) {
      finance.jointWriter = this;
      finance.addListener(_onFinance);
      // Orçamento já carregado: começa já.
      if (!finance.loading) scheduleMicrotask(_onFinance);
    }
  }

  /// Disponível só com a conta na nuvem (é lá que os usuários se encontram).
  bool get available => api != null;

  SharedState state = SharedState.empty;
  bool loading = false;
  bool loaded = false;
  String? error;

  bool _disposed = false;
  Future<void>? _running;

  /// Uma escrita no servidor por vez: a sincronização automática e as
  /// ações da tela não se cruzam (antes, as duas podiam compartilhar a
  /// mesma recorrência ao mesmo tempo e os lançamentos saíam em dobro).
  Completer<void>? _busy;

  Future<T> _exclusive<T>(Future<T> Function() fn) async {
    while (_busy != null) {
      await _busy!.future;
    }
    final done = _busy = Completer<void>();
    try {
      return await fn();
    } finally {
      _busy = null;
      done.complete();
    }
  }

  Timer? _debounce;
  FinanceData? _lastData;
  bool _lastSynced = false;

  String get me => state.userId;

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    finance.removeListener(_onFinance);
    if (identical(finance.jointWriter, this)) finance.jointWriter = null;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  void _onFinance() {
    // O fim da sincronização também conta: só depois dela as minhas
    // despesas são enviadas ao grupo, mesmo que os dados não tenham mudado.
    if (finance.loading ||
        (identical(finance.data, _lastData) &&
            finance.cloudSynced == _lastSynced)) {
      return;
    }
    _lastData = finance.data;
    _lastSynced = finance.cloudSynced;
    if (!loaded) {
      // Primeira carga assim que o orçamento estiver pronto.
      unawaited(refresh());
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), () {
      if (!_disposed) unawaited(_reconcile());
    });
  }

  /// Baixa o estado, propaga mudanças das minhas despesas e alinha o
  /// orçamento. Chamadas simultâneas são agrupadas.
  Future<void> refresh() => _running ??= _refresh().whenComplete(() {
    _running = null;
  });

  Future<void> _refresh() async {
    final api = this.api;
    if (api == null) return;
    loading = true;
    notifyListeners();
    try {
      await _exclusive(() async {
        state = await api.state();
        error = null;
        loaded = true;
        // Antes de enviar as compras do cartão do grupo: o que o banco trouxe
        // e um dependente já lançou no grupo sai do meu orçamento (e não vai
        // para o grupo como compra minha).
        try {
          await finance.reconcileGroupCards(state);
        } catch (e) {
          // Não impede o resto da sincronização do grupo.
          debugPrint('Cartão do grupo: $e');
        }
        await _followMerges();
        if (await _push()) state = await api.state();
      });
      await finance.applyShared(state);
    } catch (e) {
      error = '$e';
    }
    loading = false;
    notifyListeners();
  }

  Future<void> _reconcile() async {
    if (_running != null || !loaded) return;
    await _followMerges();
    final (ups, dels) = OwnerReconcile.plan(
      state: state,
      engine: finance.engine,
    );
    if (ups.isEmpty &&
        dels.isEmpty &&
        duplicateRecurrences().isEmpty &&
        paidInBudget().isEmpty &&
        groupCardPlan().isEmpty &&
        groupCardLinks().isEmpty &&
        groupCardTags().isEmpty) {
      return;
    }
    await refresh();
  }

  /// Grupo juntado em outro: passa as referências do meu orçamento (cartões
  /// do grupo e categorias no WhatsApp dos cartões) para o grupo de destino.
  Future<void> _followMerges() async {
    for (final g in state.groups) {
      final to = g.mergedInto;
      if (to == null || !finance.refersToSharedGroup(g.id)) continue;
      await finance.remapSharedGroup(g.id, to, g.mergedCategories);
    }
  }

  /// Junta o grupo [g] no [into] (os dois meus). Retorna o resumo do
  /// servidor (quantas despesas passaram e quantas repetidas ficaram uma só).
  Future<Map<String, Object?>?> mergeGroup(
    ShareGroup g,
    ShareGroup into,
  ) async {
    final api = this.api;
    if (api == null) return null;
    final out = await api.mergeGroup(g.id, into.id);
    await refresh();
    await _followMerges();
    return out;
  }

  /// Envia as mudanças do meu orçamento. Retorna se enviou algo.
  Future<bool> _push() async {
    final api = this.api;
    if (api == null || !finance.cloudSynced || finance.loading) return false;
    // Parte marcada como paga direto no orçamento (lista de transações):
    // vira pagamento registrado no grupo.
    final payments = paidInBudget();
    for (final p in payments) {
      await api.addPayment(
        p.expense.id,
        userId: p.userId,
        amount: p.amount,
        date: p.date,
        note: 'Marcado como pago no orçamento',
      );
    }
    final (ups, dels) = OwnerReconcile.plan(
      state: state,
      engine: finance.engine,
    );
    for (final s in ups) {
      await api.upsertExpense(s.toJson());
    }
    for (final id in dels) {
      await api.deleteExpense(id);
    }
    // Mesma recorrência compartilhada mais de uma vez: fica só a primeira.
    final dup = duplicateRecurrences();
    if (dup.isNotEmpty) {
      // A regra da repetida (se for outra regra do orçamento, no cartão do
      // grupo) não volta a ser compartilhada sozinha.
      final rules = finance.data.recurringRules;
      final skip = <String>{
        for (final g in state.groups)
          for (final r in g.recurrences)
            if (dup.contains(r.id) && r.sourceRuleId != null)
              for (final id in OwnerReconcile.lineage(r.sourceRuleId!, rules))
                'rule:$id',
      };
      // Sem as regras da que fica.
      for (final g in state.groups) {
        for (final r in g.recurrences) {
          if (dup.contains(r.id) || r.ownerId != me) continue;
          if (r.sourceRuleId == null) continue;
          for (final id in OwnerReconcile.lineage(r.sourceRuleId!, rules)) {
            skip.remove('rule:$id');
          }
        }
      }
      if (skip.isNotEmpty) await finance.addSharedAutoSkip(skip.toList());
    }
    for (final id in dup) {
      await api.cancelRecurrence(id, Dates.today());
    }
    // Cartões do grupo: o servidor guarda o vínculo para todos os
    // participantes verem o cartão (antes das compras, que apontam para ele).
    final links = groupCardLinks();
    for (final x in links.put) {
      await api.upsertGroupCard(
        x.groupId,
        cardKey: x.card.id,
        name: _cardName(x.card),
        color: x.card.color,
        since: x.since,
      );
    }
    for (final x in links.remove) {
      await api.removeGroupCard(x.groupId, x.cardKey);
    }
    // Compras novas do cartão do grupo (ex.: cartão casa) entram no grupo.
    final auto = groupCardPlan();
    for (final x in auto.expenses) {
      await api.upsertExpense({
        ...x.source.toJson(),
        'categoryId': x.categoryId,
        'budgetCategoryId': ?x.budgetCategoryId,
        'notes': 'Cartão do grupo',
        'cardKey': x.cardId,
      });
    }
    // Compras já no grupo que ainda não apontam para o cartão de origem.
    final tags = groupCardTags();
    for (final body in tags) {
      await api.upsertExpense(body);
    }
    for (final x in auto.rules) {
      await api.createRecurrence({
        'groupId': x.groupId,
        'categoryId': x.categoryId,
        'sourceRuleId': x.rule.id,
        'description': x.rule.description,
      });
    }
    return payments.isNotEmpty ||
        ups.isNotEmpty ||
        dels.isNotEmpty ||
        dup.isNotEmpty ||
        !auto.isEmpty ||
        !links.isEmpty ||
        tags.isNotEmpty;
  }

  /// Nome do cartão como o servidor guarda (sem espaços nas pontas, até 80).
  static String _cardName(CreditCard c) {
    final n = c.name.trim();
    if (n.isEmpty) return 'Cartão';
    return n.length > 80 ? n.substring(0, 80) : n;
  }

  /// Vínculos dos meus cartões com os grupos que eu gerencio, a acertar no
  /// servidor para que todos do grupo vejam o cartão: os que faltam ou
  /// mudaram (nome, cor, desde quando) e os que saíram do grupo.
  GroupCardLinks groupCardLinks() {
    final put = <({String groupId, CreditCard card, DateTime? since})>[];
    final remove = <({String groupId, String cardKey})>[];
    String? day(DateTime? d) => d == null ? null : Dates.toIso(d);
    for (final g in managedGroups) {
      if (g.archived) continue;
      // Inclui cartões inativos: o vínculo deve continuar valendo para os
      // outros participantes mesmo que o dono desative o cartão.
      final local = finance.sharedGroupLinkedCards(g.id);
      final server = {
        for (final c in g.cards)
          if (c.ownerId == me && c.cardKey != null) c.cardKey!: c,
      };
      for (final card in local) {
        final since = finance.sharedGroupCardSinceOf(g.id, card.id);
        final s = server[card.id];
        if (s == null ||
            s.name != _cardName(card) ||
            s.color != card.color ||
            day(s.since) != day(since)) {
          put.add((groupId: g.id, card: card, since: since));
        }
      }
      for (final key in server.keys) {
        if (!local.any((c) => c.id == key)) {
          remove.add((groupId: g.id, cardKey: key));
        }
      }
    }
    return GroupCardLinks(put, remove);
  }

  /// Despesas minhas já no grupo, feitas num cartão do grupo, que ainda não
  /// apontam para ele (compartilhadas antes de o vínculo ir para o
  /// servidor). Reenviadas com o cartão, sem mudar mais nada.
  List<Map<String, Object?>> groupCardTags() {
    final out = <Map<String, Object?>>[];
    for (final g in managedGroups) {
      if (g.archived) continue;
      final keys = {
        for (final c in g.cards)
          if (c.ownerId == me && c.cardKey != null) c.cardKey!,
      };
      if (keys.isEmpty) continue;
      for (final e in g.expenses) {
        if (e.ownerId != me ||
            e.isDeleted ||
            e.groupCardId != null ||
            e.sourceKey == null) {
          continue;
        }
        final cardId = sourceTxOf(e)?.cardId ?? sourceRuleOf(e)?.cardId;
        if (cardId == null || !keys.contains(cardId)) continue;
        out.add({
          'groupId': g.id,
          'sourceKey': e.sourceKey,
          'description': e.description,
          'total': e.total,
          'date': Dates.toIso(e.date),
          'dueDate': e.dueDate == null ? null : Dates.toIso(e.dueDate!),
          'source': e.source,
          'recurrenceId': ?e.recurrenceId,
          'cardKey': cardId,
        });
      }
    }
    return out;
  }

  /// Recorrências compartilhadas repetidas (mesma regra do orçamento) a
  /// encerrar.
  List<String> duplicateRecurrences() => OwnerReconcile.duplicateRecurrences(
    state: state,
    rules: finance.data.recurringRules,
  );

  /// Compras do cartão vinculado a cada grupo que eu gerencio e ainda não
  /// estão em grupo nenhum: lançamentos (inclusive parcelas) cuja fatura é
  /// paga a partir do mês do vínculo, e recorrências no cartão (assinaturas).
  /// O que eu tirei do grupo ([AppSettings.sharedAutoSkip]) não volta.
  GroupCardPlan groupCardPlan() {
    final expenses = <GroupCardExpense>[];
    final rules = <GroupCardRule>[];
    final settings = finance.data.settings;
    if (settings.sharedGroupCards.isEmpty &&
        settings.sharedGroupMoreCards.isEmpty) {
      return GroupCardPlan(expenses, rules);
    }
    final engine = finance.engine;
    final today = Dates.dateOnly(engine.today);
    final until = YearMonth.of(today).add(OwnerReconcile.horizonMonths).lastDay;
    final skip = settings.sharedAutoSkip.toSet();
    final shared = {
      for (final e in state.allExpenses)
        if (e.ownerId == me && !e.isDeleted) ?e.sourceKey,
    };
    final taken = <String>{};
    final rulesTaken = <String>{};
    // Despesas de outras pessoas já usadas como par (cada uma vale uma vez).
    final paired = <String>{};
    bool otherHas(ShareGroup g, int total, List<DateTime> dates) {
      for (final e in g.expenses) {
        if (e.isDeleted ||
            e.ownerId == me ||
            e.total != total ||
            paired.contains(e.id)) {
          continue;
        }
        final near = dates.any(
          (d) =>
              Dates.dateOnly(e.date)
                  .difference(Dates.dateOnly(d))
                  .inDays
                  .abs() <=
              _samePurchaseDays,
        );
        if (near) {
          paired.add(e.id);
          return true;
        }
      }
      return false;
    }

    for (final g in managedGroups) {
      if (g.archived) continue;
      ShareCategory? categoryFor(String? budgetCat) =>
          suggestCategory(g, budgetCat) ?? g.activeCategories.firstOrNull;
      // Todos os cartões do grupo (ex.: cartão casa dos dois).
      for (final card in finance.sharedGroupCardList(g.id)) {
        final since =
            finance.sharedGroupCardSinceOf(g.id, card.id) ??
            YearMonth.of(today).firstDay;
        for (final t in finance.data.transactions) {
          if (t.cardId != card.id ||
              t.type != TransactionType.expense ||
              t.status == TransactionStatus.cancelled ||
              t.recurringId != null ||
              SharedBudgetSync.isDerived(t.id) ||
              shared.contains(t.id) ||
              skip.contains(t.id) ||
              !taken.add(t.id)) {
            continue;
          }
          final cash = engine.cashDate(t);
          if (cash.isBefore(since) || cash.isAfter(until)) {
            taken.remove(t.id);
            continue;
          }
          final cat = categoryFor(t.categoryId);
          if (cat == null) continue;
          final src = OwnerReconcile.sourceOf(engine, t, groupId: g.id);
          // A mesma compra já lançada no grupo por outra pessoa (ex.: veio
          // do banco no cartão de um e já estava lançada pelo outro): fica a
          // que já existe, com a divisão e os pagamentos dela. A descrição
          // pode diferir (banco x manual), então casa por valor + data da
          // compra; usa a data da compra (não a da fatura, que pode ser
          // semanas depois) para não casar compras distantes no tempo.
          if (otherHas(g, src.total, [src.date])) continue;
          expenses.add(
            GroupCardExpense(src, cat.id, t.categoryId, cardId: card.id),
          );
        }
        final all = finance.data.recurringRules;
        for (final r in all) {
          if (r.cardId != card.id ||
              r.type != TransactionType.expense ||
              skip.contains('rule:${r.id}') ||
              all.any((x) => x.previousRuleId == r.id) ||
              (r.endDate != null && r.endDate!.isBefore(since)) ||
              recurrenceForRule(r) != null ||
              // Mesma conta já compartilhada no grupo por outra regra.
              g.recurrences.any(
                (x) =>
                    x.ownerId == me &&
                    SharedBudgetSync.sameName(x.description, r.description),
              ) ||
              !rulesTaken.add(r.id)) {
            continue;
          }
          final cat = categoryFor(r.categoryId);
          if (cat == null) continue;
          rules.add(GroupCardRule(g.id, r, cat.id));
        }
      }
    }
    return GroupCardPlan(expenses, rules);
  }

  /// Ao tirar do grupo uma despesa minha que veio do cartão do grupo, ela
  /// não volta sozinha.
  Future<void> _rememberSkip(SharedExpense e, {bool rule = false}) async {
    if (e.ownerId != me) return;
    if (rule) {
      final r = sourceRuleOf(e);
      if (r != null) await finance.addSharedAutoSkip(['rule:${r.id}']);
      return;
    }
    final key = e.sourceKey;
    if (key != null && e.recurrenceId == null) {
      await finance.addSharedAutoSkip([key]);
    }
  }

  /// Lançamentos derivados em aberto (`sh_pr_`, `sh_rr_`, `sh_rf_`) que o usuário
  /// marcou como concluídos no orçamento.
  List<({SharedExpense expense, String userId, int amount, DateTime date})>
  paidInBudget() {
    final out =
        <({SharedExpense expense, String userId, int amount, DateTime date})>[];
    for (final t in finance.data.transactions) {
      if (t.status != TransactionStatus.completed) continue;
      if (t.id.startsWith(FinancialEngine.othersReceivablePrefix)) {
        // Linha da fatura inteira: reparte pelas compras em aberto.
        final r = finance.invoiceReceivables
            .where((r) => r.id == t.id)
            .firstOrNull;
        var left = t.amount.cents;
        for (final (e, open) in r?.items ?? const <(SharedExpense, int)>[]) {
          if (left <= 0) break;
          final v = left < open ? left : open;
          left -= v;
          out.add((
            expense: e,
            userId: r!.userId,
            amount: v,
            date: Dates.today(),
          ));
        }
        continue;
      }
      final String userId;
      final String expenseId;
      if (t.id.startsWith('sh_pr_')) {
        userId = me;
        expenseId = t.id.substring(6);
      } else if (t.id.startsWith('sh_rr_')) {
        final rest = t.id.substring(6);
        final i = rest.indexOf('_');
        if (i < 0) continue;
        expenseId = rest.substring(0, i);
        userId = rest.substring(i + 1);
      } else {
        continue;
      }
      final e = state.expense(expenseId);
      final open = e?.shareOf(userId)?.outstanding ?? 0;
      if (e == null || e.isDeleted || open <= 0) continue;
      final amount = t.amount.cents < open ? t.amount.cents : open;
      out.add((
        expense: e,
        userId: userId,
        amount: amount,
        date: Dates.today(),
      ));
    }
    return out;
  }

  /// Executa uma ação no servidor e recarrega.
  Future<T> _act<T>(Future<T> Function(SharedApi api) fn) async {
    final api = this.api;
    if (api == null) {
      throw StateError('Disponível apenas com a conta na nuvem');
    }
    final r = await _exclusive(() => fn(api));
    // Uma sincronização que começou antes desta ação pode ter lido o estado
    // antigo: espera ela e busca de novo.
    final running = _running;
    if (running != null) await running;
    await refresh();
    return r;
  }

  // Consultas ------------------------------------------------------------------

  List<ShareGroup> get groups =>
      state.groups.where((g) => !g.archived).toList();

  ShareGroup? group(String? id) => state.group(id);

  /// Despesa compartilhada a partir de um lançamento meu (id da transação ou
  /// ocorrência recorrente).
  SharedExpense? expenseForTx(FinTransaction t) {
    if (SharedBudgetSync.isDerived(t.id)) {
      final id = SharedBudgetSync.expenseIdOf(t.id, state);
      return id == null ? null : state.expense(id);
    }
    final keys = {
      t.id,
      if (t.recurringId != null && t.occurrenceDate != null)
        for (final r in state.groups.expand((g) => g.recurrences))
          if (r.ownerId == me &&
              r.sourceRuleId != null &&
              OwnerReconcile.lineage(
                r.sourceRuleId!,
                finance.data.recurringRules,
              ).contains(t.recurringId))
            OwnerReconcile.recurringKey(r.sourceRuleId!, t.occurrenceDate!),
    };
    return state.allExpenses
        .where(
          (e) => !e.isDeleted && e.ownerId == me && keys.contains(e.sourceKey),
        )
        .firstOrNull;
  }

  /// Recorrência compartilhada de uma regra minha (qualquer versão dela,
  /// anterior ou posterior), opcionalmente só no grupo [groupId].
  ShareRecurrence? recurrenceForRule(RecurringRule r, {String? groupId}) {
    final rules = finance.data.recurringRules;
    final family = OwnerReconcile.lineage(r.id, rules);
    for (final g in state.groups) {
      if (groupId != null && g.id != groupId) continue;
      // A mais antiga primeiro (é a que vale quando há repetidas).
      final list = g.recurrences.toList()
        ..sort(
          (a, b) => (a.createdAt ?? DateTime(9999)).compareTo(
            b.createdAt ?? DateTime(9999),
          ),
        );
      for (final x in list) {
        if (x.ownerId != me || x.sourceRuleId == null) continue;
        if (family.contains(x.sourceRuleId) ||
            OwnerReconcile.lineage(x.sourceRuleId!, rules).contains(r.id)) {
          return x;
        }
      }
    }
    return null;
  }

  /// Grupo de uma recorrência compartilhada.
  ShareGroup? groupOfRecurrence(ShareRecurrence r) =>
      state.groups.where((g) => g.recurrence(r.id) != null).firstOrNull;

  /// Compartilha [rule] em [g] sem repetir: se alguma versão dela já está no
  /// grupo, só atualiza categoria e divisão. Chamar dentro de [_act] (estado
  /// recém-lido do servidor).
  Future<void> _ensureRecurrence(
    SharedApi a,
    ShareGroup g,
    RecurringRule rule, {
    required String categoryId,
    Map<String, int>? override,
  }) async {
    state = await a.state();
    final cur = recurrenceForRule(rule, groupId: g.id);
    if (cur != null) {
      await a.updateRecurrence(cur.id, {
        'categoryId': categoryId,
        'override': ?override,
      });
      return;
    }
    await a.createRecurrence({
      'groupId': g.id,
      'categoryId': categoryId,
      'sourceRuleId': rule.id,
      'description': rule.description,
      'override': ?override,
    });
  }

  /// Grupos em que posso lançar despesas.
  List<ShareGroup> get managedGroups =>
      groups.where((g) => g.myRole.canManage).toList();

  /// Categoria do grupo sugerida para uma categoria do meu orçamento:
  /// última escolha, mesmo nome, ou "Outras despesas".
  ShareCategory? suggestCategory(ShareGroup g, String? budgetCategoryId) {
    final cats = g.activeCategories;
    final mapped = g.category(g.categoryMap[budgetCategoryId]);
    if (mapped != null && !mapped.archived) return mapped;
    final name = finance.data.categories
        .where((c) => c.id == budgetCategoryId)
        .firstOrNull
        ?.name;
    if (name != null) {
      final hit = cats
          .where((c) => SharedBudgetSync.sameName(c.name, name))
          .firstOrNull;
      if (hit != null) return hit;
    }
    return cats
            .where((c) => SharedBudgetSync.sameName(c.name, 'Outras despesas'))
            .firstOrNull ??
        cats.firstOrNull;
  }

  // Grupos e participantes -----------------------------------------------------

  Future<String> createGroup(
    String name,
    GroupKind kind, {
    List<String>? categories,
  }) => _act((a) => a.createGroup(name, kind, categories: categories));

  /// Cria o grupo [name] copiando de [from]: as categorias (com os
  /// percentuais, quando [members] também é copiado) e os participantes
  /// (usuários do app são convidados de novo, com o mesmo papel; quem não
  /// tem login entra igual, sem login). Devolve o id do grupo novo e os
  /// nomes de quem não deu para convidar (sem e-mail visível ou erro).
  Future<({String id, List<String> skipped})> replicateGroup(
    ShareGroup from, {
    required String name,
    GroupKind? kind,
    bool members = true,
    bool categories = true,
  }) async {
    final api = this.api;
    if (api == null) throw StateError('Disponível apenas com a conta na nuvem');
    final cats = from.activeCategories;
    final id = await createGroup(
      name,
      kind ?? from.kind,
      categories: categories && cats.isNotEmpty
          ? [for (final c in cats) c.name]
          : null,
    );
    final skipped = <String>[];
    // Id de cada pessoa do grupo de origem no grupo novo.
    final ids = <String, String>{me: me};
    if (members) {
      for (final m in from.members) {
        if (m.userId == me || !(m.isActive || m.isInvited)) continue;
        try {
          if (m.guest) {
            ids[m.userId] = await _exclusive(() => api.addGuest(id, m.name, 0));
          } else if ((m.email ?? '').isNotEmpty) {
            final role = m.role == ShareRole.owner ? ShareRole.manager : m.role;
            await _exclusive(() => api.invite(id, m.email!, role));
            ids[m.userId] = m.userId;
          } else {
            skipped.add(m.name);
          }
        } catch (_) {
          skipped.add(m.name);
        }
      }
      await refresh();
      final g = group(id);
      if (categories && g != null) {
        for (final src in cats) {
          final dst = g.activeCategories
              .where((c) => SharedBudgetSync.sameName(c.name, src.name))
              .firstOrNull;
          if (dst == null) continue;
          // Quem não veio para o grupo novo: a parte fica comigo.
          final p = <String, int>{};
          for (final e in src.percentages.entries) {
            final to = ids[e.key] ?? me;
            p[to] = (p[to] ?? 0) + e.value;
          }
          if (ShareMath.checkPercentages(p, g.splitIds) != null) continue;
          await _exclusive(() => api.updateCategory(dst.id, percentages: p));
        }
      }
    }
    await refresh();
    return (id: id, skipped: skipped);
  }

  Future<void> updateGroup(
    ShareGroup g, {
    String? name,
    GroupKind? kind,
    bool? archived,
  }) => _act(
    (a) => a.updateGroup(g.id, name: name, kind: kind, archived: archived),
  );

  Future<void> invite(ShareGroup g, String email, ShareRole role) =>
      _act((a) => a.invite(g.id, email.trim(), role));

  Future<void> respondInvite(ShareInvite i, bool accept) =>
      _act((a) => a.respondInvite(i.groupId, accept));

  // Conta do casal --------------------------------------------------------------

  /// Convites para a conta do casal de outra pessoa.
  List<JointInvite> get jointInvites => state.accountInvites;

  /// Cria a conta do casal no servidor e convida [partnerEmail] (se houver).
  /// Retorna o nome de quem foi convidado.
  Future<String?> createJointAccount(
    String name,
    int initialBalance, {
    int? color,
    String? partnerEmail,
  }) async {
    final email = partnerEmail?.trim().toLowerCase();
    final r = await _act(
      (a) => a.createJointAccount(
        name.trim(),
        initialBalance,
        color: color,
        partnerEmail: email == null || email.isEmpty ? null : email,
      ),
    );
    return r.partnerName;
  }

  Future<void> inviteJointPartner(String accountId, String email) =>
      _act((a) => a.inviteJointPartner(accountId, email.trim().toLowerCase()));

  Future<void> removeJointMember(String accountId, String userId) =>
      _act((a) => a.removeJointMember(accountId, userId));

  Future<void> respondJointInvite(JointInvite i, bool accept) =>
      _act((a) => a.respondJointInvite(i.accountId, accept));

  SharedApi _apiOrThrow() {
    final api = this.api;
    if (api == null) {
      throw StateError('Disponível apenas com a conta na nuvem');
    }
    return api;
  }

  @override
  Future<String> addJointEntry(String accountId, Map<String, Object?> body) =>
      _exclusive(() => _apiOrThrow().addJointEntry(accountId, body));

  @override
  Future<void> updateJointEntry(String entryId, Map<String, Object?> body) =>
      _exclusive(() => _apiOrThrow().updateJointEntry(entryId, body));

  @override
  Future<void> deleteJointEntry(String entryId) =>
      _exclusive(() => _apiOrThrow().deleteJointEntry(entryId));

  @override
  Future<void> updateJointAccount(
    String accountId, {
    String? name,
    int? initialBalance,
    int? color,
    bool? archived,
  }) => _exclusive(
    () => _apiOrThrow().updateJointAccount(
      accountId,
      name: name,
      initialBalance: initialBalance,
      color: color,
      archived: archived,
    ),
  );

  @override
  Future<void> refreshJoint() async {
    final running = _running;
    if (running != null) await running;
    await refresh();
  }

  Future<void> setRole(ShareGroup g, String userId, ShareRole role) =>
      _act((a) => a.setRole(g.id, userId, role));

  Future<void> removeMember(ShareGroup g, String userId) =>
      _act((a) => a.removeMember(g.id, userId));

  Future<String> addGuest(ShareGroup g, String name, int bp) =>
      _act((a) => a.addGuest(g.id, name.trim(), bp));

  Future<void> linkGuest(
    ShareGroup g,
    String guestId,
    String email,
    ShareRole role,
  ) => _act((a) => a.linkGuest(g.id, guestId, email.trim(), role));

  // Categorias -------------------------------------------------------------------

  Future<void> saveCategory(
    ShareGroup g, {
    ShareCategory? category,
    required String name,
    required Map<String, int> percentages,
  }) {
    final err = ShareMath.checkPercentages(percentages, g.splitIds);
    if (err != null) throw ArgumentError(err);
    return _act(
      (a) => category == null
          ? a.createCategory(g.id, name, percentages)
          : a.updateCategory(category.id, name: name, percentages: percentages),
    );
  }

  Future<void> archiveCategory(ShareCategory c, bool archived) =>
      _act((a) => a.updateCategory(c.id, archived: archived));

  Future<int> recalculate(ShareGroup g, {String? categoryId}) =>
      _act((a) => a.recalculate(g.id, categoryId: categoryId));

  // Despesas -------------------------------------------------------------------

  /// Compartilha um lançamento meu num grupo.
  Future<void> shareTransaction(
    FinTransaction t, {
    required ShareGroup group,
    required ShareCategory category,
    Map<String, int>? override,
    bool updateDefault = false,
    String notes = '',
  }) {
    if (override != null) {
      final err = ShareMath.checkPercentages(override, group.splitIds);
      if (err != null) throw ArgumentError(err);
    }
    if (t.type != TransactionType.expense) {
      throw ArgumentError('Só despesas podem ser compartilhadas');
    }
    final src = OwnerReconcile.sourceOf(finance.engine, t, groupId: group.id);
    return _act(
      (a) => a.upsertExpense({
        ...src.toJson(),
        'categoryId': category.id,
        'override': ?override,
        'updateDefault': updateDefault,
        'notes': notes,
        'budgetCategoryId': ?t.categoryId,
      }),
    );
  }

  /// Compartilha uma regra recorrente: as ocorrências (passadas deste mês em
  /// diante e as próximas) entram no grupo automaticamente.
  Future<void> shareRule(
    RecurringRule r, {
    required ShareGroup group,
    required ShareCategory category,
    Map<String, int>? override,
  }) async {
    if (override != null) {
      final err = ShareMath.checkPercentages(override, group.splitIds);
      if (err != null) throw ArgumentError(err);
    }
    await _act(
      (a) => _ensureRecurrence(
        a,
        group,
        r,
        categoryId: category.id,
        override: override,
      ),
    );
  }

  /// Divisão a repetir nas novas despesas: a manual desta, se houver.
  Map<String, int>? _overrideOf(SharedExpense e, ShareGroup g) => e.overridden
      ? {
          for (final a in e.allocations)
            if (g.splitIds.contains(a.userId)) a.userId: a.bp,
        }
      : null;

  /// Lançamento do meu orçamento que originou [e] (só para quem pagou).
  FinTransaction? sourceTxOf(SharedExpense e) {
    if (e.ownerId != me || e.isDeleted || e.sourceKey == null) return null;
    return finance.data.transactions
        .where((t) => t.id == e.sourceKey)
        .firstOrNull;
  }

  /// Regra recorrente (versão vigente) que gera as ocorrências de [e], quando
  /// [e] vem de uma recorrência compartilhada por mim.
  RecurringRule? sourceRuleOf(SharedExpense e) {
    if (e.ownerId != me || e.isDeleted || e.recurrenceId == null) return null;
    final rid = group(e.groupId)?.recurrence(e.recurrenceId)?.sourceRuleId;
    if (rid == null) return null;
    final rules = finance.data.recurringRules;
    final chain = OwnerReconcile.lineage(rid, rules);
    final versions = rules.where((r) => chain.contains(r.id)).toList()
      ..sort((a, b) => a.startDate.compareTo(b.startDate));
    return versions.lastOrNull;
  }

  /// Conta ou cartão em que eu lancei [e] no meu orçamento (só para quem
  /// pagou): (id da conta, id do cartão), ou null se não achar a origem.
  ({String? accountId, String? cardId})? paidWith(SharedExpense e) {
    final t = sourceTxOf(e);
    if (t != null) return (accountId: t.accountId, cardId: t.cardId);
    final r = sourceRuleOf(e);
    if (r != null) return (accountId: r.accountId, cardId: r.cardId);
    return null;
  }

  /// Dá para vincular um cartão a [e]: sou quem pagou e a origem está no
  /// meu orçamento.
  bool canLinkCard(SharedExpense e) =>
      paidWith(e) != null && finance.activeCards.isNotEmpty;

  /// Passa a despesa compartilhada [e] para o cartão [cardId]: o lançamento
  /// de origem (ou a recorrência/parcelamento inteiro) vai para a fatura do
  /// cartão. Não cria lançamento novo, então nada é contado duas vezes; a
  /// data de pagamento no grupo passa a ser a da fatura.
  Future<void> linkCard(SharedExpense e, String cardId) async {
    final t = sourceTxOf(e);
    final r = t == null ? sourceRuleOf(e) : null;
    if (t == null && r == null) {
      throw StateError('Só quem pagou a despesa pode escolher o cartão');
    }
    await finance.moveExpenseToCard(tx: t, rule: r, cardId: cardId);
    await _reconcile();
  }

  /// Cartão principal do grupo (ex.: "Cartão casa"), se houver.
  CreditCard? groupCard(String? groupId) => finance.sharedGroupCard(groupId);

  /// Todos os cartões do grupo, o principal primeiro.
  List<CreditCard> groupCards(String? groupId) =>
      finance.sharedGroupCardList(groupId);

  /// Deixa só [cardId] como cartão do grupo (nulo = nenhum).
  Future<void> setGroupCard(String groupId, String? cardId) =>
      finance.saveSharedGroupCard(groupId, cardId);

  /// Põe ou tira um cartão do grupo, mantendo os outros.
  Future<void> linkGroupCard(String groupId, String cardId, bool on) =>
      finance.linkSharedGroupCard(groupId, cardId, on);

  /// Cartão a sugerir numa despesa compartilhada nova: o dos meus grupos,
  /// quando todos os que têm cartão usam o mesmo.
  String? get defaultSharingCardId {
    final ids = {for (final g in managedGroups) ?groupCard(g.id)?.id};
    return ids.length == 1 ? ids.first : null;
  }

  /// A origem de [e] já é recorrente/parcelada, mas o resto da série ainda
  /// não está no grupo.
  bool canExtendToSeries(SharedExpense e) {
    final t = sourceTxOf(e);
    if (t == null || e.recurrenceId != null) return false;
    if (t.recurringId != null) {
      final rule = finance.data.recurringRules
          .where((r) => r.id == t.recurringId)
          .firstOrNull;
      return rule != null && recurrenceForRule(rule) == null;
    }
    final gid = t.installmentGroupId;
    if (gid == null) return false;
    final shared = state.allExpenses
        .where((x) => !x.isDeleted && x.ownerId == me && x.groupId == e.groupId)
        .map((x) => x.sourceKey)
        .toSet();
    return finance
        .installmentsOf(gid)
        .any(
          (p) =>
              p.status != TransactionStatus.cancelled && !shared.contains(p.id),
        );
  }

  /// O lançamento de origem de [e] (meu, no orçamento) virou recorrente ou
  /// parcelado: estende o compartilhamento à série, com o mesmo grupo,
  /// categoria e divisão. A despesa original continua (com os pagamentos)
  /// como 1ª ocorrência / 1ª parcela. Retorna o que foi feito, ou null se o
  /// lançamento não é recorrente nem parcelado.
  Future<String?> extendToSeries(SharedExpense e) async {
    final g = group(e.groupId);
    final t = sourceTxOf(e);
    if (g == null || t == null) return null;
    final category =
        g.category(e.categoryId) ?? suggestCategory(g, t.categoryId);
    if (category == null) throw StateError('Escolha a categoria do grupo');
    final override = _overrideOf(e, g);
    if (t.recurringId != null) {
      final rule = finance.data.recurringRules
          .where((r) => r.id == t.recurringId)
          .firstOrNull;
      if (rule == null) return null;
      if (recurrenceForRule(rule, groupId: g.id) != null) return 'recurring';
      await _act(
        (a) => _ensureRecurrence(
          a,
          g,
          rule,
          categoryId: category.id,
          override: override,
        ),
      );
      return 'recurring';
    }
    final gid = t.installmentGroupId;
    if (gid == null) return null;
    final shared = state.allExpenses
        .where((x) => !x.isDeleted && x.ownerId == me && x.groupId == g.id)
        .map((x) => x.sourceKey)
        .toSet();
    await _act((a) async {
      for (final p in finance.installmentsOf(gid)) {
        if (p.id == t.id || shared.contains(p.id)) continue;
        if (p.status == TransactionStatus.cancelled) continue;
        final src = OwnerReconcile.sourceOf(finance.engine, p, groupId: g.id);
        await a.upsertExpense({
          ...src.toJson(),
          'categoryId': category.id,
          'override': ?override,
          'notes': e.notes,
        });
      }
    });
    return 'installments';
  }

  /// Regra do meu orçamento que gera a série de [e] (recorrência
  /// compartilhada ou o lançamento avulso que virou recorrente).
  RecurringRule? seriesRuleOf(SharedExpense e) {
    final r = sourceRuleOf(e);
    if (r != null) return r;
    final t = sourceTxOf(e);
    final rid = t?.recurringId;
    if (rid == null) return null;
    final rules = finance.data.recurringRules;
    final family = OwnerReconcile.lineage(rid, rules);
    final versions = rules.where((x) => family.contains(x.id)).toList()
      ..sort((a, b) => a.startDate.compareTo(b.startDate));
    return versions.lastOrNull;
  }

  /// Data da ocorrência de [e] na série (para "esta e as próximas").
  DateTime occurrenceOf(SharedExpense e) {
    final k = OwnerReconcile.parseRecurringKey(e.sourceKey);
    if (k != null) return Dates.fromIso(k.$2);
    final t = sourceTxOf(e);
    return e.occurrenceDate ?? t?.occurrenceDate ?? t?.date ?? e.date;
  }

  /// Despesas do grupo que são da mesma série recorrente de [e] (todas as
  /// versões da regra, inclusive a avulsa que a originou), por data.
  List<SharedExpense> seriesExpenses(SharedExpense e) {
    final rule = seriesRuleOf(e);
    final g = group(e.groupId);
    if (rule == null || g == null) return [e];
    final rules = finance.data.recurringRules;
    final family = OwnerReconcile.lineage(rule.id, rules);
    final txById = {for (final t in finance.data.transactions) t.id: t};
    final out = <SharedExpense>[];
    for (final x in g.liveExpenses) {
      if (x.ownerId != e.ownerId) continue;
      final k = OwnerReconcile.parseRecurringKey(x.sourceKey);
      final rid = k?.$1 ?? txById[x.sourceKey]?.recurringId;
      if (rid != null && family.contains(rid)) out.add(x);
    }
    if (!out.any((x) => x.id == e.id)) out.add(e);
    return out..sort((a, b) => occurrenceOf(a).compareTo(occurrenceOf(b)));
  }

  /// Faz parte de uma série recorrente minha.
  bool isRecurringSeries(SharedExpense e) =>
      e.ownerId == me && !e.isDeleted && seriesRuleOf(e) != null;

  /// Edita a série recorrente de [e] com o mesmo valor, descrição, divisão e
  /// categoria em todas as ocorrências do [scope]:
  /// * [SeriesScope.one]: só esta (o lançamento desta ocorrência no
  ///   orçamento e a divisão dela no grupo);
  /// * [SeriesScope.next]: esta e as próximas (regra dividida nesta data);
  /// * [SeriesScope.all]: todas, inclusive a 1ª.
  /// A divisão e a categoria também ficam gravadas na recorrência, então as
  /// próximas ocorrências que ainda vão ser criadas já saem iguais.
  Future<void> editSeries(
    SharedExpense e,
    SeriesScope scope, {
    Money? amount,
    String? description,
    Map<String, int>? split,
    String? categoryId,
    PayMethod? pay,
  }) async {
    final g = group(e.groupId);
    if (g == null) throw StateError('Grupo não encontrado');
    final current = paidWith(e);
    if (pay != null &&
        current != null &&
        pay.sameAs(current.accountId, current.cardId)) {
      pay = null;
    }
    if (split != null) {
      final err = ShareMath.checkPercentages(split, g.splitIds);
      if (err != null) throw ArgumentError(err);
    }
    final rule = seriesRuleOf(e);
    final occ = occurrenceOf(e);
    // 1) Orçamento: valor, descrição e conta/cartão. A conta/cartão muda o
    // próprio lançamento (nada é duplicado); no cartão, a ocorrência entra
    // na fatura e o grupo passa a usar a data de pagamento dela.
    if (amount != null || description != null || pay != null) {
      if (scope == SeriesScope.one || rule == null) {
        final t = occurrenceTx(e);
        if (t == null) throw StateError('Lançamento não encontrado');
        final edited = t.copyWith(
          amount: amount,
          description: description?.trim(),
        );
        await finance.saveTransaction(
          pay == null ? edited : finance.withPayMethod(edited, pay),
        );
      } else {
        await finance.updateRuleSeries(
          rule,
          from: scope == SeriesScope.next ? occ : null,
          amount: amount,
          description: description,
          pay: pay,
        );
      }
    }
    // 2) Grupo: divisão e categoria (já os valores novos vêm do orçamento).
    if (split == null && categoryId == null) {
      if (pay != null) await _reconcile();
      await refresh();
      return;
    }
    final targets = scope == SeriesScope.one
        ? [e]
        : seriesExpenses(e)
              .where(
                (x) =>
                    (scope == SeriesScope.all ||
                        !occurrenceOf(x).isBefore(occ)) &&
                    // "Só as futuras": ocorrência já paga (ou cancelada) no
                    // orçamento mantém valor E divisão numa edição em lote,
                    // igual ao que o valor já faz (o % não pode reescrever um
                    // mês já acertado).
                    !_seriesEditFreezes(x),
              )
              .toList();
    final recurrence = rule == null || scope == SeriesScope.one
        ? null
        : recurrenceForRule(rule, groupId: g.id);
    await _act((a) async {
      if (recurrence != null) {
        await a.updateRecurrence(recurrence.id, {
          'categoryId': ?categoryId,
          'override': ?split,
        });
      }
      for (final x in targets) {
        await a.updateExpense(x.id, {
          'categoryId': ?categoryId,
          'override': ?split,
        });
      }
    });
  }

  /// Numa edição de série em lote ("todas"/"próximas"), a ocorrência já paga
  /// (ou cancelada) no orçamento fica congelada: mantém valor e divisão. Usa
  /// o mesmo sinal que [FinanceController.updateRuleSeries] usa para o valor,
  /// então os dois caminhos sempre tratam o mesmo mês igual.
  bool _seriesEditFreezes(SharedExpense e) {
    final t = occurrenceTx(e);
    return t != null &&
        (t.status == TransactionStatus.completed ||
            t.status == TransactionStatus.cancelled);
  }

  /// Lançamento do orçamento desta ocorrência (registrado ou previsto).
  FinTransaction? occurrenceTx(SharedExpense e) {
    final t = sourceTxOf(e);
    if (t != null) return t;
    final rule = seriesRuleOf(e);
    if (rule == null) return null;
    final family = OwnerReconcile.lineage(rule.id, finance.data.recurringRules);
    final occ = Dates.dateOnly(occurrenceOf(e));
    final until = YearMonth.of(occ).lastDay;
    return finance.engine
        .transactionsUntil(until)
        .where(
          (t) =>
              t.recurringId != null &&
              family.contains(t.recurringId) &&
              Dates.dateOnly(t.occurrenceDate ?? t.date) == occ,
        )
        .firstOrNull;
  }

  Future<void> setRecurrencePaused(ShareRecurrence r, bool paused) =>
      _act((a) => a.updateRecurrence(r.id, {'paused': paused}));

  Future<void> updateRecurrence(
    ShareRecurrence r, {
    String? categoryId,
    Map<String, int>? override,
    bool clearOverride = false,
  }) => _act(
    (a) => a.updateRecurrence(r.id, {
      'categoryId': ?categoryId,
      if (override != null || clearOverride) 'override': override,
    }),
  );

  Future<void> cancelRecurrence(ShareRecurrence r) =>
      _act((a) => a.cancelRecurrence(r.id, Dates.today()));

  Future<void> updateExpense(
    SharedExpense e, {
    String? categoryId,
    String? notes,
    Map<String, int>? override,
    bool resetOverride = false,
    bool updateDefault = false,
  }) => _act(
    (a) => a.updateExpense(e.id, {
      'categoryId': ?categoryId,
      'notes': ?notes,
      if (resetOverride) 'override': null else 'override': ?override,
      if (updateDefault) 'updateDefault': true,
    }),
  );

  /// Mesma divisão em várias despesas de uma vez (ex.: todas as compras do
  /// cartão do grupo no mês), com uma única atualização no fim.
  Future<void> setSplitMany(
    Iterable<SharedExpense> list,
    Map<String, int> split,
  ) => _act((a) async {
    for (final e in list) {
      if (e.isDeleted) continue;
      await a.updateExpense(e.id, {'override': split});
    }
  });

  Future<void> deleteExpense(SharedExpense e) async {
    await _rememberSkip(e);
    await _act((a) => a.deleteExpense(e.id));
  }

  /// Exclui várias despesas do grupo de uma vez (ex.: a linha inteira do
  /// Mês a mês). Recorrências delas que eu compartilhei são encerradas, para
  /// as próximas ocorrências não voltarem. Retorna quantas foram excluídas.
  Future<int> deleteMany(Iterable<SharedExpense> list) async {
    final todo = list.where((e) {
      if (e.isDeleted) return false;
      final g = group(e.groupId);
      return e.ownerId == me || (g?.myRole.canManage ?? false);
    }).toList();
    if (todo.isEmpty) return 0;
    final recs = <String, ShareRecurrence>{};
    for (final e in todo) {
      final r = group(e.groupId)?.recurrence(e.recurrenceId);
      if (r != null && r.ownerId == me) recs[r.id] = r;
      await _rememberSkip(e, rule: r != null);
    }
    await _act((a) async {
      for (final r in recs.values) {
        await a.cancelRecurrence(r.id, Dates.today());
      }
      for (final e in todo) {
        try {
          await a.deleteExpense(e.id);
        } catch (_) {
          // Já saiu ao encerrar a recorrência.
        }
      }
    });
    return todo.length;
  }

  /// "Esta e as próximas": exclui esta ocorrência e encerra o
  /// compartilhamento da recorrência a partir dela.
  Future<void> deleteExpenseAndNext(SharedExpense e, ShareRecurrence r) async {
    await _rememberSkip(e, rule: true);
    await _act((a) async {
      await a.deleteExpense(e.id);
      await a.cancelRecurrence(r.id, Dates.today(), from: e.date);
    });
  }

  // Pagamentos e acertos -------------------------------------------------------

  Future<void> addPayment(
    SharedExpense e, {
    required String userId,
    required int amount,
    required DateTime date,
    String note = '',
  }) => _act(
    (a) => a.addPayment(
      e.id,
      userId: userId,
      amount: amount,
      date: date,
      note: note,
    ),
  );

  /// O que cada participante ainda me deve nas compras [txs] (ex.: as de
  /// uma fatura do cartão do grupo): pessoa → despesas com o valor em
  /// aberto. Só despesas lançadas por mim.
  Map<String, List<(SharedExpense, int)>> receivablesOf(
    Iterable<FinTransaction> txs,
  ) {
    final out = <String, List<(SharedExpense, int)>>{};
    if (!available || !loaded) return out;
    final seen = <String>{};
    for (final t in txs) {
      final e = expenseForTx(t);
      if (e == null || e.isDeleted || e.ownerId != me || !seen.add(e.id)) {
        continue;
      }
      for (final s in e.shares) {
        if (s.isPayer || s.userId == me || s.outstanding <= 0) continue;
        (out[s.userId] ??= []).add((e, s.outstanding));
      }
    }
    return out;
  }

  /// Dá baixa no que [userId]s me pagaram: um pagamento por despesa.
  Future<void> receiveMany(
    List<(SharedExpense, String, int)> items, {
    required DateTime date,
    String note = '',
  }) => _act((a) async {
    for (final (e, userId, amount) in items) {
      await a.addPayment(
        e.id,
        userId: userId,
        amount: amount,
        date: date,
        note: note,
      );
    }
  });

  Future<void> deletePayment(SharePayment p) =>
      _act((a) => a.deletePayment(p.id));

  /// Desfaz vários pagamentos de uma vez (volta a ficar em aberto).
  Future<void> deletePayments(List<SharePayment> list) => _act((a) async {
    for (final p in list) {
      await a.deletePayment(p.id);
    }
  });

  Future<void> settle(
    ShareGroup g, {
    required String fromUserId,
    required String toUserId,
    required int amount,
    required DateTime date,
    String note = '',
  }) => _act(
    (a) => a.settle(
      g.id,
      fromUserId: fromUserId,
      toUserId: toUserId,
      amount: amount,
      date: date,
      note: note,
    ),
  );

  Future<void> deleteSettlement(ShareSettlement s) =>
      _act((a) => a.deleteSettlement(s.id));

  Future<List<ShareAuditEntry>> history(ShareGroup g) {
    final api = this.api;
    if (api == null) return Future.value(const []);
    return api.history(g.id);
  }
}

/// Alcance de uma edição numa série recorrente.
enum SeriesScope {
  one('Só esta'),
  next('Esta e as próximas'),
  all('Todas');

  final String label;
  const SeriesScope(this.label);
}

/// Compra do cartão do grupo a compartilhar.
class GroupCardExpense {
  final ShareSource source;
  final String categoryId;
  final String? budgetCategoryId;

  /// Cartão do grupo em que a compra foi feita (id no meu orçamento).
  final String? cardId;
  const GroupCardExpense(
    this.source,
    this.categoryId,
    this.budgetCategoryId, {
    this.cardId,
  });
}

/// Vínculos de cartões com grupos a acertar no servidor.
class GroupCardLinks {
  final List<({String groupId, CreditCard card, DateTime? since})> put;
  final List<({String groupId, String cardKey})> remove;
  const GroupCardLinks(this.put, this.remove);
  bool get isEmpty => put.isEmpty && remove.isEmpty;
}

/// Recorrência no cartão do grupo a compartilhar.
class GroupCardRule {
  final String groupId;
  final RecurringRule rule;
  final String categoryId;
  const GroupCardRule(this.groupId, this.rule, this.categoryId);
}

class GroupCardPlan {
  final List<GroupCardExpense> expenses;
  final List<GroupCardRule> rules;
  const GroupCardPlan(this.expenses, this.rules);
  bool get isEmpty => expenses.isEmpty && rules.isEmpty;
}
