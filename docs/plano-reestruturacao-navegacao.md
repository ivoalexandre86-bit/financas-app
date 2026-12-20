# Reestruturação de navegação e UX — diagnóstico e plano

> Documento de planejamento. **Nenhuma alteração estrutural foi feita** — é o diagnóstico + plano que a spec (seções 13 e 19) exige antes de mexer na estrutura. Funcionalidades inexistentes estão marcadas como **NOVO (a aprovar)**.

## 1. Diagnóstico da arquitetura atual

A navegação **já é bem arquitetada e extensível** — a spec pede "evoluir o mecanismo existente", e de fato há uma base sólida:

| Peça | Onde | Situação |
|---|---|---|
| Modelo central de menu | `MenuDest` / `MenuGroup` / `menuGroups` em `lib/ui/app_shell.dart` | ✅ Fonte única; 1 lugar para reorganizar tudo |
| Layout personalizado | `MenuLayout` (`lib/ui/menu_layout.dart`) com `resolve` + migrações tolerantes a ids novos/desconhecidos | ✅ Já suporta reordenar, mover, renomear, criar/excluir seção |
| Editor de menu | `MenuEditorScreen` (Configurações › "Organizar menu") | ✅ Arrastar, mover entre seções, criar seção própria, voltar ao padrão |
| Persistência por usuário | `FinanceController.saveMenuLayout` → `AppSettings.menuLayout` (JSON, sincroniza na nuvem) | ✅ Mesma infra de `saveHomeLayout` e `saveGridFilter` |
| Temas | `theme.dart` (`FinColors` com tokens semânticos) + `appearance.dart` (6 paletas + cores custom + claro/escuro/auto, troca em tempo real via `ValueNotifier`) | ✅ Tokens centralizados, sem estilos duplicados |
| Shell | `AppShell` com `IndexedStack` (preserva estado das telas) + `SideMenu` (expandido/compacto) ou `Drawer` no celular | ✅ Destaque do selecionado, seções recolhíveis, modo só-ícone |
| Permissão admin | `MenuDest.adminOnly` + `AuthController.isAdmin`, filtrado na renderização e no editor | ✅ (booleano admin, sem papéis granulares) |

**Rotas:** não há `go_router`, rotas nomeadas nem URL strategy. Navegação de topo é por **string id** no `IndexedStack`; telas de detalhe via `Navigator.push`. Único "deep link": fatura por link de e-mail (`InvoiceLink`).

**Chave de compatibilidade:** não são URLs, são os **string ids dos destinos** (`transactions`, `wallet-manage`, `invoices`, …). Menus salvos e atalhos (`AppShell.goTo`) referenciam esses ids. O código **já faz migração tolerante** (ex.: `other-entries`/`shared` → `transactions`; `migrateOpenFinanceToEntries`). Qualquer renomeação/reagrupamento deve usar esse mesmo padrão de alias/migração.

### Lacunas (o que a spec pede e não existe)
- Sem **bottom navigation bar** no celular (hoje é Drawer).
- Sem **favoritos**, sem **pesquisa global** de telas, sem **botão global de ações rápidas**.
- Sem **modos** essencial/completo/personalizado (hoje "Essencial" é só rótulo de tema claro).
- Cartões **dispersos** (WalletScreen + InvoicesScreen + Parcelamentos), não uma "Central de cartões" com abas.
- Editor de menu não permite **ocultar item individual** (só esvaziar seção) nem escolher **ícone/cor por seção/item**.
- Só **admin booleano** — não há papéis/permissões granulares.

## 2. Mapeamento: estrutura atual → proposta (8 categorias / 16 itens)

Hoje: 4 seções (Lançamentos, Carteira, Planejamento, Configurações). **Todas as telas da spec já existem.** Proposta:

| Nova categoria | Nova opção | Telas atuais que entram (ids) |
|---|---|---|
| **Visão geral** | Resumo financeiro | `home` (HomeScreen) |
| **Finanças** | Central de lançamentos | `transactions` (já consolida Mov.+Outras+Compartilhadas) + abas `recurring`, `installments` |
| | Central de cartões 🆕 abas | `invoices` + cartões de `wallet-manage` + `installments` vinculados |
| | Contas bancárias | contas de `wallet-manage` |
| **Planejamento** | Planejamento financeiro | `projection` + `simulations` (cenários) + `calendar` (agenda) |
| | Metas e projetos | `goals`, `projects`, `budgets`, `subscriptions` |
| **Patrimônio** | Central patrimonial | `networth` + `fgts` + `debts` |
| **Análises** | Central de análises | `dashboards` + `export` |
| | Ferramentas financeiras | `calculators` + `calculator` (anotações) |
| **Inteligência e automação** | Central de IA | `assistant` + `whatsapp` + `receipt-capture` (foto/áudio) |
| | Central de integrações | `open-finance` + `import` |
| **Configurações** | Personalização | `settings` (temas, organização do menu) |
| | Cadastros financeiros | `categories` + `rules` + `establishments` |
| | Gestão de acessos | `users` + `account-members` + fluxos `shared/*` |
| | Sugestões e feedback | `suggestions` (+ `suggestions-admin`) |
| **Administração** | Administração do negócio | `business` (adminOnly) |

> As consolidações em "centrais com abas" reaproveitam o padrão **já existente** do `EntriesScreen` (que junta Movimentações + Outras + Compartilhadas em abas).

## 3. Componentes reutilizados (não recriar)
- `MenuDest`/`MenuGroup`/`menuGroups` — reorganizar aqui dispara padrão + editor + persistência automaticamente.
- `MenuLayout` + migrações tolerantes — para renomear/reagrupar sem quebrar menus salvos.
- `saveMenuLayout`/`AppSettings` — padrão pronto para novos campos (favoritos, modo, ocultos).
- `HomeLayout`/`HomeCardPref` (personalização da Início: ordem/ocultar/tamanho) — **molde de UX** para favoritos e personalização de menu.
- `FinColors` + `appearance.dart` — para temas novos sem duplicar estilos.
- `EntriesScreen` — molde da "central com abas".

## 4. Plano em fases (incremental, não destrutivo)

Cada fase é um PR próprio, preserva ids por alias/migração, e é reversível isoladamente.

| Fase | Entrega | Risco | Depende de |
|---|---|---|---|
| **F1** | Reorganizar `menuGroups` para as 8 categorias/16 itens (só reordenação + rótulos + migração de ids). Nada de telas novas. | Baixo | — |
| **F2** | Padrão visual comum das "centrais" (cabeçalho+abas+filtros) e consolidar Central de cartões (abas sobre telas existentes). | Médio | F1 |
| **F3** | Evoluir editor de menu: ocultar item individual, ícone/cor por seção. | Baixo | F1 |
| **F4** 🆕 | Favoritos + ações rápidas global. | Médio | F1 |
| **F5** 🆕 | Pesquisa global de telas/abas/ações (respeitando permissões). | Médio | F1 |
| **F6** 🆕 | Modos essencial/completo/personalizado. | Médio | F1,F3 |
| **F7** 🆕 | Mobile: bottom nav bar (Início/Finanças/+/Planejamento/Mais) + abas adaptadas. | Médio-alto | F1,F2 |
| **F8** 🆕 | Temas nomeados extras (Dark Finance, Light Executive, Midnight Blue, Premium Graphite) sobre os tokens atuais. | Baixo | — |
| **F9** | Testes de regressão + validação em desktop/tablet/mobile/PWA. | Crítico | todas |

## 5. Funcionalidades NOVAS (a aprovar como melhorias complementares)
Favoritos · Pesquisa global · Botão global de ações rápidas · Modos de navegação · Bottom nav mobile · Central de cartões com abas · Ocultar item individual + ícone/cor por seção · Temas nomeados · (eventual) papéis/permissões granulares.

## 6. Segurança
- Ocultar no menu **não é segurança**: `adminOnly` continua filtrando na UI, e a autorização real permanece no backend Node. Validar permissão **na UI e no servidor**. Personalização de menu nunca pode expor item admin.

## 7. Riscos e plano de reversão
- **Ids/menus salvos:** toda renomeação via alias + migração versionada do `menuLayout` (padrão já existente). Usuário pode "Voltar ao padrão" no editor.
- **Cada fase = 1 PR** revertível; features novas atrás de flag quando fizer sentido.
- **Dados:** nada de migração destrutiva no banco; preferências novas são aditivas em `AppSettings`.
- **Rollback:** reverter o PR da fase restaura o comportamento anterior sem perda de dados.
