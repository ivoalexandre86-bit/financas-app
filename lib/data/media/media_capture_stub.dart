import 'dart:typed_data';

/// Gravador de áudio do aparelho.
class AudioRecorder {
  /// Este aparelho grava áudio pelo app.
  bool get supported => false;

  /// Pede o microfone e começa a gravar. Falso se não deu.
  Future<bool> start() async => false;

  /// Para e devolve (bytes, tipo do áudio), ou nulo se nada foi gravado.
  Future<(Uint8List, String)?> stop() async => null;

  void cancel() {}
}

/// Reduz a foto para no máximo [maxSide] px no maior lado, em JPEG. Fora
/// da web devolve a foto como está.
Future<(Uint8List, String)> shrinkImage(
  Uint8List bytes,
  String mimeType, {
  int maxSide = 1600,
  double quality = 0.8,
}) async => (bytes, mimeType);
