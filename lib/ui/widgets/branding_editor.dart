import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/finance_controller.dart';
import '../appearance.dart';
import '../branding.dart';
import '../theme.dart';
import 'common.dart';

/// Identidade visual do usuário (logo, título e subtítulo), como no
/// sistema de cadastros de logística, mas valendo só para quem configurou.
class BrandingEditor extends StatefulWidget {
  const BrandingEditor({super.key});

  @override
  State<BrandingEditor> createState() => _BrandingEditorState();
}

class _BrandingEditorState extends State<BrandingEditor> {
  late Branding saved;
  String? logo;
  final title = TextEditingController();
  final subtitle = TextEditingController();
  bool saving = false;
  bool loadingImage = false;

  @override
  void initState() {
    super.initState();
    _reset();
    title.addListener(_changed);
    subtitle.addListener(_changed);
  }

  void _changed() => setState(() {});

  void _reset() {
    saved = Branding.fromSettings(
      context.read<FinanceController>().data.settings,
    );
    logo = saved.logo;
    title.text = saved.title ?? '';
    subtitle.text = saved.subtitle ?? '';
  }

  @override
  void dispose() {
    title.dispose();
    subtitle.dispose();
    super.dispose();
  }

  Branding get _form => Branding(
    logo: logo,
    title: title.text.trim().isEmpty ? null : title.text.trim(),
    subtitle: subtitle.text.trim().isEmpty ? null : subtitle.text.trim(),
  );

  bool get _dirty => _form != saved;

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Logo',
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'gif'],
    );
    if (file == null || !mounted) return;
    setState(() => loadingImage = true);
    try {
      final bytes = await file.xFile.readAsBytes();
      final b64 = await logoToBase64(bytes);
      if (!mounted) return;
      setState(() => logo = b64);
    } catch (e) {
      if (mounted) {
        showMessage(context, 'Não consegui ler a imagem: $e', error: true);
      }
    } finally {
      if (mounted) setState(() => loadingImage = false);
    }
  }

  Future<void> _save() async {
    final fc = context.read<FinanceController>();
    final f = _form;
    setState(() => saving = true);
    final s = fc.data.settings.copyWith(
      brandLogo: f.logo,
      removeBrandLogo: f.logo == null,
      brandTitle: title.text,
      brandSubtitle: subtitle.text,
    );
    await fc.saveSettings(s);
    rememberBranding(Branding.fromSettings(s)).ignore();
    if (!mounted) return;
    setState(() {
      saving = false;
      saved = Branding.fromSettings(s);
    });
    showMessage(context, 'Identidade visual salva.');
  }

  @override
  Widget build(BuildContext context) {
    final look = Appearance.fromSettings(
      context.watch<FinanceController>().data.settings,
    );
    final light = look.resolve(dark: false);
    final dark = look.resolve(dark: true);
    final form = _form;
    final label = context.text.labelLarge?.copyWith(
      fontWeight: FontWeight.w700,
      color: context.colors.onSurfaceVariant,
    );
    final bytes = form.logoBytes;

    Widget preview(Color bg, Color fg, Color badge) => Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: BrandMark(
        branding: form,
        textColor: fg,
        badgeColor: badge,
        badgeInk: inkOn(badge),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Logo e título no menu e na tela de entrada. Vale só para você '
          '(cada usuário tem a sua).',
          style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
        ),
        const SizedBox(height: 10),
        Text('Logo e título', style: label),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            SizedBox(
              width: 230,
              child: preview(light.primary, inkOn(light.primary), light.accent),
            ),
            SizedBox(
              width: 230,
              child: preview(
                const Color(0xFF081424),
                Colors.white,
                dark.accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 120,
              height: 80,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: context.colors.outlineVariant),
                borderRadius: BorderRadius.circular(10),
                color: context.colors.surfaceContainerHighest.withValues(
                  alpha: 0.4,
                ),
              ),
              child: loadingImage
                  ? const CircularProgressIndicator()
                  : bytes == null
                  ? Text('Nenhuma imagem', style: context.text.bodySmall)
                  : Padding(
                      padding: const EdgeInsets.all(6),
                      child: Image.memory(bytes, fit: BoxFit.contain),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Logo',
                    style: context.text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Aparece ao lado do título no menu e na tela de entrada. '
                    'PNG com fundo transparente fica melhor.',
                    style: context.text.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('brand-pick-logo'),
                        onPressed: loadingImage ? null : _pick,
                        icon: const Icon(Icons.upload, size: 18),
                        label: Text(
                          logo == null ? 'Escolher imagem' : 'Trocar imagem',
                        ),
                      ),
                      if (logo != null)
                        TextButton.icon(
                          key: const ValueKey('brand-remove-logo'),
                          onPressed: () => setState(() => logo = null),
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: const Text('Remover'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('brand-title'),
                controller: title,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: 'Título',
                  hintText: defaultBrandTitle,
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const ValueKey('brand-subtitle'),
                controller: subtitle,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: 'Subtítulo',
                  hintText: 'opcional',
                  counterText: '',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (_dirty)
              TextButton(
                onPressed: () => setState(_reset),
                child: const Text('Desfazer'),
              ),
            const SizedBox(width: 8),
            FilledButton(
              key: const ValueKey('brand-save'),
              onPressed: !_dirty || saving ? null : _save,
              child: Text(saving ? 'Salvando…' : 'Salvar'),
            ),
          ],
        ),
      ],
    );
  }
}
