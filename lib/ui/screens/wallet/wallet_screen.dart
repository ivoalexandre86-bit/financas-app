import 'package:flutter/material.dart';

import '../../app_shell.dart' show ShellMenuButton;
import '../../nav.dart';
import '../../widgets/common.dart';
import '../accounts/accounts_screen.dart' show AccountsPane, AccountFormScreen;
import '../cards/cards_screen.dart' show CardsPane, CardFormScreen;
import 'shared_access_pane.dart';

/// Tela unificada de contas e cartões: cadastro e gestão numa só tela, com uma
/// aba dedicada a quem tem acesso a cada conta e cartão compartilhado.
class WalletScreen extends StatefulWidget {
  /// Aba inicial: 0 Contas, 1 Cartões, 2 Compartilhados.
  final int initialTab;
  const WalletScreen({super.key, this.initialTab = 0});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 2),
  );

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Contas e cartões'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(key: ValueKey('wallet-tab-accounts'), text: 'Contas'),
            Tab(key: ValueKey('wallet-tab-cards'), text: 'Cartões'),
            Tab(
              key: ValueKey('wallet-tab-shared'),
              text: 'Compartilhados',
            ),
          ],
        ),
      ),
      floatingActionButton: _fab(context),
      body: TabBarView(
        controller: _tabs,
        children: const [AccountsPane(), CardsPane(), SharedAccessPane()],
      ),
    );
  }

  Widget? _fab(BuildContext context) {
    final extended = !isPhone(context);
    switch (_tabs.index) {
      case 0:
        return FloatingActionButton.extended(
          isExtended: extended,
          heroTag: 'fab-wallet',
          onPressed: () => push(context, const AccountFormScreen()),
          icon: const Icon(Icons.add),
          label: const Text('Nova conta'),
        );
      case 1:
        return FloatingActionButton.extended(
          isExtended: extended,
          heroTag: 'fab-wallet',
          onPressed: () => push(context, const CardFormScreen()),
          icon: const Icon(Icons.add),
          label: const Text('Novo cartão'),
        );
      default:
        return null;
    }
  }
}
