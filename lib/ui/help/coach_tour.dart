import 'package:flutter/material.dart';

/// Um passo do "Mostrar na tela": vai para o destino [goto] (id do menu, se
/// houver), destaca o elemento de âncora [anchor] (id registrado por
/// [HelpAnchor], se houver) e mostra [text]. Sem âncora na tela, o balão
/// aparece centralizado — nunca quebra.
class TourStep {
  final String? goto;
  final String? anchor;
  final String text;
  const TourStep({this.goto, this.anchor, required this.text});
}

/// Registro global de âncoras do "Mostrar na tela": id do ponto -> GlobalKey do
/// elemento montado agora. [HelpAnchor] registra ao montar e remove ao sair.
final Map<String, GlobalKey> helpAnchors = {};

/// Envolve um elemento para o tour conseguir destacá-lo pelo [id].
class HelpAnchor extends StatefulWidget {
  final String id;
  final Widget child;
  const HelpAnchor({super.key, required this.id, required this.child});

  @override
  State<HelpAnchor> createState() => _HelpAnchorState();
}

class _HelpAnchorState extends State<HelpAnchor> {
  final _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    helpAnchors[widget.id] = _key;
  }

  @override
  void dispose() {
    if (helpAnchors[widget.id] == _key) helpAnchors.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.child);
}

/// Mostra o passo a passo na tela: destaca os elementos reais, um a um, com
/// "Anterior / Próximo / Sair", navegando entre as telas pelo [onNavigate].
/// É só demonstração: nada é alterado.
Future<void> runCoachTour(
  BuildContext context,
  List<TourStep> steps, {
  required void Function(String id) onNavigate,
  String? subtitle,
}) async {
  if (steps.isEmpty) return;
  final overlay = Overlay.of(context);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _CoachOverlay(
      steps: steps,
      subtitle: subtitle,
      onNavigate: onNavigate,
      onDone: () => entry.remove(),
    ),
  );
  overlay.insert(entry);
}

class _CoachOverlay extends StatefulWidget {
  final List<TourStep> steps;
  final String? subtitle;
  final void Function(String id) onNavigate;
  final VoidCallback onDone;
  const _CoachOverlay({
    required this.steps,
    required this.subtitle,
    required this.onNavigate,
    required this.onDone,
  });

  @override
  State<_CoachOverlay> createState() => _CoachOverlayState();
}

class _CoachOverlayState extends State<_CoachOverlay> {
  int _i = 0;
  Rect? _rect;

  @override
  void initState() {
    super.initState();
    _apply(_i, navigate: true);
  }

  TourStep get _step => widget.steps[_i];

  /// Vai para o passo [i]: navega (se tiver destino) e, depois de a tela montar,
  /// calcula o retângulo da âncora para destacar.
  void _apply(int i, {bool navigate = false}) {
    final step = widget.steps[i];
    if (navigate && step.goto != null) widget.onNavigate(step.goto!);
    // Deixa a tela nova montar antes de medir a âncora.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 280));
      if (!mounted) return;
      setState(() => _rect = _anchorRect(step.anchor));
    });
  }

  Rect? _anchorRect(String? id) {
    if (id == null) return null;
    final ctx = helpAnchors[id]?.currentContext;
    final box = ctx?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    final pos = box.localToGlobal(Offset.zero);
    final rect = pos & box.size;
    // Só vale se está visível na janela.
    final screen = Offset.zero & MediaQuery.of(context).size;
    return rect.overlaps(screen) ? rect : null;
  }

  void _go(int to) {
    if (to < 0 || to >= widget.steps.length) return;
    setState(() {
      _i = to;
      _rect = null;
    });
    _apply(to, navigate: true);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final last = _i == widget.steps.length - 1;
    final rect = _rect;
    final spot = rect?.inflate(6);
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Escurece a tela e recorta um buraco no elemento destacado.
          Positioned.fill(
            child: GestureDetector(
              onTap: () {},
              child: CustomPaint(
                painter: _SpotlightPainter(spot),
              ),
            ),
          ),
          if (spot != null)
            Positioned.fromRect(
              rect: spot,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
            ),
          _balloon(size, spot, last),
        ],
      ),
    );
  }

  Widget _balloon(Size size, Rect? spot, bool last) {
    const balloonW = 340.0;
    final left = ((size.width - balloonW) / 2).clamp(12.0, size.width - balloonW - 12);
    double top;
    if (spot == null) {
      top = (size.height - 220) / 2;
    } else if (spot.bottom + 180 < size.height) {
      top = spot.bottom + 12;
    } else {
      top = (spot.top - 190).clamp(40.0, size.height - 200);
    }
    final c = Theme.of(context).colorScheme;
    return Positioned(
      left: left,
      top: top,
      width: balloonW,
      child: Material(
        color: c.surface,
        elevation: 8,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${widget.subtitle ?? 'Passo a passo'} · passo ${_i + 1} de ${widget.steps.length}',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Text(_step.text, style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 10),
              Row(
                children: [
                  TextButton(
                    onPressed: _i > 0 ? () => _go(_i - 1) : null,
                    child: const Text('Anterior'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: widget.onDone,
                    child: const Text('Sair'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    key: const ValueKey('coach-next'),
                    onPressed: last ? widget.onDone : () => _go(_i + 1),
                    child: Text(last ? 'Concluir' : 'Próximo'),
                  ),
                ],
              ),
              Text(
                'Só demonstração: nada é alterado.',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  final Rect? spot;
  const _SpotlightPainter(this.spot);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black.withValues(alpha: 0.6);
    final full = Offset.zero & size;
    if (spot == null) {
      canvas.drawRect(full, paint);
      return;
    }
    final hole = RRect.fromRectAndRadius(spot!, const Radius.circular(12));
    final path = Path.combine(
      PathOperation.difference,
      Path()..addRect(full),
      Path()..addRRect(hole),
    );
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SpotlightPainter old) => old.spot != spot;
}
