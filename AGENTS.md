# Instruções para assistentes de código

App **Finanças**: gestão financeira pessoal em Flutter/Dart, com API
Node/Express e PostgreSQL. Responda em português do Brasil, de forma curta.

- Branch principal: `main` (parta sempre dela atualizada).
- Site: https://ivoalexandre86-bit.github.io/financas-app/ (branch `gh-pages`).
- API no Render: https://financas-api-wfx8.onrender.com (`backend/api`,
  configurada em `render.yaml`).
- O repositório é público: nunca grave senhas, chaves, tokens ou dados
  pessoais e financeiros reais em código, testes, commits ou documentos.

## Como trabalhar

1. Leia `README.md` e os últimos commits (`git log -10`).
2. Diga em poucas linhas o que vai mudar e em quais arquivos. Pergunte só se
   a dúvida mudar o resultado.
3. Faça só o que foi pedido. Trabalhe numa branch, com commits em português,
   e abra um pull request para a `main`.
4. Não faça merge, não publique (`gh-pages`, Render) e não apague dados sem
   autorização explícita do dono.
5. Crie ou ajuste testes e atualize `web/manual.html` quando algo visível
   mudar.
6. No fim, diga o que mudou, o resultado dos testes e o que não foi
   verificado.

## Onde fica cada coisa

| Caminho | O que é |
|---|---|
| `lib/domain/engine/financial_engine.dart` | Cálculos do orçamento: fonte única dos números. Não recalcule totais nas telas |
| `lib/domain/engine/shared_engine.dart` | Regras das despesas compartilhadas |
| `lib/domain/models/` | Modelos (`entities`, `shared`, `other_entry`) |
| `lib/state/` | Estado e gravação (`FinanceController`, `SharedController`, Provider) |
| `lib/data/db_factory.dart` | Seletor do armazenamento por plataforma. Não importe código de plataforma diretamente |
| `lib/ui/screens/transactions/` | Movimentações |
| `lib/ui/screens/simulations/other_*.dart` | Outras despesas e baixa do valor a receber |
| `lib/ui/screens/cards/` | Cartões e faturas |
| `lib/ui/screens/shared/` | Grupos e despesas compartilhadas |
| `lib/ui/widgets/sort_grid.dart`, `tx_grid.dart` | Grade padrão: use em toda lista nova |
| `backend/api/` | API, WhatsApp, Open Finance, e-mail e assinaturas |
| `web/manual.html` | Manual do usuário. É também o que o Ivo sabe: depois de mudar, rode `npm run manual` em `backend/api` |
| `backend/api/ivo.js` | Ivo, o assistente: regras, fontes e conferência das respostas |

## Regras de negócio que não podem quebrar

- Valores em centavos inteiros (`Money`), nunca `double` gravado.
- Compras em cartão vinculado a um grupo contam no orçamento só pela parte do
  titular. Em Movimentações, "Valor" mostra o total e "Valor titular" a parte
  dele, que é a que entra na soma.
- No modo "Só a minha parte" e nos cartões do grupo, o reembolso recebido de
  uma compartilhada altera o saldo da conta, mas não conta como receita.
- Ao pagar uma fatura com compras divididas, o app pergunta quem já pagou e dá
  baixa no valor a receber.
- Baixa parcial em "Dar baixa no a receber" abate primeiro o vencimento mais
  antigo.
- Editar uma versão antiga de uma recorrência altera a versão atual; não pode
  criar outra em paralelo.

## Verificação

```bash
flutter pub get
flutter analyze
flutter test
cd backend/api && npm ci && npm test   # só se mexer na API
```

Formate só os arquivos alterados (`dart format <arquivo>`). Duas falhas já
conhecidas em `flutter test`; nenhuma outra pode aparecer:

- `discoverability_test.dart`: "dependentes aparecem e são adicionados nos
  detalhes"
- `invoices_list_grid_test.dart`: "lembra o mês escolhido ao reabrir; padrão é
  o mês atual"

## Publicação da web (só quando o dono pedir)

A partir de uma cópia limpa da `main`, com `<commit>` = hash curto:

```bash
flutter build web --release --no-web-resources-cdn --base-href /financas-app/ \
  --dart-define=API_URL=https://financas-api-wfx8.onrender.com \
  --dart-define=BUILD_ID=<commit>
```

Grave `<commit>` em `build/web/build-id.txt`, substitua o conteúdo da branch
`gh-pages` pelo de `build/web` e confirme em
https://ivoalexandre86-bit.github.io/financas-app/build-id.txt
