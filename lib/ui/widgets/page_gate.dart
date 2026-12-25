import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../state/finance_controller.dart';
import '../../state/shared_controller.dart';

/// Página do menu que continua montada (guarda rolagem, filtros…) mas, fora
/// da tela, não é refeita a cada mudança nos dados: a mudança fica anotada e
/// é aplicada quando a página volta a aparecer. Sem isto, cada lançamento
/// refazia todas as telas já abertas.
class PageGate extends StatefulWidget {
  final bool active;
  final Widget child;
  const PageGate({super.key, required this.active, required this.child});

  @override
  State<PageGate> createState() => _PageGateState();
}

class _PageGateState extends State<PageGate> {
  /// Avisos represados, um por controlador.
  final _pending = <Type, VoidCallback>{};

  @override
  void didUpdateWidget(PageGate old) {
    super.didUpdateWidget(old);
    if (!widget.active || _pending.isEmpty) return;
    final run = [..._pending.values];
    _pending.clear();
    for (final notify in run) {
      notify();
    }
  }

  Widget _gate<T extends ChangeNotifier>(T value, Widget child) =>
      InheritedProvider<T>.value(
        value: value,
        startListening: (element, v) {
          void onChange() {
            if (widget.active) {
              element.markNeedsNotifyDependents();
            } else {
              _pending[T] = element.markNeedsNotifyDependents;
            }
          }

          v.addListener(onChange);
          return () {
            v.removeListener(onChange);
            _pending.remove(T);
          };
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    var child = widget.child;
    try {
      child = _gate(
        Provider.of<SharedController>(context, listen: false),
        child,
      );
    } on ProviderNotFoundException {
      // Sem despesas compartilhadas nesta árvore (ex.: testes).
    }
    return _gate(Provider.of<FinanceController>(context, listen: false), child);
  }
}
