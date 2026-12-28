import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Um passo do "Mostrar na tela": vai para o destino [goto] (id do menu, se
/// houver), abre o formulário de demonstração [open], leva o cursor até o
/// primeiro alvo de [targets] que estiver visível e mostra [text]. Sem alvo
/// na tela, o balão aparece centralizado — nunca quebra.
///
/// Formas de alvo: `key:` (ValueKey de texto), `prefix:` (começo da ValueKey),
/// `tip:` (dica do botão), `label:` (nome do campo), `text:` (texto exato),
/// `button:` (texto exato, só dentro de um botão ou aba),
/// `fab:` (botão flutuante) e `anchor:` ([HelpAnchor]).
class TourStep {
  final String? goto;
  final List<String> targets;
  final String text;

  /// Exemplo concreto mostrado no balão.
  final String? example;

  /// Texto digitado, letra a letra, no campo do alvo. Só em telas abertas
  /// por [open], que são descartadas no fim.
  final String? type;

  /// Formulário de demonstração. Passos seguidos com o mesmo [open] usam a
  /// mesma tela; nada do que aparece nela é salvo.
  final WidgetBuilder? open;

  /// Mostra o toque do cursor no alvo.
  final bool tap;
  const TourStep({
    this.goto,
    this.targets = const [],
    required this.text,
    this.example,
    this.type,
    this.open,
    this.tap = true,
  });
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

/// Procura o alvo [target] entre os elementos à mostra em [root].
Element? findTourTarget(Element root, String target) {
  final sep = target.indexOf(':');
  final kind = target.substring(0, sep), value = target.substring(sep + 1);
  if (kind == 'anchor') {
    return helpAnchors[value]?.currentContext as Element?;
  }
  bool matches(Element e, Widget w) => switch (kind) {
    'key' => w.key == ValueKey<String>(value),
    'prefix' => switch (w.key) {
      ValueKey<String>(value: final k) => k.startsWith(value),
      _ => false,
    },
    'tip' => w is Tooltip && w.message == value,
    'label' => w is InputDecorator && w.decoration.labelText == value,
    'text' => w is Text && w.data == value,
    'button' => w is Text && w.data == value && _buttonOf(e) != null,
    'fab' => w is FloatingActionButton,
    _ => false,
  };
  Element? found;
  void visit(Element e) {
    if (found != null || e.widget is _CoachOverlay) return;
    if (matches(e, e.widget)) {
      final box = e.findRenderObject();
      if (box is RenderBox &&
          box.attached &&
          box.hasSize &&
          !box.size.isEmpty) {
        found = e;
        return;
      }
    }
    // Só o que está à mostra: pula abas e telas escondidas por baixo.
    e.debugVisitOnstageChildren(visit);
  }

  visit(root);
  final hit = found;
  if (hit == null || (kind != 'text' && kind != 'button')) return hit;
  // Texto de um botão ou aba: destaca o botão inteiro.
  return _buttonOf(hit) ?? hit;
}

/// Botão ou aba em volta de [e].
Element? _buttonOf(Element e) {
  Element? button;
  var depth = 0;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is ButtonStyleButton || w is FloatingActionButton || w is Tab) {
      button = a;
      return false;
    }
    return ++depth < 60;
  });
  return button;
}

/// Mostra o passo a passo na tela: um cursor vai até os elementos reais, um a
/// um, com "Anterior / Próximo / Sair", navegando entre as telas pelo
/// [onNavigate]. É só demonstração: nada é alterado.
Future<void> runCoachTour(
  BuildContext context,
  List<TourStep> steps, {
  required void Function(String id) onNavigate,
  String? subtitle,
}) async {
  if (steps.isEmpty) return;
  final overlay = Overlay.of(context);
  final navigator = Navigator.of(context);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _CoachOverlay(
      steps: steps,
      subtitle: subtitle,
      navigator: navigator,
      onNavigate: onNavigate,
      onDone: () => entry.remove(),
    ),
  );
  overlay.insert(entry);
}

class _CoachOverlay extends StatefulWidget {
  final List<TourStep> steps;
  final String? subtitle;
  final NavigatorState navigator;
  final void Function(String id) onNavigate;
  final VoidCallback onDone;
  const _CoachOverlay({
    required this.steps,
    required this.subtitle,
    required this.navigator,
    required this.onNavigate,
    required this.onDone,
  });

  @override
  State<_CoachOverlay> createState() => _CoachOverlayState();
}

class _CoachOverlayState extends State<_CoachOverlay>
    with TickerProviderStateMixin {
  int _i = 0;

  /// Muda a cada passo: o que ainda roda do passo anterior para.
  int _run = 0;
  Rect? _rect;

  late final _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
  );
  Offset? _from, _to;

  /// Tela de demonstração aberta agora.
  Route<void>? _demo;
  WidgetBuilder? _demoBuilder;
  final _demoKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _play();
    });
  }

  @override
  void dispose() {
    _run++;
    _move.dispose();
    _press.dispose();
    final demo = _demo;
    if (demo != null) {
      // Fora do desmonte: o Navigator não pode mudar durante ele.
      WidgetsBinding.instance.addPostFrameCallback((_) => _remove(demo));
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.dispose();
  }

  TourStep get _step => widget.steps[_i];

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _remove(Route<void> r) {
    if (widget.navigator.mounted && r.isActive) widget.navigator.removeRoute(r);
  }

  void _setDemo(WidgetBuilder? open) {
    final current = _demo;
    if (open == _demoBuilder && (open == null || current?.isActive == true)) {
      return;
    }
    if (current != null) _remove(current);
    _demo = null;
    _demoBuilder = open;
    if (open == null) return;
    // Sem foco: não abre o teclado do celular.
    final route = PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (c, _, _) => ExcludeFocus(
        child: KeyedSubtree(key: _demoKey, child: open(c)),
      ),
    );
    _demo = route;
    widget.navigator.push(route);
  }

  Future<void> _wait(int ms) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Apresenta o passo atual: abre a tela, acha o alvo, leva o cursor até
  /// ele, toca e digita o exemplo.
  Future<void> _play() async {
    final run = ++_run;
    bool stale() => !mounted || run != _run;
    final step = _step;
    _press.reset();
    _setDemo(step.open);
    if (step.goto != null && step.open == null) widget.onNavigate(step.goto!);
    await _wait(320);
    if (stale()) return;

    Element? el;
    for (var i = 0; i < 8 && step.targets.isNotEmpty; i++) {
      el = _find(step.targets);
      if (el != null) break;
      // Tela longa: o alvo pode estar mais abaixo.
      if (i > 0) _scrollPage();
      await _wait(120);
      if (stale()) return;
    }
    if (el != null && _clipped(el)) {
      await Scrollable.ensureVisible(
        el,
        alignment: 0.35,
        duration: const Duration(milliseconds: 250),
      );
      if (stale()) return;
      await _wait(60);
      if (stale()) return;
    }
    final rect = el == null ? null : _rectOf(el);
    if (rect == null) {
      setState(() => _rect = null);
      return;
    }
    setState(() {
      _rect = rect;
      _from = _to ?? MediaQuery.sizeOf(context).center(Offset.zero);
      // Alvo alto (lista, menu): aponta para o começo dele.
      _to = Offset(rect.center.dx, rect.top + math.min(rect.height / 2, 60));
    });
    if (_still) {
      _move.value = 1;
    } else {
      await _move.forward(from: 0).orCancel.catchError((_) {});
      if (stale()) return;
      if (step.tap) {
        await _press.forward(from: 0).orCancel.catchError((_) {});
        if (stale()) return;
      }
    }
    if (step.type != null && step.open != null) {
      await _typeInto(el!, step.type!, stale);
    }
  }

  /// Onde procurar: a tela de demonstração ou o app inteiro.
  Element? get _scope => _demo == null
      ? WidgetsBinding.instance.rootElement
      : _demoKey.currentContext as Element?;

  Element? _find(List<String> targets) {
    final scope = _scope;
    if (scope == null) return null;
    for (final t in targets) {
      final e = findTourTarget(scope, t);
      if (e != null) return e;
    }
    return null;
  }

  /// O alvo não está inteiro dentro de alguma área de rolagem dele.
  bool _clipped(Element el) {
    final box = el.findRenderObject()! as RenderBox;
    final b = box.localToGlobal(Offset.zero) & box.size;
    var list = Scrollable.maybeOf(el);
    while (list != null) {
      final view = list.context.findRenderObject();
      if (view is RenderBox) {
        final a = view.localToGlobal(Offset.zero) & view.size;
        final out = axisDirectionToAxis(list.axisDirection) == Axis.vertical
            ? b.top < a.top || b.bottom > a.bottom
            : b.left < a.left || b.right > a.right;
        if (out) return true;
      }
      list = Scrollable.maybeOf(list.context);
    }
    return false;
  }

  /// Desce a lista principal da tela (a maior), para montar o que está
  /// mais abaixo.
  void _scrollPage() {
    ScrollableState? list;
    var area = 0.0;
    void visit(Element e) {
      if (e.widget is _CoachOverlay) return;
      if (e case StatefulElement(state: final ScrollableState s)
          when s.axisDirection == AxisDirection.down) {
        final box = e.findRenderObject();
        if (box is RenderBox && box.hasSize) {
          final size = box.size.width * box.size.height;
          if (size > area && s.position.maxScrollExtent > 0) {
            area = size;
            list = s;
          }
        }
      }
      e.debugVisitOnstageChildren(visit);
    }

    _scope?.debugVisitOnstageChildren(visit);
    final p = list?.position;
    if (p == null) return;
    p.jumpTo(math.min(p.pixels + 320, p.maxScrollExtent));
  }

  Rect? _rectOf(Element el) {
    if (!el.mounted) return null;
    final box = el.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final rect = box.localToGlobal(Offset.zero) & box.size;
    // Só vale se está visível na janela.
    return rect.overlaps(screen) ? rect.intersect(screen) : null;
  }

  Future<void> _typeInto(Element el, String text, bool Function() stale) async {
    EditableText? field;
    void visit(Element e) {
      if (field != null) return;
      if (e.widget case final EditableText w) {
        field = w;
        return;
      }
      e.visitChildren(visit);
    }

    visit(el);
    final c = field?.controller;
    if (c == null) return;
    for (var n = _still ? text.length : 1; n <= text.length; n++) {
      c.text = text.substring(0, n);
      if (!_still) await _wait(70);
      if (stale()) return;
    }
  }

  void _go(int to) {
    if (to < 0 || to >= widget.steps.length) return;
    setState(() {
      _i = to;
      _rect = null;
    });
    _play();
  }

  @override
  Widget build(BuildContext context) {
    final spot = _rect?.inflate(6);
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Escurece a tela e recorta um buraco no elemento destacado.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: CustomPaint(
                painter: _SpotlightPainter(
                  spot,
                  Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: SafeArea(
              child: CustomSingleChildLayout(
                delegate: _BalloonLayout(
                  spot?.shift(-MediaQuery.paddingOf(context).topLeft),
                ),
                child: _balloon(),
              ),
            ),
          ),
          if (_rect != null && _to != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_move, _press]),
                  builder: (_, _) => CustomPaint(
                    key: const ValueKey('coach-cursor'),
                    painter: _CursorPainter(
                      at: Offset.lerp(
                        _from,
                        _to,
                        Curves.easeInOutCubic.transform(_move.value),
                      )!,
                      press: _press.value,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _balloon() {
    final last = _i == widget.steps.length - 1;
    final c = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Material(
      color: c.surface,
      elevation: 8,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LinearProgressIndicator(
              value: (_i + 1) / widget.steps.length,
              minHeight: 4,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${widget.subtitle ?? 'Passo a passo'} · passo '
                          '${_i + 1} de ${widget.steps.length}',
                          style: text.labelSmall?.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('coach-replay'),
                        tooltip: 'Repetir este passo',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.replay, size: 18),
                        onPressed: _play,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(_step.text, style: text.bodyMedium),
                  if (_step.example case final ex?) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: c.secondaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Exemplo: $ex',
                        style: text.bodySmall?.copyWith(
                          color: c.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  // Quebra a linha se a letra do sistema for grande.
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.end,
                    children: [
                      TextButton(
                        key: const ValueKey('coach-back'),
                        onPressed: _i > 0 ? () => _go(_i - 1) : null,
                        child: const Text('Anterior'),
                      ),
                      TextButton(
                        key: const ValueKey('coach-exit'),
                        onPressed: widget.onDone,
                        child: const Text('Sair'),
                      ),
                      FilledButton(
                        key: const ValueKey('coach-next'),
                        onPressed: last ? widget.onDone : () => _go(_i + 1),
                        child: Text(last ? 'Concluir' : 'Próximo'),
                      ),
                    ],
                  ),
                  Text(
                    'Só demonstração: nada é salvo.',
                    style: text.labelSmall?.copyWith(color: c.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Põe o balão onde não cobre o alvo: abaixo, acima, ao lado ou, sem espaço,
/// no rodapé.
class _BalloonLayout extends SingleChildLayoutDelegate {
  final Rect? spot;
  const _BalloonLayout(this.spot);

  static const _gap = 28.0, _edge = 12.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(
    maxWidth: math.min(360, c.maxWidth - 2 * _edge),
    maxHeight: c.maxHeight - 2 * _edge,
  );

  @override
  Offset getPositionForChild(Size size, Size child) {
    double x(double v) =>
        v.clamp(_edge, math.max(_edge, size.width - child.width - _edge));
    double y(double v) =>
        v.clamp(_edge, math.max(_edge, size.height - child.height - _edge));
    final s = spot;
    if (s == null) {
      return Offset(
        (size.width - child.width) / 2,
        (size.height - child.height) / 2,
      );
    }
    final cx = x(s.center.dx - child.width / 2);
    if (s.bottom + _gap + child.height + _edge <= size.height) {
      return Offset(cx, s.bottom + _gap);
    }
    if (s.top - _edge - child.height >= _edge) {
      return Offset(cx, s.top - _edge - child.height);
    }
    if (s.right + _gap + child.width + _edge <= size.width) {
      return Offset(s.right + _gap, y(s.top));
    }
    if (s.left - _edge - child.width >= _edge) {
      return Offset(s.left - _edge - child.width, y(s.top));
    }
    return Offset(cx, y(size.height));
  }

  @override
  bool shouldRelayout(_BalloonLayout old) => old.spot != spot;
}

class _SpotlightPainter extends CustomPainter {
  final Rect? spot;
  final Color color;
  const _SpotlightPainter(this.spot, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black.withValues(alpha: 0.55);
    final full = Offset.zero & size;
    if (spot == null) {
      canvas.drawRect(full, paint);
      return;
    }
    final hole = RRect.fromRectAndRadius(spot!, const Radius.circular(10));
    // Sem Path.combine: na web (CanvasKit) o recorte saía preenchido.
    canvas.drawDRRect(
      RRect.fromRectAndRadius(full.expandToInclude(spot!), Radius.zero),
      hole,
      paint,
    );
    final line = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawRRect(
        hole.inflate(3),
        line
          ..color = color.withValues(alpha: 0.6)
          ..strokeWidth = 5,
      )
      ..drawRRect(
        hole,
        line
          ..color = Colors.white
          ..strokeWidth = 2,
      );
  }

  @override
  bool shouldRepaint(_SpotlightPainter old) =>
      old.spot != spot || old.color != color;
}

/// Seta do mouse com a onda do toque.
class _CursorPainter extends CustomPainter {
  final Offset at;
  final double press;
  final Color color;
  const _CursorPainter({
    required this.at,
    required this.press,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (press > 0 && press < 1) {
      canvas.drawCircle(
        at,
        8 + 26 * press,
        Paint()..color = color.withValues(alpha: 0.6 * (1 - press)),
      );
    }
    // Encolhe um pouco no meio do toque.
    final k = 1.35 * (1 - 0.18 * math.sin(math.pi * press));
    final arrow = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 20)
      ..lineTo(4.8, 15.6)
      ..lineTo(8, 23)
      ..lineTo(11.4, 21.5)
      ..lineTo(8.2, 14.3)
      ..lineTo(14.5, 14.3)
      ..close();
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..scale(k)
      ..drawShadow(arrow, Colors.black, 3, false)
      ..drawPath(arrow, Paint()..color = Colors.white)
      ..drawPath(
        arrow,
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeJoin = StrokeJoin.round,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_CursorPainter old) =>
      old.at != at || old.press != press || old.color != color;
}
