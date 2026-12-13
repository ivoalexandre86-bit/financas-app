import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/cloud_config.dart';
import '../../../core/phone.dart';
import '../../../data/auth_service.dart';
import '../../../state/auth_controller.dart';
import '../../../state/finance_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/remembered_filters.dart';
import '../../widgets/sort_grid.dart';
import '../../widgets/tx_grid.dart';
import '../../widgets/view_mode.dart';
import 'invites_screen.dart';
import '../admin/user_support_screen.dart';
import '../../app_shell.dart';

/// Lista de usuários do dispositivo (somente administradores). Cada usuário
/// entra com o próprio e-mail e senha e tem um orçamento separado.
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});
  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> with RememberedFilters {
  late Future<List<AppUser>> _users;
  ViewMode view = ViewMode.cards;

  @override
  String get filterKey => 'users';

  @override
  Map<String, Object?> filtersToJson() => {'view': view.name};

  @override
  void restoreFilters(Map<String, Object?> saved, FinanceController fc) =>
      view = FilterJson.enumOrNull(ViewMode.values, saved['view']) ?? view;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final users = context.read<AuthController>().listUsers();
    setState(() {
      _users = users;
    });
  }

  Future<void> _open([AppUser? user]) async {
    final changed = await push<bool>(context, UserFormScreen(user: user));
    if (changed == true && mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AuthController>().user;
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Usuários'),
        actions: [
          if (CloudConfig.enabled && !(me?.isDemo ?? true))
            IconButton(
              key: const ValueKey('open-invites'),
              tooltip: 'Convidar pelo WhatsApp',
              icon: const Icon(Icons.forward_to_inbox_outlined),
              onPressed: () => push(context, const InvitesScreen()),
            ),
          ViewModeToggle(
            keyPrefix: 'users',
            mode: view,
            onChanged: (v) => setFilters(() => view = v),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        isExtended: !isPhone(context),
        key: const ValueKey('new-user'),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Novo usuário'),
        onPressed: () => _open(),
      ),
      body: FutureBuilder<List<AppUser>>(
        future: _users,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorState(message: '${snap.error}', onRetry: _reload);
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final users = snap.data!;
          return ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Cada usuário entra com o próprio e-mail e senha e vê apenas o próprio orçamento. '
                  'Os usuários ficam salvos neste navegador/dispositivo.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.fin.subtle,
                  ),
                ),
              ),
              if (CloudConfig.enabled && !(me?.isDemo ?? true))
                Card(
                  margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: ListTile(
                    key: const ValueKey('invites-tile'),
                    leading: const Icon(Icons.forward_to_inbox_outlined),
                    title: const Text('Convidar pelo WhatsApp'),
                    subtitle: const Text(
                      'O bot manda o convite com o link para a pessoa fazer o cadastro.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => push(context, const InvitesScreen()),
                  ),
                ),
              if (view == ViewMode.grid)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: _grid(context, users, me),
                )
              else
                for (final u in users)
                  ListTile(
                    key: ValueKey('user-${u.email}'),
                    leading: CircleAvatar(
                      child: Text(
                        u.name.isNotEmpty ? u.name[0].toUpperCase() : '?',
                      ),
                    ),
                    title: Text(u.id == me?.id ? '${u.name} (você)' : u.name),
                    subtitle: Text(
                      u.hasPhone ? '${u.email} · ${u.phoneLabel}' : u.email,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (u.isAdmin)
                          Pill('Administrador', color: context.colors.primary),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                    onTap: () => _open(u),
                  ),
            ],
          );
        },
      ),
    );
  }

  Widget _grid(BuildContext context, List<AppUser> users, AppUser? me) {
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    String name(AppUser u) => u.id == me?.id ? '${u.name} (você)' : u.name;
    String role(AppUser u) => u.isAdmin ? 'Administrador' : 'Usuário';
    Widget avatar(AppUser u, double r) => CircleAvatar(
      radius: r,
      child: Text(
        u.name.isNotEmpty ? u.name[0].toUpperCase() : '?',
        style: TextStyle(fontSize: r),
      ),
    );
    int admins(List<AppUser> l) => l.where((u) => u.isAdmin).length;
    String adminsLabel(List<AppUser> l) {
      final n = admins(l);
      return '$n ${n == 1 ? 'administrador' : 'administradores'}';
    }

    return SortGrid<AppUser>(
      keyPrefix: 'users',
      noun: ('usuário', 'usuários'),
      rows: users,
      rowId: (u) => u.email,
      accent: (context, u) =>
          u.isAdmin ? context.colors.primary : context.fin.subtle,
      onOpen: _open,
      initialSort: 'name',
      tieBreak: (a, b) => text(a.email, b.email),
      columns: [
        SortCol(
          id: 'name',
          label: 'Nome',
          width: 220,
          minWidth: 140,
          flexible: true,
          fill: true,
          text: (a) => a.name,
          compare: (a, b) => text(a.name, b.name),
          cell: (context, u) => GridCell(
            child: Row(
              children: [
                avatar(u, 12),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    name(u),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SortCol(
          id: 'email',
          label: 'E-mail',
          width: 260,
          minWidth: 150,
          flexible: true,
          text: (a) => a.email,
          compare: (a, b) => text(a.email, b.email),
          cell: (context, u) => GridCell(
            child: Text(
              u.email,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtle,
            ),
          ),
        ),
        SortCol(
          id: 'phone',
          label: 'Telefone',
          width: 210,
          minWidth: 150,
          text: (a) => a.phoneLabel,
          compare: (a, b) => a.phone.compareTo(b.phone),
          cell: (context, u) => GridCell(
            child: u.hasPhone
                ? Row(
                    children: [
                      Flexible(
                        child: Text(
                          u.phoneLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: subtle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      PhoneStatusIcon(u),
                    ],
                  )
                : Text('—', style: subtle),
          ),
          footer: (context, l) {
            final missing = l.where((u) => !u.hasPhone).length;
            return Text(
              missing == 0 ? 'Todos com telefone' : '$missing sem telefone',
              style: context.text.bodySmall,
            );
          },
        ),
        SortCol(
          id: 'role',
          label: 'Perfil',
          width: 150,
          compare: (a, b) => (a.isAdmin ? 0 : 1).compareTo(b.isAdmin ? 0 : 1),
          cell: (context, u) => GridCell(
            child: NeonStatus(
              label: role(u),
              color: u.isAdmin ? context.colors.primary : context.fin.subtle,
            ),
          ),
          footer: (context, l) =>
              Text(adminsLabel(l), style: context.text.bodySmall),
        ),
      ],
      compactRow: (context, u) => Row(
        children: [
          avatar(u, 14),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name(u),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [u.email, if (u.hasPhone) u.phoneLabel, role(u)].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: subtle,
                ),
              ],
            ),
          ),
        ],
      ),
      footerLabel: (context, l) => Text(
        'Total · ${l.length} ${l.length == 1 ? 'usuário' : 'usuários'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gridFooterLabelStyle(context),
      ),
      compactFooter: (context, l) =>
          Text(adminsLabel(l), style: context.text.bodySmall),
    );
  }
}

/// Cria (sem [user]) ou edita um usuário. Retorna `true` se algo mudou.
class UserFormScreen extends StatefulWidget {
  final AppUser? user;
  const UserFormScreen({super.key, this.user});
  @override
  State<UserFormScreen> createState() => _UserFormScreenState();
}

class _UserFormScreenState extends State<UserFormScreen> {
  final _form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.user?.name);
  late final email = TextEditingController(text: widget.user?.email);
  late final phone = TextEditingController(
    text: BrPhone.editText(widget.user?.phone ?? ''),
  );
  final password = TextEditingController();
  final confirm = TextEditingController();
  late bool isAdmin = widget.user?.isAdmin ?? false;
  bool busy = false;

  bool get _editing => widget.user != null;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final auth = context.read<AuthController>();
    setState(() => busy = true);
    final ok = await runAction(
      context,
      () => _editing
          ? auth.updateUser(
              widget.user!.id,
              name: name.text,
              email: email.text,
              isAdmin: isAdmin,
              phone: phone.text,
            )
          : auth.createUser(
              name.text,
              email.text,
              password.text,
              isAdmin: isAdmin,
              phone: phone.text,
            ),
      success: _editing ? 'Usuário atualizado' : 'Usuário criado',
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (ok) Navigator.pop(context, true);
  }

  Future<void> _resetPassword() async {
    final r = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _NewPasswordDialog(title: 'Redefinir senha'),
    );
    if (r == null || !mounted) return;
    await runAction(
      context,
      () => context.read<AuthController>().resetPassword(widget.user!.id, r.$2),
      success: 'Senha redefinida',
    );
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(
      context,
      title: 'Excluir usuário?',
      message:
          'O usuário ${widget.user!.name} e todo o orçamento dele (contas, transações, cartões, painéis) serão apagados ${CloudConfig.enabled ? 'da nuvem' : 'deste dispositivo'}. Esta ação não pode ser desfeita.',
      confirm: 'Excluir definitivamente',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final done = await runAction(
      context,
      () => context.read<AuthController>().deleteUser(widget.user!.id),
      success: 'Usuário excluído',
    );
    if (done && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final isMe = widget.user?.id == context.watch<AuthController>().user?.id;
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: Text(_editing ? 'Editar usuário' : 'Novo usuário'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            TextFormField(
              key: const ValueKey('user-name'),
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nome'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Informe o nome' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('user-email'),
              controller: email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'E-mail (login)'),
              validator: (v) => LocalAuthService.validateEmail(v ?? ''),
            ),
            const SizedBox(height: 12),
            PhoneField(
              key: const ValueKey('user-phone'),
              controller: phone,
              // Obrigatório para quem é cadastrado agora e para quem já
              // tinha; quem é antigo e nunca informou pode seguir sem.
              required: !_editing || widget.user!.hasPhone,
              onChanged: (_) => setState(() {}),
            ),
            if (_editing && widget.user!.hasPhone)
              PhoneStatusNote(
                status: widget.user!.phone == BrPhone.normalize(phone.text)
                    ? widget.user!.phoneStatus
                    : PhoneStatus.pending,
              ),
            if (!_editing) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('user-password'),
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Senha inicial',
                  helperText: 'Mínimo de 8 caracteres, com letras e números',
                ),
                validator: (v) => LocalAuthService.validatePassword(v ?? ''),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('user-confirm'),
                controller: confirm,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Confirmar senha'),
                validator: (v) =>
                    v != password.text ? 'As senhas não conferem' : null,
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('user-admin'),
              contentPadding: EdgeInsets.zero,
              value: isAdmin,
              onChanged: (v) => setState(() => isAdmin = v),
              title: const Text('Administrador'),
              subtitle: const Text(
                'Pode criar, editar e excluir usuários. O orçamento de cada um continua separado.',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('user-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: busy ? null : _save,
              child: Text(_editing ? 'Salvar' : 'Criar usuário'),
            ),
            if (_editing) ...[
              const SizedBox(height: 24),
              const Divider(),
              ListTile(
                key: const ValueKey('user-support'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.support_agent),
                title: const Text('Ver dados do usuário (suporte)'),
                subtitle: const Text(
                  'Cartões, grupos, Open Finance e duplicadas, só leitura',
                ),
                onTap: () => push(
                  context,
                  UserSupportScreen(
                    userId: widget.user!.id,
                    userName: widget.user!.name,
                  ),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_reset),
                title: const Text('Redefinir senha'),
                subtitle: const Text('Define uma nova senha para este usuário'),
                onTap: _resetPassword,
              ),
              if (!isMe)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: context.colors.error,
                  ),
                  title: Text(
                    'Excluir usuário',
                    style: TextStyle(color: context.colors.error),
                  ),
                  subtitle: const Text('Apaga o usuário e o orçamento dele'),
                  onTap: _delete,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Campo do telefone de contato com máscara brasileira.
class PhoneField extends StatelessWidget {
  final TextEditingController controller;
  final bool required;
  final String label;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  const PhoneField({
    super.key,
    required this.controller,
    this.required = true,
    this.label = 'Telefone de contato (WhatsApp)',
    this.onChanged,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.phone,
    inputFormatters: [BrPhoneInputFormatter()],
    autofillHints: const [AutofillHints.telephoneNumber],
    decoration: InputDecoration(
      labelText: required ? label : '$label (opcional)',
      hintText: '(47) 99999-1234',
      prefixIcon: const Icon(Icons.phone_outlined),
      helperText: 'DDD + número. Outro país: comece com +',
    ),
    validator: (v) => BrPhone.validate(v, required: required),
    onChanged: onChanged,
    onFieldSubmitted: onSubmitted,
  );
}

/// Ícone da situação do telefone (confirmado ou não) com dica.
class PhoneStatusIcon extends StatelessWidget {
  final AppUser user;
  const PhoneStatusIcon(this.user, {super.key});

  @override
  Widget build(BuildContext context) {
    final ok = user.phoneVerified;
    return Tooltip(
      message: ok ? 'Confirmado pelo WhatsApp' : 'Não confirmado pelo WhatsApp',
      child: Icon(
        ok ? Icons.verified : Icons.help_outline,
        size: 16,
        color: ok ? context.fin.income : context.fin.subtle,
      ),
    );
  }
}

/// Linha abaixo do campo: telefone confirmado ou não. A confirmação por
/// código no WhatsApp ainda não está ligada (ver backend/api/phone.js,
/// requestConfirmation); hoje o número fica confirmado quando é o mesmo
/// WhatsApp que a pessoa já usa com o bot.
class PhoneStatusNote extends StatelessWidget {
  final PhoneStatus status;
  const PhoneStatusNote({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final ok = status == PhoneStatus.verified;
    return Padding(
      key: const ValueKey('phone-status'),
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.verified : Icons.help_outline,
            size: 16,
            color: ok ? context.fin.income : context.fin.subtle,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              ok
                  ? 'Confirmado: é o WhatsApp ligado ao bot.'
                  : 'Não confirmado. Fica confirmado quando a pessoa liga '
                        'este WhatsApp ao bot; a confirmação por código '
                        'chega em breve.',
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Troca do próprio telefone de contato (qualquer usuário), em
/// Configurações.
Future<void> changeOwnPhone(BuildContext context) async {
  final auth = context.read<AuthController>();
  final me = auth.user;
  if (me == null) return;
  final ctrl = TextEditingController(text: BrPhone.editText(me.phone));
  final form = GlobalKey<FormState>();
  final value = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Telefone de contato'),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PhoneField(
              key: const ValueKey('my-phone'),
              controller: ctrl,
              label: 'Seu telefone (WhatsApp)',
              onSubmitted: (_) {
                if (form.currentState!.validate()) {
                  Navigator.pop(context, ctrl.text);
                }
              },
            ),
            if (me.hasPhone) PhoneStatusNote(status: me.phoneStatus),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('my-phone-save'),
          onPressed: () {
            if (!form.currentState!.validate()) return;
            Navigator.pop(context, ctrl.text);
          },
          child: const Text('Salvar'),
        ),
      ],
    ),
  );
  if (value == null || !context.mounted) return;
  await runAction(
    context,
    () => auth.updateMyPhone(value),
    success: 'Telefone salvo',
  );
}

/// Pede uma nova senha (com confirmação) e, se [askCurrent], a senha atual.
/// Retorna `(senhaAtual, novaSenha)`.
class _NewPasswordDialog extends StatefulWidget {
  final String title;
  final bool askCurrent;
  const _NewPasswordDialog({required this.title, this.askCurrent = false});
  @override
  State<_NewPasswordDialog> createState() => _NewPasswordDialogState();
}

class _NewPasswordDialogState extends State<_NewPasswordDialog> {
  final _form = GlobalKey<FormState>();
  final current = TextEditingController();
  final pw = TextEditingController();
  final confirm = TextEditingController();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.askCurrent)
            TextFormField(
              key: const ValueKey('pw-current'),
              controller: current,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Senha atual'),
              validator: (v) =>
                  (v == null || v.isEmpty) ? 'Informe a senha atual' : null,
            ),
          TextFormField(
            key: const ValueKey('pw-new'),
            controller: pw,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Nova senha',
              helperText: 'Mínimo de 8 caracteres, com letras e números',
            ),
            validator: (v) => LocalAuthService.validatePassword(v ?? ''),
          ),
          TextFormField(
            key: const ValueKey('pw-confirm'),
            controller: confirm,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Confirmar senha'),
            validator: (v) => v != pw.text ? 'As senhas não conferem' : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, (current.text, pw.text));
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}

/// Troca da própria senha (qualquer usuário), a partir de Configurações.
Future<void> changeOwnPassword(BuildContext context) async {
  final r = await showDialog<(String, String)>(
    context: context,
    builder: (_) =>
        const _NewPasswordDialog(title: 'Alterar senha', askCurrent: true),
  );
  if (r == null || !context.mounted) return;
  await runAction(
    context,
    () => context.read<AuthController>().changePassword(r.$1, r.$2),
    success: 'Senha alterada',
  );
}
