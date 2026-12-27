import 'package:flutter/material.dart';

import '../../../data/growth.dart';
import '../../app_shell.dart' show ShellMenuButton;
import '../dashboards/dashboards_screen.dart';
import '../export/export_screen.dart';

/// Central de análises: Painéis personalizados e Exportar relatórios em abas.
/// Substitui os dois destinos antigos do menu por um só; o id antigo
/// 'export' continua abrindo a aba certa (ver _analysisTabAliases em
/// app_shell). O id 'dashboards' é reusado como id da central.
class AnalysisCenterScreen extends StatefulWidget {
  /// Aba inicial: 0 Painéis, 1 Exportar.
  final int initialTab;
  const AnalysisCenterScreen({super.key, this.initialTab = 0});

  /// Pedido de aba vindo da navegação (ex.: menu "Exportar relatórios"). A
  /// central, quando montada, consome e volta para `null`.
  static final requestedTab = ValueNotifier<int?>(null);

  @override
  State<AnalysisCenterScreen> createState() => _AnalysisCenterScreenState();
}

class _AnalysisCenterScreenState extends State<AnalysisCenterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    final initial =
        (AnalysisCenterScreen.requestedTab.value ?? widget.initialTab).clamp(
          0,
          1,
        );
    AnalysisCenterScreen.requestedTab.value = null;
    _tabs = TabController(length: 2, vsync: this, initialIndex: initial);
    Growth.screenTabs(_tabs, const ['dashboards', 'export']);
    AnalysisCenterScreen.requestedTab.addListener(_takeTab);
  }

  void _takeTab() {
    final tab = AnalysisCenterScreen.requestedTab.value;
    if (tab == null) return;
    AnalysisCenterScreen.requestedTab.value = null;
    _tabs.animateTo(tab.clamp(0, 1));
  }

  @override
  void dispose() {
    AnalysisCenterScreen.requestedTab.removeListener(_takeTab);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Painéis e relatórios'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(key: ValueKey('analysis-tab-paineis'), text: 'Painéis'),
            Tab(key: ValueKey('analysis-tab-exportar'), text: 'Exportar'),
          ],
        ),
      ),
      // Sem FAB na central: a aba Painéis traz o seu (modo edição).
      body: TabBarView(
        controller: _tabs,
        children: const [
          DashboardsScreen(embedded: true),
          ExportScreen(embedded: true),
        ],
      ),
    );
  }
}
