import 'package:flutter/material.dart';

import '../../../data/cloud/api_client.dart';

/// Interruptor do dono: "forçar atualização". Quando ligado, os usuários numa
/// versão antiga recarregam o app sozinhos na próxima checagem (em até ~5 min),
/// sem precisar fazer nada. Desliga sozinho a cada novo deploy do servidor.
class ForceUpdateCard extends StatefulWidget {
  final ApiClient api;
  const ForceUpdateCard({super.key, required this.api});

  @override
  State<ForceUpdateCard> createState() => _ForceUpdateCardState();
}

class _ForceUpdateCardState extends State<ForceUpdateCard> {
  bool? _on; // null enquanto carrega
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.get('admin/force-update');
      if (mounted) setState(() => _on = r['force'] == true);
    } catch (_) {
      if (mounted) setState(() => _on = false);
    }
  }

  Future<void> _set(bool v) async {
    setState(() => _busy = true);
    try {
      final r = await widget.api.post('admin/force-update', {'on': v});
      if (!mounted) return;
      setState(() => _on = r['force'] == true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            v
                ? 'Forçar atualização ligado: usuários desatualizados vão '
                      'recarregar sozinhos.'
                : 'Forçar atualização desligado.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {}); // mantém o estado anterior do switch
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Não deu para alterar: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.system_update_alt, color: c.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Forçar atualização dos usuários',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Faz quem está numa versão antiga recarregar sozinho em até '
                    '5 minutos. Desligue depois que todos atualizarem (desliga '
                    'sozinho a cada novo deploy).',
                    style: TextStyle(fontSize: 12, color: c.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (_on == null || _busy)
              const SizedBox(
                width: 40,
                height: 24,
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else
              Switch(
                key: const ValueKey('force-update-switch'),
                value: _on!,
                onChanged: _busy ? null : _set,
              ),
          ],
        ),
      ),
    );
  }
}
