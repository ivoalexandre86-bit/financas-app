import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/dates.dart';
import '../../../core/ids.dart';
import '../../../core/money.dart';
import '../../../data/cloud/ai_api.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/models/establishment.dart';
import '../../../domain/engine/recurrence.dart';
import '../../../domain/models/pay_code.dart';
import '../../../state/finance_controller.dart';
import '../../../state/shared_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../../state/joint_accounts.dart';
import '../../widgets/joint_choice.dart';
import '../../widgets/form_fields.dart';
import '../installments/installment_edit_screen.dart';
import '../shared/share_dialog.dart';

/// Formulário de nova transação / edição. Otimizado para lançamento rápido:
/// tipo, valor e descrição primeiro; opções avançadas (recorrência,
/// parcelamento) via chaves.
class TransactionFormScreen extends StatefulWidget {
  final FinTransaction? tx;
  final TransactionType? initialType;
  final String? initialProjectId;

  /// Pré-seleciona um cartão (ex.: "Adicionar compra" na fatura).
  final String? initialCardId;
  final DateTime? initialDate;

  /// Abre com a recorrência / o parcelamento já ligados (ex.: "Adicionar
  /// recorrência" na fatura ou "Parcelar" em uma compra salva).
  final bool initialRecurring;
  final bool initialInstallment;

  /// Nova despesa que será compartilhada em seguida: só despesa, sem
  /// parcelamento, e a tela devolve o lançamento (ou a regra) salvo.
  final bool sharing;

  /// Leitura de nota/cupom/áudio para conferir (tela "Lançar por foto ou
  /// áudio"). A tela devolve o que foi salvo.
  final AiReceipt? receipt;

  /// Comprovante já guardado no servidor para ligar ao lançamento.
  final String? receiptFileId;
  const TransactionFormScreen({
    super.key,
    this.tx,
    this.initialType,
    this.initialProjectId,
    this.initialCardId,
    this.initialDate,
    this.initialRecurring = false,
    this.initialInstallment = false,
    this.sharing = false,
    this.receipt,
    this.receiptFileId,
  });

  /// Lançamento à vista já salvo: pode virar parcelado ou recorrente.
  static bool canConvert(FinTransaction? t) =>
      t != null &&
      !t.isVirtual &&
      !t.isInstallment &&
      !t.isRecurring &&
      !t.isTransfer;

  @override
  State<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends State<TransactionFormScreen> {
  final _form = GlobalKey<FormState>();
  late TransactionType type;
  late final TextEditingController amount;
  late final TextEditingController description;
  late final TextEditingController notes;

  /// Linha digitável ou Pix copia e cola da conta a pagar.
  late final TextEditingController payCode;
  final installmentsCtrl = TextEditingController(text: '2');
  final intervalCtrl = TextEditingController(text: '1');

  /// Quantidade de vezes da recorrência ("Termina após N vezes").
  final repeatCtrl = TextEditingController(text: '12');
  RecurrenceEnd endMode = RecurrenceEnd.never;
  String? categoryId;

  /// Categoria preenchida por uma regra (não pelo usuário): muda se a
  /// descrição mudar.
  bool categoryFromRule = false;
  List<String> tags = const [];
  late DateTime date;
  DateTime? dueDate;

  /// O usuário escolheu um vencimento diferente: mudar a data não o altera.
  bool dueTouched = false;
  Funding? funding;

  /// Minha conta (false) ou do casal (true); nulo = ainda não escolhido.
  bool? joint;
  String? fromAccount;
  String? toAccount;
  String? projectId;

  /// Dependente da conta/cartão que fez o lançamento (nulo = titular).
  String? holderId;
  late TransactionStatus status;

  bool recurring = false;
  RecurrenceFrequency frequency = RecurrenceFrequency.monthly;
  RecurrenceUnit unit = RecurrenceUnit.months;
  DateTime? endDate;

  bool installment = false;
  bool saving = false;

  /// Lendo um comprovante com a IA.
  bool reading = false;

  /// Nota/cupom lido (pela tela de captura ou pelo botão de leitura): o
  /// estabelecimento entra no cadastro ao salvar.
  AiReceipt? _receipt;

  /// O que foi salvo (lançamento ou regra), devolvido no modo [sharing].
  Object? saved;

  bool get isEdit => widget.tx != null && !widget.tx!.isVirtual;

  /// Despesa em conta sempre tem vencimento (padrão: a própria data). No
  /// cartão vale o vencimento da fatura.
  bool get _dueRequired =>
      type == TransactionType.expense && funding?.cardId == null;

  /// Receita avulsa em conta pode ter vencimento opcional.
  bool get _showsDueDate =>
      _dueRequired ||
      (type == TransactionType.income &&
          !recurring &&
          !installment &&
          funding?.cardId == null);

  /// Vencimento a gravar: o escolhido; para despesas, a data quando vazio.
  DateTime? get _due => _dueRequired ? (dueDate ?? date) : dueDate;

  /// Distância em dias entre a data e o vencimento, replicada nas próximas
  /// ocorrências e parcelas.
  int get _dueOffset =>
      _dueRequired ? Dates.daysBetween(date, dueDate ?? date) : 0;

  @override
  void initState() {
    super.initState();
    final t = widget.tx;
    final fc = context.read<FinanceController>();
    type = t?.type ?? widget.initialType ?? TransactionType.expense;
    amount = TextEditingController(
      text: t == null ? '' : t.amount.formatPlain(),
    );
    description = TextEditingController(text: t?.description ?? '');
    notes = TextEditingController(text: t?.notes ?? '');
    payCode = TextEditingController(text: t?.boletoCode ?? t?.pixCode ?? '');
    categoryId = t?.categoryId;
    tags = t?.tags ?? const [];
    date = t?.date ?? widget.initialDate ?? fc.today;
    dueDate = t?.dueDate;
    dueTouched = t?.dueDate != null && Dates.dateOnly(t!.dueDate!) != date;
    projectId = t?.projectId ?? widget.initialProjectId;
    holderId = t?.holderId;
    status = t?.status ?? TransactionStatus.completed;
    if (t == null || TransactionFormScreen.canConvert(t)) {
      recurring = widget.initialRecurring;
      installment =
          !recurring &&
          widget.initialInstallment &&
          type != TransactionType.transfer;
    }
    if (widget.receipt case final r?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyReceipt(r, fc);
      });
    }
    if (t != null) {
      if (t.isTransfer) {
        fromAccount = t.accountId;
        toAccount = t.destinationAccountId;
      } else {
        funding = Funding(accountId: t.accountId, cardId: t.cardId);
        joint = JointChoiceField.isJoint(fc, t.accountId);
      }
    } else {
      final accs = fc.activeAccounts;
      if (widget.initialCardId != null) {
        funding = Funding(cardId: widget.initialCardId);
      } else if (JointChoiceField.asks(fc)) {
        // Com conta do casal, a pessoa escolhe sempre de onde sai.
        funding = null;
      } else if (accs.isNotEmpty) {
        funding = Funding(accountId: accs.first.id);
      }
    }
  }

  @override
  void dispose() {
    amount.dispose();
    description.dispose();
    notes.dispose();
    payCode.dispose();
    installmentsCtrl.dispose();
    intervalCtrl.dispose();
    repeatCtrl.dispose();
    super.dispose();
  }

  /// Status sugerido conforme a data (futuro = planejada).
  void _onDate(DateTime d, DateTime today) {
    setState(() {
      date = d;
      if (!dueTouched) dueDate = null;
      if (!isEdit) {
        status = d.isAfter(today)
            ? TransactionStatus.planned
            : TransactionStatus.completed;
      }
    });
  }

  static const _receiptTypes = {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'pdf': 'application/pdf',
  };

  /// Lê foto de cupom/nota/comprovante (ou PDF) com a IA e preenche o
  /// formulário para conferir antes de salvar.
  Future<void> _readReceipt(AiService ai, FinanceController fc) async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Foto ou PDF do comprovante',
      type: FileType.custom,
      allowedExtensions: _receiptTypes.keys.toList(),
    );
    if (file == null || !mounted) return;
    final ext = file.name.split('.').last.toLowerCase();
    setState(() => reading = true);
    try {
      final bytes = await file.xFile.readAsBytes();
      final r = await ai.readReceipt(
        bytes: bytes,
        mimeType: _receiptTypes[ext] ?? 'image/jpeg',
      );
      if (!mounted) return;
      _applyReceipt(r, fc);
      showMessage(context, 'Comprovante lido. Confira os dados e salve.');
    } catch (e) {
      if (mounted) {
        showMessage(context, 'Não consegui ler: $e', error: true);
      }
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  void _applyReceipt(AiReceipt r, FinanceController fc) {
    // Cadastro local (ex.: loja cadastrada agora há pouco): vale mais que o
    // palpite da IA.
    final local = r.establishmentId == null && r.type == TransactionType.expense
        ? fc.matchEstablishment(cnpj: r.merchantCnpj, name: r.merchantName)
        : null;
    final localCat = local?.establishment.categoryId;
    setState(() {
      _receipt = r;
      type = r.type;
      amount.text = r.amount.formatPlain();
      description.text = r.description;
      notes.text = r.notes;
      if (local != null) description.text = local.establishment.name;
      final pick = localCat != null && fc.data.categoryById[localCat] != null
          ? localCat
          : r.categoryId;
      final cat = pick == null ? null : fc.data.categoryById[pick];
      categoryId = cat != null && cat.kind.name == r.type.name
          ? cat.id
          : fc.ruleCategoryFor(
              r.description,
              r.type == TransactionType.income
                  ? CategoryKind.income
                  : CategoryKind.expense,
            );
      categoryFromRule = false;
      if (r.cardId != null && fc.data.cards.any((c) => c.id == r.cardId)) {
        funding = Funding(cardId: r.cardId);
      } else if (r.accountId != null &&
          fc.data.accounts.any((a) => a.id == r.accountId)) {
        funding = Funding(accountId: r.accountId);
      }
      // A conta sugerida já responde "minha ou do casal".
      joint = JointChoiceField.isJoint(fc, funding?.accountId) ?? joint;
      recurring = false;
      installment = r.type == TransactionType.expense && r.installments > 1;
      if (installment) installmentsCtrl.text = '${r.installments}';
    });
    _onDate(r.date, fc.today);
  }

  Future<void> _save(FinanceController fc) async {
    if (!_form.currentState!.validate()) return;
    if ((recurring || installment) &&
        type != TransactionType.transfer &&
        JointOverlay.isAccount(funding?.accountId)) {
      showMessage(
        context,
        'Na conta do casal, por enquanto, lance cada vez à parte '
        '(sem recorrência ou parcelas).',
        error: true,
      );
      return;
    }
    final value = Money.tryEval(amount.text)!;
    // No cartão, o status acompanha a fatura: a compra é paga junto com ela.
    if (funding?.cardId != null &&
        type != TransactionType.transfer &&
        status != TransactionStatus.cancelled) {
      status = isEdit && widget.tx!.cardId == funding!.cardId
          ? widget.tx!.status
          : TransactionStatus.pending;
    }
    setState(() => saving = true);
    final isTransfer = type == TransactionType.transfer;
    // Lançamento compartilhado que vira recorrente/parcelado: a série
    // também entra no grupo.
    final sc = _sharedController();
    final shared = isEdit && (installment || recurring) && !isTransfer
        ? sc?.expenseForTx(widget.tx!)
        : null;
    final ok = await runAction(
      context,
      () async {
        // Nota/cupom lido: a loja entra (ou é atualizada) no cadastro de
        // estabelecimentos com a categoria confirmada.
        Establishment? est;
        final r = _receipt;
        if (r != null && r.hasMerchant && type == TransactionType.expense) {
          est = await fc.learnEstablishment(
            name: r.merchantName ?? description.text,
            cnpj: r.merchantCnpj,
            categoryId: categoryId,
            establishmentId: r.establishmentId,
          );
        }
        if (installment && type != TransactionType.transfer) {
          final n = int.parse(installmentsCtrl.text);
          final group = InstallmentGroup(
            id: newId('ig_'),
            type: type,
            description: description.text.trim(),
            totalAmount: value,
            count: n,
            purchaseDate: date,
            accountId: funding?.accountId,
            cardId: funding?.cardId,
            categoryId: categoryId,
            projectId: projectId,
            holderId: _holder,
            notes: notes.text.trim(),
            dueOffsetDays: _dueOffset,
          );
          if (isEdit) {
            await fc.convertToInstallments(
              widget.tx!.copyWith(status: status),
              group,
            );
          } else {
            await fc.createInstallmentPurchase(group, firstStatus: status);
          }
          saved = group;
          return;
        }
        if (recurring && !isTransfer) {
          final rule = RecurringRule(
            id: newId('rec_'),
            type: type,
            amount: value,
            description: description.text.trim(),
            categoryId: categoryId,
            accountId: funding?.accountId,
            cardId: funding?.cardId,
            projectId: projectId,
            holderId: _holder,
            frequency: frequency,
            interval: int.tryParse(intervalCtrl.text) ?? 1,
            unit: unit,
            startDate: date,
            endDate: _ruleEnd,
            notes: notes.text.trim(),
            dueOffsetDays: _dueOffset,
          );
          if (isEdit) {
            await fc.convertToRecurring(
              widget.tx!.copyWith(
                type: type,
                amount: value,
                description: rule.description,
                categoryId: categoryId,
                date: date,
                accountId: rule.accountId,
                cardId: rule.cardId,
                projectId: projectId,
                holderId: _holder,
                notes: rule.notes,
                status: status,
                dueDate: _due,
              ),
              rule,
            );
            return;
          }
          await fc.createRule(rule);
          saved = rule;
          // A primeira ocorrência já realizada é registrada como concluída.
          if (status == TransactionStatus.completed &&
              !date.isAfter(fc.today)) {
            await fc.saveTransaction(
              FinTransaction(
                id: newId('tx_'),
                type: type,
                amount: value,
                description: rule.description,
                categoryId: categoryId,
                date: date,
                accountId: rule.accountId,
                cardId: rule.cardId,
                projectId: projectId,
                holderId: _holder,
                notes: rule.notes,
                status: status,
                recurringId: rule.id,
                occurrenceDate: date,
                dueDate: _due,
              ),
            );
          }
          return;
        }
        final base =
            widget.tx ??
            FinTransaction(
              id: newId('tx_'),
              type: type,
              amount: value,
              description: '',
              date: date,
            );
        final tx = base.copyWith(
          type: type,
          amount: value,
          description: description.text.trim(),
          categoryId: isTransfer ? null : categoryId,
          date: date,
          accountId: isTransfer ? fromAccount : funding?.accountId,
          cardId: isTransfer ? null : funding?.cardId,
          destinationAccountId: isTransfer ? toAccount : null,
          projectId: projectId,
          holderId: isTransfer ? null : _holder,
          notes: notes.text.trim(),
          tags: tags,
          status: status,
          // Igual à data: não grava, assim o vencimento acompanha a data.
          dueDate: !_showsDueDate || _dueOffset == 0 && _dueRequired
              ? null
              : _due,
        );
        final codes = _payCodes(base);
        final withCodes = tx.copyWith(
          boletoCode: codes.$1,
          pixCode: codes.$2,
          // Com código o vencimento fica gravado (o lembrete usa ele).
          dueDate: codes.$1 != null || codes.$2 != null ? _due : tx.dueDate,
          establishmentId: est?.id ?? base.establishmentId,
          receiptKey: r?.receiptKey ?? base.receiptKey,
          receiptFileId: widget.receiptFileId ?? base.receiptFileId,
        );
        await fc.saveTransaction(withCodes);
        saved = withCodes;
      },
      success: installment
          ? (type == TransactionType.income
                ? (isEdit
                      ? 'Receita parcelada'
                      : 'Receita parcelada registrada')
                : (isEdit ? 'Compra parcelada' : 'Compra parcelada registrada'))
          : recurring
          ? 'Recorrência criada'
          : isEdit
          ? 'Transação atualizada'
          : 'Transação registrada',
    );
    if (!mounted) return;
    if (ok && sc != null && shared != null) {
      final group = sc.group(shared.groupId)?.name ?? 'o grupo';
      await runAction(
        context,
        () => sc.extendToSeries(shared),
        success: installment
            ? 'Parcelas compartilhadas com $group'
            : 'Recorrência compartilhada com $group',
      );
      if (!mounted) return;
    }
    // Cartão com divisão configurada para esta categoria: abre a divisão já
    // preenchida para conferir e confirmar (mesma config usada no WhatsApp e
    // na captura por foto). Só em lançamentos novos (não no fluxo de
    // compartilhar nem ao editar, para não recompartilhar o que já foi).
    if (ok && !widget.sharing && !isEdit && sc != null) {
      final preset = _sharedPreset(fc, saved);
      if (preset != null && mounted) {
        if (saved is FinTransaction) {
          await showShareDialog(
            context,
            tx: saved as FinTransaction,
            preset: preset,
          );
        } else if (saved is RecurringRule) {
          await showShareDialog(
            context,
            rule: saved as RecurringRule,
            preset: preset,
          );
        }
        if (!mounted) return;
      }
    }
    setState(() => saving = false);
    if (ok) {
      Navigator.pop(
        context,
        widget.sharing || widget.receipt != null ? saved : true,
      );
    }
  }

  /// Divisão configurada no cartão para a categoria do que acabou de ser
  /// salvo (só despesa). Igual à usada no WhatsApp e na captura por foto.
  CardWhatsCategory? _sharedPreset(FinanceController fc, Object? saved) {
    String? cardId;
    String? categoryId;
    TransactionType? txType;
    if (saved is FinTransaction) {
      cardId = saved.cardId;
      categoryId = saved.categoryId;
      txType = saved.type;
    } else if (saved is RecurringRule) {
      cardId = saved.cardId;
      categoryId = saved.categoryId;
      txType = saved.type;
    }
    if (txType != TransactionType.expense ||
        cardId == null ||
        categoryId == null) {
      return null;
    }
    final card = fc.data.cardById[cardId];
    return card?.whatsappCategories
        .where((w) => w.categoryId == categoryId && w.isShared)
        .firstOrNull;
  }

  SharedController? _sharedController() {
    try {
      final sc = context.read<SharedController>();
      return sc.available && sc.loaded ? sc : null;
    } on ProviderNotFoundException {
      return null;
    }
  }

  /// Regra provisória só para calcular datas de ocorrência no formulário.
  RecurringRule get _draftRule => RecurringRule(
    id: '_',
    type: type,
    amount: Money.zero,
    description: '',
    frequency: frequency,
    interval: int.tryParse(intervalCtrl.text) ?? 1,
    unit: unit,
    startDate: date,
  );

  /// Vezes informadas em "Termina após N vezes" (nulo se inválido).
  int? get _repeatCount {
    final n = int.tryParse(repeatCtrl.text);
    return n == null || n < 1 ? null : n;
  }

  /// Data final gravada na regra conforme a opção de término.
  DateTime? get _ruleEnd => switch (endMode) {
    RecurrenceEnd.never => null,
    RecurrenceEnd.date => endDate,
    RecurrenceEnd.count => Recurrence.nthOccurrence(
      _draftRule,
      _repeatCount ?? 1,
    ),
  };

  /// Dependente válido para a conta/cartão escolhido (some se trocar).
  String? get _holder {
    final deps = context.read<FinanceController>().data.dependentsFor(
      accountId: funding?.accountId,
      cardId: funding?.cardId,
    );
    return deps.any((d) => d.id == holderId) ? holderId : null;
  }

  /// Campo de código só para conta a pagar avulsa.
  bool get _showsPayCode => _dueRequired && !recurring && !installment;

  /// (boleto, pix) a gravar a partir do campo. Vazio limpa os dois; o
  /// outro código já salvo continua.
  (String?, String?) _payCodes(FinTransaction base) {
    if (!_showsPayCode) return (null, null);
    final text = payCode.text.trim();
    if (text.isEmpty) return (null, null);
    final kind = payCodeKind(text);
    if (kind == PayCodeKind.boleto) {
      return (text.replaceAll(RegExp(r'\D'), ''), base.pixCode);
    }
    return (base.boletoCode, text.replaceAll(RegExp(r'\s'), ''));
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final isTransfer = type == TransactionType.transfer;
    final t = widget.tx;
    final value = Money.tryEval(amount.text);
    // Cartão com categorias configuradas (Categorias do cartão): na despesa,
    // só essas aparecem como opção, cada uma já com a sua divisão.
    final cardCats =
        !isTransfer &&
            type == TransactionType.expense &&
            funding?.cardId != null
        ? (fc.data.cardById[funding!.cardId]?.whatsappCategories ??
              const <CardWhatsCategory>[])
        : const <CardWhatsCategory>[];
    final n = int.tryParse(installmentsCtrl.text) ?? 0;
    final canAdvanced = t == null || TransactionFormScreen.canConvert(t);
    final converting = isEdit && canAdvanced;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isEdit
              ? 'Editar transação'
              : widget.sharing
              ? 'Nova despesa compartilhada'
              : 'Nova transação',
        ),
        actions: [
          if (!isEdit && !widget.sharing)
            if (Provider.of<AiService?>(context, listen: false) case final ai?)
              IconButton(
                key: const ValueKey('read-receipt'),
                tooltip: 'Ler comprovante (foto ou PDF)',
                icon: const Icon(Icons.document_scanner_outlined),
                onPressed: reading ? null : () => _readReceipt(ai, fc),
              ),
        ],
        bottom: reading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          children: [
            if (t?.isInstallment == true) ...[
              _Notice(
                'Você está editando apenas a parcela ${t!.installmentLabel}. '
                'Para mudar o valor total ou o número de parcelas, edite o parcelamento.',
              ),
              if (fc.data.groupById[t.installmentGroupId] != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: OutlinedButton.icon(
                    key: const ValueKey('edit-installment-group'),
                    icon: const Icon(Icons.view_week_outlined),
                    label: const Text('Editar parcelamento'),
                    onPressed: () => Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (_) => InstallmentEditScreen(
                          groupId: t.installmentGroupId!,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
            if (t?.isRecurring == true)
              const _Notice(
                'Alterações aqui valem somente para esta ocorrência. '
                'Para alterar a regra, edite a recorrência.',
              ),
            if (_receipt case final r? when r.hasMerchant)
              _Notice(_merchantText(r, fc), key: const ValueKey('merchant')),
            if (!widget.sharing)
              SegmentedButton<TransactionType>(
                segments: const [
                  ButtonSegment(
                    value: TransactionType.expense,
                    label: Text('Despesa'),
                    icon: Icon(Icons.north_east, size: 16),
                  ),
                  ButtonSegment(
                    value: TransactionType.income,
                    label: Text('Receita'),
                    icon: Icon(Icons.south_west, size: 16),
                  ),
                  ButtonSegment(
                    value: TransactionType.transfer,
                    label: Text('Transf.'),
                    icon: Icon(Icons.swap_horiz, size: 16),
                  ),
                ],
                selected: {type},
                onSelectionChanged: (s) => setState(() {
                  type = s.first;
                  categoryId = null;
                  if (type == TransactionType.transfer) {
                    recurring = false;
                    installment = false;
                  }
                }),
              ),
            const SizedBox(height: 16),
            MoneyField(
              controller: amount,
              label: installment
                  ? (type == TransactionType.income
                        ? 'Valor total a receber'
                        : 'Valor total da compra')
                  : 'Valor',
              autofocus: t == null,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: description,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Descrição'),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? 'Informe uma descrição'
                  : (v.length > 120 ? 'Máximo de 120 caracteres' : null),
              onChanged: (v) {
                if (isTransfer || (categoryId != null && !categoryFromRule)) {
                  return;
                }
                final ruled = fc.ruleCategoryFor(
                  v,
                  type == TransactionType.income
                      ? CategoryKind.income
                      : CategoryKind.expense,
                );
                if (ruled == null && !categoryFromRule) return;
                setState(() {
                  categoryId = ruled;
                  categoryFromRule = ruled != null;
                });
              },
            ),
            const SizedBox(height: 12),
            if (!isTransfer) ...[
              if (cardCats.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  key: ValueKey('card-category-${funding?.cardId}'),
                  initialValue:
                      cardCats.any((c) => c.categoryId == categoryId)
                      ? categoryId
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Categoria'),
                  items: [
                    for (final c in cardCats)
                      DropdownMenuItem(
                        value: c.categoryId,
                        child: Text(
                          fc.engine.categoryLabel(c.categoryId),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() {
                    categoryId = v;
                    categoryFromRule = false;
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 12),
                  child: Text(
                    'Só as categorias deste cartão. Cada uma já lança com a '
                    'divisão configurada.',
                    style: context.text.bodySmall?.copyWith(
                      color: context.fin.subtle,
                    ),
                  ),
                ),
              ] else
                CategoryDropdown(
                  fc: fc,
                  kind: type == TransactionType.income
                      ? CategoryKind.income
                      : CategoryKind.expense,
                  value: categoryId,
                  onChanged: (v) => setState(() {
                    categoryId = v;
                    categoryFromRule = false;
                  }),
                ),
              if (categoryFromRule)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 12),
                  child: Text(
                    'Categoria sugerida por uma regra',
                    style: context.text.bodySmall?.copyWith(
                      color: context.colors.primary,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
            ],
            DateField(
              value: date,
              label: installment ? 'Data da compra' : 'Data',
              onChanged: (d) => d == null ? null : _onDate(d, fc.today),
            ),
            const SizedBox(height: 12),
            if (_showsDueDate) ...[
              DateField(
                key: const ValueKey('tx-form-due-date'),
                value: _due,
                label: !_dueRequired
                    ? 'Data de vencimento (opcional)'
                    : recurring
                    ? 'Vencimento da 1ª ocorrência'
                    : installment
                    ? 'Vencimento da 1ª parcela'
                    : 'Data de vencimento',
                clearable: !_dueRequired,
                onChanged: (d) => setState(() {
                  dueDate = d == null ? null : Dates.dateOnly(d);
                  dueTouched = d != null && Dates.dateOnly(d) != date;
                }),
              ),
              if (_dueRequired && (recurring || installment))
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 12),
                  child: Text(
                    _dueOffset == 0
                        ? 'Cada ${recurring ? 'ocorrência' : 'parcela'} vence na própria data.'
                        : 'Cada ${recurring ? 'ocorrência' : 'parcela'} vence ${_dueOffset.abs()} dia(s) ${_dueOffset > 0 ? 'depois' : 'antes'} da data.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 12),
            ],
            if (_showsPayCode) ...[
              TextFormField(
                key: const ValueKey('tx-form-pay-code'),
                controller: payCode,
                decoration: InputDecoration(
                  labelText: 'Código do boleto ou Pix copia e cola (opcional)',
                  helperText: 'Com o código, o WhatsApp lembra na véspera e no vencimento e ajuda a pagar.',
                  helperMaxLines: 2,
                  suffixIcon: payCode.text.trim().isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Copiar código',
                          icon: const Icon(Icons.copy_outlined),
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: payCode.text.trim()),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Código copiado')),
                            );
                          },
                        ),
                ),
                onChanged: (_) => setState(() {}),
                validator: (v) {
                  final text = v?.trim() ?? '';
                  if (text.isEmpty) return null;
                  return payCodeKind(text) == null
                      ? 'Cole a linha digitável (47 ou 48 dígitos) ou o Pix copia e cola'
                      : null;
                },
              ),
              const SizedBox(height: 12),
            ],
            if (isTransfer) ...[
              AccountDropdown(
                fc: fc,
                value: fromAccount,
                label: 'Conta de origem',
                onChanged: (v) => setState(() => fromAccount = v),
              ),
              const SizedBox(height: 12),
              AccountDropdown(
                fc: fc,
                value: toAccount,
                label: 'Conta de destino',
                excludeId: fromAccount,
                onChanged: (v) => setState(() => toAccount = v),
              ),
            ] else ...[
              if (funding?.cardId == null)
                JointChoiceField(
                  fc: fc,
                  value: joint,
                  income: type == TransactionType.income,
                  onChanged: (v) => setState(() {
                    joint = v;
                    final id = JointChoiceField.accountFor(
                      fc,
                      v,
                      funding?.accountId,
                    );
                    funding = id == null ? null : Funding(accountId: id);
                  }),
                ),
              FundingDropdown(
                key: ValueKey('funding-${funding?.key}'),
                fc: fc,
                value: funding,
                onChanged: (f) => setState(() {
                  funding = f;
                  joint = JointChoiceField.isJoint(fc, f?.accountId) ?? joint;
                  // Cartão novo que restringe as categorias: se a atual não
                  // vale para ele, limpa a seleção.
                  final cats = f?.cardId == null
                      ? const <CardWhatsCategory>[]
                      : (fc.data.cardById[f!.cardId]?.whatsappCategories ??
                            const <CardWhatsCategory>[]);
                  if (type == TransactionType.expense &&
                      cats.isNotEmpty &&
                      !cats.any((c) => c.categoryId == categoryId)) {
                    categoryId = null;
                    categoryFromRule = false;
                  }
                }),
              ),
              HolderDropdown(
                fc: fc,
                funding: funding,
                value: holderId,
                onChanged: (v) => setState(() => holderId = v),
              ),
              if (funding?.cardId != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 4),
                  child: Text(
                    fc.invoiceHint(funding!.cardId, date) ?? '',
                    style: context.text.bodySmall?.copyWith(
                      color: context.colors.primary,
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 12),
            ProjectDropdown(
              fc: fc,
              value: projectId,
              onChanged: (v) => setState(() => projectId = v),
            ),
            const SizedBox(height: 12),
            if (funding?.cardId != null && !isTransfer)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Status acompanha a fatura'),
                subtitle: const Text(
                  'Compras no cartão ficam pagas quando a fatura é paga.',
                ),
              )
            else
              DropdownButtonFormField<TransactionStatus>(
                initialValue: status,
                decoration: InputDecoration(
                  labelText: installment ? 'Status da 1ª parcela' : 'Status',
                ),
                items: [
                  for (final s in TransactionStatus.values)
                    DropdownMenuItem(value: s, child: Text(s.label)),
                ],
                onChanged: (s) => setState(() => status = s!),
              ),
            const SizedBox(height: 12),
            TextFormField(
              controller: notes,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Observações (opcional)',
              ),
            ),
            if (!recurring && !installment) ...[
              const SizedBox(height: 12),
              TagsField(
                value: tags,
                suggestions: fc.allTags,
                onChanged: (v) => setState(() => tags = v),
              ),
            ],
            if (canAdvanced && !isTransfer) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                key: const ValueKey('switch-recurring'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  converting ? 'Tornar recorrente' : 'Transação recorrente',
                ),
                subtitle: Text(
                  funding?.cardId != null
                      ? 'Repete no cartão (ex.: assinatura): cada cobrança entra na fatura do mês'
                      : 'Gera ocorrências futuras automaticamente',
                ),
                value: recurring,
                onChanged: (v) => setState(() {
                  recurring = v;
                  if (v) installment = false;
                }),
              ),
              if (recurring) _recurrenceFields(),
              if (!widget.sharing)
                SwitchListTile(
                  key: const ValueKey('switch-installment'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    type == TransactionType.income
                        ? (converting
                              ? 'Parcelar esta receita'
                              : 'Receita parcelada')
                        : (converting
                              ? 'Parcelar esta compra'
                              : 'Compra parcelada'),
                  ),
                  subtitle: Text(
                    type == TransactionType.income
                        ? 'Ex.: reembolso em parcelas. Informe o valor total; cada parcela entra num mês'
                        : funding?.cardId != null
                        ? 'Divide o valor total; cada parcela vai para uma fatura'
                        : 'Divide o valor total em parcelas',
                  ),
                  value: installment,
                  onChanged: (v) => setState(() {
                    installment = v;
                    if (v) recurring = false;
                  }),
                ),
              if (installment) ...[
                IntField(
                  controller: installmentsCtrl,
                  label: 'Número de parcelas',
                  min: 2,
                  max: 120,
                  onChanged: (_) => setState(() {}),
                ),
                if (value != null && n >= 2)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, left: 4),
                    child: Text(
                      '$n× de ${value.split(n).first.format()}'
                      '${value.split(n).toSet().length > 1 ? ' (ajuste de centavos na 1ª)' : ''}',
                      style: context.text.bodyMedium?.copyWith(
                        color: context.colors.primary,
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: saving ? null : () => _save(fc),
            child: saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    isEdit
                        ? 'Salvar alterações'
                        : widget.sharing
                        ? 'Continuar para a divisão'
                        : 'Salvar',
                  ),
          ),
        ),
      ),
    );
  }

  Widget _recurrenceFields() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          DropdownButtonFormField<RecurrenceFrequency>(
            initialValue: frequency,
            decoration: const InputDecoration(labelText: 'Frequência'),
            items: [
              for (final f in RecurrenceFrequency.values)
                DropdownMenuItem(value: f, child: Text(f.label)),
            ],
            onChanged: (f) => setState(() => frequency = f!),
          ),
          if (frequency == RecurrenceFrequency.custom) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: IntField(
                    controller: intervalCtrl,
                    label: 'A cada',
                    min: 1,
                    max: 365,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<RecurrenceUnit>(
                    initialValue: unit,
                    decoration: const InputDecoration(labelText: 'Unidade'),
                    items: [
                      for (final u in RecurrenceUnit.values)
                        DropdownMenuItem(value: u, child: Text(u.label)),
                    ],
                    onChanged: (u) => setState(() => unit = u!),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          DropdownButtonFormField<RecurrenceEnd>(
            key: const ValueKey('recurrence-end'),
            initialValue: endMode,
            decoration: const InputDecoration(labelText: 'Termina'),
            items: const [
              DropdownMenuItem(
                value: RecurrenceEnd.never,
                child: Text('Nunca (sem data final)'),
              ),
              DropdownMenuItem(
                value: RecurrenceEnd.count,
                child: Text('Após uma quantidade de vezes'),
              ),
              DropdownMenuItem(
                value: RecurrenceEnd.date,
                child: Text('Em uma data'),
              ),
            ],
            onChanged: (m) => setState(() => endMode = m!),
          ),
          if (endMode == RecurrenceEnd.count) ...[
            const SizedBox(height: 12),
            IntField(
              key: const ValueKey('recurrence-count'),
              controller: repeatCtrl,
              label: 'Quantidade de vezes',
              min: 1,
              max: 600,
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (endMode == RecurrenceEnd.date) ...[
            const SizedBox(height: 12),
            DateField(
              value: endDate,
              label: 'Data final',
              clearable: true,
              onChanged: (d) => setState(() => endDate = d),
            ),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _recurrenceSummary(),
                key: const ValueKey('recurrence-summary'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Como a recorrência termina: nunca, após N vezes ou numa data.
enum RecurrenceEnd { never, count, date }

extension on _TransactionFormScreenState {
  /// Resumo da recorrência: início e, se houver, quantas vezes e até quando.
  String _recurrenceSummary() {
    final start = 'Repete a partir de ${Dates.format(date)}';
    final n = _repeatCount;
    if (endMode == RecurrenceEnd.count && n != null) {
      final last = Recurrence.nthOccurrence(_draftRule, n);
      final value = Money.tryEval(amount.text);
      final total = value == null || value.cents == 0
          ? ''
          : ' · total ${(value * n).format()}';
      return n == 1
          ? '$start (uma vez só).'
          : '$start, $n vezes: a última em ${Dates.format(last)}$total.';
    }
    if (endMode == RecurrenceEnd.date && endDate != null) {
      return '$start até ${Dates.format(endDate!)}.';
    }
    return '$start, no mesmo dia, sem data final.';
  }
}

/// O que acontece com o estabelecimento lido ao salvar.
String _merchantText(AiReceipt r, FinanceController fc) {
  final known =
      fc.establishmentById[r.establishmentId] ??
      fc
          .matchEstablishment(cnpj: r.merchantCnpj, name: r.merchantName)
          ?.establishment;
  final cnpj = r.merchantCnpj == null
      ? ''
      : ' · CNPJ ${Cnpj.format(r.merchantCnpj)}';
  final name = known?.name ?? r.merchantName ?? 'Estabelecimento';
  return known != null
      ? '$name$cnpj. Já está no cadastro de estabelecimentos: a categoria veio '
            'de lá. Se trocar, o cadastro passa a usar a nova.'
      : '$name$cnpj. Estabelecimento novo: ao salvar, entra no cadastro com a '
            'categoria escolhida e as próximas compras nele já vêm classificadas.';
}

class _Notice extends StatelessWidget {
  final String text;
  const _Notice(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.colors.primary.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Icon(Icons.info_outline, size: 18, color: context.colors.primary),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: context.text.bodySmall)),
      ],
    ),
  );
}
