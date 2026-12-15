import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/cloud/account_api.dart';
import '../../../domain/models/entities.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../app_shell.dart' show ShellMenuButton;
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../account/account_members_screen.dart';
import '../accounts/accounts_screen.dart' show JointPartnerSection, accountIcon;
import '../cards/card_shared_groups.dart' show sharedControllerOf;
import '../cards/cards_screen.dart' show CardFormScreen;
import '../shared/group_screen.dart' show GroupScreen;

/// Um membro do orçamento tem acesso ao item quando vê todo o orçamento
/// (escopo nulo) ou quando o item está no escopo liberado para ele.
bool _memberSees(AccountMember m, String id, {required bool card}) {
  final s = m.scope;
  if (s == null) return true;
  return card ? s.cards.contains(id) : s.accounts.contains(id);
}

/// Aba "Compartilhados" de Contas e cartões: quem tem acesso a cada conta e
/// cartão — pessoas do orçamento (todo o orçamento ou só este item), a conta
/// do casal e os grupos de despesa dos cartões.
class SharedAccessPane extends StatefulWidget {
  /// Para testes; padrão: a API da conta na nuvem do usuário logado.
  final AccountApi? api;
  const SharedAccessPane({super.key, this.api});

  @override
  State<SharedAccessPane> createState() => _SharedAccessPaneState();
}

class _SharedAccessPaneState extends State<SharedAccessPane> {
  late final AccountApi? _api = widget.api ?? accountApiOf(context);
  Future<AccountState>? _state;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final api = _api;
    if (api == null || !mounted) return;
    final next = api.state();
    setState(() {
      _state = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final sc = sharedControllerOf(context, listen: true);
    final cloud = _api != null || (sc?.available ?? false);
    if (!cloud) {
      return const EmptyState(
        icon: Icons.cloud_off_outlined,
        title: 'Disponível com a conta na nuvem',
        message:
            'Entre com a sua conta (e-mail e senha) para compartilhar contas '
            'e cartões e ver quem tem acesso a cada um.',
      );
    }
    if (_api == null) {
      return _list(context, fc, sc, null);
    }
    return FutureBuilder<AccountState>(
      future: _state,
      builder: (context, snap) {
        if (snap.hasError) {
          return ErrorState(message: '${snap.error}', onRetry: _reload);
        }
        final s = snap.data;
        if (s == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return _list(context, fc, sc, s);
      },
    );
  }

  Widget _list(
    BuildContext context,
    FinanceController fc,
    SharedController? sc,
    AccountState? s,
  ) {
    final guests = [
      for (final m in s?.members ?? const <AccountMember>[])
        if (!m.isOwner) m,
    ];
    final accounts = fc.data.accounts.where((a) => a.active).toList();
    final cards = fc.data.cards.where((c) => c.active).toList();
    return ListView(
      key: const ValueKey('shared-access-list'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        if (_api != null)
          Card(
            child: ListTile(
              key: const ValueKey('shared-manage-people'),
              leading: const Icon(Icons.group_outlined),
              title: const Text('Pessoas no orçamento'),
              subtitle: Text(
                guests.isEmpty
                    ? 'Só você tem acesso. Convide quem divide as finanças e '
                          'escolha o que cada um vê.'
                    : '${guests.length} ${guests.length == 1 ? 'pessoa' : 'pessoas'} '
                          'com acesso. Toque para convidar ou ajustar.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await push(context, const AccountMembersScreen());
                _reload();
              },
            ),
          ),
        const SizedBox(height: 8),
        _SectionLabel('Contas', count: accounts.length),
        if (accounts.isEmpty)
          const _EmptyLine('Nenhuma conta ativa.')
        else
          Card(
            child: Column(
              children: [
                for (final a in accounts)
                  _accountTile(context, fc, a, guests),
              ],
            ),
          ),
        const SizedBox(height: 16),
        _SectionLabel('Cartões', count: cards.length),
        if (cards.isEmpty)
          const _EmptyLine('Nenhum cartão ativo.')
        else
          Card(
            child: Column(
              children: [
                for (final c in cards)
                  _cardTile(context, fc, sc, c, guests),
              ],
            ),
          ),
      ],
    );
  }

  Widget _accountTile(
    BuildContext context,
    FinanceController fc,
    Account a,
    List<AccountMember> guests,
  ) {
    final withAccess = [
      for (final m in guests)
        if (_memberSees(m, a.id, card: false)) m.label,
    ];
    final parts = [
      if (a.joint) 'Conta do casal',
      for (final n in withAccess) n,
    ];
    return ListTile(
      key: ValueKey('shared-account-${a.id}'),
      leading: CircleAvatar(
        backgroundColor: Color(a.color).withValues(alpha: 0.12),
        child: Icon(accountIcon(a.type), color: Color(a.color)),
      ),
      title: Text(a.name),
      subtitle: Text(parts.isEmpty ? 'Só você' : parts.join(' · ')),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await push(context, ItemAccessScreen(account: a));
        _reload();
      },
    );
  }

  Widget _cardTile(
    BuildContext context,
    FinanceController fc,
    SharedController? sc,
    CreditCard c,
    List<AccountMember> guests,
  ) {
    final groups = [
      for (final id in fc.sharedGroupsOfCard(c.id))
        if (sc?.group(id) case final g? when !g.archived) g.name,
    ];
    final withAccess = [
      for (final m in guests)
        if (_memberSees(m, c.id, card: true)) m.label,
    ];
    final parts = [
      for (final g in groups) 'Grupo $g',
      for (final n in withAccess) n,
    ];
    return ListTile(
      key: ValueKey('shared-card-${c.id}'),
      leading: CircleAvatar(
        backgroundColor: Color(c.color).withValues(alpha: 0.12),
        child: Icon(Icons.credit_card, color: Color(c.color)),
      ),
      title: Text(c.name),
      subtitle: Text(parts.isEmpty ? 'Só você' : parts.join(' · ')),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await push(context, ItemAccessScreen(card: c));
        _reload();
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  final int count;
  const _SectionLabel(this.text, {required this.count});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
    child: Text(
      count > 0 ? '$text ($count)' : text,
      style: context.text.titleSmall,
    ),
  );
}

class _EmptyLine extends StatelessWidget {
  final String text;
  const _EmptyLine(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Text(
      text,
      style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
    ),
  );
}

/// Gestão do acesso de uma conta ou cartão: a conta do casal (parceiro), os
/// grupos de despesa (cartão) e as pessoas do orçamento com acesso ao item.
class ItemAccessScreen extends StatefulWidget {
  final Account? account;
  final CreditCard? card;

  /// Para testes; padrão: a API da conta na nuvem.
  final AccountApi? api;
  const ItemAccessScreen({super.key, this.account, this.card, this.api})
    : assert(account != null || card != null);

  bool get isCard => card != null;
  String get itemId => account?.id ?? card!.id;
  String get itemName => account?.name ?? card!.name;

  @override
  State<ItemAccessScreen> createState() => _ItemAccessScreenState();
}

class _ItemAccessScreenState extends State<ItemAccessScreen> {
  late final AccountApi? _api = widget.api ?? accountApiOf(context);
  Future<AccountState>? _state;
  final _email = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _reload() {
    final api = _api;
    if (api == null) return;
    final next = api.state();
    setState(() {
      _state = next;
    });
  }

  Future<bool> _run(
    Future<AccountState> Function() op, {
    String? success,
  }) async {
    setState(() => _busy = true);
    try {
      final s = await op();
      if (!mounted) return true;
      final next = Future.value(s);
      setState(() {
        _state = next;
      });
      if (success != null) showMessage(context, success);
      return true;
    } catch (e) {
      if (mounted) showMessage(context, '$e', error: true);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  AccessScope _withItem(AccessScope s, bool on) {
    final accounts = {...s.accounts};
    final cards = {...s.cards};
    if (widget.isCard) {
      on ? cards.add(widget.itemId) : cards.remove(widget.itemId);
    } else {
      on ? accounts.add(widget.itemId) : accounts.remove(widget.itemId);
    }
    return AccessScope(
      cards: cards.toList(),
      accounts: accounts.toList(),
      categories: s.categories,
      holders: s.holders,
      sharedAll: s.sharedAll,
      sharedGroups: s.sharedGroups,
      sharedExpenses: s.sharedExpenses,
    );
  }

  Future<void> _toggle(AccountMember m, bool on) async {
    final scope = m.scope;
    if (scope == null) return; // acesso total: não dá para tirar um item só
    final next = _withItem(scope, on);
    if (!on && next.isEmpty) {
      showMessage(
        context,
        'Isso tiraria todo o acesso de ${m.label}. Remova a pessoa em '
        'Pessoas no orçamento.',
        error: true,
      );
      return;
    }
    await _run(
      () => _api!.setScope(m.id!, next),
      success: 'Acesso de ${m.label} atualizado',
    );
  }

  Future<void> _invite() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      showMessage(context, 'Informe um e-mail válido', error: true);
      return;
    }
    final scope = widget.isCard
        ? AccessScope(cards: [widget.itemId])
        : AccessScope(accounts: [widget.itemId]);
    final ok = await _run(
      () => _api!.invite(email, scope: scope),
      success: 'Convite enviado para $email',
    );
    if (ok && mounted) _email.clear();
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final sc = sharedControllerOf(context, listen: true);
    final ja = widget.account == null
        ? null
        : fc.jointAccountOf(widget.account!.id);
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: Text('Acesso · ${widget.itemName}'),
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) const LinearProgressIndicator(),
            SectionCard(
              child: Row(
                children: [
                  Icon(
                    widget.isCard
                        ? Icons.credit_card
                        : accountIcon(widget.account!.type),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.itemName, style: context.text.titleMedium),
                        Text(
                          widget.isCard
                              ? 'Cartão de crédito'
                              : (widget.account!.joint
                                    ? 'Conta do casal'
                                    : 'Conta'),
                          style: context.text.bodySmall?.copyWith(
                            color: context.fin.subtle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Conta do casal: parceiro(a) que divide o saldo.
            if (ja != null && sc != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SectionCard(
                  child: JointPartnerSection(
                    fc: fc,
                    sc: sc,
                    accountId: widget.account!.id,
                  ),
                ),
              ),
            // Cartão em grupos de despesa compartilhada.
            if (widget.isCard) _cardGroups(context, fc, sc),
            // Pessoas do orçamento com acesso a este item.
            const SizedBox(height: 12),
            _people(context),
          ],
        ),
      ),
    );
  }

  Widget _cardGroups(
    BuildContext context,
    FinanceController fc,
    SharedController? sc,
  ) {
    final groups = [
      for (final id in fc.sharedGroupsOfCard(widget.card!.id))
        if (sc?.group(id) case final g? when !g.archived) g,
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Grupos de despesa', style: context.text.titleSmall),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: Text(
                'As compras deste cartão entram nestes grupos, com a divisão '
                'de cada um.',
                style: context.text.bodySmall?.copyWith(
                  color: context.fin.subtle,
                ),
              ),
            ),
            if (groups.isEmpty)
              Text(
                'Este cartão não está em nenhum grupo.',
                style: context.text.bodySmall,
              )
            else
              for (final g in groups)
                ListTile(
                  key: ValueKey('item-group-${g.id}'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.groups_outlined),
                  title: Text(g.name),
                  subtitle: Text(
                    g.activeMembers.map((m) => m.name).join(', '),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => push(context, GroupScreen(groupId: g.id)),
                ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('item-manage-card-groups'),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Vincular a grupos (no cartão)'),
                onPressed: () =>
                    push(context, CardFormScreen(card: widget.card)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _people(BuildContext context) {
    if (_api == null) {
      return SectionCard(
        child: Text(
          'Entre com a sua conta na nuvem para liberar esta '
          '${widget.isCard ? 'carteira' : 'conta'} para outras pessoas.',
          style: context.text.bodySmall,
        ),
      );
    }
    return FutureBuilder<AccountState>(
      future: _state,
      builder: (context, snap) {
        if (snap.hasError) {
          return ErrorState(message: '${snap.error}', onRetry: _reload);
        }
        final s = snap.data;
        if (s == null) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final guests = [
          for (final m in s.members)
            if (!m.isOwner) m,
        ];
        return SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Pessoas com acesso', style: context.text.titleSmall),
              if (!s.isOwner)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Só o dono do orçamento (${s.ownerName}) muda quem acessa.',
                    style: context.text.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                  ),
                ),
              if (guests.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Ninguém além de você tem acesso.',
                    style: context.text.bodySmall,
                  ),
                ),
              for (final m in guests) _memberRow(context, m, s.isOwner),
              if (s.isOwner) ...[
                const Divider(height: 24),
                Text('Dar acesso a esta pessoa', style: context.text.titleSmall),
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: Text(
                    'Convida pelo e-mail com acesso só a '
                    '${widget.isCard ? 'este cartão' : 'esta conta'}. Depois '
                    'dá para ampliar em Pessoas no orçamento.',
                    style: context.text.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                  ),
                ),
                TextField(
                  key: const ValueKey('item-invite-email'),
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'E-mail da pessoa',
                    prefixIcon: Icon(Icons.alternate_email),
                  ),
                  onSubmitted: (_) => _invite(),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    key: const ValueKey('item-invite'),
                    icon: const Icon(Icons.person_add_alt_1),
                    label: const Text('Convidar'),
                    onPressed: _invite,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _memberRow(BuildContext context, AccountMember m, bool canEdit) {
    final total = m.scope == null;
    final sees = _memberSees(m, widget.itemId, card: widget.isCard);
    final initial = m.label.isEmpty ? '?' : m.label[0].toUpperCase();
    final subtitle = total
        ? 'Acesso a todo o orçamento'
        : (sees ? 'Tem acesso a este item' : 'Sem acesso a este item');
    if (total || !canEdit) {
      return ListTile(
        key: ValueKey('item-member-${m.email}'),
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(child: Text(initial)),
        title: Text(m.label),
        subtitle: Text(
          '$subtitle${m.isInvited ? ' · convite pendente' : ''}',
        ),
        trailing: total
            ? const Icon(Icons.verified_user_outlined)
            : Icon(
                sees ? Icons.check_circle : Icons.remove_circle_outline,
                color: sees ? context.fin.positive : context.fin.subtle,
              ),
      );
    }
    return SwitchListTile(
      key: ValueKey('item-member-${m.email}'),
      contentPadding: EdgeInsets.zero,
      secondary: CircleAvatar(child: Text(initial)),
      title: Text(m.label),
      subtitle: Text('$subtitle${m.isInvited ? ' · convite pendente' : ''}'),
      value: sees,
      onChanged: (v) => _toggle(m, v),
    );
  }
}
