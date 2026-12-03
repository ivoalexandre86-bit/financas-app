import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/cloud/ai_api.dart';
import '../../widgets/common.dart';

/// Abre o comprovante guardado com o lançamento: foto na tela (com zoom),
/// PDF para salvar.
Future<void> showReceiptFile(BuildContext context, String id) async {
  final ai = Provider.of<AiService?>(context, listen: false);
  if (ai == null) return;
  try {
    final (bytes, mime) = await ai.receiptFile(id);
    if (!context.mounted) return;
    if (!mime.startsWith('image/')) {
      await FilePicker.saveFile(
        dialogTitle: 'Salvar comprovante',
        fileName: 'comprovante.pdf',
        bytes: bytes,
        mimeType: mime,
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InteractiveViewer(
                maxScale: 5,
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Salvar'),
                    onPressed: () => FilePicker.saveFile(
                      dialogTitle: 'Salvar comprovante',
                      fileName: 'comprovante.jpg',
                      bytes: bytes,
                      mimeType: mime,
                      type: FileType.custom,
                      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Fechar'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  } catch (e) {
    if (context.mounted) {
      showMessage(context, 'Não consegui abrir o comprovante: $e', error: true);
    }
  }
}
