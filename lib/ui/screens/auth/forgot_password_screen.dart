import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../data/auth_service.dart';
import '../../../data/cloud/api_client.dart';
import '../../../data/cloud/cloud_auth_service.dart';
import '../../../state/auth_controller.dart';
import '../../theme.dart';

/// "Esqueci minha senha": pede o código por e-mail e troca a senha com ele.
class ForgotPasswordScreen extends StatefulWidget {
  /// E-mail já digitado na tela de entrada.
  final String email;
  const ForgotPasswordScreen({super.key, this.email = ''});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _form = GlobalKey<FormState>();
  late final email = TextEditingController(text: widget.email);
  final code = TextEditingController();
  final password = TextEditingController();
  bool obscure = true;
  bool sending = false;

  /// O código já foi pedido: mostra o campo dele e o da senha nova.
  bool sent = false;
  String? sendError;

  /// Segundos até poder pedir outro código.
  int wait = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    email.dispose();
    code.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!sent && !_form.currentState!.validate()) return;
    final auth = context.read<AuthController>();
    auth.clearError();
    setState(() {
      sending = true;
      sendError = null;
    });
    try {
      final seconds = await (auth.service as CloudAuthService)
          .requestPasswordReset(email.text);
      if (!mounted) return;
      setState(() {
        sent = true;
        code.clear();
      });
      _countdown(seconds);
    } on AuthException catch (e) {
      if (mounted) setState(() => sendError = e.message);
    } on OfflineException catch (e) {
      if (mounted) setState(() => sendError = e.toString());
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void _countdown(int seconds) {
    _timer?.cancel();
    setState(() => wait = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => wait--);
      if (wait <= 0) t.cancel();
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => sendError = null);
    final auth = context.read<AuthController>();
    final ok = await auth.recoverPassword(email.text, code.text, password.text);
    if (ok && mounted) Navigator.pop(context);
  }

  void _changeEmail() {
    _timer?.cancel();
    context.read<AuthController>().clearError();
    setState(() {
      sent = false;
      wait = 0;
      sendError = null;
      code.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final busy = sending || auth.busy;
    final error = sendError ?? auth.error;
    return Scaffold(
      appBar: AppBar(title: const Text('Recuperar senha')),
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
                    ...(sent ? _codeStep(busy) : _emailStep(busy)),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        error,
                        style: TextStyle(color: context.colors.error),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      onPressed: busy ? null : (sent ? _save : _send),
                      child: busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(sent ? 'Salvar e entrar' : 'Enviar código'),
                    ),
                    if (sent) ...[
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: busy || wait > 0 ? null : _send,
                        child: Text(
                          wait > 0
                              ? 'Enviar outro código em $wait s'
                              : 'Enviar outro código',
                        ),
                      ),
                      TextButton(
                        onPressed: busy ? null : _changeEmail,
                        child: const Text('Usar outro e-mail'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _emailStep(bool busy) => [
    Text(
      'Informe o e-mail da sua conta. Vamos enviar um código para você criar '
      'uma nova senha.',
      style: context.text.bodyMedium,
    ),
    const SizedBox(height: 20),
    TextFormField(
      key: const ValueKey('forgot-email'),
      controller: email,
      autofocus: true,
      keyboardType: TextInputType.emailAddress,
      autofillHints: const [AutofillHints.email],
      decoration: const InputDecoration(labelText: 'E-mail'),
      validator: (v) => LocalAuthService.validateEmail(v ?? ''),
      onFieldSubmitted: (_) => busy ? null : _send(),
    ),
  ];

  List<Widget> _codeStep(bool busy) => [
    Text(
      'Se houver uma conta com o e-mail ${email.text.trim()}, o código chega '
      'em alguns minutos e vale por 30 minutos. Confira também a caixa de '
      'spam.',
      style: context.text.bodyMedium,
    ),
    const SizedBox(height: 20),
    TextFormField(
      key: const ValueKey('forgot-code'),
      controller: code,
      autofocus: true,
      keyboardType: TextInputType.number,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(6),
      ],
      decoration: const InputDecoration(labelText: 'Código de 6 números'),
      validator: (v) =>
          (v ?? '').length == 6 ? null : 'Digite os 6 números do e-mail',
    ),
    const SizedBox(height: 12),
    TextFormField(
      key: const ValueKey('forgot-new-password'),
      controller: password,
      obscureText: obscure,
      autofillHints: const [AutofillHints.newPassword],
      decoration: InputDecoration(
        labelText: 'Nova senha',
        helperText: 'Mínimo de 8 caracteres, com letras e números',
        suffixIcon: IconButton(
          tooltip: obscure ? 'Mostrar senha' : 'Esconder senha',
          icon: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          onPressed: () => setState(() => obscure = !obscure),
        ),
      ),
      validator: (v) => LocalAuthService.validatePassword(v ?? ''),
      onFieldSubmitted: (_) => busy ? null : _save(),
    ),
  ];
}
