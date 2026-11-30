import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models/entities.dart' show AppSettings;

const defaultBrandTitle = 'Finanças';

/// Identidade visual de um usuário (como a do sistema de cadastros de
/// logística, mas cada usuário tem a sua): logo, título e subtítulo.
@immutable
class Branding {
  final String? logo; // PNG em base64
  final String? title;
  final String? subtitle;
  const Branding({this.logo, this.title, this.subtitle});

  factory Branding.fromSettings(AppSettings s) => Branding(
    logo: s.brandLogo,
    title: s.brandTitle,
    subtitle: s.brandSubtitle,
  );

  String get shownTitle =>
      (title ?? '').trim().isEmpty ? defaultBrandTitle : title!.trim();
  String? get shownSubtitle =>
      (subtitle ?? '').trim().isEmpty ? null : subtitle!.trim();

  Uint8List? get logoBytes {
    if (logo == null || logo!.isEmpty) return null;
    try {
      return base64Decode(logo!);
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> toJson() => {
    'logo': logo,
    'title': title,
    'subtitle': subtitle,
  };

  factory Branding.fromJson(Map<String, Object?> j) => Branding(
    logo: j['logo'] as String?,
    title: j['title'] as String?,
    subtitle: j['subtitle'] as String?,
  );

  @override
  bool operator ==(Object other) =>
      other is Branding &&
      other.logo == logo &&
      other.title == title &&
      other.subtitle == subtitle;

  @override
  int get hashCode => Object.hash(logo, title, subtitle);
}

const _cacheKey = 'branding.last';

/// Guarda neste aparelho a identidade do último usuário que entrou, para a
/// tela de entrada já abrir com a logo e o título dele.
Future<void> rememberBranding(Branding b) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    if (b == const Branding()) {
      await prefs.remove(_cacheKey);
    } else {
      await prefs.setString(_cacheKey, jsonEncode(b.toJson()));
    }
  } catch (_) {}
}

Future<Branding> lastBranding() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null) return const Branding();
    return Branding.fromJson(Map<String, Object?>.from(jsonDecode(raw) as Map));
  } catch (_) {
    return const Branding();
  }
}

/// Reduz a imagem para no máximo [maxDim] px e devolve PNG em base64.
Future<String> logoToBase64(Uint8List bytes, {int maxDim = 256}) async {
  final probe = await ui.instantiateImageCodec(bytes);
  final first = (await probe.getNextFrame()).image;
  final w = first.width, h = first.height;
  first.dispose();
  ui.Image img;
  if (w <= maxDim && h <= maxDim) {
    img = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
  } else {
    final scale = maxDim / (w > h ? w : h);
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: (w * scale).round(),
      targetHeight: (h * scale).round(),
    );
    img = (await codec.getNextFrame()).image;
  }
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  if (data == null) throw StateError('Não consegui ler a imagem.');
  return base64Encode(data.buffer.asUint8List());
}

/// Logo (ou o ícone padrão) + título e subtítulo.
class BrandMark extends StatelessWidget {
  final Branding branding;
  final Color textColor;

  /// Fundo do ícone padrão quando não há logo.
  final Color badgeColor;
  final Color badgeInk;
  final double size;
  final double titleSize;
  const BrandMark({
    super.key,
    required this.branding,
    required this.textColor,
    required this.badgeColor,
    required this.badgeInk,
    this.size = 30,
    this.titleSize = 18,
  });

  @override
  Widget build(BuildContext context) {
    final bytes = branding.logoBytes;
    final sub = branding.shownSubtitle;
    return Row(
      key: const ValueKey('brand-mark'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (bytes != null)
          SizedBox(
            height: size,
            width: size * 1.6,
            child: Image.memory(
              bytes,
              key: const ValueKey('brand-logo'),
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              gaplessPlayback: true,
            ),
          )
        else
          CircleAvatar(
            radius: size / 2,
            backgroundColor: badgeColor,
            child: Icon(
              Icons.account_balance_wallet,
              size: size * 0.55,
              color: badgeInk,
            ),
          ),
        SizedBox(width: size / 3),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                branding.shownTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textColor,
                  fontSize: titleSize,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
              if (sub != null)
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textColor.withValues(alpha: 0.75),
                    fontSize: titleSize * 0.62,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
