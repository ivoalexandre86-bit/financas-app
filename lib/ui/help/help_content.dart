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
      HelpStep(Icons.swap_horiz, 'Conta negativa e outra com saldo? O app sugere a transferência para zerar; você confere e confirma.'),
      HelpStep(Icons.visibility_outlined, 'Contas e cartões arquivados somem das telas, sem apagar o histórico.'),
    ],
  ),
  'networth': HelpGuide(
    title: 'Patrimônio',
    intro: 'Seus investimentos, bens e FGTS, menos as dívidas. Saldo em conta corrente e faturas do cartão não entram.',
    steps: [
      HelpStep(Icons.tab, 'Troque de aba: Patrimônio, FGTS e Dívidas e contratos.'),
      HelpStep(Icons.trending_up, 'Toque em "Lançar investimento" e diga onde investiu, quanto e se o dinheiro saiu de uma conta.'),
      HelpStep(Icons.update, 'Rendeu ou caiu? Toque no investimento e em "Atualizar valor".'),
      HelpStep(Icons.add, 'Use "Adicionar bem" (imóvel, carro) e "Adicionar dívida" para completar.'),
      HelpStep(Icons.bar_chart, 'Acompanhe a evolução ao longo do tempo.'),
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
    title: 'Ivo, seu assistente',
    intro: 'Pergunte sobre o app ou sobre suas finanças.',
    steps: [
      HelpStep(Icons.chat_bubble_outline, 'Escreva do seu jeito, como "como fecho o mês?" ou "onde gastei mais?".'),
      HelpStep(Icons.insights_outlined, 'O Ivo responde com base no manual e nos seus dados. Se não souber, ele diz e registra a dúvida.'),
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
  'simulations': HelpGuide(
    title: 'Simulações',
    intro: 'Crie cenários de orçamento para testar mudanças — uma compra, um aumento de salário, uma nova despesa — sem mexer nos seus lançamentos reais.',
    steps: [
      HelpStep(Icons.add, 'Toque em "Criar simulação" e escolha o orçamento base, o período, o nome e a cor do cenário.'),
      HelpStep(Icons.tune, 'Abra a simulação para ajustar os valores à vontade; nada muda no orçamento real até você tocar em "Aplicar ao orçamento".'),
      HelpStep(Icons.compare_arrows, 'Marque dois ou mais cenários e toque em "Comparar" para ver as diferenças lado a lado.'),
      HelpStep(Icons.filter_list, 'Use a busca e os filtros Ativas, Arquivadas e Todas para achar o cenário que quer.'),
      HelpStep(Icons.more_vert, 'No menu de cada simulação, use Duplicar, Renomear, Arquivar ou Excluir para organizar.'),
    ],
  ),
  'calendar': HelpGuide(
    title: 'Calendário',
    intro: 'Veja, dia a dia, o que entra e o que sai no mês, para não perder nenhum vencimento.',
    steps: [
      HelpStep(Icons.chevron_right, 'Use as setas de mês no topo para avançar ou voltar e escolher o período.'),
      HelpStep(Icons.swap_vert, 'Confira as Entradas e Saídas do mês e os valores em cada dia.'),
      HelpStep(Icons.touch_app, 'Toque num dia para abrir, abaixo, a lista do que está previsto para a data.'),
      HelpStep(Icons.warning_amber_outlined, 'Fique de olho nos dias e itens em vermelho: são contas vencidas.'),
      HelpStep(Icons.open_in_new, 'Toque num item da lista para abrir os detalhes da transação ou da fatura.'),
    ],
  ),
  'projects': HelpGuide(
    title: 'Projetos',
    intro: 'Crie projetos e metas, como uma viagem ou uma reforma, para planejar um orçamento, investir aos poucos e acompanhar quanto já dedicou a cada um.',
    steps: [
      HelpStep(Icons.add, 'Toque em "Novo projeto" para criar com nome, orçamento e datas de início e fim.'),
      HelpStep(Icons.touch_app, 'Toque num projeto para abrir os detalhes e ver o que já foi pago, reservado e o que falta.'),
      HelpStep(Icons.savings_outlined, 'Dentro dele, toque em "Investir no projeto" e escolha: tirar da conta, só reservar ou transferir para outra conta sua.'),
      HelpStep(Icons.lock_open_outlined, 'Dinheiro reservado continua no saldo da conta. Ao gastar, use a reserva; se mudar de ideia, toque em "Liberar".'),
      HelpStep(Icons.donut_large, 'Acompanhe no cartão a barra de progresso: dedicado, orçamento e quanto ainda falta.'),
      HelpStep(Icons.inventory_2_outlined, 'Use o ícone de arquivados no topo para mostrar ou ocultar projetos encerrados.'),
    ],
  ),
  'subscriptions': HelpGuide(
    title: 'Assinaturas',
    intro: 'Veja, num só lugar, tudo que se repete todo mês — assinaturas e cobranças recorrentes — e quanto pesam no seu bolso.',
    steps: [
      HelpStep(Icons.payments_outlined, 'Confira no topo o custo mensal e anual somado de todas as assinaturas.'),
      HelpStep(Icons.trending_up, 'Fique de olho no aviso de aumento, quando uma cobrança vem mais cara que a anterior.'),
      HelpStep(Icons.add, 'Toque em "Criar recorrência" numa assinatura detectada para cadastrá-la e acompanhá-la.'),
      HelpStep(Icons.edit_outlined, 'Toque numa assinatura cadastrada para abrir e ajustar a regra de recorrência.'),
      HelpStep(Icons.grid_view, 'Use o botão de visualização no canto para alternar entre cartões e grade.'),
    ],
  ),
  'calculators': HelpGuide(
    title: 'Calculadoras',
    intro: 'Faça simulações financeiras rápidas para planejar investimentos, financiamentos e metas, sem precisar de fórmulas.',
    steps: [
      HelpStep(Icons.tab, 'Escolha a aba: Juros compostos, Financiamento, Quanto guardar ou Quitar ou investir.'),
      HelpStep(Icons.attach_money, 'Preencha os valores, como aporte inicial, aporte mensal ou saldo da dívida.'),
      HelpStep(Icons.percent, 'Informe a taxa e use "a.m." ou "a.a." para dizer se é ao mês ou ao ano.'),
      HelpStep(Icons.schedule, 'Digite o prazo e alterne entre meses e anos conforme precisar.'),
      HelpStep(Icons.auto_graph, 'Veja o resultado atualizar enquanto digita e confira a tabela detalhada abaixo.'),
    ],
  ),
  'calculator': HelpGuide(
    title: 'Calculadora e anotações',
    intro: 'Faça contas rápidas e guarde anotações para planejar e somar gastos, tudo salvo no seu usuário.',
    steps: [
      HelpStep(Icons.calculate, 'Faça as contas tocando nos números e operações; cada conta fica no histórico.'),
      HelpStep(Icons.note_add_outlined, 'Toque em "Anotar" para levar uma conta a uma anotação, ou toque numa conta do histórico para reaproveitá-la.'),
      HelpStep(Icons.edit_note, 'Toque em "Nova anotação", dê um título e escreva seus planos e contas.'),
      HelpStep(Icons.functions, 'Escreva um item por linha com o valor no fim (ex.: "Mercado 800") para o app somar tudo.'),
      HelpStep(Icons.content_copy, 'Use "Copiar" para levar o resultado ou a soma para outro lugar; as anotações salvam sozinhas.'),
    ],
  ),
  'users': HelpGuide(
    title: 'Usuários',
    intro: 'Gerencie as pessoas que usam o app neste dispositivo: cada uma entra com o próprio e-mail e senha e vê apenas o próprio orçamento.',
    steps: [
      HelpStep(Icons.person_add_alt, 'Toque em "Novo usuário" para cadastrar com nome, e-mail, telefone e senha inicial.'),
      HelpStep(Icons.manage_accounts_outlined, 'Toque num usuário para editar dados, redefinir a senha ou torná-lo administrador.'),
      HelpStep(Icons.chat_outlined, 'Use "Convidar pelo WhatsApp" para o bot enviar o link de cadastro à pessoa.'),
      HelpStep(Icons.grid_view, 'Alterne entre cards e tabela pelo botão no canto superior.'),
      HelpStep(Icons.delete_outline, 'Para remover, abra o usuário e toque em "Excluir usuário" (apaga o orçamento dele e não dá para desfazer).'),
    ],
  ),
  'business': HelpGuide(
    title: 'Painel do negócio',
    intro: 'Acompanhe num só lugar como anda o negócio: receita, assinantes, quais telas são mais usadas e quais usuários têm mais facilidade.',
    steps: [
      HelpStep(Icons.date_range_outlined, 'Escolha 7, 30 ou 90 dias no topo. Ligue "Incluir uso dos administradores" para contar também o seu uso.'),
      HelpStep(Icons.query_stats, 'Comece pelos indicadores: MRR, assinantes, usuários ativos, acessos às telas e quem usa com facilidade.'),
      HelpStep(Icons.touch_app_outlined, 'Em "Telas mais usadas", veja quantas vezes cada tela foi aberta e por quantas pessoas, e as que ninguém abriu.'),
      HelpStep(Icons.sentiment_satisfied_alt_outlined, 'Em "Usuários", a nota de 0 a 100 mostra quem usa com mais facilidade. Toque numa pessoa para ver de onde vem a nota.'),
      HelpStep(Icons.campaign_outlined, 'Toque em "Investimento", num mês ou num canal para registrar gastos de divulgação.'),
      HelpStep(Icons.insights_outlined, 'Role a tela para ver funil, retenção, resultado mês a mês e por canal.'),
    ],
  ),
  'screen-access': HelpGuide(
    title: 'Telas dos usuários',
    intro: 'Escolha quais telas os usuários veem. As desligadas ficam só para os administradores.',
    steps: [
      HelpStep(Icons.toggle_on_outlined, 'Desligue uma tela para deixá-la só para os administradores. Salva na hora.'),
      HelpStep(Icons.visibility_off_outlined, 'Ela some do menu, da pesquisa, dos favoritos, dos atalhos e das indicações do Ivo para os demais usuários.'),
      HelpStep(Icons.storage_outlined, 'Os dados já lançados não são apagados: ligue de novo e tudo volta como estava.'),
      HelpStep(Icons.restart_alt, 'Toque em "Liberar todas" para voltar ao padrão.'),
    ],
  ),
  'suggestions-admin': HelpGuide(
    title: 'Sugestões recebidas',
    intro: 'Veja as sugestões que os usuários enviaram e responda a cada uma.',
    steps: [
      HelpStep(Icons.filter_list, 'Toque nos chips no topo para filtrar por situação, ou em "Todas" para ver tudo.'),
      HelpStep(Icons.touch_app, 'Toque numa sugestão para abrir e ler a mensagem completa.'),
      HelpStep(Icons.flag_outlined, 'Escolha o andamento no campo "Situação".'),
      HelpStep(Icons.reply_outlined, 'Escreva no campo de resposta o que o usuário vai ver.'),
      HelpStep(Icons.save_outlined, 'Toque em "Salvar" para enviar; use o ícone de atualizar para recarregar a lista.'),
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
