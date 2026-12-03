import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

JSObject get _window => globalContext;

JSObject _new(String ctor, [List<JSAny?> args = const []]) =>
    (_window[ctor] as JSFunction).callAsConstructorVarArgs<JSObject>(args);

JSObject _obj(Map<String, Object?> m) {
  final o = JSObject();
  m.forEach((k, v) {
    o[k] = switch (v) {
      final String s => s.toJS,
      final bool b => b.toJS,
      final num n => n.toJS,
      final JSAny a => a,
      _ => null,
    };
  });
  return o;
}

Future<Uint8List> _blobBytes(JSObject blob) async {
  final buf = await (blob.callMethod<JSPromise<JSArrayBuffer>>(
    'arrayBuffer'.toJS,
  )).toDart;
  return buf.toDart.asUint8List();
}

/// Gravador de áudio do navegador (MediaRecorder).
class AudioRecorder {
  JSObject? _stream;
  JSObject? _recorder;
  final _chunks = <JSAny>[];
  Completer<void>? _stopped;
  String _type = 'audio/webm';

  bool get supported {
    try {
      final nav = _window['navigator'] as JSObject?;
      return _window.has('MediaRecorder') &&
          nav != null &&
          nav.has('mediaDevices');
    } catch (_) {
      return false;
    }
  }

  static const _candidates = [
    'audio/webm;codecs=opus',
    'audio/webm',
    'audio/mp4',
    'audio/ogg;codecs=opus',
  ];

  Future<bool> start() async {
    if (!supported) return false;
    try {
      final devices =
          (_window['navigator'] as JSObject)['mediaDevices'] as JSObject;
      _stream = await devices
          .callMethod<JSPromise<JSObject>>(
            'getUserMedia'.toJS,
            _obj({'audio': true}),
          )
          .toDart;
      final ctor = _window['MediaRecorder'] as JSObject;
      String? type;
      for (final c in _candidates) {
        final ok = ctor.callMethod<JSBoolean>('isTypeSupported'.toJS, c.toJS);
        if (ok.toDart) {
          type = c;
          break;
        }
      }
      _recorder = _new('MediaRecorder', [
        _stream,
        if (type != null) _obj({'mimeType': type}),
      ]);
      _type = (_recorder!['mimeType'] as JSString?)?.toDart ?? type ?? '';
      if (_type.isEmpty) _type = 'audio/webm';
      _chunks.clear();
      _stopped = Completer<void>();
      _recorder!['ondataavailable'] = ((JSObject e) {
        final data = e['data'];
        if (data != null) _chunks.add(data);
      }).toJS;
      _recorder!['onstop'] = ((JSAny? _) {
        if (!(_stopped?.isCompleted ?? true)) _stopped!.complete();
      }).toJS;
      _recorder!.callMethod('start'.toJS);
      return true;
    } catch (_) {
      _release();
      return false;
    }
  }

  Future<(Uint8List, String)?> stop() async {
    final r = _recorder;
    if (r == null) return null;
    try {
      r.callMethod('stop'.toJS);
      await _stopped!.future.timeout(const Duration(seconds: 5));
      final blob = _new('Blob', [
        _chunks.toJS,
        _obj({'type': _type}),
      ]);
      final bytes = await _blobBytes(blob);
      return bytes.isEmpty ? null : (bytes, _type);
    } catch (_) {
      return null;
    } finally {
      _release();
    }
  }

  void cancel() {
    try {
      _recorder?.callMethod('stop'.toJS);
    } catch (_) {}
    _release();
  }

  void _release() {
    try {
      final tracks = _stream?.callMethod<JSArray<JSObject>>('getTracks'.toJS);
      for (final t in tracks?.toDart ?? const <JSObject>[]) {
        t.callMethod('stop'.toJS);
      }
    } catch (_) {}
    _stream = null;
    _recorder = null;
  }
}

/// Reduz a foto para no máximo [maxSide] px no maior lado, em JPEG (fotos
/// do celular passam de 4 MB; o cupom continua legível). PDF e falhas
/// devolvem o original.
Future<(Uint8List, String)> shrinkImage(
  Uint8List bytes,
  String mimeType, {
  int maxSide = 1600,
  double quality = 0.8,
}) async {
  if (!mimeType.startsWith('image/')) return (bytes, mimeType);
  try {
    final blob = _new('Blob', [
      [bytes.toJS].toJS,
      _obj({'type': mimeType}),
    ]);
    final bitmap = await _window
        .callMethod<JSPromise<JSObject>>('createImageBitmap'.toJS, blob)
        .toDart;
    final w = (bitmap['width'] as JSNumber).toDartInt;
    final h = (bitmap['height'] as JSNumber).toDartInt;
    if (w <= 0 || h <= 0) return (bytes, mimeType);
    final scale = (w > h ? w : h) > maxSide ? maxSide / (w > h ? w : h) : 1.0;
    final tw = (w * scale).round();
    final th = (h * scale).round();
    final doc = _window['document'] as JSObject;
    final canvas = doc.callMethod<JSObject>(
      'createElement'.toJS,
      'canvas'.toJS,
    );
    canvas['width'] = tw.toJS;
    canvas['height'] = th.toJS;
    final ctx = canvas.callMethod<JSObject>('getContext'.toJS, '2d'.toJS);
    ctx.callMethodVarArgs('drawImage'.toJS, [
      bitmap,
      0.toJS,
      0.toJS,
      tw.toJS,
      th.toJS,
    ]);
    final done = Completer<JSObject?>();
    canvas.callMethodVarArgs('toBlob'.toJS, [
      ((JSObject? b) => done.complete(b)).toJS,
      'image/jpeg'.toJS,
      quality.toJS,
    ]);
    final out = await done.future.timeout(const Duration(seconds: 10));
    if (out == null) return (bytes, mimeType);
    final small = await _blobBytes(out);
    // Já era pequena e em JPEG: fica a original.
    if (small.length >= bytes.length && mimeType == 'image/jpeg') {
      return (bytes, mimeType);
    }
    return (small, 'image/jpeg');
  } catch (_) {
    return (bytes, mimeType);
  }
}
