import 'package:flutter/material.dart';

import '../../../data/growth.dart';
import '../../app_shell.dart' show ShellMenuButton;
import '../categories/categories_screen.dart';
import '../receipts/establishments_screen.dart';
import '../rules/category_rules_screen.dart';

/// Central de cadastros: Categorias, Regras e Estabelecimentos em abas.
/// Substitui os três destinos antigos do menu por um só; os ids antigos
/// 'rules'/'establishments' continuam abrindo a aba certa (ver
/// _registryTabAliases em app_shell). Cada aba traz o próprio FAB.
class RegistryCenterScreen extends StatefulWidget {
  /// Aba inicial: 0 Categorias, 1 Regras, 2 Estabelecimentos.
  final int initialTab;
  const RegistryCenterScreen({super.key, this.initialTab = 0});

  /// Pedido de aba vindo da navegação (ex.: menu "Regras"). A central,
  /// quando montada, consome e volta para `null`.
  static final requestedTab = ValueNotifier<int?>(null);

  @override
  State<RegistryCenterScreen> createState() => _RegistryCenterScreenState();
}

class _RegistryCenterScreenState extends State<RegistryCenterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    final initial =
        (RegistryCenterScreen.requestedTab.value ?? widget.initialTab).clamp(
          0,
          2,
        );
    RegistryCenterScreen.requestedTab.value = null;
    _tabs = TabController(length: 3, vsync: this, initialIndex: initial);
    Growth.screenTabs(_tabs, const ['categories', 'rules', 'establishments']);
    RegistryCenterScreen.requestedTab.addListener(_takeTab);
  }

  void _takeTab() {
    final tab = RegistryCenterScreen.requestedTab.value;
    if (tab == null) return;
    RegistryCenterScreen.requestedTab.value = null;
    _tabs.animateTo(tab.clamp(0, 2));
  }

  @override
  void dispose() {
    RegistryCenterScreen.requestedTab.removeListener(_takeTab);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Cadastros'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(key: ValueKey('registry-tab-categorias'), text: 'Categorias'),
            Tab(key: ValueKey('registry-tab-regras'), text: 'Regras'),
            Tab(
              key: ValueKey('registry-tab-estabelecimentos'),
              text: 'Estabelecimentos',
            ),
          ],
        ),
      ),
      // Sem FAB na central: cada aba embutida traz o seu.
      body: TabBarView(
        controller: _tabs,
        children: const [
          CategoriesScreen(embedded: true),
          CategoryRulesScreen(embedded: true),
          EstablishmentsScreen(embedded: true),
        ],
      ),
    );
  }
}
