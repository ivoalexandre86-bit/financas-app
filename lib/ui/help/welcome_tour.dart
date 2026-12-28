import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../state/auth_controller.dart';
import '../../state/finance_controller.dart';
import 'help_content.dart';

const _tourSeenKey = 'welcome_tour_seen_v1';

/// Já viu o tour? Em caso de erro (sem prefs disponível), devolve true para
/// nunca mostrar o tour na hora errada — ele continua acessível em "Como
/// fazer?".
Future<bool> tourSeen() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_tourSeenKey) ?? false;
  } catch (_) {
    return true;
  }
}

Future<void> markTourSeen() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_tourSeenKey, true);
  } catch (_) {
    // Sem prefs: paciência, mostra de novo na próxima. Não quebra nada.
  }
}

/// Mostra o tour de boas-vindas (na primeira vez ou a pedido, pelo "Como
/// fazer?").
Future<void> showWelcomeTour(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const _WelcomeTourDialog(),
);

/// Envolve o app e, só na web e só na primeira vez de cada pessoa, mostra o
/// tour. Quem já viu fica guardado no aparelho e na conta
/// ([AppSettings.welcomeSeenBy]); por isso espera a sincronização antes de
/// decidir. Em outras plataformas fica inerte; o tour continua disponível
/// pelo botão "Como fazer?".
class WelcomeTourGate extends StatefulWidget {
  final Widget child;

  /// Liga o tour automático (testes ligam fora da web).
  final bool enabled;
  const WelcomeTourGate({
    super.key,
    required this.child,
    this.enabled = kIsWeb,
  });

  @override
  State<WelcomeTourGate> createState() => _WelcomeTourGateState();
}

class _WelcomeTourGateState extends State<WelcomeTourGate> {
  FinanceController? _finance;

  @override
  void initState() {
    super.initState();
    if (!widget.enabled) return;
    _finance = context.read<FinanceController>()..addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _finance?.removeListener(_check);
    super.dispose();
  }

  Future<void> _check() async {
    final fc = _finance;
    if (fc == null || !mounted || fc.loading || !fc.cloudSynced) return;
    // Decide uma vez só.
    fc.removeListener(_check);
    _finance = null;
    final userId = context.read<AuthController>().user?.id;
    final seen =
        fc.data.settings.welcomeSeenBy.contains(userId) || await tourSeen();
    // Marca já ao mostrar: fechar a página no meio não faz voltar.
    await markTourSeen();
    if (!mounted) return;
    if (userId != null) await fc.markWelcomeSeen(userId);
    if (seen || !mounted) return;
    await showWelcomeTour(context);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _WelcomeTourDialog extends StatefulWidget {
  const _WelcomeTourDialog();

  @override
  State<_WelcomeTourDialog> createState() => _WelcomeTourDialogState();
}

class _WelcomeTourDialogState extends State<_WelcomeTourDialog> {
  final _controller = PageController();
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _go(int to) {
    if (to < 0 || to >= welcomeTour.length) return;
    _controller.animateToPage(
      to,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final last = _page == welcomeTour.length - 1;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: welcomeTour.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, i) {
                  final p = welcomeTour[i];
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(28, 36, 28, 8),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircleAvatar(
                          radius: 40,
                          backgroundColor: c.primaryContainer,
                          child: Icon(
                            p.icon,
                            size: 40,
                            color: c.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          p.title,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          p.body,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < welcomeTour.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _page ? c.primary : c.outlineVariant,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(last ? 'Fechar' : 'Pular'),
                  ),
                  const Spacer(),
                  if (_page > 0)
                    TextButton(
                      onPressed: () => _go(_page - 1),
                      child: const Text('Voltar'),
                    ),
                  FilledButton(
                    key: const ValueKey('tour-next'),
                    onPressed: last
                        ? () => Navigator.of(context).pop()
                        : () => _go(_page + 1),
                    child: Text(last ? 'Começar' : 'Próximo'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
