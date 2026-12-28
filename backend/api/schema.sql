-- Finanças · API na nuvem. Aplicado automaticamente ao iniciar o servidor
-- (todos os comandos são idempotentes).

create extension if not exists pgcrypto;

create table if not exists users (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  email         text not null unique,
  password_hash text not null,
  is_admin      boolean not null default false,
  created_at    timestamptz not null default now()
);

-- Assinatura: teste grátis contado do cadastro, validade do plano pago
-- (RevenueCat) e cortesia para contas criadas pelo administrador. Quem já
-- existia antes do cadastro aberto foi criado pelo administrador.
alter table users add column if not exists trial_ends_at timestamptz not null
  default (now() + interval '30 days');
alter table users add column if not exists paid_until timestamptz;
alter table users add column if not exists plan text;
alter table users add column if not exists free_access boolean;
update users set free_access = true where free_access is null;
alter table users alter column free_access set default false;
alter table users alter column free_access set not null;

-- Dados do app: um documento JSON por registro (coleção + id), isolado por
-- usuário. Exclusões ficam marcadas (deleted) para propagar aos aparelhos.
create table if not exists app_docs (
  user_id    uuid not null references users (id) on delete cascade,
  coll       text not null,
  id         text not null,
  data       jsonb,
  deleted    boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, coll, id)
);
-- Quem criou o registro (na conta compartilhada, pode não ser o dono).
alter table app_docs add column if not exists created_by uuid;
-- Origem de uma categoria copiada: 'global' (o administrador criou para
-- todos) ou o id da pessoa com quem divide a conta do casal. Nulo = própria.
alter table app_docs add column if not exists source text;

-- Open Finance (Pluggy): conexões (items) que cada usuário registrou. O
-- servidor só devolve dados de items do próprio usuário.
create table if not exists of_items (
  item_id    text primary key,
  user_id    uuid not null references users (id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists of_items_user_idx on of_items (user_id);

-- Estado da conexão na Pluggy (atualizado pelo webhook, pela varredura
-- periódica e pelo "Sincronizar agora") e quando o servidor buscou as
-- transações pela última vez.
alter table of_items add column if not exists institution text;
alter table of_items add column if not exists status text;
alter table of_items add column if not exists execution_status text;
alter table of_items add column if not exists error_code text;
alter table of_items add column if not exists error_message text;
alter table of_items add column if not exists provider_updated_at timestamptz;
alter table of_items add column if not exists consent_expires_at timestamptz;
alter table of_items add column if not exists next_auto_sync_at timestamptz;
alter table of_items add column if not exists fetched_at timestamptz;
alter table of_items add column if not exists fetch_error text;

-- Transações recebidas da Pluggy, uma linha por ID do provedor (repetir a
-- importação ou o webhook só atualiza a mesma linha). As removidas no banco
-- ficam marcadas (deleted) para o app desfazer o lançamento previsto.
create table if not exists of_transactions (
  tx_id      text primary key,
  item_id    text not null references of_items (item_id) on delete cascade,
  account_id text not null,
  date       date not null,
  data       jsonb not null,
  pending    boolean not null default false,
  deleted    boolean not null default false,
  updated_at timestamptz not null default now()
);
create index if not exists of_transactions_account_idx
  on of_transactions (account_id, updated_at);

-- Eventos de webhook já recebidos (a Pluggy reenvia em caso de falha).
create table if not exists of_webhook_events (
  event_id    text primary key,
  received_at timestamptz not null default now()
);

-- Quem pediu aviso do lançamento do Open Finance (viu a demonstração).
create table if not exists openfinance_interest (
  user_id    uuid primary key references users (id) on delete cascade,
  created_at timestamptz not null default now()
);

-- WhatsApp ------------------------------------------------------------------

-- Número do WhatsApp (wa_id, só dígitos) ligado a uma conta do app.
create table if not exists whatsapp_links (
  wa_id      text primary key,
  user_id    uuid not null unique references users (id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Última mensagem recebida do número: dentro de 24 h o bot pode mandar
-- botões; fora disso, só modelos aprovados.
alter table whatsapp_links add column if not exists last_inbound_at timestamptz;

-- Pagamentos de boleto iniciados pelo Open Finance (Pluggy).
create table if not exists boleto_payments (
  request_id  text primary key,
  user_id     uuid not null references users (id) on delete cascade,
  tx_id       text not null,
  wa_id       text,
  status      text not null default 'CREATED',
  payment_url text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- Código de vínculo gerado no app e enviado pelo WhatsApp ("VINCULAR 123456").
create table if not exists whatsapp_link_codes (
  user_id    uuid primary key references users (id) on delete cascade,
  code       text not null unique,
  expires_at timestamptz not null
);

-- Lançamentos lidos pela IA aguardando Confirmar / Corrigir / Cancelar.
create table if not exists whatsapp_drafts (
  id         text primary key,
  user_id    uuid not null references users (id) on delete cascade,
  wa_id      text not null,
  draft      jsonb not null,
  state      text not null default 'pending',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists whatsapp_drafts_user_state
  on whatsapp_drafts (user_id, state, updated_at desc);

-- Leituras da IA pelo WhatsApp por usuário e mês (limite mensal).
create table if not exists whatsapp_usage (
  user_id uuid not null references users (id) on delete cascade,
  month   text not null,
  reads   int not null default 0,
  primary key (user_id, month)
);

-- Mensagens já processadas (a Meta pode reenviar o mesmo webhook).
create table if not exists whatsapp_seen (
  message_id text primary key,
  seen_at    timestamptz not null default now()
);

-- Lembretes e avisos de orçamento já enviados (cada chave uma única vez).
create table if not exists whatsapp_reminders_sent (
  user_id uuid not null references users (id) on delete cascade,
  key     text not null,
  sent_at timestamptz not null default now(),
  primary key (user_id, key)
);

-- Número do bot conectado pelo Cadastro incorporado da Meta (linha única).
-- Vale mais que WHATSAPP_TOKEN / WHATSAPP_PHONE_NUMBER_ID do ambiente.
create table if not exists whatsapp_config (
  id              int primary key default 1 check (id = 1),
  access_token    text not null,
  phone_number_id text not null,
  waba_id         text not null,
  bot_number      text,
  updated_at      timestamptz not null default now()
);

-- Despesas compartilhadas ---------------------------------------------------
-- Grupos (casa, casal, família…) com participantes que são usuários do app.
-- A despesa original fica só no orçamento de quem a lançou; aqui ficam a
-- divisão (percentual e valor de cada participante, gravados no momento do
-- lançamento), os pagamentos de cada parte e os acertos entre participantes.
-- Percentuais em pontos-base: 10000 = 100%.

create table if not exists share_groups (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null references users (id) on delete cascade,
  name       text not null,
  kind       text not null default 'household',
  archived   boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- role: owner | manager | member. status: invited | active | rejected |
-- revoked | left. category_map: categoria do orçamento do usuário → categoria
-- do grupo (lembra a última escolha ao compartilhar).
create table if not exists share_members (
  group_id     uuid not null references share_groups (id) on delete cascade,
  user_id      uuid not null references users (id) on delete cascade,
  role         text not null default 'member',
  status       text not null default 'invited',
  invited_by   uuid references users (id) on delete set null,
  category_map jsonb not null default '{}'::jsonb,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  primary key (group_id, user_id)
);
create index if not exists share_members_user_idx on share_members (user_id, status);

-- Categorias do grupo e percentual padrão de cada participante.
create table if not exists share_categories (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references share_groups (id) on delete cascade,
  name        text not null,
  sort        int not null default 0,
  percentages jsonb not null default '{}'::jsonb,
  archived    boolean not null default false,
  updated_at  timestamptz not null default now()
);
create index if not exists share_categories_group_idx on share_categories (group_id);

-- Recorrências compartilhadas (regra recorrente do orçamento do dono).
create table if not exists share_recurrences (
  id             uuid primary key default gen_random_uuid(),
  group_id       uuid not null references share_groups (id) on delete cascade,
  owner_id       uuid not null references users (id) on delete cascade,
  source_rule_id text not null,
  category_id    uuid references share_categories (id) on delete set null,
  description    text not null,
  override       jsonb,
  paused         boolean not null default false,
  canceled_at    timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create unique index if not exists share_recurrences_rule_idx
  on share_recurrences (group_id, owner_id, source_rule_id) where canceled_at is null;

-- Despesa compartilhada: espelho da transação original (valor total uma
-- única vez). source_key identifica a origem no orçamento do dono
-- (id da transação ou "r:<regra>:<data>" para ocorrências de recorrência).
create table if not exists share_expenses (
  id              uuid primary key default gen_random_uuid(),
  group_id        uuid not null references share_groups (id) on delete cascade,
  owner_id        uuid not null references users (id) on delete cascade,
  category_id     uuid references share_categories (id) on delete set null,
  category_name   text not null,
  description     text not null,
  total           bigint not null check (total > 0),
  date            date not null,
  due_date        date,
  source          text not null default 'manual',
  source_key      text,
  recurrence_id   uuid references share_recurrences (id) on delete set null,
  occurrence_date date,
  overridden      boolean not null default false,
  notes           text not null default '',
  deleted_at      timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create unique index if not exists share_expenses_source_idx
  on share_expenses (group_id, owner_id, source_key) where deleted_at is null;
create index if not exists share_expenses_group_idx on share_expenses (group_id, date);

-- Parte de cada participante, gravada no lançamento (histórico preservado).
create table if not exists share_allocations (
  expense_id uuid not null references share_expenses (id) on delete cascade,
  user_id    uuid not null references users (id) on delete cascade,
  bp         int not null check (bp between 0 and 10000),
  amount     bigint not null check (amount >= 0),
  primary key (expense_id, user_id)
);

-- Acerto entre participantes (transferência); quita partes em aberto.
create table if not exists share_settlements (
  id          uuid primary key default gen_random_uuid(),
  group_id    uuid not null references share_groups (id) on delete cascade,
  from_user   uuid not null references users (id) on delete cascade,
  to_user     uuid not null references users (id) on delete cascade,
  amount      bigint not null check (amount > 0),
  date        date not null,
  note        text not null default '',
  recorded_by uuid references users (id) on delete set null,
  deleted_at  timestamptz,
  created_at  timestamptz not null default now()
);

-- Pagamento de uma parte (avulso ou gerado por um acerto).
create table if not exists share_payments (
  id            uuid primary key default gen_random_uuid(),
  expense_id    uuid not null references share_expenses (id) on delete cascade,
  user_id       uuid not null references users (id) on delete cascade,
  amount        bigint not null check (amount > 0),
  date          date not null,
  note          text not null default '',
  settlement_id uuid references share_settlements (id) on delete cascade,
  recorded_by   uuid references users (id) on delete set null,
  deleted_at    timestamptz,
  created_at    timestamptz not null default now()
);
create index if not exists share_payments_expense_idx on share_payments (expense_id);

-- Participante sem login: só o nome (guest_name) e um id próprio, sem linha
-- em users. Entra na divisão como os demais e pode ser vinculado depois a um
-- usuário do app (o id passa a ser o dele). Por isso as partes, pagamentos e
-- acertos não apontam mais para users; a limpeza ao excluir um usuário fica
-- com o gatilho abaixo.
alter table share_members add column if not exists guest_name text;
alter table share_members drop constraint if exists share_members_user_id_fkey;
alter table share_allocations drop constraint if exists share_allocations_user_id_fkey;
alter table share_payments drop constraint if exists share_payments_user_id_fkey;
alter table share_settlements drop constraint if exists share_settlements_from_user_fkey;
alter table share_settlements drop constraint if exists share_settlements_to_user_fkey;
create or replace function share_forget_user() returns trigger language plpgsql as $fn$
begin
  delete from share_members where user_id = old.id;
  delete from share_allocations where user_id = old.id;
  delete from share_payments where user_id = old.id;
  delete from share_settlements where from_user = old.id or to_user = old.id;
  return old;
end
$fn$;
drop trigger if exists share_forget_user on users;
create trigger share_forget_user after delete on users
  for each row execute function share_forget_user();

-- Histórico (auditoria) de ações no grupo.
create table if not exists share_audit (
  id         bigserial primary key,
  group_id   uuid not null references share_groups (id) on delete cascade,
  actor_id   uuid references users (id) on delete set null,
  action     text not null,
  details    jsonb not null default '{}'::jsonb,
  at         timestamptz not null default now()
);
create index if not exists share_audit_group_idx on share_audit (group_id, at desc);

-- Usos da IA no app (leitura de comprovante e assistente) por mês.
create table if not exists ai_usage (
  user_id uuid not null references users (id) on delete cascade,
  month   text not null,
  calls   int not null default 0,
  primary key (user_id, month)
);

-- Fotos de comprovantes (nota fiscal, cupom) guardadas com o lançamento.
-- Ficam fora de app_docs para não pesar a sincronização do app.
create table if not exists receipt_files (
  user_id    uuid not null references users (id) on delete cascade,
  id         text not null,
  mime_type  text not null,
  data       bytea not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  primary key (user_id, id)
);

-- Crescimento ----------------------------------------------------------------
-- Canal de aquisição (utm_source do link, "indicacao" ou "organico"),
-- aparelho do cadastro (antifraude das indicações), código de convite,
-- quem indicou e dias de Premium ganhos por indicação.
alter table users add column if not exists channel text;
alter table users add column if not exists device_id text;
alter table users add column if not exists signup_ip text;
alter table users add column if not exists referral_code text unique;
alter table users add column if not exists referred_by uuid references users (id) on delete set null;
alter table users add column if not exists bonus_until timestamptz;

-- Eventos do funil (instalação, cadastro, 1º orçamento, 1ª simulação, teste,
-- cobranças, renovações, cancelamentos). Ficam mesmo se a conta for
-- excluída (sem o vínculo com ela), para os números do negócio.
create table if not exists funnel_events (
  id         bigserial primary key,
  name       text not null,
  user_id    uuid references users (id) on delete set null,
  device_id  text,
  channel    text,
  props      jsonb not null default '{}'::jsonb,
  dedupe     text unique,
  created_at timestamptz not null default now()
);
create index if not exists funnel_events_name_time on funnel_events (name, created_at);
create index if not exists funnel_events_user on funnel_events (user_id, name);

-- Indicações: pending (aguarda a 1ª cobrança do indicado), rewarded ou
-- rejected (motivo em reason).
create table if not exists referrals (
  referred_id uuid primary key references users (id) on delete cascade,
  referrer_id uuid not null references users (id) on delete cascade,
  status      text not null default 'pending',
  reason      text,
  created_at  timestamptz not null default now(),
  rewarded_at timestamptz
);
create index if not exists referrals_referrer on referrals (referrer_id, status);

-- Investimento em divulgação por mês (AAAA-MM) e canal, para o CAC.
create table if not exists marketing_spend (
  month        text not null,
  channel      text not null,
  amount_cents bigint not null,
  primary key (month, channel)
);

-- Conta com vários usuários --------------------------------------------------
-- O dono convida outras pessoas (pelo e-mail) para usar o mesmo orçamento.
-- Quem aceita passa a ler e gravar os dados (app_docs) do dono, cada um com
-- o próprio login. Os dados próprios de quem entrou ficam guardados e voltam
-- se a pessoa sair. status: invited (aguarda aceite) | active.
create table if not exists account_members (
  id          uuid primary key default gen_random_uuid(),
  account_id  uuid not null references users (id) on delete cascade,
  email       text not null,
  user_id     uuid references users (id) on delete cascade,
  status      text not null default 'invited' check (status in ('invited', 'active')),
  invited_by  uuid references users (id) on delete set null,
  created_at  timestamptz not null default now(),
  accepted_at timestamptz,
  unique (account_id, email)
);
-- Cada pessoa usa no máximo uma conta de outra pessoa.
create unique index if not exists account_members_active_user
  on account_members (user_id) where status = 'active';
create index if not exists account_members_email on account_members (email);

-- Pessoas com quem o dono já dividiu a conta (continua depois de remover),
-- para convidar de novo escolhendo da lista.
create table if not exists account_known_people (
  account_id uuid not null references users (id) on delete cascade,
  user_id    uuid not null references users (id) on delete cascade,
  seen_at    timestamptz not null default now(),
  primary key (account_id, user_id)
);

-- Dono dos dados que o usuário enxerga: a conta em que entrou ou a própria.
create or replace function data_owner(u uuid) returns uuid
language sql stable as $$
  select coalesce(
    (select account_id from account_members
      where user_id = u and status = 'active' limit 1),
    u)
$$;

-- Convites pelo WhatsApp --------------------------------------------------
-- O administrador informa nome e número; o bot manda a mensagem (modelo
-- aprovado na Meta) com o link de cadastro. Ao criar a conta pelo link, o
-- número já fica ligado ao bot e, se pedido, a pessoa entra na conta de
-- quem convidou. Convite cancelado é apagado.
create table if not exists user_invites (
  id            uuid primary key default gen_random_uuid(),
  token         text not null unique,
  phone         text not null,
  name          text not null,
  invited_by    uuid not null references users (id) on delete cascade,
  join_account  boolean not null default false,
  status        text not null default 'pending' check (status in ('pending', 'accepted')),
  -- not_sent (modelo ainda não aprovado / bot desligado) | sent | delivered
  -- | read | failed
  send_status   text not null default 'not_sent',
  send_error    text,
  wa_id         text,
  wa_message_id text,
  user_id       uuid references users (id) on delete set null,
  created_at    timestamptz not null default now(),
  sent_at       timestamptz,
  expires_at    timestamptz not null,
  accepted_at   timestamptz
);
create index if not exists user_invites_phone on user_invites (phone);
create index if not exists user_invites_message on user_invites (wa_message_id);

-- Acesso limitado na conta compartilhada ------------------------------------
-- scope nulo = acesso a todo o orçamento do dono. Com scope
-- {"cards": [ids], "accounts": [ids]}, a pessoa só enxerga esses cartões e
-- contas, os lançamentos deles (transações, recorrências, parcelamentos,
-- pagamentos de fatura) e as categorias; e só grava lançamentos neles.
-- Vale para o app (/docs), o bot do WhatsApp e o assistente.
alter table account_members add column if not exists scope jsonb;
alter table user_invites add column if not exists scope jsonb;

create or replace function member_scope(u uuid) returns jsonb
language sql stable as $$
  select scope from account_members
   where user_id = u and status = 'active' and scope is not null
   limit 1
$$;

-- Lançamento (transação, recorrência, parcelamento) liberado pelo escopo s?
-- Além de cartões e contas, o escopo pode liberar categorias, dependentes
-- ("Quem usou") e despesas compartilhadas: todas, por grupo ou compras
-- específicas (share_expenses.id). Uma despesa compartilhada aparece no
-- orçamento do dono como a compra de origem (source_key = id da transação),
-- a recorrência de origem (share_recurrences.source_rule_id) ou os
-- lançamentos derivados sh_pr_/sh_rr_/sh_pp_/sh_rp_.
create or replace function scope_entry(u uuid, s jsonb, c text, i text, d jsonb) returns boolean
language sql stable as $$
  select
    coalesce(s->'cards' ? (d->>'cardId'), false)
    or coalesce(s->'accounts' ? (d->>'accountId'), false)
    or coalesce(s->'accounts' ? (d->>'destinationAccountId'), false)
    or coalesce(s->'categories' ? (d->>'categoryId'), false)
    or coalesce(s->'holders' ? (d->>'holderId'), false)
    or (s ? 'shared' and c = 'transactions' and exists (
      select 1 from share_expenses e
       where e.deleted_at is null
         and (coalesce((s->'shared'->>'all')::boolean, false)
              or coalesce(s->'shared'->'groups' ? e.group_id::text, false)
              or coalesce(s->'shared'->'expenses' ? e.id::text, false))
         and ((e.owner_id = data_owner(u) and e.source_key = i)
              or i = 'sh_pr_' || e.id::text
              or (i like 'sh\_rr\_%' and i like 'sh\_rr\_' || e.id::text || '\_%')
              or ((i like 'sh\_pp\_%' or i like 'sh\_rp\_%') and exists (
                    select 1 from share_payments p
                     where p.expense_id = e.id and substr(i, 7) = p.id::text)))))
    or (s ? 'shared' and c = 'recurringTransactions' and exists (
      select 1 from share_recurrences r
       where r.canceled_at is null and r.owner_id = data_owner(u) and r.source_rule_id = i
         and (coalesce((s->'shared'->>'all')::boolean, false)
              or coalesce(s->'shared'->'groups' ? r.group_id::text, false))))
$$;

-- Só cartões e contas foram liberados (o caso antigo, mais barato)?
create or replace function scope_only_cards(s jsonb) returns boolean
language sql immutable as $$
  select not (s ? 'categories' or s ? 'holders' or s ? 'shared')
$$;

-- O usuário u enxerga este documento do orçamento em que está?
-- Cartões e contas aparecem se foram liberados ou se algum lançamento
-- liberado (por categoria, dependente ou compartilhada) é deles, para o app
-- saber o fechamento e o vencimento da fatura; os outros lançamentos do
-- cartão continuam ocultos.
create or replace function doc_visible(u uuid, c text, i text, d jsonb) returns boolean
language sql stable as $$
  select case
    when s is null then true
    when c = 'accounts' then coalesce(s->'accounts' ? i, false) or (
      not scope_only_cards(s) and exists (
        select 1 from app_docs x
         where x.user_id = data_owner(u) and not x.deleted
           and x.coll in ('transactions', 'recurringTransactions', 'installmentGroups')
           and (x.data->>'accountId' = i or x.data->>'destinationAccountId' = i)
           and scope_entry(u, s, x.coll, x.id, x.data)))
    when c = 'cards' then coalesce(s->'cards' ? i, false) or (
      not scope_only_cards(s) and exists (
        select 1 from app_docs x
         where x.user_id = data_owner(u) and not x.deleted
           and x.coll in ('transactions', 'recurringTransactions', 'installmentGroups')
           and x.data->>'cardId' = i
           and scope_entry(u, s, x.coll, x.id, x.data)))
    when c = 'categories' then true
    when c in ('transactions', 'recurringTransactions', 'installmentGroups') then
      scope_entry(u, s, c, i, d)
    when c = 'invoicePayments' then coalesce(s->'cards' ? (d->>'cardId'), false)
    else false
  end
  from (select member_scope(u) as s) x
$$;

-- Pode gravar (criar/alterar) este documento? Com acesso limitado, só
-- lançamentos que continuem dentro dos cartões e contas liberados.
-- Exclusão (d nulo): só nas coleções de lançamentos; o documento atual
-- também precisa estar visível (conferido no "on conflict").
create or replace function doc_writable(u uuid, c text, i text, d jsonb) returns boolean
language sql stable as $$
  select case
    when member_scope(u) is null then true
    -- Categorias: cria novas e altera só as que a própria pessoa criou.
    when c = 'categories' then d is not null and not exists (
      select 1 from app_docs x
       where x.user_id = data_owner(u) and x.coll = c and x.id = i
         and x.created_by is distinct from u)
    when c not in ('transactions', 'recurringTransactions', 'installmentGroups', 'invoicePayments') then false
    when d is null then true
    else doc_visible(u, c, i, d)
  end
$$;

-- Lembretes de fatura por e-mail ---------------------------------------------
-- E-mail confirmado: guarda o endereço que foi confirmado (se o e-mail da
-- conta mudar, precisa confirmar de novo).
alter table users add column if not exists email_verified text;
alter table users add column if not exists email_verified_at timestamptz;

-- Preferências de cada pessoa (dono ou quem entrou na conta): quantos dias
-- antes do vencimento avisar, aviso de atraso, fuso e hora local do envio.
create table if not exists email_reminder_prefs (
  user_id     uuid primary key references users (id) on delete cascade,
  enabled     boolean not null default false,
  days_before int not null default 3 check (days_before between 0 and 15),
  overdue     boolean not null default true,
  time_zone   text not null default 'America/Sao_Paulo',
  send_hour   int not null default 8 check (send_hour between 0 and 23),
  updated_at  timestamptz not null default now()
);

-- Avisos já enviados (ou em envio): uma linha por pessoa e chave, reservada
-- antes do envio para não repetir entre rodadas e instâncias.
create table if not exists email_reminders_sent (
  user_id     uuid not null references users (id) on delete cascade,
  key         text not null,
  status      text not null default 'sending' check (status in ('sending', 'sent')),
  attempts    int not null default 1,
  claimed_at  timestamptz not null default now(),
  sent_at     timestamptz,
  email       text,
  amount      bigint,
  provider_id text,
  primary key (user_id, key)
);

-- Telefone de contato ---------------------------------------------------------
-- Só dígitos com DDI. Obrigatório nos cadastros novos (conferido na API);
-- contas antigas podem ficar sem (null = nunca informado, '' = apagado).
-- phone_verified guarda o número confirmado (como email_verified): hoje,
-- o WhatsApp que a pessoa já usa com o bot.
alter table users add column if not exists phone text;
alter table users add column if not exists phone_verified text;
alter table users add column if not exists phone_verified_at timestamptz;

-- Sugestões de melhoria ------------------------------------------------------
-- Mensagens do usuário ao administrador: tipo opcional, situação e resposta.
create table if not exists suggestions (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references users (id) on delete cascade,
  kind        text check (kind in ('melhoria', 'problema', 'duvida')),
  message     text not null,
  status      text not null default 'nova'
              check (status in ('nova', 'em_analise', 'feita', 'recusada')),
  reply       text,
  replied_at  timestamptz,
  replied_by  uuid references users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists suggestions_user_idx on suggestions (user_id, created_at desc);
create index if not exists suggestions_status_idx on suggestions (status, created_at desc);
-- Dúvidas que o assistente Ivo não soube responder (origin = 'ivo'):
-- question_key agrupa perguntas iguais, teach marca a resposta que o Ivo
-- aprendeu (com teach_question, sem dados pessoais) e seen_at, quando a
-- pessoa viu a resposta.
alter table suggestions add column if not exists origin text;
alter table suggestions add column if not exists question_key text;
alter table suggestions add column if not exists teach boolean not null default false;
alter table suggestions add column if not exists teach_question text;
alter table suggestions add column if not exists seen_at timestamptz;
create index if not exists suggestions_question_idx on suggestions (question_key)
  where question_key is not null;

-- Cartões do grupo -------------------------------------------------------------
-- Cartão que um participante usa nas compras do grupo (ex.: "Cartão casa").
-- O cartão continua no orçamento de quem o vinculou (card_key é o id dele
-- lá); aqui fica o que todos do grupo veem: nome, cor, de quem é e desde
-- quando as compras entram. removed_at: saiu do grupo (as compras já
-- compartilhadas continuam, com o cartão de origem).
create table if not exists share_cards (
  id         uuid primary key default gen_random_uuid(),
  group_id   uuid not null references share_groups (id) on delete cascade,
  owner_id   uuid not null references users (id) on delete cascade,
  card_key   text not null,
  name       text not null,
  color      bigint,
  since      date,
  removed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists share_cards_key_idx
  on share_cards (group_id, owner_id, card_key) where removed_at is null;
create index if not exists share_cards_group_idx on share_cards (group_id);
-- Compra feita num cartão do grupo: o cartão de origem.
alter table share_expenses add column if not exists card_id uuid
  references share_cards (id) on delete set null;

-- Conta do casal ----------------------------------------------------------------
-- Conta bancária compartilhada por duas pessoas: cada uma mantém o próprio
-- orçamento e a conta aparece nos dois com o mesmo saldo (saldo inicial +
-- lançamentos). Independente dos grupos de despesas (share_groups).
-- Valores em centavos.
create table if not exists share_accounts (
  id              uuid primary key default gen_random_uuid(),
  owner_id        uuid not null references users (id) on delete cascade,
  name            text not null,
  initial_balance bigint not null default 0,
  color           bigint,
  archived        boolean not null default false,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

-- role: owner | member. status: invited | active | rejected | left | revoked.
create table if not exists share_account_members (
  account_id uuid not null references share_accounts (id) on delete cascade,
  user_id    uuid not null references users (id) on delete cascade,
  role       text not null default 'member',
  status     text not null default 'invited',
  invited_by uuid references users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (account_id, user_id)
);
create index if not exists share_account_members_user_idx
  on share_account_members (user_id, status);

-- type: income | expense. status: completed | pending. source_key: id do
-- lançamento no app de quem lançou (torna o envio idempotente).
create table if not exists share_account_entries (
  id          uuid primary key default gen_random_uuid(),
  account_id  uuid not null references share_accounts (id) on delete cascade,
  author_id   uuid references users (id) on delete set null,
  type        text not null,
  amount      bigint not null check (amount > 0),
  date        date not null,
  due_date    date,
  status      text not null default 'completed',
  description text not null,
  category    text,
  source_key  text,
  deleted_at  timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists share_account_entries_date_idx
  on share_account_entries (account_id, date);
create unique index if not exists share_account_entries_key_idx
  on share_account_entries (account_id, source_key)
  where source_key is not null and deleted_at is null;

-- Suporte do administrador: cada consulta aos dados de um usuário fica
-- registrada (quem consultou, de quem e o quê).
create table if not exists admin_access_log (
  id             uuid primary key default gen_random_uuid(),
  admin_id       uuid not null references users (id) on delete cascade,
  target_user_id uuid not null references users (id) on delete cascade,
  action         text not null,
  at             timestamptz not null default now()
);
create index if not exists admin_access_log_at_idx on admin_access_log (at desc);

-- Grupo juntado a outro: fica arquivado e aponta para o destino; merge_map
-- traz as categorias equivalentes (origem → destino) para o app ajustar as
-- referências guardadas no orçamento de cada participante.
alter table share_groups add column if not exists merged_into uuid references share_groups (id) on delete set null;
alter table share_groups add column if not exists merge_map jsonb;

-- Última versão (BUILD_ID) do app vista em cada cliente, por plataforma, para
-- detectar quem está numa versão desatualizada (ver version_watch.js). O app
-- manda o build no cabeçalho X-App-Build de cada requisição autenticada.
create table if not exists app_clients (
  user_id  uuid not null references users (id) on delete cascade,
  platform text not null default 'web',
  build_id text not null,
  seen_at  timestamptz not null default now(),
  primary key (user_id, platform)
);
create index if not exists app_clients_seen_idx on app_clients (seen_at desc);

-- Recuperação de senha ---------------------------------------------------------
-- Versão das sessões: aumenta quando a senha é recuperada, e os acessos
-- emitidos antes deixam de valer.
alter table users add column if not exists session_version int not null default 0;

-- Último código pedido por conta (só o HMAC) e o controle de abuso.
create table if not exists password_resets (
  user_id    uuid primary key references users (id) on delete cascade,
  code_hash  text,
  expires_at timestamptz not null,
  attempts   int not null default 0,
  sent_at    timestamptz not null default now(),
  day_start  timestamptz not null default now(),
  day_count  int not null default 1
);

-- Uso das telas ----------------------------------------------------------------
-- Quantas vezes cada pessoa abriu cada tela no dia (painel do negócio, ver
-- usage.js). Só a contagem: nenhum valor, descrição ou conteúdo. Vale por 13
-- meses e some junto com a conta.
create table if not exists screen_usage (
  user_id uuid not null references users (id) on delete cascade,
  day     date not null,
  screen  text not null,
  opens   int not null default 0,
  primary key (user_id, day, screen)
);
create index if not exists screen_usage_day_idx on screen_usage (day);
delete from screen_usage where day < current_date - interval '13 months';

-- Categorias por usuário ---------------------------------------------------------
-- Cada usuário tem as próprias categorias (app_docs). Duas exceções, sempre
-- como cópia nos dados de quem recebe, para que nunca sumam de um lançamento:
--   * as que o administrador cria para todos (global_categories);
--   * as criadas por quem divide a conta do casal (share_accounts).
create table if not exists global_categories (
  id         text primary key,
  data       jsonb not null,
  created_by uuid references users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Só os campos conhecidos, com o tipo certo (a cópia vai para o aplicativo de
-- outra pessoa). Nulo = categoria inválida.
create or replace function clean_category(cid text, d jsonb) returns jsonb
language sql immutable as $$
  select case when jsonb_typeof(d->'name') = 'string' and trim(d->>'name') <> '' then
    jsonb_build_object(
      'id', cid,
      'name', left(trim(d->>'name'), 200),
      'kind', case when d->>'kind' = 'income' then 'income' else 'expense' end,
      'parentId', case when jsonb_typeof(d->'parentId') = 'string' then d->'parentId' end,
      'icon', case when jsonb_typeof(d->'icon') = 'string' then d->>'icon' else 'other' end,
      'color', case when jsonb_typeof(d->'color') = 'number' and d->>'color' ~ '^[0-9]{1,10}$'
                    then d->'color' else to_jsonb(4285231744) end)
  end
$$;

-- Põe a categoria cid nos dados de dst, como cópia de src. Não duplica (mesmo
-- nome, tipo e categoria principal), não mexe no que é de dst nem no que dst
-- excluiu; a cópia que já existe acompanha a original.
create or replace function put_category(dst uuid, cid text, raw jsonb, parent_name text, src text)
returns void language plpgsql as $$
declare
  d jsonb := clean_category(cid, raw);
  pid text;
begin
  if d is null then return; end if;
  pid := d->>'parentId';
  if pid is not null and not exists (
    select 1 from app_docs where user_id = dst and coll = 'categories' and id = pid
       and not deleted and data->>'parentId' is null) then
    select id into pid from app_docs
     where user_id = dst and coll = 'categories' and not deleted
       and data->>'parentId' is null
       and coalesce(data->>'kind', 'expense') = d->>'kind'
       and lower(trim(data->>'name')) = lower(trim(parent_name))
     order by id limit 1;
  end if;
  d := jsonb_set(d, '{parentId}', coalesce(to_jsonb(pid), 'null'::jsonb));

  if exists (select 1 from app_docs where user_id = dst and coll = 'categories' and id = cid) then
    update app_docs set data = data || d, updated_at = now()
     where user_id = dst and coll = 'categories' and id = cid
       and source = src and not deleted and data || d <> data;
    return;
  end if;
  if exists (
    select 1 from app_docs where user_id = dst and coll = 'categories' and not deleted
       and coalesce(data->>'kind', 'expense') = d->>'kind'
       and data->>'parentId' is not distinct from pid
       and lower(trim(data->>'name')) = lower(d->>'name')) then
    return;
  end if;
  insert into app_docs (user_id, coll, id, data, source)
  values (dst, 'categories', cid,
          d || jsonb_build_object('createdAt', now(), 'updatedAt', now()), src)
  on conflict (user_id, coll, id) do nothing;
end
$$;

-- Atualiza em dst as categorias de todos e as de quem divide a conta do casal
-- com dst. Conta sem nenhuma categoria ainda não abriu o aplicativo: espera as
-- categorias padrão serem criadas por ele.
create or replace function sync_categories(dst uuid) returns void
language plpgsql as $$
declare
  r record;
begin
  perform pg_advisory_xact_lock(hashtext('categories'));
  if not exists (select 1 from app_docs
                  where user_id = dst and coll = 'categories' and not deleted) then
    return;
  end if;
  for r in
    select g.id, g.data, coalesce(p.data->>'name', o.data->>'name') as parent_name
      from global_categories g
      left join global_categories p on p.id = g.data->>'parentId'
      left join app_docs o on o.user_id = g.created_by and o.coll = 'categories'
                          and o.id = g.data->>'parentId' and not o.deleted
     order by (g.data->>'parentId') is not null, g.id
  loop
    perform put_category(dst, r.id, r.data, r.parent_name, 'global');
  end loop;
  -- Só as que a pessoa criou (id gerado pelo app), não as padrão.
  for r in
    select d.id, d.data, d.user_id::text as src, p.data->>'name' as parent_name
      from app_docs d
      left join app_docs p on p.user_id = d.user_id and p.coll = 'categories'
                          and p.id = d.data->>'parentId' and not p.deleted
     where d.coll = 'categories' and not d.deleted and d.source is null
       and d.id ~ '^cat_[0-9a-z]{16,}$'
       and d.user_id in (
         select b.user_id from share_account_members a
           join share_account_members b
             on b.account_id = a.account_id and b.user_id <> a.user_id
          where a.user_id = dst and a.status = 'active' and b.status = 'active')
     order by (d.data->>'parentId') is not null, d.id
  loop
    perform put_category(dst, r.id, r.data, r.parent_name, r.src);
  end loop;
end
$$;

-- Ajustes do sistema -------------------------------------------------------------
-- Escolhas do administrador que valem para todos. admin_screens: ids das telas
-- que só ele vê (ver admin_screens.js).
create table if not exists app_settings (
  key        text primary key,
  value      jsonb not null,
  updated_by uuid references users (id) on delete set null,
  updated_at timestamptz not null default now()
);
