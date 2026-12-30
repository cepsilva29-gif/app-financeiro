-- app_financeiro — schema inicial (Fase 1)
-- Multi-tenant desde a criação: toda tabela de domínio carrega empresa_id sem retrofit.
-- RLS habilitado como camada extra; o isolamento real é responsabilidade de cada workflow n8n
-- resolver empresa_id primeiro e filtrar toda query por ele (service_role ignora RLS).

create table empresas (
  id           bigint generated always as identity primary key,
  slug         text not null unique,        -- usado na URL/subdominio, ex: 'empresa-da-ana' — display/routing only, NAO e a fronteira de seguranca (ver Fase 4)
  access_token text not null unique,        -- gerado no onboarding; e o unico campo que os workflows usam pra resolver a empresa numa request autenticada
  nome         text not null,
  email        text,                        -- pra onde o link de acesso e mandado no onboarding (Fase 5+); nullable pq empresas antigas (demo/demo2) nao tinham esse campo
  timezone     text not null default 'America/Sao_Paulo',
  moeda        text not null default 'BRL',
  ativo        boolean not null default true,
  criado_em    timestamptz not null default now(),
  matriz_id    bigint references empresas(id)  -- null = independente ou e a propria matriz; setado = e filial dessa matriz. So 2 niveis (uma filial nao pode ter filiais) — validado na aplicacao (workflow de onboarding), nao por constraint aqui.
);

create index idx_empresas_matriz_id on empresas (matriz_id);

create table categorias (
  id          bigint generated always as identity primary key,
  empresa_id  bigint not null references empresas(id),
  nome        text not null,
  tipo        text not null check (tipo in ('receita','despesa')),
  cor         text,
  unique (empresa_id, nome, tipo)
);

create table contas (
  id            bigint generated always as identity primary key,
  empresa_id    bigint not null references empresas(id),
  nome          text not null,              -- ex: "Caixa", "Banco X", "Cartão Y"
  tipo          text not null check (tipo in ('caixa','banco','cartao')),
  saldo_inicial numeric(14,2) not null default 0,
  ativo         boolean not null default true
);

create table transacoes (
  id           bigint generated always as identity primary key,
  empresa_id   bigint not null references empresas(id),
  conta_id     bigint not null references contas(id),
  categoria_id bigint references categorias(id),
  tipo         text not null check (tipo in ('receita','despesa')),
  valor        numeric(14,2) not null,
  descricao    text,
  data         date not null,
  status       text not null default 'confirmado' check (status in ('previsto','confirmado')),
  origem       text not null default 'manual' check (origem in ('manual','importado')),
  criado_em    timestamptz not null default now()
);

create index idx_transacoes_empresa_conta_data on transacoes (empresa_id, conta_id, data);
create index idx_transacoes_empresa_categoria_data on transacoes (empresa_id, categoria_id, data);

-- RLS habilitado desde o início nas 4 tabelas, sem policy ainda (ver nota no CLAUDE.md /
-- init-app-financeiro.md: n8n usa service_role, que ignora RLS — o isolamento real é aplicado
-- pelos workflows filtrando por empresa_id resolvido a cada request).
alter table empresas    enable row level security;
alter table categorias  enable row level security;
alter table contas      enable row level security;
alter table transacoes  enable row level security;

-- Seed: empresa de teste para desenvolver os workflows contra dados reais.
-- access_token e aleatorio de proposito: este repo e publico, e um token fixo aqui ja acabou
-- protegendo uma empresa real (trocado em 2026-12-30). Pra ver o gerado:
-- select access_token from empresas where slug = 'demo';
insert into empresas (slug, access_token, nome, email, timezone, moeda)
values ('demo', 'fin_' || replace(gen_random_uuid()::text, '-', ''), 'Empresa Demo', 'demo@example.com', 'America/Sao_Paulo', 'BRL');

insert into categorias (empresa_id, nome, tipo)
select id, 'Vendas', 'receita' from empresas where slug = 'demo'
union all
select id, 'Serviços', 'receita' from empresas where slug = 'demo'
union all
select id, 'Fornecedores', 'despesa' from empresas where slug = 'demo';

insert into contas (empresa_id, nome, tipo, saldo_inicial)
select id, 'Caixa', 'caixa', 0 from empresas where slug = 'demo';

-- Migração 2026-09-21 — integração Hotmart (registro de vendas + desativação em
-- cancelamento/reembolso/chargeback). Ver CLAUDE.md "Integração Hotmart" e
-- n8n-workflows/13-hotmart-vendas.json. Log de auditoria de todo evento recebido do webhook
-- Hotmart; empresa_id é resolvido por match de e-mail contra empresas.email (comprador faz
-- cadastro manual depois — não há criação automática de empresa aqui), fica null até isso
-- acontecer. unique(transacao_hotmart, evento) existe pra idempotência: Hotmart pode reenviar
-- o mesmo evento mais de uma vez.
create table hotmart_eventos (
  id                 bigint generated always as identity primary key,
  evento             text not null check (evento in ('PURCHASE_APPROVED','PURCHASE_CANCELED','PURCHASE_REFUNDED','PURCHASE_CHARGEBACK')),
  status             text not null,
  transacao_hotmart  text not null,
  produto            text,
  comprador_nome     text,
  comprador_email    text,
  valor              numeric(14,2),
  empresa_id         bigint references empresas(id),
  payload            jsonb not null,
  recebido_em        timestamptz not null default now(),
  unique (transacao_hotmart, evento)
);

alter table hotmart_eventos enable row level security;

-- Migração 2026-09-28 — moeda por conta (etapa 1 do suporte a dólar). Ver CLAUDE.md
-- "Moeda por conta". Cada conta tem uma moeda; o lançamento herda a moeda da conta (não há
-- coluna de moeda em transacoes). Contas existentes ficam em BRL pelo default. Sem conversão:
-- os totais são sempre separados por moeda (consolidado com cotação fica pra etapa 2).
alter table contas add column moeda text not null default 'BRL' check (moeda in ('BRL','USD'));

-- Migração 2026-09-28 — cotação do dólar por lançamento (etapa 2). Ver CLAUDE.md "Moeda por
-- conta". Só preenchida em lançamentos de conta USD: PTAX de venda do Banco Central da data do
-- lançamento (ou do último dia útil anterior). cotacao_data = data da PTAX efetivamente usada.
-- cotacao_estimada = lançamento de hoje/futuro cuja PTAX da própria data ainda não existia.
-- cotacao null em conta USD = pendente (Banco Central indisponível) → resumo usa a cotação atual.
alter table transacoes
  add column cotacao          numeric(12,6),
  add column cotacao_data     date,
  add column cotacao_estimada boolean not null default false;

-- Migração 2026-09-28 — transferência/câmbio entre contas (etapa 3 do suporte a dólar). Ver
-- CLAUDE.md "Transferências". Tabela separada de transacoes de propósito: transferência não é
-- receita nem despesa, só move saldo entre duas contas da mesma empresa (e converte a moeda se
-- as contas forem de moedas diferentes — os dois valores são informados, a taxa é implícita).
create table transferencias (
  id               bigint generated always as identity primary key,
  empresa_id       bigint not null references empresas(id),
  conta_origem_id  bigint not null references contas(id),
  conta_destino_id bigint not null references contas(id),
  valor_origem     numeric(14,2) not null check (valor_origem > 0),   -- na moeda da conta de origem
  valor_destino    numeric(14,2) not null check (valor_destino > 0),  -- na moeda da conta de destino (= valor_origem se mesma moeda)
  data             date not null,
  descricao        text,
  criado_em        timestamptz not null default now(),
  check (conta_origem_id <> conta_destino_id)
);

create index idx_transferencias_empresa_data on transferencias (empresa_id, data);

alter table transferencias enable row level security;
