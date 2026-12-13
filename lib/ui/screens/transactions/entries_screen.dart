import 'package:flutter/material.dart';

import '../../app_shell.dart';
import '../../widgets/entry_origin.dart';
import '../../widgets/header_actions.dart';
import 'transactions_screen.dart';

enum EntriesView {
  all({}),
  own({EntryOrigin.transaction, EntryOrigin.invoice}),
  other({EntryOrigin.otherExpense, EntryOrigin.shared}),
  otherIncome({EntryOrigin.otherIncome}),
  shared({EntryOrigin.shared});

  final Set<EntryOrigin> origins;
  const EntriesView(this.origins);
}

/// Uma lista de Movimentações para todas as origens, inclusive pelos atalhos.
class EntriesScreen extends StatefulWidget {
  const EntriesScreen({super.key});

  static final requested = ValueNotifier<EntriesView?>(null);

  @override
  State<EntriesScreen> createState() => _EntriesScreenState();
}

class _EntriesScreenState extends State<EntriesScreen> {
  final _actions = ValueNotifier<List<Widget>>(const []);
  final _originRequest = ValueNotifier<Set<EntryOrigin>?>(null);

  @override
  void initState() {
    super.initState();
    _takeRequest();
    EntriesScreen.requested.addListener(_takeRequest);
  }

  void _takeRequest() {
    final request = EntriesScreen.requested.value;
    if (request == null) return;
    EntriesScreen.requested.value = null;
    _originRequest.value = request.origins;
  }

  @override
  void dispose() {
    EntriesScreen.requested.removeListener(_takeRequest);
    _originRequest.dispose();
    _actions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: ShellMenuButton.maybe(context),
      title: const Text('Movimentações'),
      actions: [
        ValueListenableBuilder<List<Widget>>(
          valueListenable: _actions,
          builder: (_, actions, _) =>
              Row(mainAxisSize: MainAxisSize.min, children: actions),
        ),
        const SizedBox(width: 4),
      ],
    ),
    body: HeaderActionsScope(
      slot: _actions,
      child: TransactionsScreen(embedded: true, originRequest: _originRequest),
    ),
  );
}
