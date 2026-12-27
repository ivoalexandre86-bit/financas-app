import 'package:flutter/material.dart';

import '../../../data/growth.dart';
import '../../app_shell.dart' show ShellMenuButton;
import '../../nav.dart';
import '../../widgets/common.dart';
import '../../widgets/entry_origin.dart';
import '../../widgets/header_actions.dart';
import '../installments/installments_screen.dart' show InstallmentsScreen;
import '../recurring/recurring_screen.dart' show RecurringScreen;
import '../recurring/recurring_form_screen.dart';
import 'entries_screen.dart' show EntriesScreen;
import 'transaction_form_screen.dart';
import 'transactions_screen.dart';

/// Central de lançamentos: Movimentações, Recorrências e Parcelamentos em
/// abas. Substitui os três destinos antigos do menu por um só; os ids
/// continuam valendo (abrem a aba certa) via [requestedTab] e
/// [EntriesScreen.requested].
class EntriesCenterScreen extends StatefulWidget {
  /// Aba inicial: 0 Movimentações, 1 Recorrências, 2 Parcelamentos.
  final int initialTab;
  const EntriesCenterScreen({super.key, this.initialTab = 0});

  /// Pedido de aba vindo da navegação (ex.: menu "Recorrências"). A central,
  /// quando montada, consome e volta para `null`.
  static final requestedTab = ValueNotifier<int?>(null);

  @override
  State<EntriesCenterScreen> createState() => _EntriesCenterScreenState();
}

class _EntriesCenterScreenState extends State<EntriesCenterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: (EntriesCenterScreen.requestedTab.value ?? widget.initialTab)
        .clamp(0, 2),
  );

  final _originRequest = ValueNotifier<Set<EntryOrigin>?>(null);

  /// Ações (busca, modo, Filtros, +) que a aba Movimentações publica para a
  /// barra de título da central — evita espremer os controles no corpo.
  final _txActions = ValueNotifier<List<Widget>>(const []);

  @override
  void initState() {
    super.initState();
    // Tocar em _tabs primeiro força o initializer `late`, que lê
    // requestedTab para o initialIndex; só depois zeramos (senão a primeira
    // abertura a frio em Recorrências/Parcelamentos cairia em Movimentações).
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
    Growth.screenTabs(_tabs, const [
      'transactions',
      'recurring',
      'installments',
    ]);
    EntriesCenterScreen.requestedTab.value = null;
    _takeOriginRequest();
    EntriesCenterScreen.requestedTab.addListener(_takeTab);
    EntriesScreen.requested.addListener(_takeOriginRequest);
  }

  void _takeTab() {
    final tab = EntriesCenterScreen.requestedTab.value;
    if (tab == null) return;
    EntriesCenterScreen.requestedTab.value = null;
    _tabs.animateTo(tab.clamp(0, 2));
  }

  /// Atalho para uma origem (ex.: "Outras despesas") abre Movimentações.
  void _takeOriginRequest() {
    final request = EntriesScreen.requested.value;
    if (request == null) return;
    EntriesScreen.requested.value = null;
    _originRequest.value = request.origins;
    if (_tabs.index != 0) _tabs.animateTo(0);
  }

  @override
  void dispose() {
    EntriesCenterScreen.requestedTab.removeListener(_takeTab);
    EntriesScreen.requested.removeListener(_takeOriginRequest);
    _originRequest.dispose();
    _txActions.dispose();
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Lançamentos'),
        actions: [
          // Só a aba Movimentações usa a barra; as outras têm controles no
          // próprio corpo.
          if (_tabs.index == 0)
            ValueListenableBuilder<List<Widget>>(
              valueListenable: _txActions,
              builder: (_, actions, _) =>
                  Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
          const SizedBox(width: 4),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(
              key: ValueKey('entries-tab-movimentacoes'),
              text: 'Movimentações',
            ),
            Tab(
              key: ValueKey('entries-tab-recorrencias'),
              text: 'Recorrências',
            ),
            Tab(
              key: ValueKey('entries-tab-parcelamentos'),
              text: 'Parcelamentos',
            ),
          ],
        ),
      ),
      floatingActionButton: _fab(context),
      body: TabBarView(
        controller: _tabs,
        children: [
          HeaderActionsScope(
            slot: _txActions,
            child: TransactionsScreen(
              embedded: true,
              originRequest: _originRequest,
            ),
          ),
          const RecurringScreen(embedded: true),
          const InstallmentsScreen(embedded: true),
        ],
      ),
    );
  }

  /// Movimentações (aba 0) traz o próprio botão "Nova transação" no corpo;
  /// as outras abas usam o FAB da central.
  Widget? _fab(BuildContext context) {
    final extended = !isPhone(context);
    switch (_tabs.index) {
      case 1:
        return FloatingActionButton.extended(
          isExtended: extended,
          heroTag: 'fab-entries',
          onPressed: () => push(context, const RecurringFormScreen()),
          icon: const Icon(Icons.add),
          label: const Text('Nova recorrência'),
        );
      case 2:
        return FloatingActionButton.extended(
          isExtended: extended,
          heroTag: 'fab-entries',
          onPressed: () => push(context, const TransactionFormScreen()),
          icon: const Icon(Icons.add),
          label: const Text('Nova compra'),
        );
      default:
        return null;
    }
  }
}
