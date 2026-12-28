import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/cloud/cloud_auth_service.dart';
import '../../../data/cloud/invite_api.dart';
import '../../../data/signup_invite.dart';
import '../../../state/auth_controller.dart';
import '../../nav.dart';
import '../../branding.dart';
import '../../theme.dart';
import 'forgot_password_screen.dart';
import 'register_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final email = TextEditingController();
  final password = TextEditingController();
  bool obscure = true;

  /// Convite pelo WhatsApp que abriu o app (link com ?cadastro=).
  InviteInfo? invite;

  @override
  void initState() {
    super.initState();
    _loadInvite();
  }

  Future<void> _loadInvite() async {
    final s = context.read<AuthController>().service;
    if (s is! CloudAuthService) return;
    await SignupInvite.init();
    final token = SignupInvite.token;
    if (token == null) return;
    try {
      final info = await HttpInviteApi.lookup(s.api, token);
      if (!mounted) return;
      setState(() => invite = info);
      // Quem chega pelo convite vai direto para o cadastro.
      push(context, RegisterScreen(invite: info));
    } on Exception catch (e) {
      // Convite usado ou vencido: não oferece de novo.
      if (e.toString().contains('Convite')) await SignupInvite.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Logo(),
                    const SizedBox(height: 32),
                    if (invite != null) ...[
                      Card(
                        key: const ValueKey('invite-banner'),
                        child: ListTile(
                          leading: const Icon(Icons.mark_email_unread_outlined),
                          title: Text('${invite!.inviterName} convidou você'),
                          subtitle: const Text(
                            'Crie a sua conta para participar.',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () =>
                              push(context, RegisterScreen(invite: invite)),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    Text('Entrar', style: context.text.headlineMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Acompanhe hoje e planeje os próximos meses.',
                      style: context.text.bodyMedium?.copyWith(
                        color: context.fin.subtle,
                      ),
                    ),
                    const SizedBox(height: 24),
                    TextFormField(
                      controller: email,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'E-mail'),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Informe o e-mail'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: password,
                      obscureText: obscure,
                      autofillHints: const [AutofillHints.password],
                      decoration: InputDecoration(
                        labelText: 'Senha',
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () => setState(() => obscure = !obscure),
                        ),
                      ),
                      validator: (v) =>
                          (v == null || v.isEmpty) ? 'Informe a senha' : null,
                      onFieldSubmitted: (_) => _submit(auth),
                    ),
                    if (auth.error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        auth.error!,
                        style: TextStyle(color: context.colors.error),
                      ),
                    ],
                    if (auth.service is CloudAuthService)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          key: const ValueKey('forgot-password'),
                          onPressed: auth.busy ? null : () => _forgot(auth),
                          child: const Text('Esqueci minha senha'),
                        ),
                      ),
                    const SizedBox(height: 12),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      onPressed: auth.busy ? null : () => _submit(auth),
                      child: auth.busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Entrar'),
                    ),
                    const SizedBox(height: 12),
                    if (auth.canRegister || invite != null)
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                        ),
                        onPressed: () =>
                            push(context, RegisterScreen(invite: invite)),
                        child: const Text('Criar conta'),
                      )
                    else
                      Text(
                        'Não tem acesso? Peça ao administrador para criar seu usuário.',
                        textAlign: TextAlign.center,
                        style: context.text.bodySmall?.copyWith(
                          color: context.fin.subtle,
                        ),
                      ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        const Expanded(child: Divider()),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            'ou',
                            style: TextStyle(color: context.fin.subtle),
                          ),
                        ),
                        const Expanded(child: Divider()),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      icon: const Icon(Icons.science_outlined),
                      label: const Text('Explorar com dados de exemplo'),
                      onPressed: auth.busy ? null : auth.enterDemo,
                    ),
                    Text(
                      'A conta de demonstração usa dados fictícios, separados das contas reais.',
                      textAlign: TextAlign.center,
                      style: context.text.bodySmall?.copyWith(
                        color: context.fin.subtle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _forgot(AuthController auth) async {
    auth.clearError();
    await push(context, ForgotPasswordScreen(email: email.text.trim()));
    if (mounted) auth.clearError();
  }

  void _submit(AuthController auth) {
    if (_form.currentState!.validate()) {
      auth.login(email.text, password.text);
    }
  }
}

class _Logo extends StatefulWidget {
  const _Logo();
  @override
  State<_Logo> createState() => _LogoState();
}

class _LogoState extends State<_Logo> {
  /// Logo e título do último usuário que entrou neste aparelho.
  final Future<Branding> _last = lastBranding();

  @override
  Widget build(BuildContext context) => FutureBuilder<Branding>(
    future: _last,
    builder: (context, snap) => BrandMark(
      branding: snap.data ?? const Branding(),
      textColor: context.colors.onSurface,
      badgeColor: context.colors.primary,
      badgeInk: context.colors.onPrimary,
      size: 44,
      titleSize: 22,
    ),
  );
}
