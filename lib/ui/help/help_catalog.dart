import 'package:flutter/material.dart';

import 'help_content.dart' show HelpStep;
import '../screens/accounts/accounts_screen.dart' show AccountFormScreen;
import '../screens/budgets/budgets_screen.dart' show budgetFormDemo;
import '../screens/cards/cards_screen.dart' show CardFormScreen;
import '../screens/goals/goals_screen.dart' show GoalFormScreen;
import '../screens/transactions/transaction_form_screen.dart';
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

  /// Exemplo pronto, com valores, mostrado depois dos passos.
  final String? example;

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
    this.example,
    this.tour = const [],
    this.related = const [],
  });

  bool get hasTour => tour.isNotEmpty;

  /// Reabre a apresentação do app (o tour de boas-vindas).
  bool get opensWelcome => id == 'apresentacao';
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

// Formulários reais, abertos só para demonstração: nada é salvo.
Widget _txForm(BuildContext _) => const TransactionFormScreen();
Widget _accountForm(BuildContext _) => const AccountFormScreen();
Widget _cardForm(BuildContext _) => const CardFormScreen();
Widget _goalForm(BuildContext _) => const GoalFormScreen();

const List<HelpTopic> helpTopics = [
  HelpTopic(
    id: 'lancamento',
    title: 'Como faço um lançamento?',
    keywords: [
      'lancamento',
      'lancar',
      'lanco',
      'gasto',
      'gastei',
      'despesa',
      'receita',
      'registrar',
      'adicionar',
      'nova movimentacao',
      'movimentacao',
      'compra',
      'entrada',
      'saida',
      'pagamento',
      'transferencia',
    ],
    intro: 'Registrar uma despesa, receita ou transferência.',
    steps: [
      HelpStep(Icons.receipt_long_outlined, 'Abra "Lançamentos" no menu.'),
      HelpStep(Icons.add, 'Toque em "+" (Nova transação).'),
      HelpStep(
        Icons.swap_vert,
        'Escolha o tipo: Despesa (saiu), Receita (entrou) ou Transf. (entre as suas contas).',
      ),
      HelpStep(
        Icons.payments_outlined,
        'Informe o valor e uma descrição fácil de achar depois.',
      ),
      HelpStep(
        Icons.category_outlined,
        'Escolha a categoria e a data. A data decide o mês em que o lançamento entra.',
      ),
      HelpStep(
        Icons.credit_card,
        'Escolha a conta ou o cartão. No cartão, a compra vai para a fatura e fica paga junto com ela.',
      ),
      HelpStep(
        Icons.check_circle_outline,
        'Confira o status (Concluída = já pagou ou recebeu) e salve.',
      ),
    ],
    example: 'mercado de R\$ 45,90 pago hoje no débito: Despesa · 45,90 · "Mercado" · categoria Alimentação · sua conta · Concluída.',
    tour: [
      TourStep(
        goto: 'transactions',
        targets: [
          'key:side-menu-transactions',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'Tudo começa no menu, em "Lançamentos". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'transactions',
        targets: ['tip:Nova transação', 'text:Nova transação'],
        text: 'Toque em "+" para abrir o formulário de nova transação.',
      ),
      TourStep(
        targets: ['text:Despesa'],
        text: 'Primeiro, o tipo: Despesa é o que saiu, Receita é o que entrou e Transf. passa dinheiro entre as suas contas.',
        example: 'mercado é Despesa; salário é Receita.',
        open: _txForm,
      ),
      TourStep(
        targets: ['label:Valor'],
        text: 'Digite o valor. Pode usar vírgula para os centavos.',
        example: '45,90',
        type: '45,90',
        open: _txForm,
      ),
      TourStep(
        targets: ['label:Descrição'],
        text: 'Escreva uma descrição curta, para achar na busca depois.',
        example: 'Mercado da semana',
        type: 'Mercado da semana',
        open: _txForm,
      ),
      TourStep(
        targets: ['label:Categoria'],
        text: 'Escolha a categoria. Ela alimenta os gráficos e os orçamentos.',
        example: 'Alimentação',
        open: _txForm,
      ),
      TourStep(
        targets: ['label:Data'],
        text: 'Confira a data da compra. Data futura entra como prevista.',
        open: _txForm,
      ),
      TourStep(
        targets: ['label:Conta ou cartão'],
        text: 'Diga de onde saiu o dinheiro. Se escolher um cartão, a compra entra na fatura do mês.',
        example: 'débito: escolha a conta; crédito: escolha o cartão.',
        open: _txForm,
      ),
      TourStep(
        targets: ['key:switch-installment'],
        text: 'Comprou parcelado? Ligue aqui e informe o número de parcelas. Para conta fixa, use "Transação recorrente", logo acima.',
        example: 'TV de R\$ 1.200,00 em 12 parcelas de R\$ 100,00.',
        open: _txForm,
      ),
      TourStep(
        goto: 'transactions',
        text: 'Ao salvar, o lançamento aparece na lista e os totais do mês mudam na hora. Para corrigir, toque nele.',
      ),
    ],
    related: ['foto', 'whatsapp', 'fatura'],
  ),
  HelpTopic(
    id: 'conta',
    title: 'Como cadastro uma conta?',
    keywords: [
      'conta',
      'contas',
      'banco',
      'bancaria',
      'cadastrar conta',
      'criar conta',
      'adicionar conta',
      'carteira',
      'poupanca',
      'saldo inicial',
    ],
    intro: 'Cadastrar onde o seu dinheiro fica.',
    steps: [
      HelpStep(
        Icons.account_balance_wallet_outlined,
        'Abra "Contas e cartões" no menu.',
      ),
      HelpStep(Icons.add, 'Na aba Contas, toque em "Nova conta".'),
      HelpStep(
        Icons.account_balance_outlined,
        'Informe o nome, a instituição e o tipo.',
      ),
      HelpStep(
        Icons.payments_outlined,
        'Em "Saldo inicial", ponha o saldo que ela tem hoje e salve.',
      ),
    ],
    example: 'Conta corrente · Corrente · saldo inicial de R\$ 1.250,00.',
    tour: [
      TourStep(
        goto: 'wallet-manage',
        targets: [
          'key:side-menu-wallet-manage',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Contas e cartões". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'wallet-manage',
        targets: ['key:wallet-tab-accounts'],
        text: 'Aqui ficam as suas contas; na aba ao lado, os cartões.',
      ),
      TourStep(
        goto: 'wallet-manage',
        targets: ['button:Nova conta', 'fab:'],
        text: 'Toque em "Nova conta" (o botão + no celular).',
      ),
      TourStep(
        targets: ['label:Nome da conta'],
        text: 'Dê um nome que você reconheça.',
        example: 'Conta corrente',
        type: 'Conta corrente',
        open: _accountForm,
      ),
      TourStep(
        targets: ['label:Saldo inicial'],
        text: 'Informe o saldo da conta. O Saldo atual parte dele.',
        example: 'se o banco mostra R\$ 1.250,00, digite 1.250,00.',
        type: '1.250,00',
        open: _accountForm,
      ),
      TourStep(
        goto: 'wallet-manage',
        text: 'Ao salvar, a conta aparece na lista e o saldo dela entra no Saldo atual. Para corrigir, toque nela.',
      ),
    ],
    related: ['cartao', 'lancamento'],
  ),
  HelpTopic(
    id: 'cartao',
    title: 'Como cadastro um cartão de crédito?',
    keywords: [
      'cartao',
      'cartoes',
      'cartao de credito',
      'cadastrar cartao',
      'criar cartao',
      'adicionar cartao',
      'fechamento',
      'vencimento',
    ],
    intro: 'Cadastrar o cartão, para o app montar as faturas.',
    steps: [
      HelpStep(
        Icons.account_balance_wallet_outlined,
        'Abra "Contas e cartões" no menu.',
      ),
      HelpStep(
        Icons.credit_card,
        'Na aba Cartões, toque em "Novo cartão": nome e limite.',
      ),
      HelpStep(
        Icons.event_outlined,
        'Informe o dia de fechamento e o de vencimento, como estão na fatura.',
      ),
      HelpStep(
        Icons.account_balance_outlined,
        'Escolha a conta que paga a fatura e salve.',
      ),
    ],
    example: 'Cartão Casa · limite 5.000,00 · fecha dia 25 · vence dia 5 · pago pela Conta corrente.',
    tour: [
      TourStep(
        goto: 'wallet-manage',
        targets: [
          'key:side-menu-wallet-manage',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Contas e cartões". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'wallet-manage',
        targets: ['key:wallet-tab-cards'],
        text: 'Abra a aba Cartões e toque em "Novo cartão".',
      ),
      TourStep(
        targets: ['label:Nome do cartão'],
        text: 'Dê um nome ao cartão.',
        example: 'Cartão Casa',
        type: 'Cartão Casa',
        open: _cardForm,
      ),
      TourStep(
        targets: ['label:Limite de crédito'],
        text: 'Informe o limite, para o app mostrar quanto ainda está disponível.',
        example: '5.000,00',
        type: '5.000,00',
        open: _cardForm,
      ),
      TourStep(
        targets: ['label:Dia de fechamento'],
        text: 'O dia de fechamento separa as faturas: a compra feita a partir dele cai na próxima.',
        example: 'fecha dia 25: a compra do dia 26 vai para a fatura seguinte.',
        type: '25',
        open: _cardForm,
      ),
      TourStep(
        targets: ['label:Dia de vencimento'],
        text: 'O dia de vencimento é quando a fatura deve ser paga.',
        example: '5',
        type: '5',
        open: _cardForm,
      ),
      TourStep(
        targets: ['label:Conta de pagamento padrão'],
        text: 'Escolha a conta que paga a fatura e salve. Ela já vem marcada na hora de pagar.',
        open: _cardForm,
      ),
    ],
    related: ['fatura', 'conta'],
  ),
  HelpTopic(
    id: 'fatura',
    title: 'Como registro o pagamento da fatura?',
    keywords: [
      'fatura',
      'faturas',
      'cartao de credito',
      'pagar fatura',
      'pagamento da fatura',
      'fechar fatura',
      'invoice',
    ],
    intro: 'Ver a fatura do cartão e registrar o pagamento.',
    steps: [
      HelpStep(Icons.receipt_outlined, 'Abra "Faturas" no menu.'),
      HelpStep(
        Icons.calendar_month_outlined,
        'Use as setas para chegar ao mês do vencimento.',
      ),
      HelpStep(Icons.list_alt, 'Toque na fatura para ver as compras dela.'),
      HelpStep(Icons.payments_outlined, 'Toque em "Marcar fatura como paga".'),
      HelpStep(
        Icons.event_available_outlined,
        'Confira a data e a conta de onde saiu o dinheiro e confirme.',
      ),
      HelpStep(
        Icons.groups_outlined,
        'Tem compras divididas? Diga quem já pagou a parte dele; o resto fica em valores a receber.',
      ),
    ],
    example: 'fatura de R\$ 800,00 com vencimento dia 5: toque em pagar, confira a data e a conta e confirme. O saldo da conta cai R\$ 800,00.',
    tour: [
      TourStep(
        goto: 'invoices',
        targets: [
          'key:side-menu-invoices',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Faturas". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'invoices',
        targets: ['key:invoices-period-next'],
        text: 'Use as setas para chegar ao mês do vencimento da fatura.',
        example: 'compras de dezembro podem vencer em janeiro: avance um mês.',
      ),
      TourStep(
        goto: 'invoices',
        targets: ['key:invoices-kpi-open'],
        text: 'Aqui está o total em aberto nas faturas do período.',
        tap: false,
      ),
      TourStep(
        goto: 'invoices',
        targets: ['prefix:invoices-row-'],
        text: 'Cada linha é a fatura de um cartão. Toque nela para conferir as compras.',
      ),
      TourStep(
        goto: 'invoices',
        targets: ['prefix:invoices-pay-', 'prefix:invoices-row-'],
        text: 'Para pagar, use "Marcar fatura como paga" na linha, ou abra a fatura.',
        example: 'fatura de R\$ 800,00: ao confirmar, o saldo da conta cai R\$ 800,00.',
      ),
      TourStep(
        goto: 'invoices',
        text: 'Confira a data e a conta do pagamento. Se houver compras divididas, o app pergunta se os outros já pagaram a parte deles. Quem ainda não pagou fica em valores a receber.',
      ),
    ],
    related: ['cartao', 'lancamento'],
  ),
  HelpTopic(
    id: 'orcamento',
    title: 'Como crio um orçamento?',
    keywords: [
      'orcamento',
      'orcamentos',
      'limite',
      'limite de gasto',
      'budget',
      'controlar gasto',
      'teto',
    ],
    intro: 'Definir um limite de gasto por categoria, por mês.',
    steps: [
      HelpStep(Icons.savings_outlined, 'Abra "Orçamentos" no menu.'),
      HelpStep(Icons.add, 'Toque em "Novo orçamento".'),
      HelpStep(
        Icons.category_outlined,
        'Escolha a categoria. O app sugere a média dos últimos 3 meses.',
      ),
      HelpStep(
        Icons.payments_outlined,
        'Ajuste o limite por mês e quando quer ser avisado.',
      ),
      HelpStep(
        Icons.pie_chart_outline,
        'Salve e acompanhe a barra: ela mostra quanto do limite já foi usado.',
      ),
    ],
    example: 'Alimentação com limite de R\$ 800,00 e aviso em 80%: o app avisa quando você chegar a R\$ 640,00.',
    tour: [
      TourStep(
        goto: 'budgets',
        targets: [
          'key:side-menu-budgets',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Orçamentos". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'budgets',
        targets: ['text:Novo orçamento', 'fab:'],
        text: 'Toque em "Novo orçamento" (o botão + no celular).',
      ),
      TourStep(
        targets: ['label:Categoria'],
        text: 'Escolha a categoria que você quer controlar.',
        example: 'Alimentação',
        open: budgetFormDemo,
      ),
      TourStep(
        targets: ['label:Limite por mês'],
        text: 'Informe o máximo que quer gastar por mês.',
        example: '800,00',
        type: '800,00',
        open: budgetFormDemo,
      ),
      TourStep(
        targets: ['text:Avisar ao chegar em 80% do limite'],
        text: 'Escolha em que ponto quer ser avisado e salve.',
        example: '80% de R\$ 800,00: aviso ao chegar a R\$ 640,00.',
        open: budgetFormDemo,
      ),
      TourStep(
        goto: 'budgets',
        text: 'De volta à lista, a barra mostra quanto do limite já foi usado e quanto resta no mês.',
      ),
    ],
    related: ['meta', 'projecao'],
  ),
  HelpTopic(
    id: 'projeto',
    title: 'Como invisto em um projeto?',
    keywords: [
      'projeto',
      'projetos',
      'investir no projeto',
      'reservar para o projeto',
      'dinheiro reservado',
      'liberar reserva',
    ],
    intro: 'Lançar dinheiro em um projeto, saindo da conta ou só reservado.',
    steps: [
      HelpStep(
        Icons.flag_outlined,
        'Abra "Projetos" no menu e toque no projeto.',
      ),
      HelpStep(Icons.add, 'Toque em "Investir no projeto".'),
      HelpStep(
        Icons.payments_outlined,
        'Escolha "Tirar da conta", "Só reservar" ou "Transferir para outra conta minha".',
      ),
      HelpStep(Icons.check, 'Informe o valor, a data e a conta, e confirme.'),
      HelpStep(
        Icons.savings_outlined,
        'Ao gastar depois, deixe ligado "Usar o que já está reservado".',
      ),
    ],
    example: 'Reforma de R\$ 10.000,00: R\$ 2.000,00 pagos e R\$ 3.000,00 reservados somam R\$ 5.000,00 dedicados; faltam R\$ 5.000,00.',
    tour: [
      TourStep(
        goto: 'projects',
        targets: [
          'key:side-menu-projects',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Projetos". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'projects',
        targets: ['text:Novo projeto', 'fab:'],
        text: 'Se ainda não tem o projeto, toque em "Novo projeto" (o botão + no celular). Depois, abra o projeto e toque em "Investir no projeto".',
      ),
    ],
    related: ['meta', 'orcamento'],
  ),
  HelpTopic(
    id: 'investimento',
    title: 'Como lanço um investimento?',
    keywords: [
      'investimento',
      'investimentos',
      'lancar investimento',
      'registrar investimento',
      'aplicacao',
      'aporte',
      'tesouro direto',
      'cdb',
      'atualizar valor do investimento',
    ],
    intro: 'Registrar quanto você investiu e ver isso no patrimônio.',
    steps: [
      HelpStep(Icons.savings_outlined, 'Abra "Patrimônio" no menu.'),
      HelpStep(Icons.trending_up, 'Toque em "Lançar investimento".'),
      HelpStep(
        Icons.edit_outlined,
        'Dê um nome (ou escolha um que já existe), o valor e a data.',
      ),
      HelpStep(
        Icons.account_balance_outlined,
        'Escolha "Saiu de uma conta" para descontar do saldo, ou "Já estava investido" para só registrar.',
      ),
      HelpStep(Icons.check, 'Toque em "Salvar investimento".'),
      HelpStep(
        Icons.update,
        'Quando render ou cair, toque no investimento e em "Atualizar valor".',
      ),
    ],
    example: 'R\$ 500,00 no Tesouro Selic saindo da conta: o saldo cai R\$ 500,00 e Investimentos sobe R\$ 500,00.',
    tour: [
      TourStep(
        goto: 'networth',
        targets: [
          'key:side-menu-networth',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Patrimônio". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'networth',
        targets: ['key:networth-invest', 'fab:'],
        text: 'Toque em "Lançar investimento". Informe onde investiu, quanto e se o dinheiro saiu de uma conta.',
      ),
    ],
    related: ['projeto', 'meta'],
  ),
  HelpTopic(
    id: 'meta',
    title: 'Como crio uma meta?',
    keywords: [
      'meta',
      'metas',
      'objetivo',
      'juntar',
      'poupar',
      'guardar dinheiro',
      'poupanca',
    ],
    intro: 'Criar um objetivo de poupança e acompanhar o progresso.',
    steps: [
      HelpStep(Icons.emoji_events_outlined, 'Abra "Metas" no menu.'),
      HelpStep(Icons.add, 'Toque em "Nova meta" e dê um nome.'),
      HelpStep(
        Icons.payments_outlined,
        'Informe o valor da meta e, se quiser, o prazo.',
      ),
      HelpStep(
        Icons.savings_outlined,
        'Se já tem algo guardado, informe também e salve.',
      ),
      HelpStep(
        Icons.trending_up,
        'Abra a meta e toque em "Guardar dinheiro" a cada depósito.',
      ),
    ],
    example: 'Viagem · R\$ 3.000,00 em 10 meses: o app mostra que é preciso guardar R\$ 300,00 por mês.',
    tour: [
      TourStep(
        goto: 'goals',
        targets: [
          'key:side-menu-goals',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Metas". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'goals',
        targets: ['text:Nova meta', 'fab:'],
        text: 'Toque em "Nova meta" (o botão + no celular).',
      ),
      TourStep(
        targets: ['label:Nome'],
        text: 'Dê um nome ao objetivo.',
        example: 'Viagem',
        type: 'Viagem',
        open: _goalForm,
      ),
      TourStep(
        targets: ['label:Valor da meta'],
        text: 'Informe quanto quer juntar.',
        example: '3.000,00',
        type: '3.000,00',
        open: _goalForm,
      ),
      TourStep(
        targets: ['label:Prazo (opcional)'],
        text: 'Com prazo, o app calcula quanto guardar por mês.',
        example: 'R\$ 3.000,00 em 10 meses: R\$ 300,00 por mês.',
        open: _goalForm,
      ),
      TourStep(
        goto: 'goals',
        text: 'Depois de salvar, abra a meta e toque em "Guardar dinheiro" a cada depósito. A barra mostra o progresso.',
      ),
    ],
    related: ['orcamento', 'projecao'],
  ),
  HelpTopic(
    id: 'projecao',
    title: 'Como vejo a projeção do saldo?',
    keywords: [
      'projecao',
      'projetar',
      'futuro',
      'previsao',
      'proximos meses',
      'saldo futuro',
      'vai sobrar',
      'vai faltar',
    ],
    intro: 'Ver como o saldo tende a ficar nos próximos meses.',
    steps: [
      HelpStep(Icons.table_chart_outlined, 'Abra "Projeção" no menu.'),
      HelpStep(Icons.date_range_outlined, 'Escolha quantos meses quer ver.'),
      HelpStep(
        Icons.north_east,
        'Leia Receitas, Despesas e Resultado de cada mês.',
      ),
      HelpStep(
        Icons.account_balance_wallet_outlined,
        'Saldo acumulado é o resultado do mês somado ao dos anteriores.',
      ),
      HelpStep(
        Icons.touch_app_outlined,
        'Toque num valor para ver o que o compõe, ou no mês para ajustar e fechar.',
      ),
      HelpStep(
        Icons.warning_amber_outlined,
        'Meses em vermelho pedem atenção: antecipe receita ou adie despesa.',
      ),
    ],
    example: 'receitas de R\$ 5.000,00 e despesas de R\$ 4.200,00: resultado de R\$ 800,00, somado ao saldo acumulado.',
    tour: [
      TourStep(
        goto: 'projection',
        targets: [
          'key:side-menu-projection',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Projeção". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'projection',
        targets: ['key:proj-period-12', 'key:proj-period-6'],
        text: 'Escolha quantos meses quer ver de uma vez.',
        example: '6 meses para o curto prazo, 12 para o ano.',
      ),
      TourStep(
        goto: 'projection',
        targets: ['key:proj-kpi-net'],
        text: 'Resultado é o que sobra: receitas menos despesas do período.',
        example: '5.000,00 de receitas menos 4.200,00 de despesas = 800,00.',
        tap: false,
      ),
      TourStep(
        goto: 'projection',
        targets: ['key:proj-expand-Receitas'],
        text: 'Toque em Receitas (ou Despesas) para separar o que já entrou do que falta receber.',
      ),
      TourStep(
        goto: 'projection',
        targets: ['prefix:proj-month-'],
        text: 'Toque no mês para ajustar, fechar ou reabrir o resultado dele.',
      ),
      TourStep(
        goto: 'projection',
        targets: ['key:proj-kpi-balance'],
        text: 'O saldo final mostra onde você chega no fim do período. Em vermelho, vai faltar dinheiro.',
        tap: false,
      ),
    ],
    related: ['orcamento', 'relatorio'],
  ),
  HelpTopic(
    id: 'relatorio',
    title: 'Como gero um relatório (PDF/planilha)?',
    keywords: [
      'relatorio',
      'relatorios',
      'exportar',
      'pdf',
      'planilha',
      'excel',
      'baixar',
      'paineis',
      'graficos',
      'dashboard',
    ],
    intro: 'Ver os painéis e exportar seus números.',
    steps: [
      HelpStep(Icons.insights_outlined, 'Abra "Painéis e relatórios" no menu.'),
      HelpStep(
        Icons.bar_chart,
        'Na aba Painéis, veja os gráficos de categorias e a evolução.',
      ),
      HelpStep(Icons.tab, 'Abra a aba Exportar.'),
      HelpStep(
        Icons.date_range_outlined,
        'Escolha o período: este mês, 3 meses, 12 meses ou as datas que quiser.',
      ),
      HelpStep(
        Icons.download_outlined,
        'Toque no formato: planilha para mexer nos números, PDF para imprimir ou enviar.',
      ),
    ],
    example: 'para o contador: aba Exportar › 12 meses › Planilha.',
    tour: [
      TourStep(
        goto: 'dashboards',
        targets: [
          'key:side-menu-dashboards',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Painéis e relatórios". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'dashboards',
        targets: ['key:analysis-tab-paineis'],
        text: 'Na aba Painéis ficam os gráficos dos seus gastos.',
      ),
      TourStep(
        goto: 'export',
        targets: ['key:analysis-tab-exportar'],
        text: 'Para baixar um relatório, abra a aba Exportar.',
      ),
      TourStep(
        goto: 'export',
        targets: ['text:12 meses'],
        text: 'Escolha o período.',
        example: '12 meses para o ano inteiro.',
      ),
      TourStep(
        goto: 'export',
        targets: ['key:export-xlsx'],
        text: 'Planilha: abre no Excel, com lançamentos, categorias e resumo mensal.',
      ),
      TourStep(
        goto: 'export',
        targets: ['key:export-pdf'],
        text:
            'PDF: pronto para imprimir ou enviar. Toque e o arquivo é baixado.',
      ),
    ],
    related: ['projecao'],
  ),
  HelpTopic(
    id: 'whatsapp',
    title: 'Como lanço pelo WhatsApp?',
    keywords: ['whatsapp', 'whats', 'zap', 'mensagem', 'vincular', 'bot'],
    intro: 'Lançar gastos mandando mensagem para o assistente.',
    steps: [
      HelpStep(Icons.chat_outlined, 'Abra "WhatsApp" no menu.'),
      HelpStep(
        Icons.link,
        'Toque em "Vincular meu WhatsApp" para gerar o código.',
      ),
      HelpStep(
        Icons.send_outlined,
        'Envie "vincular NNNNNN" (com o seu código) para o bot.',
      ),
      HelpStep(
        Icons.edit_note,
        'Depois, escreva o gasto do seu jeito: o que foi, o valor e onde pagou.',
      ),
      HelpStep(
        Icons.check_circle_outline,
        'Confira o rascunho e confirme para lançar.',
      ),
    ],
    example: 'mande "mercado 150 no débito" e confirme o rascunho que o bot devolve.',
    tour: [
      TourStep(
        goto: 'whatsapp',
        targets: [
          'key:side-menu-whatsapp',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "WhatsApp". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'whatsapp',
        targets: ['key:wa-link', 'key:wa-open-chat', 'key:wa-open'],
        text: 'Se ainda não ligou o seu número, toque em "Vincular meu WhatsApp" e envie o código ao bot. Já ligado, use "Abrir conversa com o bot".',
        example: 'vincular 123456',
      ),
      TourStep(
        goto: 'whatsapp',
        text: 'Na conversa, escreva o gasto do seu jeito. O bot devolve um rascunho; confira e confirme.',
        example: '"mercado 150 no débito" vira Despesa · Mercado · R\$ 150,00.',
      ),
    ],
    related: ['foto', 'lancamento'],
  ),
  HelpTopic(
    id: 'foto',
    title: 'Como lanço por foto ou áudio?',
    keywords: [
      'foto',
      'camera',
      'nota',
      'cupom',
      'nota fiscal',
      'audio',
      'comprovante',
      'escanear',
    ],
    intro: 'A IA lê a nota, o cupom ou um áudio e preenche para você.',
    steps: [
      HelpStep(
        Icons.photo_camera_outlined,
        'Abra "Lançar por foto ou áudio" no menu.',
      ),
      HelpStep(
        Icons.receipt_long_outlined,
        'Toque em "Foto da nota" e escolha a câmera, a galeria ou um PDF.',
      ),
      HelpStep(
        Icons.mic_none,
        'Ou toque em "Gravar áudio" e diga o valor, a loja e como pagou.',
      ),
      HelpStep(
        Icons.text_fields,
        'Também dá para colar o link da nota ou escrever o gasto.',
      ),
      HelpStep(
        Icons.check_circle_outline,
        'A IA preenche os dados. Confira e salve.',
      ),
    ],
    example: 'foto do cupom da padaria: a IA preenche R\$ 23,50, a data e a categoria; você só confere.',
    tour: [
      TourStep(
        goto: 'receipt-capture',
        targets: [
          'key:side-menu-receipt-capture',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Lançar por foto ou áudio". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'receipt-capture',
        targets: ['key:capture-photo'],
        text:
            'Toque em "Foto da nota" e enquadre o cupom inteiro, com boa luz.',
        example: 'cupom da padaria de R\$ 23,50.',
      ),
      TourStep(
        goto: 'receipt-capture',
        targets: ['key:capture-audio'],
        text: 'Prefere falar? Grave um áudio com o valor, a loja e como pagou.',
        example: '"padaria, vinte e três e cinquenta, no débito".',
      ),
      TourStep(
        goto: 'receipt-capture',
        targets: ['key:capture-text'],
        text: 'Também dá para colar o link do QR Code ou escrever o gasto.',
        example: 'padaria 23,50 no débito',
      ),
      TourStep(
        goto: 'receipt-capture',
        text: 'A IA preenche valor, data e categoria. Confira e toque em salvar: nada entra sem a sua confirmação.',
      ),
    ],
    related: ['lancamento', 'whatsapp'],
  ),
  HelpTopic(
    id: 'compartilhar',
    title: 'Como compartilho a conta com alguém?',
    keywords: [
      'compartilhar',
      'compartilhada',
      'dividir',
      'casal',
      'esposa',
      'marido',
      'familia',
      'convidar',
      'acesso',
      'pessoas',
    ],
    intro: 'Dar acesso à mesma conta para outra pessoa.',
    steps: [
      HelpStep(Icons.group_add_outlined, 'Abra "Pessoas na conta" no menu.'),
      HelpStep(Icons.alternate_email, 'Digite o e-mail da pessoa.'),
      HelpStep(Icons.shield_outlined, 'Escolha o que ela pode ver e usar.'),
      HelpStep(Icons.person_add_alt_1, 'Toque em "Convidar".'),
      HelpStep(
        Icons.mark_email_read_outlined,
        'Ela entra no app com esse e-mail e aceita o convite.',
      ),
    ],
    example: 'convide ana@exemplo.com e escolha só a conta da casa: ela não vê as suas outras contas.',
    tour: [
      TourStep(
        goto: 'account-members',
        targets: [
          'key:side-menu-account-members',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Pessoas na conta". No celular, o menu abre no botão ☰.',
      ),
      TourStep(
        goto: 'account-members',
        targets: ['key:invite-email'],
        text: 'Digite o e-mail que a pessoa usa (ou vai usar) no app.',
        example: 'ana@exemplo.com',
      ),
      TourStep(
        goto: 'account-members',
        targets: ['text:O que a pessoa pode ver e usar'],
        text: 'Logo abaixo, escolha o que ela pode ver e usar.',
        example: 'só a conta da casa e o cartão da casa.',
        tap: false,
      ),
      TourStep(
        goto: 'account-members',
        targets: ['key:send-invite'],
        text: 'Toque em "Convidar". O convite aparece quando ela abrir o app. Para mudar ou tirar o acesso, volte aqui.',
      ),
    ],
    related: ['escopo'],
  ),
  HelpTopic(
    id: 'ocultar',
    title: 'Como escondo os valores na tela?',
    keywords: [
      'esconder',
      'ocultar',
      'privacidade',
      'olho',
      'valores',
      'borrar',
      'tapar',
    ],
    intro: 'Ocultar os valores para não mostrarem na tela.',
    steps: [
      HelpStep(Icons.menu, 'No menu, abra a categoria "Atalhos".'),
      HelpStep(
        Icons.visibility_off_outlined,
        'Toque em "Ocultar valores". Saldos e valores viram R\$ ••••.',
      ),
      HelpStep(
        Icons.visibility_outlined,
        'Toque em "Mostrar valores" para voltar.',
      ),
      HelpStep(Icons.tune, 'A mesma opção fica em Preferências › Privacidade.'),
    ],
    example:
        'antes de mostrar a tela a alguém, oculte: R\$ 1.250,00 vira R\$ ••••.',
    tour: [
      TourStep(
        goto: 'home',
        targets: [
          'key:menu-hide-values',
          'key:side-menu-group-shortcuts',
          'key:shell-menu-button',
          'anchor:menu',
        ],
        text: 'No menu, abra "Atalhos" e toque em "Ocultar valores". No celular, o menu abre no botão ☰.',
        example: 'R\$ 1.250,00 vira R\$ ••••.',
      ),
      TourStep(
        goto: 'settings',
        targets: ['key:hide-values'],
        text: 'A mesma opção fica em Preferências › Privacidade. Ela continua ligada até você desligar.',
      ),
    ],
    related: ['escopo'],
  ),
  HelpTopic(
    id: 'escopo',
    title: 'Para que serve o seletor de conta no topo?',
    keywords: [
      'seletor',
      'topo',
      'filtro',
      'visao',
      'conta no topo',
      'recorte',
      'filtrar conta',
    ],
    intro: 'Escolher de qual conta ou visão os números são mostrados.',
    steps: [
      HelpStep(
        Icons.filter_alt_outlined,
        'No topo da tela, toque em "Todas as contas".',
      ),
      HelpStep(
        Icons.account_balance_wallet_outlined,
        'Escolha todas, só a conta do casal ou as contas que quiser.',
      ),
      HelpStep(
        Icons.sync_alt,
        'Início, Lançamentos, Faturas, Projeção e Calendário passam a seguir a escolha.',
      ),
      HelpStep(
        Icons.restart_alt,
        'Números diferentes do esperado? Confira se o seletor está em "Todas as contas".',
      ),
    ],
    example: 'escolha "Conta do casal" para ver só o que é dos dois; volte para "Todas as contas" para ver tudo.',
    tour: [
      TourStep(
        goto: 'transactions',
        targets: ['key:account-scope-picker'],
        text: 'Toque no seletor de contas. Ele aparece quando você tem duas contas ou mais.',
        example:
            '"Todas as contas" soma tudo; uma conta só mostra o que é dela.',
      ),
      TourStep(
        goto: 'projection',
        targets: ['key:account-scope-picker'],
        text: 'A escolha vale para as outras telas também, como a Projeção. Para ver tudo de novo, volte para "Todas as contas".',
      ),
    ],
    related: ['ocultar', 'compartilhar'],
  ),
  HelpTopic(
    id: 'apresentacao',
    title: 'Apresentação inicial',
    keywords: ['apresentacao', 'tutorial', 'introducao'],
    intro: 'A mesma apresentação da primeira vez que você entrou no app.',
    steps: [
      HelpStep(
        Icons.waving_hand_outlined,
        'Toque em "Ver apresentação" para passar pelas telas de novo.',
      ),
    ],
    related: ['lancamento'],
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
  'apresentacao',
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

/// Palavras que não dizem do que a pergunta trata.
const _fillers = {
  'como', 'faco', 'fazer', 'faz', 'fazemos', 'quero', 'queria', 'preciso',
  'posso', 'consigo', 'da', 'pra', 'para', 'que', 'serve', 'qual', 'onde',
  'fica', 'uma', 'um', 'uns', 'umas', 'os', 'as', 'do', 'dos', 'das', 'de',
  'no', 'na', 'nos', 'nas', 'em', 'ao', 'pelo', 'pela', 'por', 'com', 'meu',
  'minha', 'meus', 'minhas', 'ver', 'vejo', 'novo', 'nova', 'app', 'me',
  'ajuda', 'eu', 'ou', 'tela', 'alguem', 'inicial', //
};

/// O tópico para a [query] sem usar a IA, ou nulo quando não há certeza:
/// todas as palavras importantes precisam ter relação com o tópico. Assim
/// "excluir conta" não cai em "cadastrar conta".
HelpTopic? bestHelpTopic(String query) {
  final q = foldHelp(query.trim());
  for (final t in helpTopics) {
    if (foldHelp(t.title) == q) return t;
  }
  final words = q
      .split(RegExp(r'[^a-z0-9]+'))
      .where((w) => w.length > 1 && !_fillers.contains(w))
      .toList();
  if (words.isEmpty) return null;
  // Mesmo começo cobre plural e conjugação ("pagar" e "pagamento").
  bool same(String a, String b) {
    if (a == b) return true;
    final n = a.length < b.length ? a.length : b.length;
    if (n < 4) return false;
    final k = n > 5 ? 5 : n;
    return a.substring(0, k) == b.substring(0, k);
  }

  for (final t in searchHelpTopics(query)) {
    final known = [
      for (final s in [t.title, ...t.keywords])
        ...foldHelp(s).split(RegExp(r'[^a-z0-9]+')),
    ];
    if (words.every((w) => known.any((k) => same(w, k)))) return t;
  }
  return null;
}
