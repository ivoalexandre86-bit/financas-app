import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'ui/widgets/update_banner.dart';

import 'core/cloud_config.dart';
import 'data/auth_service.dart';
import 'data/cloud/ai_api.dart';
import 'data/cloud/api_client.dart';
import 'data/cloud/cloud_auth_service.dart';
import 'data/cloud/cloud_finance_repository.dart';
import 'data/cloud/global_category_api.dart';
import 'data/cloud/pluggy_open_finance.dart';
import 'data/cloud/shared_api.dart';
import 'data/finance_repository.dart';
import 'data/growth.dart';
import 'state/auth_controller.dart';
import 'state/finance_controller.dart';
import 'state/shared_controller.dart';
import 'ui/app_shell.dart';
import 'ui/appearance.dart';
import 'ui/screens/shared/shared_invites.dart';
import 'ui/screens/account/account_members_screen.dart';
import 'ui/screens/auth/login_screen.dart';
import 'ui/screens/settings/cloud_import.dart';
import 'ui/theme.dart';

class FinancasApp extends StatelessWidget {
  const FinancasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) {
        if (!CloudConfig.enabled) {
          return AuthController(LocalAuthService())..init();
        }
        final api = ApiClient(CloudConfig.apiUrl);
        // Funil: instalação, canal do link e convite.
        Growth.attach(api);
        Growth.init().ignore();
        final auth = AuthController(CloudAuthService(api));
        api.onUnauthorized = auth.sessionExpired;
        return auth..init();
      },
      child: ValueListenableBuilder<Appearance>(
        valueListenable: appearance,
        builder: (context, look, _) {
          final user = context.watch<AuthController>().user;
          final app = MaterialApp(
            title: 'Finanças',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(look),
            darkTheme: AppTheme.dark(look),
            themeMode: look.themeMode,
            locale: const Locale('pt', 'BR'),
            supportedLocales: const [Locale('pt', 'BR')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const AuthGate(),
            // Versão nova publicada: oferece recarregar.
            builder: (context, child) =>
                UpdateBanner(child: child ?? const SizedBox.shrink()),
          );
          if (user == null) return app;
          // O estado financeiro fica acima do Navigator para que todas as
          // rotas o enxerguem; um repositório isolado por usuário.
          return ChangeNotifierProvider(
            // Entrar ou sair de uma conta compartilhada troca os dados.
            key: ValueKey(user.dataKey),
            create: (context) {
              final service = context.read<AuthController>().service;
              final cloud = service is CloudAuthService && !user.isDemo;
              return FinanceController(
                cloud
                    ? CloudFinanceRepository(
                        user.dataKey,
                        ApiDocStore(service.api),
                      )
                    : LocalFinanceRepository(user.id),
                isDemo: user.isDemo,
                // Open Finance real só com a conta na nuvem (o servidor
                // guarda as credenciais da Pluggy); senão, sandbox.
                openFinance: cloud
                    ? PluggyOpenFinanceProvider(service.api)
                    : null,
                globalCategories: cloud && user.isAdmin
                    ? HttpGlobalCategoryApi(service.api)
                    : null,
              )..load();
            },
            // Despesas compartilhadas: só com a conta na nuvem.
            child: ChangeNotifierProvider(
              // Já cria com o app: a minha parte nas despesas compartilhadas
              // entra no orçamento mesmo sem abrir a tela delas.
              lazy: false,
              create: (context) {
                final service = context.read<AuthController>().service;
                return SharedController(
                  service is CloudAuthService && !user.isDemo
                      ? HttpSharedApi(service.api)
                      : null,
                  context.read<FinanceController>(),
                );
              },
              // IA do servidor (comprovante e assistente): só na nuvem.
              child: Provider<AiService?>(
                create: (context) {
                  final service = context.read<AuthController>().service;
                  return service is CloudAuthService && !user.isDemo
                      ? HttpAiService(service.api)
                      : null;
                },
                child: app,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Mostra o login ou o app.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    if (auth.initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (auth.user == null) return const LoginScreen();
    return const CloudImportPrompt(
      child: AccountInvitePrompt(child: SharedInvitePrompt(child: AppShell())),
    );
  }
}
