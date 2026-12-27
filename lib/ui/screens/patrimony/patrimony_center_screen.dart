import 'package:flutter/material.dart';

import '../../../data/growth.dart';
import '../../app_shell.dart' show ShellMenuButton;
import '../debts/debts_screen.dart';
import '../fgts/fgts_screen.dart';
import '../networth/networth_screen.dart';

/// Central de patrimônio: Patrimônio líquido, FGTS e Dívidas e contratos em
/// abas numa tela só. Os ids antigos 'fgts' e 'debts' continuam abrindo a aba
/// certa (ver _patrimonyTabAliases em app_shell); 'networth' é reusado como id
/// da central. A aba Dívidas, que tinha abas internas, usa um seletor inline de
/// pílulas (ver DebtsScreen embedded) para não aninhar duas fileiras de abas.
class PatrimonyCenterScreen extends StatefulWidget {
  /// Aba inicial: 0 Patrimônio, 1 FGTS, 2 Dívidas.
  final int initialTab;
  const PatrimonyCenterScreen({super.key, this.initialTab = 0});

  /// Pedido de aba vindo da navegação (ex.: atalho antigo de FGTS/Dívidas). A
  /// central, quando montada, consome e volta para `null`.
  static final requestedTab = ValueNotifier<int?>(null);

  @override
  State<PatrimonyCenterScreen> createState() => _PatrimonyCenterScreenState();
}

class _PatrimonyCenterScreenState extends State<PatrimonyCenterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    final initial =
        (PatrimonyCenterScreen.requestedTab.value ?? widget.initialTab).clamp(
          0,
          2,
        );
    PatrimonyCenterScreen.requestedTab.value = null;
    _tabs = TabController(length: 3, vsync: this, initialIndex: initial);
    Growth.screenTabs(_tabs, const ['networth', 'fgts', 'debts']);
    PatrimonyCenterScreen.requestedTab.addListener(_takeTab);
  }

  void _takeTab() {
    final tab = PatrimonyCenterScreen.requestedTab.value;
    if (tab == null) return;
    PatrimonyCenterScreen.requestedTab.value = null;
    _tabs.animateTo(tab.clamp(0, 2));
  }

  @override
  void dispose() {
    PatrimonyCenterScreen.requestedTab.removeListener(_takeTab);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Patrimônio'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(key: ValueKey('patrimony-tab-networth'), text: 'Patrimônio'),
            Tab(key: ValueKey('patrimony-tab-fgts'), text: 'FGTS'),
            Tab(key: ValueKey('patrimony-tab-debts'), text: 'Dívidas'),
          ],
        ),
      ),
      // Sem FAB na central: cada aba traz o seu (Novo bem, Simular saque,
      // Novo contrato).
      body: TabBarView(
        controller: _tabs,
        children: const [
          NetWorthScreen(embedded: true),
          FgtsScreen(embedded: true),
          DebtsScreen(embedded: true),
        ],
      ),
    );
  }
}
