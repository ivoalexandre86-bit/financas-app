import 'package:flutter/material.dart';

/// Um passo do "Como fazer?" de uma tela: um ícone e a explicação.
class HelpStep {
  final IconData icon;
  final String text;
  const HelpStep(this.icon, this.text);
}

/// O passo a passo de uma tela: título, uma linha de introdução e os passos.
class HelpGuide {
  final String title;
  final String intro;
  final List<HelpStep> steps;
  const HelpGuide({required this.title, this.intro = '', required this.steps});
}

/// Uma página do tour de boas-vindas (mostrado na primeira vez).
class TourPage {
  final IconData icon;
  final String title;
  final String body;
  const TourPage(this.icon, this.title, this.body);
}

/// Ajuda genérica, usada quando a tela atual ainda não tem um passo a passo
/// próprio. Nunca deixa o usuário sem orientação.
const HelpGuide helpFallback = HelpGuide(
  title: 'Como usar esta tela',
  intro: 'Dicas gerais para se virar em qualquer parte do app.',
  steps: [
    HelpStep(Icons.menu, 'Toque em ☰ (ou use o menu lateral) para ir a outra parte do app.'),
    HelpStep(Icons.add_circle_outline, 'O botão de "+" (quando aparece) cria um novo item na tela.'),
    HelpStep(Icons.account_balance_wallet_outlined, 'No topo você escolhe a conta/visão: os números mudam conforme a seleção.'),
    HelpStep(Icons.menu_book_outlined, 'Precisa de mais? Abra o Manual do usuário no menu.'),
  ],
);

/// Passo a passo por tela, com a mesma chave (id) do destino no menu.
const Map<String, HelpGuide> helpGuides = {
  'home': HelpGuide(
    title: 'Início',
    intro: 'Seu resumo financeiro do mês num piscar de olhos.',
    steps: [
      HelpStep(Icons.account_balance_wallet_outlined, 'No topo, escolha a conta ou a visão (todas as contas, você, o casal...). Tudo na tela segue essa escolha.'),
      HelpStep(Icons.visibility_off_outlined, 'Toque no olho para ocultar os valores quando não quiser mostrar na tela.'),
      HelpStep(Icons.insights_outlined, 'Os cartões mostram saldo, entradas e saídas do mês. Toque num deles para ver o detalhe.'),
      HelpStep(Icons.menu, 'Use o menu para ir a Lançamentos, Faturas, Contas e o resto.'),
    ],
  ),
  'transactions': HelpGuide(
    title: 'Lançamentos',
    intro: 'Onde você registra e vê tudo o que entra e sai.',
    steps: [
      HelpStep(Icons.tab, 'Troque de aba: Movimentações, Recorrências e Parcelamentos.'),
      HelpStep(Icons.add, 'Toque em "+" (Nova movimentação) para lançar uma despesa, receita ou transferência.'),
      HelpStep(Icons.autorenew, 'Em Recorrências, cadastre o que se repete todo mês (salário, aluguel, assinaturas).'),
      HelpStep(Icons.splitscreen_outlined, 'Em Parcelamentos, registre compras parceladas — o app distribui as parcelas nos meses.'),
      HelpStep(Icons.filter_list, 'Use os filtros e a busca para achar um lançamento específico.'),
    ],
  ),
  'invoices': HelpGuide(
    title: 'Faturas',
    intro: 'As faturas dos cartões de crédito, mês a mês.',
    steps: [
      HelpStep(Icons.credit_card, 'Escolha o cartão e o mês para ver o que compõe a fatura.'),
      HelpStep(Icons.account_balance_wallet_outlined, 'Ao filtrar por uma conta no topo, aparecem os cartões pagos por ela e suas faturas.'),
      HelpStep(Icons.payments_outlined, 'Registre o pagamento da fatura para abater do saldo e fechar o mês.'),
      HelpStep(Icons.event, 'Confira as datas de fechamento e vencimento de cada cartão.'),
    ],
  ),
  'wallet-manage': HelpGuide(
    title: 'Contas e cartões',
    intro: 'Cadastre onde seu dinheiro fica e seus cartões.',
    steps: [
      HelpStep(Icons.add, 'Toque em "+" para criar uma conta (banco, carteira) ou um cartão de crédito.'),
      HelpStep(Icons.credit_card, 'No cartão, informe o dia de fechamento e de vencimento, e a conta que paga a fatura.'),
      HelpStep(Icons.edit_outlined, 'Toque num item para editar, ajustar o saldo inicial ou arquivar.'),
      HelpStep(Icons.visibility_outlined, 'Contas e cartões arquivados somem das telas, sem apagar o histórico.'),
    ],
  ),
  'networth': HelpGuide(
    title: 'Patrimônio',
    intro: 'A soma do que você tem e do que deve.',
    steps: [
      HelpStep(Icons.tab, 'Troque de aba: Patrimônio, FGTS e Dívidas e contratos.'),
      HelpStep(Icons.add, 'Cadastre bens (imóvel, carro, investimentos) e dívidas para ver o patrimônio líquido.'),
      HelpStep(Icons.trending_up, 'Acompanhe a evolução ao longo do tempo.'),
    ],
  ),
  'projection': HelpGuide(
    title: 'Projeção',
    intro: 'Como seu saldo tende a ficar nos próximos meses.',
    steps: [
      HelpStep(Icons.table_chart_outlined, 'A tabela projeta entradas e saídas futuras (recorrências, parcelas, faturas).'),
      HelpStep(Icons.account_balance_wallet_outlined, 'Mude a conta/visão no topo para projetar só aquela parte.'),
      HelpStep(Icons.warning_amber_outlined, 'Fique de olho nos meses que ficam no vermelho para se planejar.'),
    ],
  ),
  'budgets': HelpGuide(
    title: 'Orçamentos',
    intro: 'Limites de gasto por categoria, por mês.',
    steps: [
      HelpStep(Icons.add, 'Crie um orçamento escolhendo a categoria e o valor-limite do mês.'),
      HelpStep(Icons.pie_chart_outline, 'As barras mostram quanto você já gastou do limite.'),
      HelpStep(Icons.notifications_outlined, 'Você é avisado ao se aproximar ou estourar o limite.'),
    ],
  ),
  'goals': HelpGuide(
    title: 'Metas',
    intro: 'Objetivos de poupança para acompanhar.',
    steps: [
      HelpStep(Icons.add, 'Crie uma meta com o valor-alvo e, se quiser, uma data.'),
      HelpStep(Icons.savings_outlined, 'Registre aportes para ver o quanto falta.'),
      HelpStep(Icons.emoji_events_outlined, 'Acompanhe o progresso de cada meta.'),
    ],
  ),
  'whatsapp': HelpGuide(
    title: 'WhatsApp',
    intro: 'Lance gastos mandando mensagem para o assistente.',
    steps: [
      HelpStep(Icons.link, 'Gere um código aqui e envie "vincular NNNNNN" para o número do bot — isso liga o seu WhatsApp à sua conta.'),
      HelpStep(Icons.chat_outlined, 'Depois, mande algo como "mercado 150" e o assistente cria o lançamento.'),
      HelpStep(Icons.check_circle_outline, 'Confirme o rascunho que ele devolve para salvar de vez.'),
    ],
  ),
  'receipt-capture': HelpGuide(
    title: 'Lançar por foto ou áudio',
    intro: 'A IA lê a nota, o cupom ou um áudio e preenche para você.',
    steps: [
      HelpStep(Icons.photo_camera_outlined, 'Tire uma foto da nota/cupom ou envie um áudio dizendo o gasto.'),
      HelpStep(Icons.auto_awesome_outlined, 'A IA identifica valor, data e categoria sozinha.'),
      HelpStep(Icons.check_circle_outline, 'Revise e confirme antes de salvar.'),
    ],
  ),
  'assistant': HelpGuide(
    title: 'Assistente IA',
    intro: 'Pergunte sobre suas finanças em português.',
    steps: [
      HelpStep(Icons.chat_bubble_outline, 'Escreva uma pergunta, como "quanto gastei com mercado em junho?".'),
      HelpStep(Icons.insights_outlined, 'O assistente responde com base nos seus dados.'),
    ],
  ),
  'open-finance': HelpGuide(
    title: 'Integrações',
    intro: 'Traga dados de outros lugares para dentro do app.',
    steps: [
      HelpStep(Icons.tab, 'Troque de aba: Open Finance e Importar planilha.'),
      HelpStep(Icons.hub_outlined, 'No Open Finance, conecte seus bancos para importar transações automaticamente.'),
      HelpStep(Icons.upload_file_outlined, 'Em Importar planilha, suba um arquivo (CSV/Excel) e mapeie as colunas.'),
    ],
  ),
  'dashboards': HelpGuide(
    title: 'Painéis e relatórios',
    intro: 'Gráficos e exportação dos seus números.',
    steps: [
      HelpStep(Icons.tab, 'Troque de aba: Painéis e Exportar relatórios.'),
      HelpStep(Icons.insights_outlined, 'Nos painéis, veja gastos por categoria, evolução e comparativos.'),
      HelpStep(Icons.download_outlined, 'Em Exportar, baixe relatórios para guardar ou compartilhar.'),
    ],
  ),
  'categories': HelpGuide(
    title: 'Cadastros',
    intro: 'As listas que o app usa para organizar tudo.',
    steps: [
      HelpStep(Icons.tab, 'Troque de aba: Categorias, Regras e Estabelecimentos.'),
      HelpStep(Icons.category_outlined, 'Crie e edite categorias de receita e despesa.'),
      HelpStep(Icons.rule_folder_outlined, 'Em Regras, deixe o app categorizar sozinho com base no texto do lançamento.'),
    ],
  ),
  'settings': HelpGuide(
    title: 'Preferências',
    intro: 'Ajuste o app do seu jeito.',
    steps: [
      HelpStep(Icons.palette_outlined, 'Mude aparência (claro/escuro), cores e o layout do menu.'),
      HelpStep(Icons.lock_outline, 'Defina um PIN para bloquear o app.'),
      HelpStep(Icons.tune, 'Outras opções, como ocultar valores por padrão.'),
    ],
  ),
  'account-members': HelpGuide(
    title: 'Pessoas na conta',
    intro: 'Compartilhe a conta com quem você quiser.',
    steps: [
      HelpStep(Icons.person_add_alt, 'Convide alguém pelo e-mail para acessar a mesma conta.'),
      HelpStep(Icons.shield_outlined, 'Defina o que cada pessoa pode ver e fazer.'),
    ],
  ),
  'suggestions': HelpGuide(
    title: 'Sugerir melhoria',
    intro: 'Fale direto com quem cuida do app.',
    steps: [
      HelpStep(Icons.lightbulb_outline, 'Escreva sua ideia ou o problema que encontrou.'),
      HelpStep(Icons.send_outlined, 'Envie — a mensagem chega ao administrador.'),
    ],
  ),
};

/// O passo a passo da tela [id], ou a ajuda genérica se ela ainda não tem um.
HelpGuide helpFor(String id) => helpGuides[id] ?? helpFallback;

/// Tela tem passo a passo próprio (não o genérico)?
bool helpHasGuide(String id) => helpGuides.containsKey(id);

/// As páginas do tour de boas-vindas, mostrado uma vez na primeira abertura.
const List<TourPage> welcomeTour = [
  TourPage(
    Icons.waving_hand_outlined,
    'Bem-vindo ao Finanças!',
    'Em poucos passos você vai ver como lançar gastos e acompanhar tudo. Leva menos de um minuto.',
  ),
  TourPage(
    Icons.menu,
    'O menu é o seu mapa',
    'Toque em ☰ (no celular) ou use o menu ao lado para navegar: Lançamentos, Faturas, Contas, Patrimônio e muito mais.',
  ),
  TourPage(
    Icons.account_balance_wallet_outlined,
    'Comece pelas contas e cartões',
    'Em "Contas e cartões", cadastre seus bancos e cartões. No cartão, diga qual conta paga a fatura — assim as faturas aparecem certinhas.',
  ),
  TourPage(
    Icons.receipt_long_outlined,
    'Lance o dia a dia',
    'Em "Lançamentos" você registra despesas, receitas e transferências. Também dá para mandar por WhatsApp ou tirar foto da nota.',
  ),
  TourPage(
    Icons.filter_alt_outlined,
    'Escolha a visão no topo',
    'O seletor no topo filtra por conta ou visão (você, o casal, todas). Os números da tela mudam conforme a sua escolha.',
  ),
  TourPage(
    Icons.help_outline,
    'Perdido? Toque em "Como fazer?"',
    'Em qualquer tela, o botão "?" no canto mostra um passo a passo do que fazer ali. É só tocar quando tiver dúvida.',
  ),
];
