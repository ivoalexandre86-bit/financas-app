import 'package:flutter/material.dart';

import '../../../data/growth.dart';
import '../../app_shell.dart' show ShellMenuButton;
import '../import/expense_import_screen.dart';
import '../open_finance/open_finance_screen.dart';

/// Central de integrações: Open Finance e Importar planilha em abas.
/// Substitui os dois destinos antigos do menu por um só; o id antigo
/// 'import' continua abrindo a aba certa (ver _integrationsTabAliases em
/// app_shell). O id 'open-finance' é reusado como id da central.
class IntegrationsCenterScreen extends StatefulWidget {
  /// Aba inicial: 0 Open Finance, 1 Importar.
  final int initialTab;
  const IntegrationsCenterScreen({super.key, this.initialTab = 0});

  /// Pedido de aba vindo da navegação (ex.: menu "Importar planilha"). A
  /// central, quando montada, consome e volta para `null`.
  static final requestedTab = ValueNotifier<int?>(null);

  @override
  State<IntegrationsCenterScreen> createState() =>
      _IntegrationsCenterScreenState();
}

class _IntegrationsCenterScreenState extends State<IntegrationsCenterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    final initial =
        (IntegrationsCenterScreen.requestedTab.value ?? widget.initialTab)
            .clamp(0, 1);
    IntegrationsCenterScreen.requestedTab.value = null;
    _tabs = TabController(length: 2, vsync: this, initialIndex: initial);
    Growth.screenTabs(_tabs, const ['open-finance', 'import']);
    IntegrationsCenterScreen.requestedTab.addListener(_takeTab);
  }

  void _takeTab() {
    final tab = IntegrationsCenterScreen.requestedTab.value;
    if (tab == null) return;
    IntegrationsCenterScreen.requestedTab.value = null;
    _tabs.animateTo(tab.clamp(0, 1));
  }

  @override
  void dispose() {
    IntegrationsCenterScreen.requestedTab.removeListener(_takeTab);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Integrações'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(
              key: ValueKey('integrations-tab-open-finance'),
              text: 'Open Finance',
            ),
            Tab(key: ValueKey('integrations-tab-import'), text: 'Importar'),
          ],
        ),
      ),
      // Sem FAB na central: a aba Open Finance traz o seu (Premium) e a aba
      // Importar usa a própria barra inferior.
      body: TabBarView(
        controller: _tabs,
        children: const [
          OpenFinanceScreen(embedded: true),
          ExpenseImportScreen(embedded: true),
        ],
      ),
    );
  }
}
