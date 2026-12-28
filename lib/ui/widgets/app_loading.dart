import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../data/web_env.dart';

/// Espera da abertura (sessão e dados). Na web, quem aparece é a tela de
/// abertura da própria página, por cima do app: nada é animado aqui, para a
/// leitura dos dados não disputar a vez com os quadros da animação.
class AppLoading extends StatefulWidget {
  const AppLoading({super.key});

  @override
  State<AppLoading> createState() => _AppLoadingState();
}

class _AppLoadingState extends State<AppLoading> {
  /// Quantas esperas estão montadas: da sessão para os dados, a nova entra
  /// antes de a antiga sair, e a tela de abertura não pode sumir no meio.
  static int _showing = 0;

  @override
  void initState() {
    super.initState();
    _showing++;
    showLoadingSplash('Carregando seus dados…');
  }

  @override
  void dispose() {
    _showing--;
    // Depois do quadro que já desenhou a tela pronta.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_showing == 0) hideLoadingSplash();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
    body: kIsWeb ? null : Center(child: CircularProgressIndicator()),
  );
}
