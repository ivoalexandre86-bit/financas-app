import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../data/cloud/ai_api.dart';
import '../../../data/media_capture.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/establishment.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../nav.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../shared/share_dialog.dart';
import '../transactions/transaction_details_screen.dart';
import '../transactions/transaction_form_screen.dart';
import 'establishments_screen.dart';
import '../../app_shell.dart';

/// Lançar por foto da nota fiscal/cupom, áudio ou link da NFC-e: a IA lê,
/// a tela mostra o que entendeu (loja, CNPJ, itens, possíveis repetidos) e
/// o formulário abre preenchido para conferir. A loja entra no cadastro de
/// estabelecimentos com a categoria confirmada.
class ReceiptCaptureScreen extends StatefulWidget {
  /// Recorder injetável nos testes.
  final AudioRecorder? recorder;
  const ReceiptCaptureScreen({super.key, this.recorder});

  @override
  State<ReceiptCaptureScreen> createState() => _ReceiptCaptureScreenState();
}

enum _Stage { idle, recording, reading, review, saved }

class _ReceiptCaptureScreenState extends State<ReceiptCaptureScreen> {
  late final AudioRecorder recorder = widget.recorder ?? AudioRecorder();
  final text = TextEditingController();
  _Stage stage = _Stage.idle;
  AiReceipt? receipt;

  /// Foto/PDF lido (para guardar como comprovante).
  (Uint8List, String)? file;
  bool keepFile = true;
  String? error;
  bool audioOnServer = true;

  /// Gravação: segundos e o relógio.
  int seconds = 0;
  Timer? timer;

  /// Lançamento salvo (para dividir ou abrir).
  FinTransaction? savedTx;

  static const _maxSeconds = 90;

  static const _types = {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'pdf': 'application/pdf',
  };

  static const _audioTypes = {
    'mp3': 'audio/mpeg',
    'm4a': 'audio/mp4',
    'mp4': 'audio/mp4',
    'ogg': 'audio/ogg',
    'opus': 'audio/ogg',
    'webm': 'audio/webm',
    'wav': 'audio/wav',
    'aac': 'audio/aac',
  };

  AiService? get ai => Provider.of<AiService?>(context, listen: false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final ok = await ai?.audioEnabled() ?? false;
      if (mounted) setState(() => audioOnServer = ok);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    if (stage == _Stage.recording) recorder.cancel();
    text.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
    stage = _Stage.idle;
    receipt = null;
    file = null;
    error = null;
    savedTx = null;
    keepFile = true;
    text.clear();
  });

  Future<void> _read({
    Uint8List? bytes,
    String? mimeType,
    Uint8List? audio,
    String? audioType,
    String? typed,
  }) async {
    final service = ai;
    if (service == null) return;
    setState(() {
      stage = _Stage.reading;
      error = null;
    });
    try {
      final r = await service.readReceipt(
        bytes: bytes,
        mimeType: mimeType,
        audio: audio,
        audioType: audioType,
        text: typed,
      );
      if (!mounted) return;
      setState(() {
        receipt = r;
        stage = _Stage.review;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        stage = _Stage.idle;
        error = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _pickPhoto() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Foto ou PDF da nota fiscal / cupom',
      type: FileType.custom,
      allowedExtensions: _types.keys.toList(),
    );
    if (picked == null || !mounted) return;
    final ext = picked.name.split('.').last.toLowerCase();
    final raw = await picked.xFile.readAsBytes();
    // Foto do celular: reduz antes de mandar (o cupom continua legível).
    final small = await shrinkImage(raw, _types[ext] ?? 'image/jpeg');
    if (!mounted) return;
    file = small;
    await _read(bytes: small.$1, mimeType: small.$2);
  }

  Future<void> _pickAudioFile() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Arquivo de áudio',
      type: FileType.custom,
      allowedExtensions: _audioTypes.keys.toList(),
    );
    if (picked == null || !mounted) return;
    final ext = picked.name.split('.').last.toLowerCase();
    final bytes = await picked.xFile.readAsBytes();
    file = null;
    await _read(audio: bytes, audioType: _audioTypes[ext] ?? 'audio/mpeg');
  }

  /// Pergunta de novo ao servidor se o áudio estava desligado (ex.: a tela
  /// abriu antes do deploy) antes de gravar.
  Future<void> _audioTap() async {
    if (!audioOnServer) {
      final ok = await ai?.audioEnabled() ?? false;
      if (!mounted) return;
      setState(() => audioOnServer = ok);
      if (!ok) {
        setState(
          () => error =
              'O áudio ainda não está ativo no servidor. Use foto ou texto '
              'por enquanto.',
        );
        return;
      }
    }
    await _record();
  }

  Future<void> _record() async {
    if (!recorder.supported) return _pickAudioFile();
    final ok = await recorder.start();
    if (!mounted) return;
    if (!ok) {
      setState(
        () => error =
            'Não consegui usar o microfone. Libere o acesso no navegador '
            '(ícone de cadeado na barra de endereço) ou envie um arquivo de áudio.',
      );
      return;
    }
    setState(() {
      stage = _Stage.recording;
      seconds = 0;
      error = null;
    });
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => seconds++);
      if (seconds >= _maxSeconds) _stopRecording();
    });
  }

  Future<void> _stopRecording() async {
    timer?.cancel();
    final got = await recorder.stop();
    if (!mounted) return;
    if (got == null) {
      setState(() {
        stage = _Stage.idle;
        error = 'Não captei nenhum som. Tente de novo.';
      });
      return;
    }
    file = null;
    await _read(audio: got.$1, audioType: got.$2);
  }

  void _cancelRecording() {
    timer?.cancel();
    recorder.cancel();
    setState(() => stage = _Stage.idle);
  }

  Future<void> _pasteAndRead() async {
    if (text.text.trim().isEmpty) {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (clip?.text != null) text.text = clip!.text!;
    }
    final t = text.text.trim();
    if (t.isEmpty || !mounted) return;
    file = null;
    await _read(typed: t);
  }

  /// Abre o formulário preenchido; depois guarda o comprovante e oferece
  /// dividir.
  Future<void> _confirm(FinanceController fc) async {
    final r = receipt!;
    final saved = await push<Object?>(
      context,
      TransactionFormScreen(receipt: r),
    );
    if (!mounted || saved == null) return;
    FinTransaction? tx = switch (saved) {
      FinTransaction t => t,
      InstallmentGroup g =>
        fc.data.transactions
            .where((t) => t.installmentGroupId == g.id)
            .fold<FinTransaction?>(
              null,
              (a, t) =>
                  a == null ||
                      (t.installmentNumber ?? 0) < (a.installmentNumber ?? 0)
                  ? t
                  : a,
            ),
      _ => null,
    };
    final f = file;
    if (tx != null && f != null && keepFile && ai != null) {
      final id = 'rcp_${tx.id}';
      try {
        await ai!.saveReceiptFile(id, f.$1, f.$2);
        tx = tx.copyWith(receiptFileId: id);
        await fc.saveTransaction(tx);
      } catch (e) {
        if (mounted) {
          showMessage(
            context,
            'Lançado, mas não consegui guardar a foto: $e',
            error: true,
          );
        }
      }
    }
    if (!mounted) return;
    setState(() {
      savedTx = tx;
      stage = _Stage.saved;
    });
  }

  /// Divisão configurada no cartão para a categoria (se houver).
  CardWhatsCategory? _preset(FinanceController fc, FinTransaction t) {
    final card = fc.data.cardById[t.cardId];
    return card?.whatsappCategories
        .where((w) => w.categoryId == t.categoryId && w.isShared)
        .firstOrNull;
  }

  SharedController? _shared() {
    try {
      final sc = context.read<SharedController>();
      return sc.available ? sc : null;
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final service = ai;
    return Scaffold(
      appBar: AppBar(
        leading: ShellMenuButton.maybe(context),
        title: const Text('Lançar por foto ou áudio'),
        actions: [
          IconButton(
            tooltip: 'Estabelecimentos',
            icon: const Icon(Icons.storefront_outlined),
            onPressed: () => push(context, const EstablishmentsScreen()),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 48),
            children: [
              if (service == null)
                const EmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Disponível com a conta na nuvem',
                  message:
                      'A leitura de notas e áudios usa a IA do servidor. '
                      'Entre com sua conta na nuvem para usar.',
                )
              else
                ...switch (stage) {
                  _Stage.idle => _idle(context),
                  _Stage.recording => [_recording(context)],
                  _Stage.reading => [_readingCard(context)],
                  _Stage.review => _review(context, fc),
                  _Stage.saved => _saved(context, fc),
                },
              if (service != null && stage == _Stage.idle) ...[
                const SizedBox(height: 16),
                _Recent(fc: fc),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _idle(BuildContext context) => [
    Text(
      'Tire uma foto da nota fiscal ou do cupom, grave um áudio ("gastei 45 '
      'reais no mercado no cartão Nubank") ou cole o link do QR Code da NFC-e. '
      'A loja fica guardada com a categoria e as próximas compras nela já '
      'vêm classificadas.',
      style: context.text.bodyMedium?.copyWith(color: context.fin.subtle),
    ),
    const SizedBox(height: 16),
    if (error != null) ...[
      Card(
        color: context.colors.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            error!,
            key: const ValueKey('capture-error'),
            style: TextStyle(color: context.colors.onErrorContainer),
          ),
        ),
      ),
      const SizedBox(height: 12),
    ],
    LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth > 520;
        final tiles = [
          _BigOption(
            key: const ValueKey('capture-photo'),
            icon: Icons.photo_camera_outlined,
            title: 'Foto da nota',
            subtitle: 'Câmera, galeria ou PDF',
            onTap: _pickPhoto,
          ),
          _BigOption(
            key: const ValueKey('capture-audio'),
            icon: Icons.mic_none,
            title: 'Gravar áudio',
            subtitle: !audioOnServer
                ? 'Áudio ainda não ativo no servidor'
                : recorder.supported
                ? 'Fale o valor, a loja e onde pagou'
                : 'Escolher um arquivo de áudio',
            onTap: _audioTap,
          ),
        ];
        return wide
            ? Row(children: [for (final t in tiles) Expanded(child: t)])
            : Column(children: tiles);
      },
    ),
    const SizedBox(height: 12),
    SectionCard(
      title: 'Link ou chave da NFC-e, ou texto',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('capture-text'),
            controller: text,
            minLines: 1,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText:
                  'Cole o link do QR Code, a chave de 44 dígitos ou escreva '
                  '"padaria 23,50 no débito"',
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              key: const ValueKey('capture-read-text'),
              icon: const Icon(Icons.content_paste_go),
              label: const Text('Ler'),
              onPressed: _pasteAndRead,
            ),
          ),
        ],
      ),
    ),
  ];

  Widget _recording(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(Icons.mic, size: 56, color: context.colors.error),
          const SizedBox(height: 8),
          Text(
            'Gravando… ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
            style: context.text.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            'Ex.: "almoço 38 reais no restaurante Sabor da Terra no cartão '
            'Itaú, dividir com a Ana"',
            textAlign: TextAlign.center,
            style: context.text.bodySmall?.copyWith(color: context.fin.subtle),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            children: [
              OutlinedButton(
                onPressed: _cancelRecording,
                child: const Text('Cancelar'),
              ),
              FilledButton.icon(
                key: const ValueKey('capture-stop'),
                icon: const Icon(Icons.stop),
                label: const Text('Parar e ler'),
                onPressed: _stopRecording,
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _readingCard(BuildContext context) => const Card(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Column(
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Lendo… pode levar alguns segundos.'),
        ],
      ),
    ),
  );

  List<Widget> _review(BuildContext context, FinanceController fc) {
    final r = receipt!;
    final known =
        fc.establishmentById[r.establishmentId] ??
        fc
            .matchEstablishment(cnpj: r.merchantCnpj, name: r.merchantName)
            ?.establishment;
    final by = r.matchedBy == null
        ? null
        : MatchBy.values.where((m) => m.name == r.matchedBy).firstOrNull;
    final categoryId = known?.categoryId ?? r.categoryId;
    final card = fc.data.cardById[r.cardId];
    final account = fc.data.accountById[r.accountId];
    final local = fc.possibleDuplicates(
      amount: r.amount,
      date: r.date,
      receiptKey: r.receiptKey,
    );
    final itemsSum = r.lines.fold<int>(0, (a, l) => a + l.total);
    return [
      if (r.duplicate != null || local.isNotEmpty)
        Card(
          key: const ValueKey('capture-duplicate'),
          color: context.colors.tertiaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.content_copy, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        r.duplicate != null ||
                                local.any(
                                  (t) =>
                                      t.receiptKey == r.receiptKey &&
                                      r.receiptKey != null,
                                )
                            ? 'Esta nota já foi lançada'
                            : 'Pode ser repetido: mesmo valor em até 3 dias',
                        style: context.text.titleSmall,
                      ),
                    ),
                  ],
                ),
                for (final t in local.take(3))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(t.description),
                    subtitle: Text(
                      '${Dates.format(t.date)} · ${t.amount.format()}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => push(context, TransactionDetailsScreen(tx: t)),
                  ),
              ],
            ),
          ),
        ),
      SectionCard(
        title: 'O que eu li',
        trailing: Text(
          r.amount.format(),
          style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        child: Column(
          children: [
            if (r.transcript != null)
              InfoRow.text('Entendi do áudio', '"${r.transcript}"'),
            InfoRow.text('Descrição', r.description),
            InfoRow.text('Data', Dates.format(r.date)),
            if (r.hasMerchant || known != null)
              InfoRow(
                'Estabelecimento',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(known?.name ?? r.merchantName ?? '—'),
                    if ((r.merchantCnpj ?? known?.cnpj) != null)
                      Text(
                        'CNPJ ${Cnpj.format(r.merchantCnpj ?? known?.cnpj)}',
                        style: context.text.bodySmall,
                      ),
                    const SizedBox(height: 4),
                    Pill(
                      known != null
                          ? 'No cadastro${by == null ? '' : ' (${by.label})'}'
                          : 'Novo: entra no cadastro',
                      color: known != null
                          ? context.fin.income
                          : context.colors.primary,
                    ),
                  ],
                ),
              ),
            InfoRow.text(
              'Categoria',
              categoryId == null
                  ? 'Sem categoria (escolha ao conferir)'
                  : fc.engine.categoryLabel(categoryId),
            ),
            InfoRow.text(
              'Onde',
              card != null
                  ? 'Cartão ${card.name}'
                  : account != null
                  ? 'Conta ${account.name}'
                  : '—',
            ),
            if (r.installments > 1)
              InfoRow.text(
                'Parcelas',
                '${r.installments}x de ${Money(r.amount.cents ~/ r.installments).format()}',
              ),
            if (r.receiptKey != null)
              InfoRow.text('Chave da NFC-e', '…${r.receiptKey!.substring(34)}'),
          ],
        ),
      ),
      if (r.lines.isNotEmpty) ...[
        const SizedBox(height: 8),
        Card(
          child: ExpansionTile(
            key: const ValueKey('capture-items'),
            title: Text('${r.lines.length} itens do cupom'),
            subtitle: itemsSum != r.amount.cents
                ? Text(
                    'Itens somam ${Money(itemsSum).format()}; pago '
                    '${r.amount.format()} (desconto ou taxa)',
                  )
                : null,
            children: [
              for (final l in r.lines)
                ListTile(
                  dense: true,
                  title: Text(l.description),
                  subtitle: l.quantity == 1
                      ? null
                      : Text(
                          '${l.quantity.toString().replaceAll('.', ',')} un.',
                        ),
                  trailing: Text(Money(l.total).format()),
                ),
            ],
          ),
        ),
      ],
      if (file != null)
        SwitchListTile(
          key: const ValueKey('capture-keep-file'),
          contentPadding: EdgeInsets.zero,
          value: keepFile,
          onChanged: (v) => setState(() => keepFile = v),
          title: const Text('Guardar a foto como comprovante'),
          subtitle: const Text('Fica no lançamento, em "Ver comprovante"'),
        ),
      const SizedBox(height: 12),
      Wrap(
        alignment: WrapAlignment.end,
        spacing: 12,
        runSpacing: 8,
        children: [
          OutlinedButton(onPressed: _reset, child: const Text('Descartar')),
          FilledButton.icon(
            key: const ValueKey('capture-confirm'),
            icon: const Icon(Icons.fact_check_outlined),
            label: const Text('Conferir e salvar'),
            onPressed: () => _confirm(fc),
          ),
        ],
      ),
    ];
  }

  List<Widget> _saved(BuildContext context, FinanceController fc) {
    final t = savedTx;
    final sc = _shared();
    final preset = t == null ? null : _preset(fc, t);
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Icon(Icons.check_circle, size: 48, color: context.fin.income),
              const SizedBox(height: 8),
              Text('Lançado!', style: context.text.titleLarge),
              if (t != null)
                Text(
                  '${t.description} · ${t.amount.format()} · '
                  '${fc.engine.categoryLabel(t.categoryId)}',
                  textAlign: TextAlign.center,
                ),
              if (preset != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Este cartão divide esta categoria com um grupo.',
                  style: context.text.bodySmall,
                ),
              ],
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          if (t != null && sc != null && t.type == TransactionType.expense)
            OutlinedButton.icon(
              key: const ValueKey('capture-share'),
              icon: const Icon(Icons.group_add_outlined),
              label: const Text('Dividir com grupo'),
              onPressed: () => showShareDialog(context, tx: t, preset: preset),
            ),
          if (t != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: const Text('Ver lançamento'),
              onPressed: () {
                final now = fc.data.transactions
                    .where((x) => x.id == t.id)
                    .firstOrNull;
                push(context, TransactionDetailsScreen(tx: now ?? t));
              },
            ),
          FilledButton.icon(
            key: const ValueKey('capture-again'),
            icon: const Icon(Icons.add_a_photo_outlined),
            label: const Text('Lançar outra'),
            onPressed: _reset,
          ),
        ],
      ),
    ];
  }
}

class _BigOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  const _BigOption({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Column(
          children: [
            Icon(
              icon,
              size: 40,
              color: onTap == null
                  ? context.fin.subtle
                  : context.colors.primary,
            ),
            const SizedBox(height: 8),
            Text(title, style: context.text.titleMedium),
            const SizedBox(height: 2),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: context.text.bodySmall?.copyWith(
                color: context.fin.subtle,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Últimos lançamentos feitos por nota, cupom ou áudio (com loja ligada).
class _Recent extends StatelessWidget {
  final FinanceController fc;
  const _Recent({required this.fc});

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final t in fc.data.transactions)
        if (t.establishmentId != null || t.receiptKey != null) t,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (list.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      title: 'Últimos lançados por nota',
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          for (final t in list.take(5))
            ListTile(
              dense: true,
              leading: Icon(
                t.receiptFileId != null
                    ? Icons.receipt_long
                    : Icons.storefront_outlined,
              ),
              title: Text(t.description),
              subtitle: Text(
                '${Dates.format(t.date)} · '
                '${fc.engine.categoryLabel(t.categoryId)}',
              ),
              trailing: Text(t.amount.format()),
              onTap: () => push(context, TransactionDetailsScreen(tx: t)),
            ),
        ],
      ),
    );
  }
}
