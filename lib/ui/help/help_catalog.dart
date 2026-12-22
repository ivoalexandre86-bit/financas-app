import 'package:flutter/material.dart';

import 'help_content.dart' show HelpStep;
import 'coach_tour.dart' show TourStep;

/// Um tópico de ajuda que o assistente entende e responde: título, palavras
/// que casam a pergunta, resposta em passos e, se der, um "Mostrar na tela".
class HelpTopic {
  final String id;
  final String title;

  /// Palavras/sinônimos que fazem a pergunta casar com este tópico.
  final List<String> keywords;
  final String intro;
  final List<HelpStep> steps;

  /// Passo a passo na tela (vazio = sem "Mostrar na tela").
  final List<TourStep> tour;

  /// Ids de tópicos sugeridos como "Talvez você queira".
  final List<String> related;
  const HelpTopic({
    required this.id,
    required this.title,
    required this.keywords,
    required this.intro,
    required this.steps,
    this.tour = const [],
    this.related = const [],
  });

  bool get hasTour => tour.isNotEmpty;
}

/// Minúsculas e sem acentos, para casar ignorando acentuação.
String foldHelp(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

const List<HelpTopic> helpTopics = [
  HelpTopic(
    id: 'lancamento',
    title: 'Como faço um lançamento?',
    keywords: [
      'lancamento', 'lancar', 'lanco', 'gasto', 'gastei', 'despesa', 'receita',
      'registrar', 'adicionar', 'nova movimentacao', 'movimentacao', 'compra',
      'entrada', 'saida', 'pagamento', 'transferencia',
    ],
    intro: 'Registrar uma despesa, receita ou transferência.',
    steps: [
      HelpStep(Icons.receipt_long_outlined, 'Abra "Lançamentos" no menu.'),
      HelpStep(Icons.add, 'Toque em "+" (Nova movimentação).'),
      HelpStep(Icons.edit_outlined, 'Escolha o tipo (despesa, receita ou transferência), o valor, a conta/cartão, a categoria e a data.'),
      HelpStep(Icons.check_circle_outline, 'Confirme para salvar. Ele aparece na lista na hora.'),
    ],
    tour: [
      TourStep(goto: 'transactions', anchor: 'menu', text: 'Tudo começa no menu, em "Lançamentos".'),
      TourStep(goto: 'transactions', anchor: 'fab-lancamento', text: 'Toque em "+" (Nova movimentação) para abrir o formulário.'),
      TourStep(goto: 'transactions', text: 'No formulário, escolha o tipo, o valor, a conta ou cartão, a categoria e a data. Depois confirme.'),
    ],
    related: ['foto', 'whatsapp', 'fatura'],
  ),
  HelpTopic(
    id: 'conta-cartao',
    title: 'Como cadastro uma conta ou cartão?',
    keywords: [
      'conta', 'contas', 'cartao', 'cartoes', 'banco', 'cadastrar conta',
      'criar conta', 'novo cartao', 'carteira', 'saldo inicial', 'fechamento',
      'vencimento',
    ],
    intro: 'Cadastrar onde seu dinheiro fica e seus cartões de crédito.',
    steps: [
      HelpStep(Icons.account_balance_wallet_outlined, 'Abra "Contas e cartões" no menu.'),
      HelpStep(Icons.add, 'Toque em "+" e escolha conta ou cartão.'),
      HelpStep(Icons.credit_card, 'No cartão, informe o dia de fechamento, o de vencimento e a conta que paga a fatura.'),
      HelpStep(Icons.edit_outlined, 'Salve. Para mudar depois, toque no item para editar ou arquivar.'),
    ],
    tour: [
      TourStep(goto: 'wallet-manage', anchor: 'menu', text: 'No menu, abra "Contas e cartões".'),
      TourStep(goto: 'wallet-manage', text: 'Toque em "+" para criar uma conta ou um cartão. No cartão, informe fechamento, vencimento e a conta que paga a fatura.'),
    ],
    related: ['fatura', 'lancamento'],
  ),
  HelpTopic(
    id: 'fatura',
    title: 'Como registro o pagamento da fatura?',
    keywords: [
      'fatura', 'faturas', 'cartao de credito', 'pagar fatura', 'pagamento da fatura',
      'fechar fatura', 'invoice',
    ],
    intro: 'Ver a fatura do cartão e registrar o pagamento.',
    steps: [
      HelpStep(Icons.receipt_outlined, 'Abra "Faturas" no menu.'),
      HelpStep(Icons.credit_card, 'Escolha o cartão e o mês para ver o que compõe a fatura.'),
      HelpStep(Icons.payments_outlined, 'Registre o pagamento para abater do saldo e fechar o mês.'),
    ],
    tour: [
      TourStep(goto: 'invoices', anchor: 'menu', text: 'No menu, abra "Faturas".'),
      TourStep(goto: 'invoices', text: 'Escolha o cartão e o mês, confira os itens e registre o pagamento da fatura.'),
    ],
    related: ['conta-cartao', 'lancamento'],
  ),
  HelpTopic(
    id: 'orcamento',
    title: 'Como crio um orçamento?',
    keywords: [
      'orcamento', 'orcamentos', 'limite', 'limite de gasto', 'budget',
      'controlar gasto', 'teto',
    ],
    intro: 'Definir um limite de gasto por categoria, por mês.',
    steps: [
      HelpStep(Icons.savings_outlined, 'Abra "Orçamentos" no menu.'),
      HelpStep(Icons.add, 'Crie um orçamento escolhendo a categoria e o valor-limite.'),
      HelpStep(Icons.pie_chart_outline, 'As barras mostram quanto você já gastou; você é avisado ao se aproximar do limite.'),
    ],
    tour: [
      TourStep(goto: 'budgets', anchor: 'menu', text: 'No menu, abra "Orçamentos".'),
      TourStep(goto: 'budgets', text: 'Crie um orçamento com a categoria e o valor-limite do mês. As barras mostram o quanto você já gastou.'),
    ],
    related: ['meta', 'projecao'],
  ),
  HelpTopic(
    id: 'meta',
    title: 'Como crio uma meta?',
    keywords: ['meta', 'metas', 'objetivo', 'juntar', 'poupar', 'guardar dinheiro', 'poupanca'],
    intro: 'Criar um objetivo de poupança e acompanhar o progresso.',
    steps: [
      HelpStep(Icons.emoji_events_outlined, 'Abra "Metas" no menu.'),
      HelpStep(Icons.add, 'Crie uma meta com o valor-alvo e, se quiser, uma data.'),
      HelpStep(Icons.savings_outlined, 'Registre aportes para ver quanto falta.'),
    ],
    tour: [
      TourStep(goto: 'goals', anchor: 'menu', text: 'No menu, abra "Metas".'),
      TourStep(goto: 'goals', text: 'Crie uma meta com o valor-alvo e registre aportes para acompanhar o progresso.'),
    ],
    related: ['orcamento', 'projecao'],
  ),
  HelpTopic(
    id: 'projecao',
    title: 'Como vejo a projeção do saldo?',
    keywords: [
      'projecao', 'projetar', 'futuro', 'previsao', 'proximos meses', 'saldo futuro',
      'vai sobrar', 'vai faltar',
    ],
    intro: 'Ver como o saldo tende a ficar nos próximos meses.',
    steps: [
      HelpStep(Icons.table_chart_outlined, 'Abra "Projeção" no menu.'),
      HelpStep(Icons.account_balance_wallet_outlined, 'A tabela projeta entradas e saídas futuras (recorrências, parcelas, faturas).'),
      HelpStep(Icons.warning_amber_outlined, 'Fique de olho nos meses no vermelho para se planejar.'),
    ],
    tour: [
      TourStep(goto: 'projection', anchor: 'menu', text: 'No menu, abra "Projeção".'),
      TourStep(goto: 'projection', text: 'A tabela mostra o saldo projetado mês a mês. Mude a conta/visão no topo para projetar só uma parte.'),
    ],
    related: ['orcamento', 'relatorio'],
  ),
  HelpTopic(
    id: 'relatorio',
    title: 'Como gero um relatório (PDF/planilha)?',
    keywords: [
      'relatorio', 'relatorios', 'exportar', 'pdf', 'planilha', 'excel', 'baixar',
      'paineis', 'graficos', 'dashboard',
    ],
    intro: 'Ver os painéis e exportar seus números.',
    steps: [
      HelpStep(Icons.insights_outlined, 'Abra "Painéis e relatórios" no menu.'),
      HelpStep(Icons.tab, 'Nos painéis, veja gastos por categoria e evolução; na aba Exportar, baixe os relatórios.'),
      HelpStep(Icons.download_outlined, 'Escolha o período e o formato e faça o download.'),
    ],
    tour: [
      TourStep(goto: 'dashboards', anchor: 'menu', text: 'No menu, abra "Painéis e relatórios".'),
      TourStep(goto: 'dashboards', text: 'Veja os gráficos nos Painéis e, na aba Exportar, baixe o relatório no período e formato que quiser.'),
    ],
    related: ['projecao'],
  ),
  HelpTopic(
    id: 'whatsapp',
    title: 'Como lanço pelo WhatsApp?',
    keywords: ['whatsapp', 'whats', 'zap', 'mensagem', 'vincular', 'bot'],
    intro: 'Lançar gastos mandando mensagem para o assistente.',
    steps: [
      HelpStep(Icons.link, 'Abra "WhatsApp" no menu e gere um código.'),
      HelpStep(Icons.chat_outlined, 'Envie "vincular NNNNNN" para o número do bot para ligar o seu WhatsApp à conta.'),
      HelpStep(Icons.check_circle_outline, 'Depois, mande algo como "mercado 150" e confirme o rascunho que ele devolve.'),
    ],
    tour: [
      TourStep(goto: 'whatsapp', anchor: 'menu', text: 'No menu, abra "WhatsApp".'),
      TourStep(goto: 'whatsapp', text: 'Gere o código, envie "vincular NNNNNN" ao bot e depois mande seus gastos por mensagem.'),
    ],
    related: ['foto', 'lancamento'],
  ),
  HelpTopic(
    id: 'foto',
    title: 'Como lanço por foto ou áudio?',
    keywords: ['foto', 'camera', 'nota', 'cupom', 'nota fiscal', 'audio', 'comprovante', 'escanear'],
    intro: 'A IA lê a nota, o cupom ou um áudio e preenche para você.',
    steps: [
      HelpStep(Icons.photo_camera_outlined, 'Abra "Lançar por foto ou áudio" no menu.'),
      HelpStep(Icons.auto_awesome_outlined, 'Tire a foto da nota/cupom ou envie um áudio dizendo o gasto.'),
      HelpStep(Icons.check_circle_outline, 'A IA preenche valor, data e categoria; revise e confirme.'),
    ],
    related: ['lancamento', 'whatsapp'],
  ),
  HelpTopic(
    id: 'compartilhar',
    title: 'Como compartilho a conta com alguém?',
    keywords: [
      'compartilhar', 'compartilhada', 'dividir', 'casal', 'esposa', 'marido',
      'familia', 'convidar', 'acesso', 'pessoas',
    ],
    intro: 'Dar acesso à mesma conta para outra pessoa.',
    steps: [
      HelpStep(Icons.group_add_outlined, 'Abra "Pessoas na conta" no menu.'),
      HelpStep(Icons.add, 'Convide alguém pelo e-mail.'),
      HelpStep(Icons.shield_outlined, 'Defina o que a pessoa pode ver e fazer.'),
    ],
    tour: [
      TourStep(goto: 'account-members', anchor: 'menu', text: 'No menu, abra "Pessoas na conta".'),
      TourStep(goto: 'account-members', text: 'Convide alguém pelo e-mail e defina as permissões dela.'),
    ],
    related: ['escopo'],
  ),
  HelpTopic(
    id: 'ocultar',
    title: 'Como escondo os valores na tela?',
    keywords: ['esconder', 'ocultar', 'privacidade', 'olho', 'valores', 'borrar', 'tapar'],
    intro: 'Ocultar os valores para não mostrarem na tela.',
    steps: [
      HelpStep(Icons.visibility_off_outlined, 'Toque no ícone de olho no topo para ocultar/mostrar os valores.'),
      HelpStep(Icons.tune, 'Em Preferências dá para deixar os valores ocultos por padrão.'),
    ],
    related: ['escopo'],
  ),
  HelpTopic(
    id: 'escopo',
    title: 'Para que serve o seletor de conta no topo?',
    keywords: ['seletor', 'topo', 'filtro', 'visao', 'conta no topo', 'recorte', 'filtrar conta'],
    intro: 'Escolher de qual conta ou visão os números são mostrados.',
    steps: [
      HelpStep(Icons.filter_alt_outlined, 'No topo, escolha uma conta, você, o casal ou todas as contas.'),
      HelpStep(Icons.account_balance_wallet_outlined, 'Tudo na tela (saldos, lançamentos, faturas, projeção) passa a seguir essa escolha.'),
    ],
    related: ['ocultar', 'compartilhar'],
  ),
];

/// Sugestões iniciais mostradas no assistente (as mais procuradas).
const List<String> helpDefaultSuggestions = [
  'lancamento',
  'relatorio',
  'fatura',
  'orcamento',
  'whatsapp',
  'ocultar',
];

HelpTopic? helpTopicById(String id) {
  for (final t in helpTopics) {
    if (t.id == id) return t;
  }
  return null;
}

/// Tópicos que casam com a [query], do mais relevante ao menos. Vazio se nada
/// casar o suficiente.
List<HelpTopic> searchHelpTopics(String query) {
  final q = foldHelp(query.trim());
  if (q.isEmpty) return const [];
  final tokens = q.split(RegExp(r'\s+')).where((t) => t.length > 1).toList();
  final scored = <({HelpTopic topic, int score})>[];
  for (final t in helpTopics) {
    var score = 0;
    final title = foldHelp(t.title);
    for (final kw in t.keywords) {
      if (q.contains(kw)) score += 3;
    }
    for (final tk in tokens) {
      if (title.contains(tk)) score += 2;
      for (final kw in t.keywords) {
        if (kw.contains(tk) || tk.contains(kw)) {
          score += 1;
          break;
        }
      }
    }
    if (score > 0) scored.add((topic: t, score: score));
  }
  scored.sort((a, b) => b.score.compareTo(a.score));
  return [for (final s in scored) s.topic];
}

/// O melhor tópico para a [query], ou nulo quando nada casa com confiança.
HelpTopic? bestHelpTopic(String query) {
  final hits = searchHelpTopics(query);
  return hits.isEmpty ? null : hits.first;
}
