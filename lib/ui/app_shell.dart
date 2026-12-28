import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/legal_links.dart';
import '../core/money.dart';
import '../data/auth_service.dart' show AppUser;
import '../data/growth.dart';
import '../data/invoice_link.dart';
import '../state/auth_controller.dart';
import '../state/finance_controller.dart';
import '../state/shared_controller.dart';
import 'appearance.dart';
import 'branding.dart';
import 'menu_layout.dart';
import 'theme.dart';
import 'widgets/page_gate.dart';
import 'widgets/appearance_picker.dart';
import 'widgets/update_banner.dart' show applyUpdateOnNavigation;
import 'help/help_sheet.dart';
import 'help/welcome_tour.dart';
import 'help/coach_tour.dart' show HelpAnchor;
import 'screens/wallet/wallet_screen.dart';
import 'screens/admin/business_screen.dart';
import 'screens/admin/screen_access_screen.dart';
import 'screens/admin/suggestions_admin_screen.dart';
import 'screens/suggestions/suggestions_screen.dart';
import 'screens/assistant/assistant_screen.dart';
import 'screens/budgets/budgets_screen.dart';
import 'screens/calculator/calculator_screen.dart';
import 'screens/calculators/calculators_screen.dart';
import 'screens/calendar/calendar_screen.dart';
import 'screens/cards/invoices_screen.dart';
import 'screens/analytics/analysis_center_screen.dart';
import 'screens/goals/goals_screen.dart';
import 'screens/home/home_screen.dart';
import 'screens/integrations/integrations_center_screen.dart';
import 'screens/patrimony/patrimony_center_screen.dart';
import 'screens/projection/projection_screen.dart';
import 'screens/projects/projects_screen.dart';
import 'screens/settings/lock_screen.dart';
import 'screens/settings/settings_screen.dart';
import 'screens/settings/whatsapp_screen.dart';
import 'screens/simulations/simulations_screen.dart';
import 'screens/subscriptions/subscriptions_screen.dart';
import 'screens/transactions/entries_screen.dart';
import 'screens/transactions/entries_center_screen.dart';
import 'screens/users/users_screen.dart';
import 'screens/account/account_members_screen.dart';
import 'screens/cards/invoice_details_screen.dart';
import 'widgets/common.dart';
import 'screens/receipts/receipt_capture_screen.dart';
import 'screens/registry/registry_center_screen.dart';

/// Estrutura principal com o menu lateral recolhível, em seções.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  /// Abre um destino do menu (ex.: `'transactions'`, `'accounts'`).
  /// Retorna `false` fora do [AppShell].
  static bool goTo(BuildContext context, String id) {
    final state = context.findAncestorStateOfType<_AppShellState>();
    state?.select(id);
    return state != null;
  }

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int index = 0;
  Appearance? _appliedLook;
  Branding? _appliedBrand;
  DateTime _lastRefresh = DateTime.now();

  /// Bloqueado pelo PIN (`null` = ainda não decidido: os dados carregando).
  bool? _locked;
  DateTime? _leftAt;

  /// Tempo fora do app que volta a pedir o PIN.
  static const relockAfter = Duration(minutes: 2);

  void lock() => setState(() => _locked = true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Uso do dia (retenção); o servidor conta uma vez por dia.
    Growth.track('active');
    Growth.screen(selected, start: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Ao voltar para o app, baixa da nuvem o que foi lançado em outro lugar
  /// (outro aparelho ou WhatsApp).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _leftAt ??= DateTime.now();
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    Growth.track('active');
    final fc = context.read<FinanceController>();
    final left = _leftAt;
    _leftAt = null;
    if (fc.hasPin &&
        left != null &&
        DateTime.now().difference(left) >= relockAfter) {
      setState(() => _locked = true);
    }
    if (!fc.isCloud || fc.loading) return;
    final now = DateTime.now();
    if (now.difference(_lastRefresh) < const Duration(seconds: 30)) return;
    _lastRefresh = now;
    // Conta em uso, convites e telas liberadas pelo administrador.
    context.read<AuthController>().reloadUser().ignore();
    fc.refreshFromCloud().ignore();
    try {
      context.read<SharedController>().refresh().ignore();
    } on ProviderNotFoundException {
      // Sem despesas compartilhadas nesta árvore (ex.: testes).
    }
  }

  /// Menu lateral expandido (`null` = padrão: expandido). No celular o menu
  /// é uma gaveta e isto não se aplica.
  bool? expanded;

  final _scaffold = GlobalKey<ScaffoldState>();

  /// Destino aberto na área de conteúdo.
  String selected = 'home';

  /// Páginas já abertas (mantêm o estado ao trocar de destino).
  final _visited = <String>{'home'};

  /// Destinos antigos que agora são botões da tela de lançamentos.
  static const _entriesAliases = {
    'other-entries': EntriesView.other,
    'shared': EntriesView.shared,
  };

  /// Destinos antigos que agora são abas da central de lançamentos.
  static const _entriesTabAliases = {'recurring': 1, 'installments': 2};

  /// Destinos antigos que agora são abas da central de cadastros.
  static const _registryTabAliases = {'rules': 1, 'establishments': 2};

  /// Destinos antigos que agora são abas da central de integrações.
  static const _integrationsTabAliases = {'import': 1};

  /// Destinos antigos que agora são abas da central de análises.
  static const _analysisTabAliases = {'export': 1};

  /// Destinos antigos que agora são abas da central de patrimônio.
  static const _patrimonyTabAliases = {'fgts': 1, 'debts': 2};

  /// Abre a fatura do link do lembrete por e-mail, se o cartão estiver
  /// entre os que a pessoa enxerga.
  void _openLinkedInvoice(FinanceController fc) {
    if (InvoiceLink.pending == null) return;
    final link = InvoiceLink.take()!;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!fc.data.cards.any((c) => c.id == link.cardId)) {
        showMessage(
          context,
          'Esta fatura não está disponível nesta conta.',
          error: true,
        );
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              InvoiceDetailsScreen(cardId: link.cardId, month: link.month),
        ),
      );
    });
  }

  void select(String id) {
    if (!screenVisibleTo(
      context.read<AuthController>().user,
      _entriesAliases.containsKey(id) ? 'transactions' : id,
    )) {
      showMessage(
        context,
        'Esta tela não está disponível para a sua conta.',
        error: true,
      );
      return;
    }
    // Versão nova pendente? Trocar de página é um momento seguro para aplicar.
    applyUpdateOnNavigation();
    Growth.screen(_entriesAliases.containsKey(id) ? 'transactions' : id);
    setState(() {
      final alias = _entriesAliases[id];
      if (alias != null) {
        EntriesScreen.requested.value = alias;
        id = 'transactions';
      }
      final tab = _entriesTabAliases[id];
      if (tab != null) {
        EntriesCenterScreen.requestedTab.value = tab;
        id = 'transactions';
      }
      final registryTab = _registryTabAliases[id];
      if (registryTab != null) {
        RegistryCenterScreen.requestedTab.value = registryTab;
        id = 'categories';
      }
      final integrationsTab = _integrationsTabAliases[id];
      if (integrationsTab != null) {
        IntegrationsCenterScreen.requestedTab.value = integrationsTab;
        id = 'open-finance';
      }
      final analysisTab = _analysisTabAliases[id];
      if (analysisTab != null) {
        AnalysisCenterScreen.requestedTab.value = analysisTab;
        id = 'dashboards';
      }
      final patrimonyTab = _patrimonyTabAliases[id];
      if (patrimonyTab != null) {
        PatrimonyCenterScreen.requestedTab.value = patrimonyTab;
        id = 'networth';
      }
      selected = id;
      _visited.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.watch<FinanceController>();
    if (!fc.loading) {
      final look = Appearance.fromSettings(fc.data.settings);
      if (_appliedLook != look) {
        _appliedLook = look;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => appearance.value = look,
        );
      }
      final brand = Branding.fromSettings(fc.data.settings);
      if (_appliedBrand != brand) {
        _appliedBrand = brand;
        rememberBranding(brand).ignore();
      }
    }
    if (fc.loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (fc.error != null) {
      return Scaffold(
        body: ErrorState(message: fc.error!, onRetry: fc.load),
      );
    }
    Money.hidden = fc.data.settings.hideValues;
    // O administrador escondeu a tela que estava aberta.
    final user = context.select<AuthController, AppUser?>((a) => a.user);
    if (!screenVisibleTo(user, selected)) selected = 'home';
    _locked ??= fc.hasPin && !context.read<AuthController>().freshLogin;
    final wideScreen = MediaQuery.sizeOf(context).width >= 600;
    // Celular: o menu vira gaveta (abre pelo botão ☰ ou deslizando da
    // borda) e o conteúdo usa a largura toda.
    final phone = !wideScreen;
    final content = Column(
      children: [
        if (fc.data.settings.isSampleData)
          const SafeArea(bottom: false, child: SampleDataBanner()),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: fc.data.settings.isSampleData,
            child: ShellMenu(
              onOpen: phone ? () => _scaffold.currentState?.openDrawer() : null,
              child: IndexedStack(
                index: _destinations.indexWhere((d) => d.id == selected),
                children: [
                  for (final d in _destinations)
                    _visited.contains(d.id)
                        ? KeyedSubtree(
                            key: ValueKey('page-${d.id}'),
                            child: PageGate(
                              active: d.id == selected,
                              child: d.page,
                            ),
                          )
                        : const SizedBox.shrink(),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    // Botão "Como fazer?" sobre a área de conteúdo, em todas as telas.
    final helpContent = HelpButton(
      selectedId: selected,
      onNavigate: select,
      child: content,
    );
    final shell = Scaffold(
      key: _scaffold,
      drawer: phone
          ? Drawer(
              key: const ValueKey('shell-drawer'),
              width: SideMenu.expandedWidth + 40,
              shape: const RoundedRectangleBorder(),
              child: SideMenu(
                selected: selected,
                onSelect: (id) {
                  _scaffold.currentState?.closeDrawer();
                  select(id);
                },
                expanded: true,
                width: SideMenu.expandedWidth + 40,
                layout: fc.data.settings.menuLayout,
                favorites: fc.data.settings.favorites,
                shortcuts: fc.data.settings.shortcuts,
                onToggleFavorite: fc.toggleFavorite,
                onToggle: () => _scaffold.currentState?.closeDrawer(),
              ),
            )
          : null,
      body: phone
          ? helpContent
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HelpAnchor(
                  id: 'menu',
                  child: SideMenu(
                    selected: selected,
                    onSelect: select,
                    expanded: expanded ?? true,
                    layout: fc.data.settings.menuLayout,
                    favorites: fc.data.settings.favorites,
                    shortcuts: fc.data.settings.shortcuts,
                    onToggleFavorite: fc.toggleFavorite,
                    onToggle: () =>
                        setState(() => expanded = !(expanded ?? true)),
                  ),
                ),
                Expanded(child: helpContent),
              ],
            ),
    );
    if (_locked != true || !fc.hasPin) {
      _openLinkedInvoice(fc);
      // Tour de boas-vindas na primeira vez (só web; inerte no resto).
      return WelcomeTourGate(child: shell);
    }
    // O conteúdo fica montado por baixo: desbloquear volta onde estava.
    return Stack(
      children: [
        Offstage(child: shell),
        LockScreen(onUnlocked: () => setState(() => _locked = false)),
      ],
    );
  }
}

/// Destino do menu: abre a tela na área de conteúdo, ao lado do menu.
class MenuDest {
  final String id;
  final IconData icon;
  final String label;
  final Widget page;
  final bool adminOnly;
  const MenuDest(
    this.id,
    this.icon,
    this.label,
    this.page, {
    this.adminOnly = false,
  });
}

/// Seção recolhível do menu.
class MenuGroup {
  final String id;
  final IconData icon;
  final String label;
  final List<MenuDest> items;
  const MenuGroup(this.id, this.icon, this.label, this.items);
}

/// Item do menu que não navega para uma tela: executa uma ação (ocultar
/// valores, abrir Aparência/Calculadora, bloquear, manual). Fica na categoria
/// Atalhos e pode ir aos Favoritos, como as telas.
class _QuickAction {
  final String id;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _QuickAction(this.id, this.icon, this.label, this.onTap);
}

/// Ações que podem ficar na categoria "Atalhos", na ordem padrão. "Sair" não
/// entra: é o único item fixo, no rodapé do menu.
const menuShortcutActions = <({String id, IconData icon, String label})>[
  (
    id: 'menu-hide-values',
    icon: Icons.visibility_off_outlined,
    label: 'Ocultar valores',
  ),
  (id: 'menu-appearance', icon: Icons.dark_mode_outlined, label: 'Aparência'),
  (id: 'menu-calculator', icon: Icons.calculate, label: 'Calculadora'),
  (id: 'menu-lock', icon: Icons.lock_outline, label: 'Bloquear agora'),
  (
    id: 'menu-manual',
    icon: Icons.menu_book_outlined,
    label: 'Manual do usuário',
  ),
];

/// Atalhos do menu a partir do que foi salvo (nulo = padrão): sem repetidos
/// nem ids desconhecidos (como o antigo "Sair", hoje fixo no rodapé).
List<String> resolveShortcuts(List<String>? saved) {
  final actions = [for (final a in menuShortcutActions) a.id];
  if (saved == null) return actions;
  return {
    for (final id in saved)
      if (actions.contains(id) || menuDest(id) != null) id,
  }.toList();
}

const menuHome = MenuDest(
  'home',
  Icons.space_dashboard_outlined,
  'Início',
  HomeScreen(),
);

/// Hierarquia do menu em 8 categorias (Início fica sempre no topo, à parte):
/// Finanças → Planejamento → Patrimônio → Análises → Inteligência e automação
/// → Configurações → Administração. Os ids dos destinos são preservados — são
/// a chave de compatibilidade dos menus salvos e dos atalhos. A consolidação
/// de telas em "centrais com abas" é uma fase posterior; aqui é só o
/// reagrupamento.
const menuGroups = <MenuGroup>[
  MenuGroup('finance', Icons.account_balance_wallet_outlined, 'Finanças', [
    // Central de lançamentos: Movimentações (Transações + Outras despesas +
    // Compartilhadas), Recorrências e Parcelamentos em abas numa tela só. Os
    // ids antigos 'recurring' e 'installments' continuam abrindo a aba certa
    // (ver _entriesTabAliases).
    MenuDest(
      'transactions',
      Icons.receipt_long_outlined,
      'Lançamentos',
      EntriesCenterScreen(),
    ),
    // Central de cartões.
    MenuDest('invoices', Icons.receipt_outlined, 'Faturas', InvoicesScreen()),
    // Contas bancárias.
    MenuDest(
      'wallet-manage',
      Icons.account_balance_wallet_outlined,
      'Contas e cartões',
      WalletScreen(),
    ),
  ]),
  MenuGroup('planning', Icons.insights_outlined, 'Planejamento', [
    // Planejamento financeiro: projeção, simulações (cenários) e agenda.
    MenuDest(
      'projection',
      Icons.table_chart_outlined,
      'Projeção',
      ProjectionScreen(),
    ),
    MenuDest(
      'simulations',
      Icons.science_outlined,
      'Simulações',
      SimulationsScreen(),
    ),
    MenuDest(
      'calendar',
      Icons.calendar_month_outlined,
      'Calendário',
      CalendarScreen(),
    ),
    // Metas e projetos.
    MenuDest('goals', Icons.emoji_events_outlined, 'Metas', GoalsScreen()),
    MenuDest('projects', Icons.flag_outlined, 'Projetos', ProjectsScreen()),
    MenuDest('budgets', Icons.savings_outlined, 'Orçamentos', BudgetsScreen()),
    MenuDest(
      'subscriptions',
      Icons.subscriptions_outlined,
      'Assinaturas',
      SubscriptionsScreen(),
    ),
  ]),
  MenuGroup('patrimony', Icons.savings_outlined, 'Patrimônio', [
    // Central de patrimônio: Patrimônio, FGTS e Dívidas e contratos em abas
    // numa tela só. Os ids antigos 'fgts' e 'debts' continuam abrindo a aba
    // certa (ver _patrimonyTabAliases); 'networth' é reusado como id.
    MenuDest(
      'networth',
      Icons.savings_outlined,
      'Patrimônio',
      PatrimonyCenterScreen(),
    ),
  ]),
  MenuGroup('analytics', Icons.analytics_outlined, 'Análises', [
    // Central de análises: Painéis e Exportar relatórios em abas numa tela
    // só. O id antigo 'export' continua abrindo a aba certa (ver
    // _analysisTabAliases); 'dashboards' é reusado como id.
    MenuDest(
      'dashboards',
      Icons.insights_outlined,
      'Painéis e relatórios',
      AnalysisCenterScreen(),
    ),
    // Ferramentas financeiras.
    MenuDest(
      'calculators',
      Icons.calculate_outlined,
      'Calculadoras',
      CalculatorsScreen(),
    ),
    MenuDest(
      'calculator',
      Icons.calculate,
      'Calculadora e anotações',
      CalculatorScreen(),
    ),
  ]),
  MenuGroup(
    'intelligence',
    Icons.auto_awesome_outlined,
    'Inteligência e automação',
    [
      // Central de IA: assistente, WhatsApp e lançamento por foto/áudio.
      MenuDest(
        'assistant',
        Icons.auto_awesome_outlined,
        'Ivo, seu assistente',
        AssistantScreen(),
      ),
      MenuDest('whatsapp', Icons.chat_outlined, 'WhatsApp', WhatsAppMenuPage()),
      // Foto da nota fiscal/cupom, áudio ou link da NFC-e, lidos pela IA.
      MenuDest(
        'receipt-capture',
        Icons.document_scanner_outlined,
        'Lançar por foto ou áudio',
        ReceiptCaptureScreen(),
      ),
      // Central de integrações: Open Finance e Importar planilha em abas
      // numa tela só. O id antigo 'import' continua abrindo a aba certa
      // (ver _integrationsTabAliases); 'open-finance' é reusado como id.
      MenuDest(
        'open-finance',
        Icons.hub_outlined,
        'Integrações',
        IntegrationsCenterScreen(),
      ),
    ],
  ),
  MenuGroup('settings-group', Icons.settings_outlined, 'Configurações', [
    // Personalização.
    MenuDest('settings', Icons.tune, 'Preferências', SettingsScreen()),
    // Central de cadastros: Categorias, Regras e Estabelecimentos em abas
    // numa tela só. Os ids antigos 'rules'/'establishments' continuam
    // abrindo a aba certa (ver _registryTabAliases).
    MenuDest(
      'categories',
      Icons.category_outlined,
      'Cadastros',
      RegistryCenterScreen(),
    ),
    // Gestão de acessos.
    MenuDest(
      'account-members',
      Icons.group_add_outlined,
      'Pessoas na conta',
      AccountMembersScreen(),
    ),
    MenuDest(
      'users',
      Icons.manage_accounts_outlined,
      'Usuários',
      UsersScreen(),
      adminOnly: true,
    ),
    // Sugestões e feedback: mensagens ao administrador.
    MenuDest(
      'suggestions',
      Icons.lightbulb_outline,
      'Sugerir melhoria',
      SuggestionsScreen(),
    ),
  ]),
  MenuGroup('admin', Icons.admin_panel_settings_outlined, 'Administração', [
    MenuDest(
      'business',
      Icons.query_stats,
      'Painel do negócio',
      BusinessScreen(),
      adminOnly: true,
    ),
    MenuDest(
      'suggestions-admin',
      Icons.forum_outlined,
      'Sugestões recebidas',
      SuggestionsAdminScreen(),
      adminOnly: true,
    ),
    MenuDest(
      'screen-access',
      Icons.visibility_outlined,
      'Telas dos usuários',
      ScreenAccessScreen(),
      adminOnly: true,
    ),
  ]),
];

final _destinations = <MenuDest>[
  menuHome,
  for (final g in menuGroups) ...g.items,
];

/// Destino do menu pelo id (nulo = desconhecido).
MenuDest? menuDest(String id) {
  for (final d in _destinations) {
    if (d.id == id) return d;
  }
  return null;
}

/// Item encontrável na pesquisa global do menu: um id de navegação (destino ou
/// alias de aba de central), com ícone e nome.
typedef MenuSearchItem = ({String id, IconData icon, String label});

/// Sub-telas que viraram abas de centrais, encontráveis pela pesquisa pelo nome
/// antigo; a navegação usa o id (alias), que [_AppShellState.select] resolve
/// para a central + aba certa.
const _searchAliases = <MenuSearchItem>[
  (id: 'recurring', icon: Icons.autorenew, label: 'Recorrências'),
  (
    id: 'installments',
    icon: Icons.splitscreen_outlined,
    label: 'Parcelamentos',
  ),
  (
    id: 'rules',
    icon: Icons.rule_folder_outlined,
    label: 'Regras de categorização',
  ),
  (
    id: 'establishments',
    icon: Icons.storefront_outlined,
    label: 'Estabelecimentos',
  ),
  (id: 'import', icon: Icons.upload_file_outlined, label: 'Importar planilha'),
  (id: 'open-finance', icon: Icons.hub_outlined, label: 'Open Finance'),
  (id: 'export', icon: Icons.download_outlined, label: 'Exportar relatórios'),
  (id: 'fgts', icon: Icons.work_history_outlined, label: 'FGTS'),
  (
    id: 'debts',
    icon: Icons.request_quote_outlined,
    label: 'Dívidas e contratos',
  ),
];

/// Central (id do menu) onde cada aba de [_searchAliases] fica.
const _aliasMenu = {
  'recurring': 'transactions',
  'installments': 'transactions',
  'rules': 'categories',
  'establishments': 'categories',
  'import': 'open-finance',
  'export': 'dashboards',
  'fgts': 'networth',
  'debts': 'networth',
};

/// Item do menu que leva à tela [id] (o próprio, se ela não é uma aba).
String menuIdFor(String id) => _aliasMenu[id] ?? id;

/// Telas que não podem ficar só para o administrador: o Início e Preferências
/// (senha, exportar e excluir a conta).
const alwaysVisibleScreens = {'home', 'settings'};

/// A pessoa vê a tela [id]? As de administrador e as que ele escolheu deixar
/// só para si ([adminScreens]) ficam com ele; a aba segue a central dela.
bool screenVisible(
  String id, {
  required bool isAdmin,
  Set<String> adminScreens = const {},
}) {
  if (isAdmin) return true;
  final menu = menuIdFor(id);
  return !(menuDest(menu)?.adminOnly ?? false) &&
      (alwaysVisibleScreens.contains(menu) || !adminScreens.contains(menu));
}

/// Igual a [screenVisible], para o usuário [user].
bool screenVisibleTo(AppUser? user, String id) => screenVisible(
  id,
  isAdmin: user?.isAdmin ?? false,
  adminScreens: user?.adminScreens ?? const {},
);

/// Telas que o Ivo pode mostrar: id e caminho no menu, com as abas das
/// centrais. As de administrador entram só quando [isAdmin].
Map<String, String> menuPaths({
  required bool isAdmin,
  Set<String> adminScreens = const {},
}) {
  bool visible(String id) =>
      screenVisible(id, isAdmin: isAdmin, adminScreens: adminScreens);
  final paths = {
    menuHome.id: menuHome.label,
    for (final g in menuGroups)
      for (final d in g.items)
        if (visible(d.id)) d.id: '${g.label} › ${d.label}',
  };
  return {
    ...paths,
    for (final a in _searchAliases)
      if (_aliasMenu[a.id] case final menu? when visible(menu))
        a.id: '${paths[menu]} › ${a.label}',
  };
}

/// Minúsculas e sem acentos, para casar a pesquisa ignorando a acentuação.
String _foldText(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

/// Resultados da pesquisa global do menu para [query]: destinos e abas de
/// centrais cujo nome contém o texto (ignorando acentos). Vazio se [query] for
/// vazio. Itens só de administrador entram apenas quando [isAdmin].
List<MenuSearchItem> menuSearchResults(
  String query, {
  required bool isAdmin,
  Set<String> adminScreens = const {},
}) {
  bool visible(String id) =>
      screenVisible(id, isAdmin: isAdmin, adminScreens: adminScreens);
  final q = _foldText(query.trim());
  if (q.isEmpty) return const [];
  final items = <MenuSearchItem>[
    for (final d in _destinations)
      if (visible(d.id)) (id: d.id, icon: d.icon, label: d.label),
    for (final a in _searchAliases)
      if (visible(a.id)) a,
  ];
  final seen = <String>{};
  final out = <MenuSearchItem>[];
  for (final it in items) {
    if (_foldText(it.label).contains(q) && seen.add('${it.id}|${it.label}')) {
      out.add(it);
    }
  }
  return out;
}

/// Organização padrão do menu (sem Início, que fica sempre no topo).
final defaultMenuSections = <MenuSection>[
  for (final g in menuGroups)
    MenuSection(g.id, [for (final d in g.items) d.id]),
];

/// Seções do menu na organização escolhida pelo usuário ([layout], em JSON;
/// nulo = padrão).
List<MenuGroup> resolveMenuGroups(List<Object?>? layout) {
  if (layout == null) return menuGroups;
  final migrated = MenuLayout.migrateToCategories(
    MenuLayout.migrateOpenFinanceToEntries(layout),
  );
  // null = era exatamente o padrão antigo → adota o novo padrão de categorias.
  if (migrated == null || migrated.isEmpty) return menuGroups;
  return [
    for (final s in MenuLayout.resolve(defaultMenuSections, migrated))
      menuGroupFor(s),
  ];
}

/// Seção do menu com o ícone e o nome (padrão ou do usuário) de [s].
MenuGroup menuGroupFor(MenuSection s) {
  final base = menuGroups.where((g) => g.id == s.id).firstOrNull;
  return MenuGroup(
    s.id,
    base?.icon ?? Icons.folder_outlined,
    s.label ?? base?.label ?? 'Nova seção',
    [for (final id in s.items) ?menuDest(id)],
  );
}

/// Menu lateral escuro (estilo painel administrativo), com ícone e texto,
/// organizado em seções recolhíveis. O botão ☰ recolhe o menu para só os
/// ícones; recolhido, tocar numa seção abre a lista dos itens dela.
class SideMenu extends StatefulWidget {
  final String selected;
  final ValueChanged<String> onSelect;
  final bool expanded;
  final VoidCallback onToggle;

  /// Organização escolhida pelo usuário ([AppSettings.menuLayout]).
  final List<Object?>? layout;

  /// Telas favoritas (ids), mostradas no topo. Ver [AppSettings.favorites].
  final List<String> favorites;

  /// Categoria "Atalhos" escolhida pelo usuário. Ver [AppSettings.shortcuts].
  final List<String>? shortcuts;

  /// Marca/desmarca um destino como favorito. Nulo (ex.: testes que montam só
  /// o menu) esconde as estrelas e a seção de favoritos.
  final void Function(String id)? onToggleFavorite;

  const SideMenu({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.expanded,
    required this.onToggle,
    this.layout,
    this.favorites = const [],
    this.shortcuts,
    this.onToggleFavorite,
    this.width,
  });

  /// Largura fixa (gaveta do celular); nulo = pela opção [expanded].
  final double? width;

  static const expandedWidth = 232.0;
  static const collapsedWidth = 64.0;

  @override
  State<SideMenu> createState() => _SideMenuState();
}

class _SideMenuState extends State<SideMenu> {
  /// Seções abertas. Só a primeira (Lançamentos, no padrão) começa aberta,
  /// para o menu caber sem rolar; ao abrir um destino, a seção dele é aberta.
  late final _open = <String>{if (_groups.isNotEmpty) _groups.first.id};

  bool _contains(MenuGroup g, String id) => g.items.any((d) => d.id == id);

  late var _groups = resolveMenuGroups(widget.layout);

  /// Pesquisa global: quando há texto, a lista de seções dá lugar a uma lista
  /// plana dos destinos (e abas de centrais) que casam pelo nome.
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SideMenu old) {
    super.didUpdateWidget(old);
    if (!identical(old.layout, widget.layout)) {
      _groups = resolveMenuGroups(widget.layout);
    }
    if (old.selected != widget.selected) {
      // Navegou (inclusive por uma entrada fixa, fora da lista de resultados):
      // sai do modo busca para não deixar o menu preso numa lista obsoleta.
      if (_query.isNotEmpty) {
        _query = '';
        _searchCtrl.clear();
      }
      for (final g in _groups) {
        if (_contains(g, widget.selected)) _open.add(g.id);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Testes que montam só o menu não têm o tema do app.
    final fin = Theme.of(context).extension<FinColors>() ?? FinColors.light;
    final fg = fin.sidebarFg;
    final line = fin.sidebarLine;
    final user = context.watch<AuthController>().user;
    bool visible(String id) => screenVisibleTo(user, id);
    final name = user?.name ?? '';
    // Nulo em testes que montam só o menu.
    final fc = context.watch<FinanceController?>();
    final hidden = fc?.data.settings.hideValues ?? false;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      width:
          widget.width ??
          (widget.expanded ? SideMenu.expandedWidth : SideMenu.collapsedWidth),
      color: fin.sidebarBg,
      child: SafeArea(
        right: false,
        child: LayoutBuilder(
          builder: (context, box) {
            // Durante a animação, o texto só aparece quando cabe.
            final wide = box.maxWidth >= 150;
            Widget entry({
              required IconData icon,
              required String label,
              required VoidCallback onTap,
              bool active = false,
              bool child = false,
              bool header = false,
              Widget? trailing,
              Color? color,
              Key? key,
            }) {
              final c = color ?? (active ? Colors.white : fg);
              final tile = Material(
                color: active ? fin.sidebarActive : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                child: InkWell(
                  key: key,
                  borderRadius: BorderRadius.circular(6),
                  onTap: onTap,
                  child: SizedBox(
                    height: child ? 38 : 44,
                    child: Row(
                      mainAxisAlignment: wide
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.center,
                      children: [
                        if (wide) SizedBox(width: child ? 30 : 14),
                        Icon(icon, size: child ? 18 : 20, color: c),
                        if (wide) ...[
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c,
                                fontSize: child ? 14 : 15,
                                fontWeight: active || header
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          ?trailing,
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                ),
              );
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                child: Semantics(
                  button: true,
                  selected: active,
                  label: label,
                  excludeSemantics: true,
                  child: wide
                      ? tile
                      : Tooltip(
                          message: label,
                          preferBelow: false,
                          child: tile,
                        ),
                ),
              );
            }

            // Estrela de favorito num destino. Nula quando não há como favoritar
            // (ex.: testes que montam só o menu) — aí nenhuma estrela aparece.
            Widget? favStar(String id, {String place = 'menu'}) {
              if (widget.onToggleFavorite == null) return null;
              final fav = widget.favorites.contains(id);
              return IconButton(
                key: ValueKey('fav-toggle-$place-$id'),
                tooltip: fav
                    ? 'Remover dos favoritos'
                    : 'Adicionar aos favoritos',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                iconSize: 18,
                icon: Icon(
                  fav ? Icons.star : Icons.star_border,
                  color: fav ? fin.accent : fg.withValues(alpha: 0.35),
                ),
                onPressed: () => widget.onToggleFavorite!(id),
              );
            }

            Widget dest(MenuDest d, {bool child = false, bool inFav = false}) =>
                entry(
                  key: ValueKey(inFav ? 'fav-${d.id}' : 'side-menu-${d.id}'),
                  icon: d.icon,
                  label: d.label,
                  child: child,
                  active: d.id == widget.selected,
                  onTap: () => widget.onSelect(d.id),
                  trailing: favStar(d.id, place: inFav ? 'fav' : 'menu'),
                );

            // Resultado da pesquisa: navega pelo id (destino ou alias de aba) e
            // limpa a busca.
            Widget searchTile(MenuSearchItem it) => entry(
              key: ValueKey('search-result-${it.id}'),
              icon: it.icon,
              label: it.label,
              active: it.id == widget.selected,
              onTap: () {
                setState(() {
                  _query = '';
                  _searchCtrl.clear();
                });
                widget.onSelect(it.id);
              },
            );

            Widget searchField() => Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextField(
                key: const ValueKey('menu-search'),
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                style: TextStyle(color: fg, fontSize: 14),
                cursorColor: fg,
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 12,
                  ),
                  hintText: 'Pesquisar no app',
                  hintStyle: TextStyle(
                    color: fg.withValues(alpha: 0.55),
                    fontSize: 14,
                  ),
                  prefixIcon: Icon(
                    Icons.search,
                    size: 18,
                    color: fg.withValues(alpha: 0.8),
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 36),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpar',
                          icon: Icon(Icons.close, size: 18, color: fg),
                          onPressed: () => setState(() {
                            _query = '';
                            _searchCtrl.clear();
                          }),
                        ),
                  filled: true,
                  fillColor: fin.sidebarActive.withValues(alpha: 0.4),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: fin.accent),
                  ),
                ),
              ),
            );

            // Recolhido: a seção vira um ícone que abre a lista dos itens.
            Future<void> popup(
              BuildContext anchor,
              List<({String id, IconData icon, String label})> items,
              ValueChanged<String> onPick,
            ) async {
              final box = anchor.findRenderObject()! as RenderBox;
              final at = box.localToGlobal(Offset(box.size.width, 0));
              final id = await showMenu<String>(
                context: context,
                position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
                items: [
                  for (final d in items)
                    PopupMenuItem(
                      value: d.id,
                      child: Row(
                        children: [
                          Icon(d.icon, size: 20),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              d.label,
                              overflow: TextOverflow.ellipsis,
                              style: d.id == widget.selected
                                  ? const TextStyle(fontWeight: FontWeight.w600)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
              if (id != null) onPick(id);
            }

            // Categoria que abre e fecha; recolhido, abre a lista de [items].
            Widget section({
              required String id,
              required IconData icon,
              required String label,
              required List<({String id, IconData icon, String label})> items,
              required ValueChanged<String> onPick,
              required List<Widget> children,
            }) {
              // Seção vazia (tudo movido para outras) não aparece.
              if (items.isEmpty) return const SizedBox.shrink();
              final hasSelected = items.any((d) => d.id == widget.selected);
              final open = _open.contains(id);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Builder(
                    builder: (anchor) => entry(
                      key: ValueKey('side-menu-group-$id'),
                      icon: icon,
                      label: label,
                      header: true,
                      active: !wide && hasSelected,
                      trailing: Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                        color: fg,
                      ),
                      onTap: () {
                        if (!wide) {
                          popup(anchor, items, onPick);
                        } else {
                          setState(
                            () => open ? _open.remove(id) : _open.add(id),
                          );
                        }
                      },
                    ),
                  ),
                  if (wide && open) ...children,
                ],
              );
            }

            Widget group(MenuGroup g) {
              final items = [
                for (final d in g.items)
                  if (visible(d.id)) d,
              ];
              return section(
                id: g.id,
                icon: g.icon,
                label: g.label,
                items: [
                  for (final d in items)
                    (id: d.id, icon: d.icon, label: d.label),
                ],
                onPick: widget.onSelect,
                children: [for (final d in items) dest(d, child: true)],
              );
            }

            // Só busca quando o menu está largo (há campo visível). Recolhido,
            // volta à lista normal de seções em vez de mostrar ícones de
            // resultado sem campo nem como limpar.
            final searching = wide && _query.trim().isNotEmpty;
            final results = searching
                ? menuSearchResults(
                    _query,
                    isAdmin: user?.isAdmin ?? false,
                    adminScreens: user?.adminScreens ?? const {},
                  )
                : const <MenuSearchItem>[];

            // Ações da categoria Atalhos; todas podem ir aos Favoritos.
            final quickActions = <_QuickAction>[
              if (fc != null)
                _QuickAction(
                  'menu-hide-values',
                  hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  hidden ? 'Mostrar valores' : 'Ocultar valores',
                  () => fc.setHideValues(!hidden),
                ),
              if (fc != null)
                _QuickAction(
                  'menu-appearance',
                  Theme.of(context).brightness == Brightness.dark
                      ? Icons.dark_mode_outlined
                      : Icons.light_mode_outlined,
                  'Aparência',
                  () => showAppearanceSheet(context),
                ),
              if (fc != null)
                _QuickAction(
                  'menu-calculator',
                  Icons.calculate,
                  'Calculadora',
                  () => showCalculatorDialog(context),
                ),
              if (fc?.hasPin ?? false)
                _QuickAction(
                  'menu-lock',
                  Icons.lock_outline,
                  'Bloquear agora',
                  () =>
                      context.findAncestorStateOfType<_AppShellState>()?.lock(),
                ),
              _QuickAction(
                'menu-manual',
                Icons.menu_book_outlined,
                'Manual do usuário',
                () => LegalLinks.open(LegalLinks.manual),
              ),
            ];

            Widget actionEntry(_QuickAction a, {bool inFav = false}) => entry(
              key: ValueKey(inFav ? 'fav-${a.id}' : a.id),
              icon: a.icon,
              label: a.label,
              child: !inFav,
              onTap: a.onTap,
              trailing: favStar(a.id, place: inFav ? 'fav' : 'menu'),
            );

            // Favoritos resolvidos (destinos e atalhos), na ordem marcada;
            // ignora ids desconhecidos e os de admin quando não sou admin.
            final favWidgets = <Widget>[];
            if (widget.onToggleFavorite != null) {
              for (final id in widget.favorites) {
                final d = menuDest(id);
                if (d != null) {
                  if (visible(id)) {
                    favWidgets.add(dest(d, inFav: true));
                  }
                } else {
                  final a = quickActions.where((q) => q.id == id).firstOrNull;
                  if (a != null) favWidgets.add(actionEntry(a, inFav: true));
                }
              }
            }

            // Categoria Atalhos: ações e telas escolhidas em Preferências.
            final shortcutItems =
                <({String id, IconData icon, String label})>[];
            final shortcutTiles = <Widget>[];
            for (final id in resolveShortcuts(widget.shortcuts)) {
              final d = menuDest(id);
              if (d != null) {
                if (!visible(id)) continue;
                shortcutItems.add((id: id, icon: d.icon, label: d.label));
                shortcutTiles.add(
                  entry(
                    key: ValueKey('shortcut-$id'),
                    icon: d.icon,
                    label: d.label,
                    child: true,
                    active: id == widget.selected,
                    onTap: () => widget.onSelect(id),
                    trailing: favStar(id, place: 'shortcut'),
                  ),
                );
                continue;
              }
              final a = quickActions.where((q) => q.id == id).firstOrNull;
              if (a == null) continue;
              shortcutItems.add((id: id, icon: a.icon, label: a.label));
              shortcutTiles.add(actionEntry(a));
            }
            void pickShortcut(String id) {
              final a = quickActions.where((q) => q.id == id).firstOrNull;
              a == null ? widget.onSelect(id) : a.onTap();
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Marca + botão de recolher/expandir.
                SizedBox(
                  height: 56,
                  child: Row(
                    mainAxisAlignment: wide
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      if (wide) ...[
                        const SizedBox(width: 16),
                        Expanded(
                          child: BrandMark(
                            branding: _brandingOf(context),
                            textColor: fg,
                            badgeColor: fin.accent,
                            badgeInk: inkOn(fin.accent),
                          ),
                        ),
                      ],
                      IconButton(
                        key: const ValueKey('side-menu-toggle'),
                        tooltip: widget.width != null
                            ? 'Fechar menu'
                            : widget.expanded
                            ? 'Recolher menu'
                            : 'Expandir menu',
                        color: fg,
                        icon: Icon(
                          widget.width != null ? Icons.close : Icons.menu,
                        ),
                        onPressed: widget.onToggle,
                      ),
                      if (wide) const SizedBox(width: 4),
                    ],
                  ),
                ),
                Divider(height: 1, color: line),
                if (name.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    // Na conta de outra pessoa, mostra de quem é a conta.
                    child: user?.inSharedAccount ?? false
                        ? entry(
                            key: const ValueKey('menu-shared-account'),
                            icon: Icons.group,
                            label: '$name · conta de ${user!.accountOwnerName}',
                            onTap: () => widget.onSelect('account-members'),
                          )
                        : entry(
                            icon: Icons.person,
                            label: name,
                            onTap: () => widget.onSelect('settings'),
                          ),
                  ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Divider(height: 1, color: line),
                ),
                const SizedBox(height: 8),
                if (wide) searchField(),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      if (!searching) ...[
                        if (wide && favWidgets.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 8, 16, 4),
                            child: Text(
                              'FAVORITOS',
                              style: TextStyle(
                                color: fg.withValues(alpha: 0.6),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          ...favWidgets,
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Divider(height: 1, color: line),
                          ),
                          const SizedBox(height: 4),
                        ],
                        dest(menuHome),
                        for (final g in _groups) group(g),
                        section(
                          id: 'shortcuts',
                          icon: Icons.bolt_outlined,
                          label: 'Atalhos',
                          items: shortcutItems,
                          onPick: pickShortcut,
                          children: shortcutTiles,
                        ),
                        const SizedBox(height: 8),
                      ] else ...[
                        for (final it in results) searchTile(it),
                        if (results.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                            child: Text(
                              'Nada encontrado',
                              style: TextStyle(
                                color: fg.withValues(alpha: 0.7),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                // Único item fixo: o resto do menu rola.
                Divider(height: 1, color: line),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: entry(
                    key: const ValueKey('menu-logout'),
                    icon: Icons.logout,
                    label: 'Sair',
                    onTap: () => context.read<AuthController>().logout(),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Identidade do usuário (padrão quando a tela não tem os dados, ex. testes).
Branding _brandingOf(BuildContext context) {
  try {
    return Branding.fromSettings(
      Provider.of<FinanceController>(context).data.settings,
    );
  } on ProviderNotFoundException {
    return const Branding();
  }
}

/// Abre o menu (gaveta) no celular. As telas do menu põem o
/// [ShellMenuButton] no lugar do "voltar" da barra de título.
class ShellMenu extends InheritedWidget {
  /// Nulo quando o menu já está visível ao lado (tela larga).
  final VoidCallback? onOpen;
  const ShellMenu({super.key, required this.onOpen, required super.child});

  static VoidCallback? opener(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellMenu>()?.onOpen;

  @override
  bool updateShouldNotify(ShellMenu old) =>
      (old.onOpen == null) != (onOpen == null);
}

/// Botão ☰ que abre o menu no celular; some na tela larga e fora do menu
/// (telas abertas por cima, que mostram o "voltar").
class ShellMenuButton extends StatelessWidget {
  const ShellMenuButton({super.key});

  /// O botão, ou nulo quando não se aplica (para `AppBar.leading`).
  static Widget? maybe(BuildContext context) {
    if (ShellMenu.opener(context) == null) return null;
    if (ModalRoute.of(context)?.canPop ?? false) return null;
    return const ShellMenuButton();
  }

  @override
  Widget build(BuildContext context) {
    final open = ShellMenu.opener(context);
    if (open == null) return const SizedBox.shrink();
    return IconButton(
      key: const ValueKey('shell-menu-button'),
      tooltip: 'Abrir menu',
      icon: const Icon(Icons.menu),
      onPressed: open,
    );
  }
}
