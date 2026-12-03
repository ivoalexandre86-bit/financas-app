// Microfone e redução de fotos no navegador (só na versão web). Fora da web,
// o áudio não é gravado aqui (dá para escolher um arquivo de áudio) e a foto
// vai como está.
export 'media/media_capture_stub.dart'
    if (dart.library.js_interop) 'media/media_capture_web.dart';
