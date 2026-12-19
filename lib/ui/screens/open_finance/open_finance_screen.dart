import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../../core/dates.dart';
import '../../../core/money.dart';
import '../../../data/cloud/cloud_auth_service.dart';
import '../../../data/cloud/pluggy_connect.dart';
import '../../../data/open_finance.dart';
import '../../../domain/models/entities.dart';
import '../../../domain/open_finance/bank_sync.dart';
import '../../../state/auth_controller.dart';
import '../../../state/finance_controller.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/plan_upsell.dart';
import '../../app_shell.dart';

/// Conexões Open Finance: consentimento, sincronização, importação,
/// detecção de duplicidade e conciliação.
class OpenFinanceScreen extends StatelessWidget {
  /// Embutida como aba de uma central: sem Scaffold AppBar próprio.
  final bool embedded;
  const OpenFinanceScreen({super.key, this.embedded = false});

  Future<void> _connect(BuildContext context, FinanceController fc) async {
    if (fc.openFinance.connectsByItemId) return _connectByItem(context, fc);
    final insts = await fc.openFinance.institutions();
    if (!context.mounted) return;
    final inst = await showModalBottomSheet<OFInstitution>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Você será redirecionado ao ambiente da instituição para autorizar o compartilhamento. '
                'O app nunca pede sua senha bancária.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ),
            for (final i in insts)
              ListTile(
                leading: const Icon(Icons.account_balance),
                title: Text(i.name),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (inst != null && context.mounted) {
      await runAction(
        context,
        () => fc.connectInstitution(inst),
        success: 'Consentimento autorizado: ${inst.name}',
      );
    }
  }

  /// Provedor real (Pluggy): assistente em passos. Na web, a janela da
  /// Pluggy abre dentro do app e devolve a conexão sem copiar IDs.
  Future<void> _connectByItem(
    BuildContext context,
    FinanceController fc,
  ) async {
    var configured = false;
    final ok = await runAction(
      context,
      () async => configured = await fc.openFinance.isConfigured(),
    );
    if (!ok || !context.mounted) return;
    if (!configured) return _notConfigured(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => const _ConnectGuide(),
    );
    if (choice == null || !context.mounted) return;
    String? itemId;
    if (choice == 'window' && pluggyConnectSupported) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      ({String token, int? connectorId, bool? meuPluggy})? session;
      final got = await runAction(
        context,
        () async => session = await fc.openFinance.connectSession(),
      );
      if (!got || session == null || !context.mounted) return;
      if (session!.meuPluggy == false) {
        final go = await _meuPluggyMissing(context);
        if (!go || !context.mounted) return;
      }
      var opened = false;
      final ok = await runAction(context, () async {
        opened = true;
        itemId = await openPluggyConnect(
          session!.token,
          dark: dark,
          connectorId: session!.connectorId,
        );
      });
      if (!ok || !context.mounted) return;
      if (opened && itemId == null) {
        showMessage(
          context,
          'A conexão não foi concluída. Na janela da Pluggy, entre com a conta do '
          'Meu Pluggy, marque as contas e toque em Continuar até aparecer "Sucesso".',
          error: true,
        );
        return;
      }
    } else {
      if (!context.mounted) return;
      itemId = await _askItemId(context);
    }
    final id = itemId;
    if (id == null || id.trim().isEmpty || !context.mounted) return;
    var added = 0;
    final linked = await runAction(
      context,
      () async => added = await fc.connectItem(id),
    );
    if (linked && context.mounted) await _connected(context, added);
  }

  /// O conector Meu Pluggy não está liberado na aplicação da Pluggy do
  /// servidor: o administrador precisa ligar no painel. Devolve true para
  /// abrir a janela mesmo assim (escolhendo o banco direto).
  Future<bool> _meuPluggyMissing(BuildContext context) async {
    final admin = context.read<AuthController>().isAdmin;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Meu Pluggy ainda não liberado'),
        content: Text(
          admin
              ? 'A aplicação da Pluggy usada pelo servidor ainda não tem o conector "MeuPluggy" ativo, '
                    'então ele não aparece na janela.\n\n'
                    'No painel da Pluggy, abra sua aplicação › Conectores, ative "MeuPluggy" e salve. '
                    'Depois toque de novo em Conectar banco.'
              : 'O Meu Pluggy ainda não foi liberado neste app. Peça ao administrador para ativá-lo.',
        ),
        actions: [
          if (admin)
            TextButton(
              onPressed: () =>
                  launchUrl(Uri.parse('https://dashboard.pluggy.ai/')),
              child: const Text('Abrir painel da Pluggy'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Abrir a janela mesmo assim'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
    return r ?? false;
  }

  Future<void> _notConfigured(BuildContext context) {
    final admin = context.read<AuthController>().isAdmin;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Falta um ajuste no servidor'),
        content: Text(
          admin
              ? 'O servidor do app ainda não tem as chaves da Pluggy, a empresa autorizada '
                    'pelo Banco Central que busca os dados dos bancos.\n\n'
                    'Isso é feito uma vez só: no painel do Render, em financas-api › Environment, '
                    'preencha PLUGGY_CLIENT_ID e PLUGGY_CLIENT_SECRET (copiados de '
                    'dashboard.pluggy.ai › sua aplicação) e salve. Depois de 1 minuto, tente de novo.'
              : 'O Open Finance ainda não foi ativado neste app. Peça ao administrador '
                    'para configurar a Pluggy e tente de novo.',
        ),
        actions: [
          if (admin)
            TextButton(
              onPressed: () => launchUrl(
                Uri.parse(
                  'https://dashboard.render.com/web/srv-db1m3nfavr4c73cjgc80/env',
                ),
              ),
              child: const Text('Abrir Render'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Entendi'),
          ),
        ],
      ),
    );
  }

  /// Plano B: colar o ID da conexão (Item ID) criado no dashboard da Pluggy.
  Future<String?> _askItemId(BuildContext context) async {
    final ctrl = TextEditingController();
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Colar ID da conexão'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'No dashboard.pluggy.ai, abra sua aplicação, vá na conexão do Meu Pluggy '
              'e copie o "Item ID". Ele tem este formato: '
              'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'ID da conexão (Item ID)',
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Conectar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return id;
  }

  Future<void> _connected(BuildContext context, int added) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.check_circle_outline),
      title: Text(
        added == 0
            ? 'Essas contas já estavam conectadas'
            : added == 1
            ? '1 conta conectada'
            : '$added contas conectadas',
      ),
      content: const Text(
        'Falta só um passo: em cada conta ou cartão da lista, escolha em '
        '"Vincular a conta/cartão" qual conta do app ela representa.\n\n'
        'Daí em diante a sincronização é automática: o banco atualiza os dados e o app '
        'traz o que mudou sozinho. Agendamentos do banco entram na projeção como '
        'previstos e, quando o banco confirma, viram o mesmo lançamento, sem contar duas vezes. '
        'O que você já tinha lançado à mão é reconhecido e não duplica.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Entendi'),
        ),
      ],
    ),
  );

  Future<void> _syncAll(BuildContext context, FinanceController fc) async {
    final results = <BankSyncResult>[];
    var failed = 0;
    final seen = <String>{};
    for (final c in fc.connections.where(
      (c) => c.consentStatus == ConsentStatus.active,
    )) {
      if (!seen.add(c.providerItemId ?? c.id)) continue;
      try {
        results.add(await fc.syncNow(c));
      } catch (_) {
        failed++;
      }
    }
    if (context.mounted) {
      showMessage(
        context,
        syncSummary(results) + (failed > 0 ? ' · $failed com erro' : ''),
        error: failed > 0 && results.isEmpty,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Fora do Premium: só a demonstração (o servidor também recusa).
    if (!isPremiumPlan(context)) return OpenFinanceDemo(embedded: embedded);
    final fc = context.watch<FinanceController>();
    final pending =
        fc.externalTransactions
            .where((e) => e.status == ExternalTxStatus.pending)
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final syncAll = fc.connections.length > 1
        ? IconButton(
            tooltip: 'Sincronizar tudo',
            icon: const Icon(Icons.sync),
            onPressed: () => _syncAll(context, fc),
          )
        : null;
    return Scaffold(
      appBar: embedded
          ? null
          : AppBar(
              leading: ShellMenuButton.maybe(context),
              title: const Text('Open Finance'),
              actions: [?syncAll],
            ),
      floatingActionButton: FloatingActionButton.extended(
        isExtended: !isPhone(context),
        heroTag: 'fab-of',
        onPressed: () => _connect(context, fc),
        icon: const Icon(Icons.add_link),
        label: const Text('Conectar banco'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (embedded && syncAll != null)
            Align(alignment: Alignment.centerRight, child: syncAll),
          if (fc.openFinance.isSandbox)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context.fin.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Provedor em modo sandbox: conexões e transações são simuladas. '
                'Entre com a conta na nuvem para usar o Open Finance real (Pluggy).',
                style: context.text.bodySmall,
              ),
            ),
          if (!fc.openFinance.isSandbox && fc.connections.isNotEmpty)
            _AutoSyncBanner(fc: fc),
          const SizedBox(height: 12),
          if (fc.connections.isEmpty && fc.openFinance.connectsByItemId)
            _HowItWorks(onStart: () => _connect(context, fc))
          else if (fc.connections.isEmpty)
            const EmptyState(
              icon: Icons.hub_outlined,
              title: 'Nenhuma conexão',
              message: 'Conecte uma instituição para importar transações e conciliar com seus lançamentos.',
            ),
          for (final c in fc.connections) _ConnectionCard(connection: c),
          if (pending.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Transações para revisar (${pending.length})',
                    style: context.text.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Toque em ⋮ em cada uma: "Importar como novo" cria o lançamento; '
                    '"Conciliar" liga a um lançamento que você já fez; "Ignorar" descarta '
                    '(use para pagamento de fatura e transferências entre suas contas).',
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
            Card(
              child: Column(
                children: [for (final e in pending) _ExternalTile(ext: e)],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  final OpenFinanceConnection connection;
  const _ConnectionCard({required this.connection});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final c = connection;
    final active = c.consentStatus == ConsentStatus.active;
    final items = fc.externalTransactions.where((e) => e.connectionId == c.id);
    final status = fc.itemStatusOf(c);
    final scheduled = items
        .where(
          (e) =>
              e.providerPending &&
              (e.status == ExternalTxStatus.imported ||
                  e.status == ExternalTxStatus.matched),
        )
        .length;
    final inGroup = items
        .where((e) => e.status == ExternalTxStatus.inGroup)
        .length;
    final linkedToApp = c.linkedAccountId != null || c.linkedCardId != null;
    final color = !active
        ? context.fin.warning
        : status?.needsRenewal == true
        ? context.fin.negative
        : context.fin.positive;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SectionCard(
        title: c.institutionName,
        trailing: Pill(
          active && status?.needsRenewal == true
              ? 'Renovar'
              : c.consentStatus.label,
          color: color,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InfoRow.text(
              'Consentimento até',
              c.consentExpiresAt == null
                  ? '—'
                  : Dates.format(c.consentExpiresAt!),
            ),
            if (status?.providerUpdatedAt != null)
              InfoRow.text(
                'Dados do banco de',
                dateTimeBr(status!.providerUpdatedAt!),
              ),
            InfoRow.text(
              'Última sincronização',
              c.lastSyncAt == null ? 'Nunca' : dateTimeBr(c.lastSyncAt!),
            ),
            if (status?.nextAutoSyncAt != null)
              InfoRow.text(
                'Próxima atualização automática',
                dateTimeBr(status!.nextAutoSyncAt!),
              ),
            InfoRow.text('Transações recebidas', '${items.length}'),
            if (scheduled > 0)
              InfoRow.text('Previstas pelo banco', '$scheduled na projeção'),
            if (inGroup > 0)
              InfoRow.text(
                'Já lançadas no grupo',
                '$inGroup (compras de dependentes do cartão)',
              ),
            if (status != null && status.message != null)
              _StatusNote(status: status),
            if (c.lastError != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Falha na última sincronização: ${c.lastError}',
                  style: TextStyle(color: context.fin.negative),
                ),
              ),
            if (status != null &&
                (status.needsRenewal || status.health == 'expiring'))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton.icon(
                  icon: const Icon(Icons.verified_user_outlined),
                  label: const Text('Renovar consentimento'),
                  onPressed: () => _renew(context, fc, c),
                ),
              ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: c.linkedAccountId != null
                  ? 'a:${c.linkedAccountId}'
                  : c.linkedCardId != null
                  ? 'c:${c.linkedCardId}'
                  : null,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Vincular a conta/cartão',
                helperText: c.linkedAccountId == null && c.linkedCardId == null
                    ? 'Escolha qual conta ou cartão do app é este'
                    : null,
              ),
              items: [
                const DropdownMenuItem(
                  value: null,
                  child: Text('Não vinculado'),
                ),
                for (final a in fc.activeAccounts)
                  DropdownMenuItem(value: 'a:${a.id}', child: Text(a.name)),
                for (final k in fc.activeCards)
                  DropdownMenuItem(value: 'c:${k.id}', child: Text(k.name)),
              ],
              onChanged: (v) => fc.linkConnection(
                c,
                accountId: v != null && v.startsWith('a:')
                    ? v.substring(2)
                    : null,
                cardId: v != null && v.startsWith('c:') ? v.substring(2) : null,
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lançar sozinho o que não tiver par'),
              subtitle: Text(
                linkedToApp
                    ? 'Ligado: o que o banco confirmar e não bater com um lançamento seu entra como concluído. '
                          'Desligado: fica em "Transações para revisar".'
                    : 'Vincule a uma conta ou cartão do app para usar.',
              ),
              value: c.autoImport && linkedToApp,
              onChanged: linkedToApp ? (v) => fc.setAutoImport(c, v) : null,
            ),
            if (c.linkedCardId case final cardId?)
              _DependentCards(cardId: cardId),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    icon: const Icon(Icons.sync),
                    label: const Text('Sincronizar agora'),
                    onPressed: !active
                        ? null
                        : () async {
                            try {
                              final r = await fc.syncNow(c);
                              if (context.mounted) {
                                showMessage(context, syncSummary([r]));
                              }
                            } catch (e) {
                              if (context.mounted) {
                                showMessage(context, '$e', error: true);
                              }
                            }
                          },
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  onSelected: (v) async {
                    if (v == 'revoke') {
                      final ok = await confirmDialog(
                        context,
                        title: 'Revogar consentimento?',
                        message: 'A instituição deixará de compartilhar dados. Transações já importadas são mantidas.',
                        confirm: 'Revogar',
                        destructive: true,
                      );
                      if (ok && context.mounted) {
                        await runAction(
                          context,
                          () => fc.revokeConnection(c),
                          success: 'Consentimento revogado',
                        );
                      }
                    }
                    if (v == 'delete' && context.mounted) {
                      final ok = await confirmDialog(
                        context,
                        title: 'Remover conexão?',
                        message: 'Remove a conexão e as transações ainda não importadas. Lançamentos já importados permanecem.',
                        confirm: 'Remover',
                        destructive: true,
                      );
                      if (ok && context.mounted) {
                        await runAction(
                          context,
                          () => fc.deleteConnection(c),
                          success: 'Conexão removida',
                        );
                      }
                    }
                  },
                  itemBuilder: (_) => [
                    if (active)
                      const PopupMenuItem(
                        value: 'revoke',
                        child: Text('Revogar consentimento'),
                      ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text('Remover'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Renova o consentimento na janela do provedor (modo de atualização da
/// conexão). Fora da web, orienta a renovar pelo Meu Pluggy.
Future<void> _renew(
  BuildContext context,
  FinanceController fc,
  OpenFinanceConnection c,
) async {
  if (!pluggyConnectSupported) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renovar consentimento'),
        content: const Text(
          'Abra o app pelo navegador (versão web) e toque de novo em "Renovar consentimento": '
          'a janela da Pluggy abre o banco para você autorizar outra vez. '
          'Se conectou pelo Meu Pluggy, renove lá em meu.pluggy.ai.',
        ),
        actions: [
          TextButton(
            onPressed: () => launchUrl(Uri.parse('https://meu.pluggy.ai')),
            child: const Text('Abrir Meu Pluggy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Entendi'),
          ),
        ],
      ),
    );
    return;
  }
  final dark = Theme.of(context).brightness == Brightness.dark;
  String? done;
  final ok = await runAction(context, () async {
    final token = await fc.renewConsentToken(c);
    done = await openPluggyConnect(
      token,
      dark: dark,
      updateItem: c.providerItemId,
    );
  });
  if (!ok || done == null || !context.mounted) return;
  await runAction(
    context,
    () => fc.afterConsentRenewed(c),
    success: 'Consentimento renovado. A sincronização voltou a funcionar.',
  );
}

/// "dd/mm/aaaa às hh:mm".
String dateTimeBr(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${Dates.format(l)} às ${two(l.hour)}:${two(l.minute)}';
}

/// Resumo de uma ou mais sincronizações para a mensagem na tela.
String syncSummary(List<BankSyncResult> rs) {
  int sum(int Function(BankSyncResult) f) => rs.fold(0, (a, r) => a + f(r));
  final added = sum((r) => r.added);
  final matched = sum((r) => r.matched);
  final imported = sum((r) => r.imported);
  final scheduled = sum((r) => r.scheduled);
  final confirmed = sum((r) => r.confirmed);
  final removed = sum((r) => r.removed);
  final inGroup = sum((r) => r.inGroup);
  if (added == 0 && confirmed == 0 && removed == 0) {
    return 'Tudo em dia: nada novo no banco';
  }
  final review = added - matched - imported - scheduled - inGroup;
  return [
    if (added > 0) '$added novas',
    if (matched > 0) '$matched conciliadas',
    if (inGroup > 0) '$inGroup já lançadas no grupo',
    if (imported > 0) '$imported lançadas',
    if (scheduled > 0) '$scheduled previstas na projeção',
    if (confirmed > 0) '$confirmed confirmadas pelo banco',
    if (removed > 0) '$removed removidas no banco',
    if (review > 0) '$review para revisar',
  ].join(' · ');
}

class _StatusNote extends StatelessWidget {
  final OFItemStatus status;
  const _StatusNote({required this.status});

  @override
  Widget build(BuildContext context) {
    final bad = status.needsRenewal || status.health == 'error';
    final color = bad ? context.fin.negative : context.fin.warning;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            status.health == 'updating'
                ? Icons.hourglass_top
                : bad
                ? Icons.error_outline
                : Icons.info_outline,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(status.message!, style: context.text.bodySmall)),
        ],
      ),
    );
  }
}

class _AutoSyncBanner extends StatelessWidget {
  final FinanceController fc;
  const _AutoSyncBanner({required this.fc});

  @override
  Widget build(BuildContext context) {
    final on = fc.autoSyncEnabled;
    final last = fc.lastAutoSyncAt;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (on ? context.fin.positive : context.fin.warning).withValues(
          alpha: 0.10,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            fc.autoSyncing ? Icons.sync : Icons.autorenew,
            color: on ? context.fin.positive : context.fin.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              on
                  ? 'Sincronização automática ligada: o banco atualiza os dados e o app '
                        'traz o que mudou sozinho (ao abrir e a cada 15 minutos).'
                        '${last == null ? '' : ' Última verificação: ${dateTimeBr(last)}.'}'
                  : 'O app traz o que mudou ao abrir e a cada 15 minutos. Os avisos '
                        'automáticos do banco ainda não estão ativos no servidor.',
              style: context.text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExternalTile extends StatelessWidget {
  final ExternalTransaction ext;
  const _ExternalTile({required this.ext});

  @override
  Widget build(BuildContext context) {
    final fc = context.read<FinanceController>();
    final conn = fc.connections
        .where((c) => c.id == ext.connectionId)
        .firstOrNull;
    return ListTile(
      title: Text(ext.description),
      subtitle: Text(
        '${Dates.format(ext.date)} · ${conn?.institutionName ?? ''}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MoneyText(
            ext.signedAmount,
            colorize: true,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (conn == null) return;
              if (v == 'import') {
                await runAction(
                  context,
                  () => fc.importExternal(ext, conn),
                  success: 'Transação importada',
                );
              } else if (v == 'ignore') {
                await runAction(
                  context,
                  () => fc.ignoreExternal(ext),
                  success: 'Transação ignorada',
                );
              } else if (v == 'match') {
                final candidates =
                    fc.data.transactions
                        .where(
                          (t) =>
                              !t.isTransfer &&
                              t.externalId == null &&
                              (t.type == TransactionType.income) ==
                                  ext.signedAmount.isPositive &&
                              t.date.difference(ext.date).inDays.abs() <= 15,
                        )
                        .toList()
                      ..sort(
                        (a, b) => (a.amount - ext.signedAmount.abs()).cents
                            .abs()
                            .compareTo(
                              (b.amount - ext.signedAmount.abs()).cents.abs(),
                            ),
                      );
                final target = await showModalBottomSheet<FinTransaction>(
                  context: context,
                  showDragHandle: true,
                  builder: (ctx) => candidates.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Nenhum lançamento compatível nos últimos 15 dias.',
                          ),
                        )
                      : ListView(
                          shrinkWrap: true,
                          children: [
                            for (final t in candidates.take(20))
                              ListTile(
                                title: Text(t.description),
                                subtitle: Text(
                                  '${Dates.format(t.date)} · ${fc.engine.locationLabel(t)}',
                                ),
                                trailing: Text(t.amount.format()),
                                onTap: () => Navigator.pop(ctx, t),
                              ),
                          ],
                        ),
                );
                if (target != null && context.mounted) {
                  await runAction(
                    context,
                    () => fc.reconcileExternal(ext, target),
                    success: 'Conciliado com “${target.description}”',
                  );
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'import', child: Text('Importar como novo')),
              PopupMenuItem(
                value: 'match',
                child: Text('Conciliar com lançamento'),
              ),
              PopupMenuItem(value: 'ignore', child: Text('Ignorar')),
            ],
          ),
        ],
      ),
    );
  }
}

/// Explicação mostrada antes da primeira conexão.
class _HowItWorks extends StatelessWidget {
  final VoidCallback onStart;
  const _HowItWorks({required this.onStart});

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'Traga os lançamentos do banco automaticamente',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Pelo Open Finance, do Banco Central, o app lê o extrato das suas contas e '
            'cartões. Ele só lê: não faz pagamentos e nunca vê sua senha do banco. '
            'Você pode cancelar quando quiser.',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 12),
          const _Step(
            n: 1,
            title: 'Autorize seus bancos no Meu Pluggy',
            text: 'Serviço gratuito e autorizado pelo Banco Central. Você escolhe o banco e aprova no app dele.',
          ),
          const _Step(
            n: 2,
            title: 'Traga para o Finanças',
            text: 'Na janela que abre aqui, escolha "MeuPluggy" e marque as contas e cartões.',
          ),
          const _Step(
            n: 3,
            title: 'Vincule e sincronize',
            text: 'Diga qual conta do app é cada conta do banco e toque em Sincronizar.',
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.add_link),
            label: const Text('Começar'),
            onPressed: onStart,
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int n;
  final String title;
  final String text;
  const _Step({required this.n, required this.title, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: scheme.primaryContainer,
            child: Text(
              '$n',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: context.text.titleSmall),
                const SizedBox(height: 2),
                Text(text, style: context.text.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Assistente de conexão: devolve 'window' (janela da Pluggy) ou 'id'
/// (colar o ID manualmente).
class _ConnectGuide extends StatelessWidget {
  const _ConnectGuide();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Conectar seus bancos', style: context.text.titleLarge),
            const SizedBox(height: 16),
            const _Step(
              n: 1,
              title: 'Seus bancos já estão no Meu Pluggy?',
              text:
                  'Se ainda não, abra o Meu Pluggy, crie a conta (pode ser com o Google), '
                  'toque em conectar conta, escolha o banco e aprove no app do banco. '
                  'Volte aqui quando terminar. Se já fez isso, pule para o passo 2.',
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.open_in_new),
                label: const Text('Abrir Meu Pluggy'),
                onPressed: () => launchUrl(Uri.parse('https://meu.pluggy.ai')),
              ),
            ),
            const SizedBox(height: 16),
            _Step(
              n: 2,
              title: 'Traga as contas para o Finanças',
              text: pluggyConnectSupported
                  ? 'Vai abrir a janela do Meu Pluggy. Entre com a mesma conta do passo 1 '
                        '(ex.: Google), marque as contas e cartões que quer ver aqui e confirme.'
                  : 'Cole o ID da conexão (Item ID) do dashboard da Pluggy.',
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                pluggyConnectSupported ? 'window' : 'id',
              ),
              child: Text(
                pluggyConnectSupported
                    ? 'Conectar com o Meu Pluggy'
                    : 'Continuar',
              ),
            ),
            if (pluggyConnectSupported)
              TextButton(
                onPressed: () => Navigator.pop(context, 'id'),
                child: const Text('Avançado: colar ID da conexão'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Open Finance fora do Premium: um banco e lançamentos fictícios mostram
/// como funciona, e "Me avise quando lançar" registra o interesse.
class OpenFinanceDemo extends StatefulWidget {
  /// Embutida como aba de uma central: sem Scaffold AppBar próprio.
  final bool embedded;
  const OpenFinanceDemo({super.key, this.embedded = false});
  @override
  State<OpenFinanceDemo> createState() => _OpenFinanceDemoState();
}

class _OpenFinanceDemoState extends State<OpenFinanceDemo> {
  bool _busy = false;
  bool _done = false;

  static const _bank = 'Banco Exemplo';
  static final _txs = <(String, String, int)>[
    ('Supermercado Bom Preço', 'Mercado', -18742),
    ('Salário', 'Receita', 520000),
    ('Posto Avenida', 'Transporte', -21000),
    ('Farmácia Saúde', 'Saúde', -4590),
    ('Streaming de filmes', 'Assinaturas', -3990),
    ('Pix recebido · Ana', 'Receita', 7500),
  ];

  Future<void> _notify() async {
    final auth = context.read<AuthController>();
    final service = auth.service;
    if (service is! CloudAuthService || (auth.user?.isDemo ?? true)) {
      showMessage(context, 'Disponível nas contas na nuvem.');
      return;
    }
    setState(() => _busy = true);
    final ok = await runAction(
      context,
      () => service.api.post('openfinance/interest', const {}),
    );
    if (mounted) {
      setState(() {
        _busy = false;
        _done = ok;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final subtle = context.text.bodySmall?.copyWith(color: context.fin.subtle);
    return Scaffold(
      appBar: widget.embedded
          ? null
          : AppBar(
              leading: ShellMenuButton.maybe(context),
              title: const Text('Open Finance'),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text(
            'Com o Premium, o app busca sozinho os lançamentos das suas contas e '
            'cartões pelo Open Finance do Banco Central: você autoriza no app do '
            'banco (sem informar senha aqui), confere o que chegou e importa com '
            'um toque. O que você já tinha lançado é reconhecido e não duplica.',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: _bank,
            trailing: Pill(
              'Demonstração · dados fictícios',
              color: context.fin.warning,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Conta corrente · transações recebidas', style: subtle),
                const SizedBox(height: 4),
                for (final (i, t) in _txs.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(
                      t.$3 < 0 ? Icons.south_west : Icons.north_east,
                      color: t.$3 < 0
                          ? context.fin.negative
                          : context.fin.positive,
                    ),
                    title: Text(t.$1),
                    subtitle: Text(
                      '${Dates.format(today.subtract(Duration(days: i * 2)))} · ${t.$2}',
                    ),
                    trailing: Text(
                      Money(t.$3).format(),
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: t.$3 < 0
                            ? context.fin.negative
                            : context.fin.positive,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'O Open Finance faz parte do plano Premium e está chegando. Quer '
            'saber quando estiver disponível?',
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: 12),
          if (_done)
            Row(
              children: [
                Icon(Icons.check_circle_outline, color: context.fin.positive),
                const SizedBox(width: 8),
                const Expanded(child: Text('Pronto, avisaremos você.')),
              ],
            )
          else
            FilledButton.icon(
              key: const ValueKey('of-interest'),
              icon: const Icon(Icons.notifications_active_outlined),
              label: const Text('Me avise quando lançar'),
              onPressed: _busy ? null : _notify,
            ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => openSubscription(context),
            child: const Text('Ver planos'),
          ),
        ],
      ),
    );
  }
}

/// Cartões do grupo de outros participantes que são adicionais
/// (dependentes) do cartão vinculado: as compras deles chegam no banco do
/// titular e já estão no grupo, então não entram de novo.
class _DependentCards extends StatelessWidget {
  final String cardId;
  const _DependentCards({required this.cardId});

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    final s = fc.sharedState;
    final options = fc.dependentCardOptions(cardId, s);
    if (options.isEmpty) return const SizedBox.shrink();
    final chosen = fc.dependentShareCardIds(cardId, s);
    return Padding(
      key: const ValueKey('of-dependent-cards'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Cartões adicionais deste cartão',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(
            'Este é um cartão do grupo. Marque os cartões dos outros '
            'participantes que são adicionais (dependentes) dele: o banco '
            'traz as compras deles, que já estão no grupo, e elas não entram '
            'de novo. Desmarque o cartão próprio de outra pessoa.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          for (final k in options)
            CheckboxListTile(
              key: ValueKey('of-dependent-${k.id}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: chosen.contains(k.id),
              title: Text(k.name),
              subtitle: k.ownerName.isEmpty ? null : Text(k.ownerName),
              onChanged: (v) => runAction(
                context,
                () => fc.setDependentShareCard(cardId, k.id, v ?? false),
              ),
            ),
        ],
      ),
    );
  }
}
