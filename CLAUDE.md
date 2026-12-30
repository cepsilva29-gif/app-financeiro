# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A multi-tenant financial control app (gastos/receitas — expense and revenue tracking) for small
Brazilian businesses: several empresas (companies) share one installation, each seeing only its
own data. All business logic lives in n8n workflows; the data store is Supabase (Postgres + RLS).
This is a standalone product — it does not share code, schema, or business logic with any other
project in this workspace, even though it happens to run on the same n8n instance as some of them
(see "Shared n8n instance" below).

Design and planning docs (read in this order):
- `init-app-financeiro.md` — product scope, full data model DDL, tenant-identification strategy,
  n8n workflow strategy, onboarding flow, auth approach, and known open items (why).
- `plan-app-financeiro.md` — the same work broken into 6 ordered phases, each with a concrete
  "Critério de pronto" and a phase dependency table (what order).

When implementing, follow the phase order in the plan doc — later phases assume earlier ones'
"Critério de pronto" is actually met, not just started. Note: the init/plan docs describe
path-prefix webhooks (`/webhook/<slug>/...`) for tenant identification; this was superseded during
Fase 2 (see below) — trust this file and the deployed workflows over that detail in the docs.

Both docs, and all UI copy, are in Portuguese (pt-BR) — the target user is a Brazilian business
owner. Keep new docs and UI copy in Portuguese too.

## Status

- **Database moved off Supabase to our own Postgres** (2026-12-30) — supersedes every "Supabase
  project" reference below. Easypanel project `app_financeiro`: service `db` (Postgres 17, no
  exposed port) and service `api` (PostgREST behind nginx at `/rest/v1`, no domain; see
  `infra/postgrest/`, the deployed Dockerfile is an inline equivalent that also has psql for
  one-off bootstrap/load). The n8n credential `Supabase - app_financeiro` (`aYsNFdB5mXwMqYVO`)
  now has host `http://app_financeiro_api:3000` and a self-signed `service_role` JWT; the n8n
  Supabase nodes work unchanged. Secrets are in `.env` as `PG_APP_*`. Data was copied from
  `zzykcphkqgrpwdibwlov` (paused, restored for the copy) with ids/tokens preserved, md5-verified
  per table (`migracao_log`), and all webhook workflows were tested after the switch.
  **Schema changes** can no longer use the Supabase Management API: run SQL inside the `db`
  service, then `notify pgrst, 'reload schema'`. 
  **Daily backup**: `20-backup-google-drive` (n8n id `NJgT8Urjv1HtEFfU`, active, 03:00 São Paulo)
  writes a data-only `.sql` to the Drive folder "Backups App Financeiro" (credential
  `Google Drive account`, shared with other projects). Restore: apply `schema.sql`, truncate the
  tables, then `psql -1 -f` the file (verified 2026-12-30: upload, download, restore, md5 per
  table). No retention cleanup; the files contain access tokens. **Failure alert**:
  `21-alerta-falha` (n8n id `shK6bF5Kuty2Zug9`, Error Trigger → Resend e-mail) is the
  `errorWorkflow` of the backup and of `19-keepalive-supabase`; the real recipient is only in n8n
  (the exported JSON has a placeholder because this repo is public). It can't fire if n8n itself is down.
  **Token rotation**: the only empresa (`Matriz`, id 1) was using the seed token published in
  `schema.sql`; rotated the same day (`MATRIZ_ACCESS_TOKEN` in `.env`), and the seed is now random.
  Rollback only makes sense before new data is written: the old values are `SUPABASE_*` in `.env`.

- **Supabase moved again** (2026-11-04): now project `zzykcphkqgrpwdibwlov` ("Aplicativo
  Financeiro", sa-east-1, org `cwxmuhjqkcpmenyzoikp`, yet another Supabase account — new `token:`
  and `SUPABASE_*` lines in `.env`). The previous project `bbmrjuwzjbcdrovvmkvb` no longer
  resolves in DNS, so again **no data was migrated** — fresh `supabase/schema.sql` (only the `demo`
  seed; `demo`'s `access_token` is new). Same switch: one `PATCH` of the n8n credential `Supabase -
  app_financeiro` (host + the new-style `sb_secret_...` key in the `serviceRole` field — works with
  the n8n Supabase node). Verified: empresa-info, listar-contas, 401 on bad token, criar-transacao,
  resumo-periodo, excluir-transacao (test row deleted).
- **Supabase recreated again** (2026-10-15): now project `bbmrjuwzjbcdrovvmkvb` ("Controle
  financeiro", sa-east-1, same org `omwjmnghyaijlairsldi`). The 2026-09-28 project
  `cecbbafjgfqmqkbhnbhg` was **paused by Supabase for inactivity** (free plan) and Supabase
  blocked restoring it for 7 business days, so a new one was created from `supabase/schema.sql`
  alone — **data from the paused project was not migrated** (any empresa that signed up there no
  longer exists; their tokens return 401). Same switch as before: one `PATCH` of the n8n
  credential `Supabase - app_financeiro` (host + service_role), no workflow JSON changed.
  Re-verified end-to-end with a scripted run (all 18 workflows: auth 401s, CRUD, duplicate 409,
  moeda/PTAX, câmbio, resumo saldos + consolidado, matriz/filial 403s, excluir 409/404, public
  signup + `token_matriz`, admin onboarding + Resend, Hotmart dedup + cancel → 401), test rows
  deleted by id afterward. Gotchas hit along the way: (1) Supabase personal access tokens can be
  scoped — a token without org access gets `Forbidden` on `POST /v1/projects` and `[]` from
  `/v1/organizations`, and one generated *before* a project existed may not see it; the project
  was created in the dashboard and a fresh `token:` generated after. (2) The n8n API key in
  `.env` (`api n8n:`) **expires** (the 2026-09-15 one died 2026-10-15; the current one expires
  2027-01-13) — a `401 unauthorized` from `/api/v1/*` likely means it expired, decode its JWT
  `exp` to check. (3) Create workflows respond `201`, not `200`.
- **Keepalive against free-plan pausing** (2026-10-15): `19-keepalive-supabase` (n8n id
  `LDT5t5F42iaZyvpP`, active) — Schedule Trigger every 3 days at 09:00 São Paulo → one Supabase
  `getAll empresas limit 1` through the usual `Supabase - app_financeiro` credential. No webhook,
  no auth prefix, output unused; it exists only so the project never goes 7 days without activity.
  Its Supabase node was verified via a temporary webhook-triggered copy (returned the `demo` row),
  then the copy was deleted. If the project ever gets paused again anyway, check this workflow's
  executions in n8n first.
- **Supabase migrated to a new project** (2026-09-28): `cecbbafjgfqmqkbhnbhg` ("Contrrole
  Financeiro", sa-east-1, under a different Supabase account than before — hence the new `token:`
  in `.env`). The original project `vussdcsiqtsvzdicfrez` had been **deleted** (its hostname no
  longer resolved in DNS, production was silently failing with empty `200` responses), so there
  was **no data to migrate** — the new DB started from `supabase/schema.sql` alone (just the
  `demo` seed). The switch itself was a single `PATCH` of the n8n credential `Supabase -
  app_financeiro` (host + service_role); no workflow JSON changed. Every workflow was re-verified
  end-to-end against the new DB (CRUD, validation, tenant isolation, matriz/filial 403s, public
  signup incl. `token_matriz`, admin onboarding, Hotmart dedup + deactivation → 401, frontend in a
  real browser), then all test rows deleted by explicit id. Everything below that mentions
  "verified" predates this migration unless it says otherwise.
- **Fase 1 — done.** Schema live in Supabase project `zzykcphkqgrpwdibwlov` (`supabase/schema.sql`):
  `empresas`, `categorias`, `contas`, `transacoes`, RLS enabled on all four, seed empresa `demo`
  (1 conta, 3 categorias, no transações — safe to query/extend, not safe to assume empty).
- **Fase 2 — done.** All 6 core workflows from the plan, plus 4 read-only ones added during Fase 3
  because the frontend needed them (`empresa-info`, `listar-categorias`, `listar-contas` — see
  below), built, active on the shared n8n instance, and verified end-to-end via webhook calls
  (happy path + tenant-isolation/validation failure paths) — see `n8n-workflows/*.json` and
  "Deployed workflows" below.
- **Fase 3 — done.** `frontend/index.html`: single static page, tabs for Lançamentos (create/list/
  delete + filters), Resumo (period totals + saldo por conta), Categorias & Contas (create +
  list). Verified in a real browser against the live workflows (not just read — see "Frontend"
  below for what was actually exercised).
- **Fase 4 — done.** Token-per-empresa auth (`empresas.access_token`), chosen over Supabase Auth
  because nothing in this project implies multiple individually-logged-in users per empresa — see
  "Auth" below for the tradeoff and how it's wired.
- **Fase 5 — done, later extended.** `POST /webhook/financeiro/onboarding` (admin-only, see below)
  creates an empresa + default categorias + an initial conta in one call. Verified live: created a
  real second empresa (`demo2`) this way with zero manual database edits — the plan's own Fase 5
  acceptance test — and confirmed rejection of a duplicate slug and of invalid input. **Extended
  post-launch** (2026-09-15) to also send a welcome email with the ready-to-click access link via
  Resend — see "Onboarding email (Resend)" below; `empresas.email` is now a required onboarding
  field.
- **Fase 6 (extensões pós-v1) — deliberately out of scope**, see below.
- **Frontend deployed to production** (2026-09-15) — see "Deployment" below.
- **Public self-service signup added** (2026-09-15) — a "cadastrar empresa" flow in the frontend
  itself, calling a new, deliberately unauthenticated `12-cadastro-publico` workflow. See "Public
  self-service signup" below — in particular, it only has basic abuse protection (honeypot + hourly cap).
- **Matriz/filial (parent/branch) support added** (2026-09-15) — one empresa can be a filial of
  another (`empresas.matriz_id`). A matriz's own token can act on behalf of any of its filiais by
  passing `empresa_id` in the request; every workflow's shared auth prefix verifies that
  permission server-side on every call. See "Matriz/filial" below — this touched
  `buildAuthPrefix()` and therefore **every one of the 10 workflows that use it** had to be
  recreated, not just edited. A real bug was caught and fixed during this work (an inverted
  IF-branch in the new logic that made *every* request take the "verify a different empresa"
  path, including ones with no override at all) — see that section for what to watch for if this
  logic is ever touched again.
- **Multi-select combined view** (2026-09-15, same day, extending the matriz switcher above right
  after it shipped) — the header selector became a checkbox panel; selecting 2+ empresas shows
  lançamentos and Resumo **summed across all of them** instead of switching one at a time, with
  creation forms disabled in that mode. Frontend-only change (no new backend workflow) — see
  "Matriz multi-select switcher" under Frontend below.
- **Self-service matriz/filial linking added to public signup** (2026-09-15, same day) — the
  `12-cadastro-publico` form gained an optional `token_matriz` field so a filial can link itself
  to an existing matriz *without* an admin running `11-onboarding`. Security-load-bearing detail:
  it's the matriz's real `access_token`, not its (public, guessable) slug — see "Public
  self-service signup" below for why that distinction is the whole point.
- **Color palette changed to "Gestão de Patrimônio / Alta Renda"** (2026-09-15, same day) — user
  explicitly requested a luxury wealth-management look with 4 exact hex values, replacing the
  earlier professional navy (slate-800/900) theme from the same day. See "Color palette" under
  Frontend below.
- **"Resumo" tab renamed to "Dashboard" and redesigned BI-style** (2026-09-15, same day) — visible
  label only (internal `data-tab`/`id`/function/endpoint names all still say "resumo", see below),
  then rebuilt as KPI tiles + Chart.js charts (donut, grouped bar, horizontal bar) instead of plain
  numbers/lists, on explicit user request ("como power bi"). See "Dashboard" under Frontend below.
- **Moeda por conta (R$/US$) — etapas 1, 2 e 3 done** (2026-09-28) — each conta has a moeda,
  Dashboard totals are kept per moeda; USD lançamentos store the PTAX of their date and the
  Dashboard offers a "Consolidado em R$" view; transfers/câmbio between contas live in their own
  table. See "Moeda por conta", "Transferências" and "Edição de lançamento" below. Same day: an
  edit UI for lançamentos, and superseded workflow copies were deleted from n8n.
- **Hotmart integration — done, wired to real credentials, verified end-to-end** (2026-09-21) —
  `13-hotmart-vendas` logs Hotmart's 4 purchase-lifecycle webhook events (approved/canceled/
  refunded/chargeback) and deactivates the matching empresa (by e-mail match) on the latter 3.
  Explicitly **not** automatic empresa creation — the buyer still signs up manually via
  `12-cadastro-publico`, same as today. The real HOTTOK from the user's Hotmart panel is now in the
  n8n credential (`PATCH /api/v1/credentials/{id}` worked directly, no delete+recreate needed). The
  webhook subscription itself was then created in Hotmart's panel (Ferramentas → Webhook →
  Cadastrar Webhook, via Claude in Chrome since the user was already logged in) — its own
  "Enviar teste de configuração" sent real Hotmart-generated test events for all 4 types, all
  `200 - Processado` in Hotmart's history, all landed correctly parsed in `hotmart_eventos`
  (cross-checked directly in Supabase). Separately verified with synthetic events: dedup (resending
  the same event doesn't create a second row) and the deactivation chain (canceled event against a
  disposable test empresa sharing the buyer's e-mail → `ativo` flipped to `false` **and** that
  empresa's `access_token` immediately started returning `401`, confirming the existing `ativo eq
  true` filter in `Resolver Empresa`, shared by all 10 other workflows, was already sufficient — no
  workflow changes were needed for this). See "Integração Hotmart" below.

## Architecture

- **Stack**: Supabase (Postgres + RLS) for data, n8n for all business logic/API — no separate
  backend service, no build step. Frontend is (planned to be) static HTML/JS.
- **Tenant isolation**: every table carries `empresa_id` from its very first migration (no
  retrofit). Every n8n workflow resolves `empresa_id` in its first nodes and filters every
  subsequent query by it explicitly — verified by testing that a `conta_id`/`categoria_id`
  belonging to a different empresa is rejected (422), not silently accepted. RLS is enabled on
  every table as a second layer, but is **not** the primary isolation mechanism while n8n uses the
  Supabase `service_role` key (which bypasses RLS) — the app-level filter in each workflow is what
  actually prevents cross-tenant access; RLS is defense in depth.
- **Tenant identification — superseded twice since the init doc, current state below.** The init
  doc's plan (path-prefix webhooks) never shipped — n8n's dynamic `:param` webhook path segment
  only matches its own internal `webhookId` (built for resuming a paused execution, not general
  request routing), confirmed by testing. Fase 2 instead used `slug` as a query param (GET) or
  body field (POST). **Fase 4 replaced that too**: every workflow now resolves the empresa from an
  **`X-Empresa-Token` request header** (checked against `empresas.access_token`), and `slug` is no
  longer read by any workflow at all — sending a `slug` is harmless (ignored), and cannot be used
  to reach another empresa's data no matter what value it holds. Confirmed by testing: a request
  carrying empresa A's token and empresa B's slug still resolves (and only ever touches) empresa
  A. `slug` still exists as a column and is still returned by `empresa-info` for **display**
  purposes (and was the basis of the still-live `app.<slug>.dominio` subdomain idea from the init
  doc), but carries no security meaning — never reintroduce slug-based resolution into a workflow.
- **Workflow set is shared, not per-empresa**: one parameterized n8n workflow per operation serves
  every empresa; nothing empresa-specific lives in `$env.*` — anything that varies by empresa
  (name, timezone, moeda) is a column on the `empresas` row, resolved at request time.

### Data model (`supabase/schema.sql`)

Four tables: `empresas` (tenant registry: slug, **access_token** — the sole auth credential, see
Fase 4 — nome, **email** — nullable, only required going through `11-onboarding`; older rows like
`demo2` predate this column and have it null — timezone, moeda), `categorias`
(receita/despesa, scoped-unique per empresa via `unique(empresa_id, nome, tipo)`), `contas`
(caixa/banco/cartão, with saldo_inicial), `transacoes` (the ledger: tipo, valor, data, status
previsto/confirmado, origem manual/importado, FKs to conta+categoria). Two composite indexes on
`transacoes`: `(empresa_id, conta_id, data)` and `(empresa_id, categoria_id, data)`.

### Deployed workflows (`n8n-workflows/`)

Every workflow starts the same shared auth prefix, built once as `buildAuthPrefix()` in
`n8n_lib.mjs` so all 10 workflows that need per-empresa auth share the exact same check (the other
2 — `11-onboarding`, `12-cadastro-publico` — don't, see their own entries below). As of the
matriz/filial work (2026-09-15) the prefix is longer than just token resolution — see "Matriz/filial"
below for the full graph and why. The one invariant every downstream workflow script relies on:
**the prefix always ends at a node literally named `Checar Empresa`**, carrying at minimum
`{encontrada: true, empresa_id}` (plus every other column of whichever empresa row was ultimately
resolved) — every workflow's own code references `$('Checar Empresa').first().json.empresa_id`
(or other fields on it) without needing to know or care whether an override happened upstream.
Files are the exact JSON exported after live testing (nodes/connections/settings only —
n8n-managed fields like `versionId`/`shared` stripped).

- **`01-criar-categoria`** (`POST /webhook/financeiro/criar-categoria`) — validates
  `nome`+`tipo`, rejects a duplicate (empresa_id, nome, tipo) with 409 before insert.
- **`02-criar-conta`** (`POST /webhook/financeiro/criar-conta`) — validates `nome`+`tipo`
  (caixa/banco/cartao)+`saldo_inicial`.
- **`03-criar-transacao`** (`POST /webhook/financeiro/criar-transacao`) — validates
  `conta_id` belongs to the resolved empresa (422 if not), and `categoria_id` too when provided
  (it's optional on `transacoes`).
- **`04-listar-transacoes`** (`GET /webhook/financeiro/listar-transacoes`) — fetches all of the
  empresa's `transacoes` then filters in-workflow by optional `conta_id`/`categoria_id`/`tipo`/
  `periodo_inicio`/`periodo_fim` query params (simple linear scan — fine at this data volume, not
  meant to scale past it without moving the filtering into the Supabase query itself).
- **`05-editar-transacao`** (`POST /webhook/financeiro/editar-transacao`) — partial update by
  `id` (merges provided fields onto the existing row); re-validates `conta_id`/`categoria_id`
  ownership **only when those fields are part of the request** (`contaAlterada`/
  `categoriaAlterada` flags in `Validar Dados Edicao`), not on every edit.
- **`06-excluir-transacao`** (`POST /webhook/financeiro/excluir-transacao`) — hard delete by
  `id`, scoped to the resolved empresa; 404 if the id doesn't exist or belongs to another empresa
  (same-status response whether it's absent or foreign — don't use this to probe existence).
- **`07-resumo-periodo`** (`GET /webhook/financeiro/resumo-periodo`) — saldo per conta
  (`saldo_inicial` + confirmed receitas − despesas up to `periodo_fim`, or all-time if omitted)
  and totals by categoria/tipo **within** `periodo_inicio`..`periodo_fim` (both optional; omitted
  = all-time). **Gotcha fixed during build**: `Buscar Contas` and `Buscar Transacoes` must run as
  **parallel branches** off `Empresa Encontrada?`, not chained — n8n nodes re-execute once per
  input item, so chaining `Buscar Transacoes` after a multi-row `Buscar Contas` output ran the
  transaction query once per conta and silently duplicated every total. `Calcular Resumo` (Code)
  pulls both node's data by name via `$('Buscar Contas (Supabase)').all()`, which works across
  parallel branches without a direct edge — only the actual graph shape (chained vs. parallel)
  needed fixing.

Only `previsto` vs `confirmado` status exists; `resumo-periodo` and account balances count
`confirmado` only.

- **`08-listar-categorias`** / **`09-listar-contas`** (`GET .../listar-categorias`,
  `GET .../listar-contas`) — added during Fase 3; not in the original plan, but the transaction
  form has no way to populate its conta/categoria selects without them. Same shared
  `buildAuthPrefix()` shell as every other workflow, `matchType: allFilters` on `empresa_id` only,
  no filters beyond that.
- **`10-empresa-info`** (`GET /webhook/financeiro/empresa-info`) — also added during Fase 3.
  Returns `{id, slug, nome, timezone, moeda, filiais}` for the **resolved** empresa (the active
  one — itself or, via `empresa_id` override, a filial being viewed as the matriz) — reads
  `$('Checar Empresa')`, not `$('Resolver Empresa')` (which is always the *token's own* row,
  wrong once matriz/filial override exists). `filiais` (`[{id, slug, nome}]`) is a parallel
  dead-end branch off `Checar Empresa` (`Buscar Filiais`, same "read a sibling branch's output by
  name" pattern as `07-resumo-periodo`) filtered by `matriz_id eq` the **token's own** empresa_id
  (via `$('Checar Empresa Token')`, not the resolved one) — deliberately constant regardless of
  which filial is currently being viewed, so the frontend's switcher doesn't lose its own list of
  options the moment you switch away from the matriz.
- **`14-excluir-categoria`** / **`15-excluir-conta`** (`POST .../excluir-categoria`,
  `POST .../excluir-conta`, added 2026-09-28 for the "excluir" buttons in Categorias & Contas).
  Same shared prefix + same shape as `06-excluir-transacao` (404 if the `id` is absent or belongs
  to another empresa; a missing/non-numeric `id` is coerced to `0` → 404 instead of crashing the
  Supabase query), plus a `Verificar Uso` check: if any `transacoes` row of that empresa references
  it, responds **409** with the count and does not delete — deliberately blocks rather than
  cascading or nulling `categoria_id` (`transacoes.conta_id` is `not null` anyway). Generated from
  `06-excluir-transacao.json`'s prefix nodes by a one-off script, not by `n8n_lib.mjs`. Verified
  live against a disposable empresa (409 in-use, 200 free, 404 repeat/foreign/no-id, 401 no
  token, 403 foreign `empresa_id`), then deleted. Since the transferências work, `15-excluir-conta`
  also counts `transferencias` using the conta (origem or destino) — `Checar Uso` →
  `Verificar Transferencias` → `Checar Transferencias` → `Em Uso?`, message lists both counts.
- **`16-criar-transferencia`** / **`17-listar-transferencias`** / **`18-excluir-transferencia`**
  — see "Transferências" below.
- **`11-onboarding`** (`POST /webhook/financeiro/onboarding`, Fase 5) — the one workflow that does
  **not** use `buildAuthPrefix()`/`X-Empresa-Token`, because it creates an empresa rather than
  acting on one that already exists. Protected instead by n8n's built-in webhook `authentication:
  "headerAuth"` (checked by n8n itself before the workflow runs, no custom node needed) against a
  separate `httpHeaderAuth` credential (`X-Admin-Token`, credential id `0Ge9oeKKwekA6ZI3`, name
  "Admin - app_financeiro onboarding"; the secret value lives in `.env` as
  `onboarding_admin_token:`, never in this repo's workflow JSON — same "credential, not env var,
  not hardcoded" pattern as the Supabase key). **Never confuse this admin token with an empresa's
  `access_token`** — the admin token can create empresas; an empresa token can only touch its own
  data. Body: `{slug, nome, email, matriz_slug?, moeda?, timezone?, categorias?: [{nome,tipo}],
  conta_inicial?: {nome, tipo, saldo_inicial}}` — `email` is **required** (see "Onboarding email"
  below for why); `categorias`/`conta_inicial` default to the same starter set `demo` has in
  `schema.sql` if omitted; `matriz_slug` optionally links the new empresa as a filial (see
  "Matriz/filial" below — resolved and validated, 400 if the named matriz doesn't exist, is
  inactive, or is itself a filial, *before* `Criar Empresa` runs, via the same
  resolve-then-normalize-to-one-node-name pattern used for the auth prefix's target check, here
  named `Matriz Resolvida`). Generates the new empresa's `access_token` itself (`XXXX-XXXX-XXXX`, 12 chars from
  a 32-symbol alphabet without O/0/I/1, via `crypto.randomBytes`, no `Math.random()` fallback on
  purpose; same function in `12-cadastro-publico`; shortened 2026-12-30 at the user's request, 60 bits). Rejects a taken `slug` with 409, invalid input with 400.
  **Graph shape gotcha** (same class as `07-resumo-periodo`'s): categoria creation is a genuine
  multi-item fan-out (`Preparar Categorias` turns 1 item into N, `Criar Categorias` inserts once
  per item) and is deliberately left as a **dead-end branch** off `Criar Empresa` — nothing reads
  its output. The response-building branch (`Criar Conta Inicial` → `Montar Resposta`) runs in
  parallel from the same single-item `Criar Empresa` node and never references the categorias
  branch, specifically to avoid depending on ordering between two parallel branches (unlike
  `resumo-periodo`, which does read a sibling branch's output and relies on it having already run
  — that pattern is only safe because it was verified working, not because n8n guarantees it).

### Moeda por conta (suporte a dólar, etapas 1 e 2)

Added 2026-09-28. The user wants lançamentos in both R$ and US$, shown in the Dashboard. Design
chosen and approved: **the moeda belongs to the conta, not the lançamento** — `contas.moeda`
(`'BRL'|'USD'`, default `'BRL'`, check constraint), and a transação's moeda is always its conta's
(no `moeda` column on `transacoes`). Existing contas became BRL via the default; no data migrated.
`empresas.moeda` still exists but now only means "default display"; values are always formatted
with the conta's moeda.

- **Invariant: never sum different moedas.** `07-resumo-periodo` returns `totais_por_moeda`
  (`{BRL: {receitas, despesas, saldo, lancamentos}, USD: {...}}` — `lancamentos` there counts
  `confirmado` only, like the rest of that endpoint), `moeda` on every `saldo_por_conta` row, and
  `por_categoria` keyed by (categoria, moeda). The legacy `totais` field is kept but is now **BRL
  only** — so a frontend that predates this change can't silently add dollars to reais.
- **`02-criar-conta`** accepts `moeda` (case-insensitive, default BRL, 400 for anything else).
- **`05-editar-transacao`** rejects (422) moving a lançamento to a conta in a different moeda —
  that would silently turn "100 reais" into "100 dólares". To compare, `Verificar Conta` now fetches
  **all** the empresa's contas (filter `empresa_id` only) and `Checar Conta` finds both the current
  and new conta by id; `Responder Conta Invalida` returns `$json.erro` so the ownership error and
  the currency error each get their own message.
- **No way to change a conta's moeda** after creation (no workflow does it, on purpose — it would
  reinterpret every existing lançamento). Create a new conta instead.
- **Frontend**: `formatarMoeda(valor, moeda)` (second arg defaults to the empresa's);
  `moedaConta(id)` / `rotuloConta(c)` helpers; conta form has a R$/US$ select; non-BRL contas show
  "(US$)" in selects and "· USD" in the list; the lançamento `valor` placeholder follows the
  selected conta (`atualizarRotuloValor()`). Dashboard: `carregarResumo()` fetches and stores
  `ultimoResumo`, `renderizarResumo()` draws — KPI tiles list one line per moeda present; charts
  and the detail table show only `moedaDashboard`, picked via `#resumoMoeda` (the
  `#blocoMoedaDashboard` wrapper is hidden unless 2+ moedas exist, so a BRL-only empresa sees the
  same Dashboard as before). Switching moeda re-renders without refetching.
- **Deploy**: the 3 workflows were replaced by deactivate-old → create-new → activate (the
  superseded versions were deleted from n8n afterward — each workflow name has exactly one copy
  there, the active one). Backend is backward compatible
  with the previous frontend, so deploy order didn't matter.
- **Verified live** (disposable empresa, deleted afterward): BRL 1000+5000−2000 = 4000 and USD
  200+1000−50 = 1150 saldo por conta; totals R$ 5000/2000 and US$ 1000/50 kept separate; editar
  USD→BRL conta = 422, same-moeda = 200, foreign conta = 422; criar-conta EUR = 400. In a real
  browser: table/select/placeholder/list formatting, KPI per moeda, chart selector R$↔US$,
  selector hidden for BRL-only data, conta creation in US$ through the form.

**Etapa 2 — cotação + "Consolidado em R$"** (done 2026-09-28, same day):

- **Columns** `transacoes.cotacao numeric(12,6)`, `cotacao_data date`, `cotacao_estimada boolean`
  — only filled on lançamentos of a USD conta. Rules (user-approved): **PTAX de venda** of the
  lançamento's date; weekend/holiday (or before ~13h, when that day's PTAX isn't out yet) → last
  business day before it; `cotacao_estimada = true` only when the PTAX used is older than the
  lançamento's date **and** that date is today/future (a past weekend using Friday's PTAX is the
  rule, not an estimate). Estimated cotações are **not** auto-updated later — the user refreshes
  them via the "cotação" button (see below).
- **PTAX source**: `https://olinda.bcb.gov.br/olinda/servico/PTAX/versao/v1/odata/CotacaoDolarPeriodo(...)`
  (closing bulletin only, one per business day), queried with a 10-day window ending at
  min(data, hoje em São Paulo) and taking the last bulletin ≤ that date. No auth. **Blocks browser
  CORS (403)** — must be called from n8n, never from the frontend. HTTP nodes have
  `continueOnFail: true`: if the Banco Central is down, the lançamento is still saved with
  `cotacao = null` ("sem cotação").
- **`03-criar-transacao`**: `Checar Conta` now also outputs the conta's `moeda`; both former paths
  into `Criar Transacao` now go `Preparar Cotacao` → `Buscar Cotacao?` (IF, only USD without a
  manual value) → `Buscar PTAX` (HTTP) → `Definir Cotacao` (the IF's false branch goes straight to
  `Definir Cotacao`, which reads `$('Preparar Cotacao')` to know which case it is — no
  `isExecuted` tricks). Optional body `cotacao` (> 0) = manual rate, skips the lookup.
- **`05-editar-transacao`**: same chain, inserted before `Atualizar Transacao`, preceded by
  `Buscar Moeda Conta` (the conta check only runs when `conta_id` changes, so moeda is fetched
  separately). Re-fetches PTAX only when the `data` changed, the lançamento had no cotação, or
  `recalcular_cotacao: true` is sent; otherwise keeps the stored values. `cotacao` in the body =
  manual override (`cotacao_estimada = false`).
- **`07-resumo-periodo`**: `Calcular Resumo` → `Tem Moeda Estrangeira?` (IF) → `Buscar PTAX Atual`
  → `Consolidar em BRL` → respond (false branch skips the HTTP call — BRL-only empresas never hit
  the Banco Central). The HTTP node sits **after** the single-item `Calcular Resumo`, never after
  multi-item `Buscar Transacoes` (same re-execute-per-item gotcha as `Buscar Contas`). Adds
  `consolidado: {moeda:'BRL', disponivel, cotacao_atual:{valor,data}, lancamentos_pela_cotacao_atual,
  totais, por_categoria, saldo_por_conta:[{..., saldo (R$), saldo_original}]}`. Lançamentos convert
  at **their own** cotação (reports for past months never change); lançamentos with `cotacao null`
  fall back to the current PTAX (counted in `lancamentos_pela_cotacao_atual`); **saldo por conta in
  USD converts at the current PTAX** (what the money is worth today). `disponivel: false` if
  something couldn't be converted at all (no cotação and Banco Central down).
- **Frontend**: USD rows in the lançamentos table show "≈ R$ X" below the value (tooltip: PTAX date
  and rate), "(estimada)" or "sem cotação" in amber when applicable, and a **"cotação"** button that
  opens a `prompt()` — a number sets a manual rate, blank = `recalcular_cotacao` (like `confirm()`
  on excluir, this blocks browser automation; stub `window.prompt` when testing). Dashboard: the
  moeda selector gains **"Consolidado em R$"** (only when a non-BRL moeda exists), KPI tiles get a
  small "≈ R$ X consolidado" line, and `#notaConsolidado` explains which rates were used.
  Multi-empresa view sums each empresa's `consolidado` client-side.
- **Existing data**: the one USD lançamento created during etapa 1 (id 17, 2026-09-28) was
  back-filled by SQL with that day's PTAX (5,2132).
- **Verified live** (disposable empresas, deleted afterward): Saturday 12/09 → PTAX 11/09;
  Friday 25/09 → 5,1991 exact; future 15/10 → 28/09 marked estimada; manual 5,5; invalid −1 → 400;
  editing the date re-fetches, editing only descrição keeps it, `recalcular_cotacao` restores the
  estimate; consolidated totals hand-checked (R$ 5.000 + 1.000×5,1161 + 10×5,5 + 1×5,2132 =
  10.176,31; saldo Wise 1.161×5,2132 = 6.052,53); null cotação → current-PTAX fallback counted;
  BRL-only empresa → no HTTP call, no selector. In the browser: table conversions, cotação button
  (manual and blank → Sunday 20/09 used Friday 18/09 = 5,1575), consolidated charts/nota/KPIs.
- **Etapa 3** (transfer/câmbio between contas): done — see "Transferências" below.

### Transferências (câmbio entre contas)

Added 2026-09-28 (etapa 3 of the dollar work). Moves money between two contas of the same
empresa; if the contas have different moedas it's a câmbio and **both amounts are entered** (what
left the origem, what arrived in the destino) — the rate is implied, never stored or fetched.

- **Separate table `transferencias`**, not rows in `transacoes`, on purpose: a transfer is neither
  receita nor despesa, and every existing total does `tipo === 'receita' ? … : despesas` — a new
  `tipo` value there would silently land in despesas. Columns: `conta_origem_id`,
  `conta_destino_id` (check `<>`), `valor_origem` (origem's moeda), `valor_destino` (destino's
  moeda), `data`, `descricao`. No status (always effective), no edit workflow (exclude + recreate).
- **`16-criar-transferencia`** (`POST`): validates, then `Buscar Contas` (all the empresa's
  contas) → `Checar Contas`: both must belong to the empresa (422); same moeda → `valor_destino`
  is forced to `valor_origem` (a sent value is ignored); different moedas → `valor_destino`
  required (422 with the two moedas in the message). **`17-listar-transferencias`** (`GET`,
  optional `periodo_inicio`/`periodo_fim`/`conta_id` — conta matches either side, filtered in the
  Code node). **`18-excluir-transferencia`** (`POST {id}`, 404 absent/foreign, same shape as `06`).
  All three built from `06-excluir-transacao.json`'s prefix nodes by a script, like 14/15.
- **`07-resumo-periodo`**: `Calcular Resumo` → `Buscar Transferencias` → `Aplicar Transferencias`
  (subtracts `valor_origem` from origem, adds `valor_destino` to destino, respecting
  `periodo_fim`) → `Tem Moeda Estrangeira?` → … `Consolidar em BRL` now reads
  `$('Aplicar Transferencias')` instead of `$('Calcular Resumo')`. Totals by moeda / consolidated
  receitas-despesas are untouched by transfers; only `saldo_por_conta` (and its consolidated
  version) changes.
- **Frontend**: collapsible `#cardTransferencia` (`<details>`, `data-form-empresa-unica`) under
  "Novo lançamento"; `#inputValorDestino` only shows (and is `required`) when origem/destino moedas
  differ, and `#taxaCambio` shows the implied rate as "R$ X por US$ 1" either direction.
  `carregarTransacoes()` also calls `listar-transferencias` per empresa and merges them into the
  table (`_transferencia: true` rows rendered by `linhaTransferencia()`, sky-blue "transferência"
  badge, "Origem → Destino", "US$ 100,00 → R$ 520,00" for câmbio). Tipo filter gained
  "Transferência"; receita/despesa filters skip the transfers call, "transferencia" skips
  `listar-transacoes`. `state.transacoes` still holds only transações (edit/cotação look-ups use
  it); transfers live in `state.transferencias`.
- **Verified live** (disposable empresa, deleted afterward): câmbio R$ 5.000 → US$ 920 and same-moeda
  transfer (sent `valor_destino` 999 ignored → 300); errors: câmbio without `valor_destino` 422, same
  conta 400, foreign conta 422, valor 0 400, no token 401; list filters by conta and period;
  saldos hand-checked (Itaú 10.000+2.000−5.000−300 = 6.700; Wise 920−100 = US$ 820 → R$ 4.274,82 at
  5,2132; `periodo_fim` before the transfers → untouched balances); totals unchanged by transfers;
  excluir-conta with transfers → 409 listing both counts, 200 after the transfer was excluded. In the
  browser: câmbio form (placeholders per moeda, rate "R$ 5,2000 por US$ 1"), merged table rows, tipo
  filter, excluir transferência, Dashboard balances.

### Edição de lançamento (frontend)

Added 2026-09-28 — `05-editar-transacao` existed since Fase 2 but had no UI. An **"editar"** button
per row (hidden in the multi-empresa combined view, where the form itself is hidden) calls
`entrarEdicao(t)`, which reuses `#formTransacao`: fills every field, retitles it "Editar lançamento
de dd/mm/aaaa", swaps the button to "Salvar", shows `#btnCancelarEdicao`, and **disables every conta
option in a different moeda** (the backend also rejects that move with 422). Submit sends
`editar-transacao` with all fields — an empty categoria is sent as `null` (clears it), not omitted.
`sairEdicao()` restores the form; `recarregarTudo()` calls it so switching empresa mid-edit can't
save onto the wrong one. Changing the date of a USD lançamento re-fetches its PTAX (backend rule).
Verified in the browser: fill/disable/cancel, BRL edit (valor + clearing categoria), USD date change
→ cotação 25/09 5,1991 replaced by 22/09 5,1161.

### Onboarding email (Resend)

Added post-launch (2026-09-15) so the operator doesn't have to manually copy/paste the new
empresa's `access_token` to the client. In `11-onboarding`, after `Criar Conta Inicial` →
`Montar Resposta` (which now also carries `empresa.email`): `Enviar Email Boas Vindas` (HTTP
Request node, `POST https://api.resend.com/emails`, `authentication: "genericCredentialType"` +
`genericAuthType: "httpHeaderAuth"` against credential `Resend - app_financeiro`, id
`1wGIJB3O2aPKsiOi` — header `Authorization: Bearer <sending-only Resend key>`, value never in this
repo's JSON) → `Registrar Envio` (Code, folds the HTTP result into the response as
`email_enviado`/`email_erro`) → `Responder Sucesso`.

- **`continueOnFail: true`** on the email node, deliberately — a Resend outage or bad email
  address must not make empresa creation fail; the empresa, its categorias, and conta are already
  committed by that point regardless. `Registrar Envio` reads `$json.error` (present when
  `continueOnFail` catches a non-2xx) to decide `email_enviado`.
- **Two Resend API keys exist, on purpose, with different scopes**: `resend_api_key_sending` in
  `.env` (Sending-access only — this is the one wired into the n8n credential above, used for every
  real send) and `resend_api_key_full` (Full access — used once to add/verify the domain via
  Resend's API, not referenced by any workflow). Resend enforces this split server-side: a
  sending-only key gets a hard 401 on `POST /domains` or `POST /api-keys` (confirmed by testing) —
  don't "simplify" this back down to one key thinking it's redundant.
- **Sending domain**: `engenhariadedadosn8n.shop`, verified in Resend via DKIM (TXT
  `resend._domainkey`) + SPF (MX and TXT on `send`) + a `rsend` CNAME, all as Cloudflare DNS
  records (DNS only, matching the zone's usual pattern). From address hardcoded in the workflow:
  `app_financeiro <financeiro@engenhariadedadosn8n.shop>` — no real inbox behind that address,
  it's send-only. Domain verification is **not instant**: Resend's own check lags behind actual
  DNS propagation by anywhere from minutes to about an hour even after `POST
  /domains/{id}/verify` — confirmed by testing (DNS was correct and resolving via 1.1.1.1 well
  before Resend's `status` flipped from `pending` to `verified`). Before that flip, every send
  fails with a `403`/`"domain not verified"` from Resend — this is expected transient behavior
  right after first setting up the domain, not a bug to chase.
- **Email body** is a hardcoded HTML string built in the request's `jsonBody` expression (not a
  template file) with the empresa's nome and a `{APP_URL}/?token=<access_token>` link plus the
  raw token as a fallback. `APP_URL` is a constant in `build_onboarding.mjs`
  (`https://financeiro.engenhariadedadosn8n.shop`) — if the production frontend domain ever
  changes, this needs updating and the workflow needs re-deploying (create+activate, per the usual
  pattern — see "Working with this repo").
- **Known gap**: no retry/resend mechanism if `email_enviado: false` — the operator has to notice
  the response field and fall back to manually sending the `access_token` that's still in the same
  response.

### Public self-service signup (`12-cadastro-publico`)

Added post-launch (2026-09-15), same day as the Resend integration — user explicitly asked for a
frontend "cadastrar empresa" button, was told the tradeoff, and chose to accept it: **this
workflow has no authentication of any kind**, unlike every other workflow in this project. That's
deliberate, not an oversight — `11-onboarding` requires `X-Admin-Token`, which can never be
embedded in frontend JS (anyone viewing page source could copy it and create empresas using the
operator's own admin credential). So this is a second, separate, intentionally-public workflow
that does almost the same thing as `11-onboarding` but hardcodes the categoria/conta defaults
(no `categorias`/`conta_inicial` override — a public caller doesn't get that much control) and,
critically, **never returns `access_token` in the response** — only `{sucesso, email_enviado,
mensagem}`. The token only ever leaves the system via the Resend email. This is intentional: an
admin calling `11-onboarding` from a trusted context (`curl`, `X-Admin-Token` in hand) can
reasonably see the token as a fallback if email fails; an anonymous public caller should not get a
working credential handed back in the same HTTP response that has no rate limiting on it.

- **Basic abuse protection** (2026-12-30, chosen by the user over Cloudflare Turnstile): (1) hidden
  honeypot field `confirmacao_site` in the form, 400 if filled; (2) global cap of 10 new empresas per
  hour (`Buscar Cadastros da Ultima Hora` → `Checar Limite` → 429), counting `11-onboarding` ones
  too. Known limits: check-then-insert, so a simultaneous burst can slightly exceed the cap; an
  attack can lock out real signups for up to an hour; no per-IP or disposable-email check.
- Body: `{nome, slug, email, token_matriz?}`. Same validation rules as `11-onboarding` for each
  required field. Structurally the workflow is a near-duplicate of `11-onboarding`'s graph (same
  auth-less-but-still-validated shape, same parallel-branch categorias/conta-inicial pattern, same
  Resend HTTP node) — deliberately **not** refactored into a shared sub-workflow, because the two
  have different security postures (admin vs. public) and different response shapes; keeping them
  as separate, independently-readable workflow files was judged safer than a shared abstraction
  that could accidentally leak the wrong behavior into the wrong caller if edited carelessly later.
- **`token_matriz` — self-service matriz/filial linking, added 2026-09-15** (same day as the
  matriz/filial feature itself; the user asked specifically for a way to do this from the signup
  screen). Deliberately named/shaped differently from `11-onboarding`'s `matriz_slug`: this one
  takes the matriz's actual **`access_token`**, not its slug. A slug is public (visible in any
  URL/link for that empresa) and proves nothing; an `access_token` is a real credential, so
  providing it is proof of actually controlling the matriz — the only ownership check this public,
  unauthenticated endpoint can rely on. Resolution: `Verificar Matriz Por Token` (Supabase getAll
  `empresas` by `access_token eq` + `ativo eq true`) → `Checar Matriz Token` (valid only if found
  **and** `matriz_id is null`, i.e. the token's own empresa isn't itself a filial — same 2-level
  enforcement as `11-onboarding`) → `Matriz Token Valida?` → 400 `"Token de matriz invalido ou
  essa empresa ja e uma filial"` on failure (deliberately one message for "token doesn't match any
  empresa" and "token matches a filial" — no reason to help a caller distinguish those). Same
  resolve-then-converge-to-one-node pattern (`Matriz Resolvida`) as `11-onboarding`'s
  `matriz_slug` handling. Verified by testing: valid matriz token → filial created with the right
  `matriz_id` (checked directly in the DB and via the frontend's switcher); omitted → independent
  empresa (`matriz_id` null, unchanged default); a filial's own token used as `token_matriz` → 400
  (can't create a 3rd level); a fabricated/nonexistent token → 400.
- Frontend wiring: `frontend/index.html`'s `#appGate` now has two toggled panels
  (`#painelEntrar`/`#painelCadastro`, plain `hidden`-class toggling, no routing) — "Ainda não tem
  cadastro?" / "Já tem cadastro?" links swap between them. The signup form's `slug` field
  auto-fills from `nome` via a local `slugificar()` (strips accents, lowercases, replaces
  non-alphanumerics with `-`) **until the user edits `slug` by hand** (`slugEditadoManualmente`
  flag on its `input` event) — don't reintroduce a naive two-way binding that would stomp a
  manually-typed slug on every keystroke in `nome`. The submit handler calls `cadastro-publico`
  directly with a bare `fetch` (not the `api()` helper — there's no empresa token to attach yet,
  and this call must never send one), shows the response `mensagem` in place (green
  `#sucessoCadastro` / red `#erroCadastro`), and resets the form on success. The `token_matriz`
  field lives inside a `<details>` element ("É filial de uma empresa que já usa o sistema?"),
  collapsed by default since most signups aren't filiais — no JS needed for the collapse/expand
  itself (native `<details>` behavior), and the field's value is still included in the submitted
  `FormData` whether the `<details>` is open or closed (confirmed by testing: setting the input's
  value while collapsed and submitting without ever expanding it still sent `token_matriz`
  correctly — don't assume it needs to be visibly open to work). Empty input submits as `""`,
  which `Validar Dados` on the backend already treats as "not provided" (falsy check) — no
  frontend-side conversion to `null`/omission needed.

### Integração Hotmart (`13-hotmart-vendas`)

Added 2026-09-21. Scope was explicitly narrowed by the user before building: **this does not
create empresas automatically** — the buyer still does the manual signup via
`12-cadastro-publico`, same flow as any other new customer. Hotmart's job here is just: (1) log
every sale event for record-keeping, and (2) deactivate the corresponding empresa on
cancellation/refund/chargeback. The user's own framing was "o hotmart só precisa cumprir os 4
eventos" — i.e. this only needs to handle the 4 purchase-lifecycle events, not the full Hotmart
event catalog (which also has subscription, club, and abandonment events this project has no use
for).

- **The 4 events**: `PURCHASE_APPROVED`, `PURCHASE_CANCELED`, `PURCHASE_REFUNDED`,
  `PURCHASE_CHARGEBACK` — these are the exact strings Hotmart's webhook v2.0.0 payload puts in its
  top-level `event` field. Any other event value reaching this endpoint (shouldn't happen if the
  Hotmart panel is configured to send only these 4 — see setup steps below, but defensively
  handled anyway) is acknowledged with `200 {"sucesso":true,"ignorado":true}` and not written to
  the database — Hotmart retries on non-2xx, so unrecognized events still get acked to avoid
  useless retry traffic.
- **Auth**: unlike `12-cadastro-publico`, this endpoint **is** authenticated — Hotmart's payload
  carries a `X-HOTMART-HOTTOK` request header (confirmed via Hotmart's own docs/help articles: the
  hottok is account-specific and always sent as that header, not a JSON body field — don't
  "helpfully" move this check into the body). Uses the exact same n8n mechanism as `11-onboarding`:
  webhook node `authentication: "headerAuth"` against an `httpHeaderAuth` credential (`Hotmart -
  app_financeiro`, id `b0f725B6MXursgE6`), checked by n8n itself before the workflow even runs — no
  custom node needed, same "credential, not env var, not hardcoded" rule as everywhere else in this
  project.
- **Was fail-closed by design until the real HOTTOK was wired in** (now done, 2026-09-21): the
  credential was first created with a random placeholder value, and every request got `403` until
  it was updated. Confirmed by testing at that point: both a missing header and a wrong-value
  header returned `403` identically. Once the user registered the webhook in Hotmart's panel and
  handed over the real HOTTOK, `PATCH /api/v1/credentials/b0f725B6MXursgE6` (with
  `data: {name: "X-HOTMART-HOTTOK", value: <real HOTTOK>}`) updated it in place — no delete+recreate
  needed, n8n's public API does support credential `PATCH`. Real value is recorded in `.env` as
  `hotmart_hottok:` (2026-09-21), same as every other secret in this project.
- **Hotmart panel setup — done** (2026-09-21). The account's HOTTOK (given by the user) came from
  the Webhook tool's own **Autenticação** tab — account-wide, exists independently of any specific
  webhook subscription, which is why having it in hand didn't initially mean a webhook existed
  (the user's own confusion that kicked off this whole verification: "não estou vendo nenhum
  webhook configurado"). The actual subscription (**Minhas configurações** tab, separate from
  Autenticação) was empty — confirmed live (only 2 unrelated configs existed, for other projects on
  this shared n8n instance: `app_agendamento - assinatura`, `Jogo Biblico - autenticacao`). Created
  via Claude in Chrome (the user was already logged in) — Ferramentas → Webhook → Cadastrar
  Webhook → name `app_financeiro - vendas`, produto `app_financeiro`, URL
  `https://n8n.engenhariadedadosn8n.shop/webhook/financeiro/hotmart`, versão `2.0.0`, the 4 events
  above only (verified nothing else got checked before saving).
- **Payload parsing verified against Hotmart's own real test traffic, not just synthetic
  payloads** (2026-09-21) — used the **"Enviar teste de configuração"** button Hotmart shows right
  after saving a webhook, which sends real Hotmart-generated events (transaction
  `HP16015479281022`, a canned test buyer/product) for all 4 configured events. Hotmart's own
  **Histórico** tab showed `200 - Processado` for all 4. Cross-checked directly in Supabase:
  all 4 rows landed in `hotmart_eventos` with every field correctly parsed (`produto`, `comprador_
  nome`/`email`, `valor: 1500.00`) — confirms `Extrair Evento`'s field paths
  (`body.data.buyer.{email,name}`, `body.data.purchase.{transaction,price.value}`,
  `body.data.product.name`) match Hotmart's actual v2.0.0 payload shape exactly, not just the
  documented one. `empresa_id` was `null` on all 4 (expected — no empresa exists with the test
  buyer's e-mail).
- **`hotmart_eventos` table** (`supabase/schema.sql`) — append-only audit log, one row per (evento,
  transacao_hotmart) pair (`unique(transacao_hotmart, evento)`, checked via a
  query-then-insert `Verificar Duplicado (Supabase)` → `Ja Registrado?` step before insert, same
  pattern as `12-cadastro-publico`'s slug-availability check) — protects against Hotmart's
  documented at-least-once delivery (it can resend the same event). `payload` (`jsonb`) keeps the
  full raw webhook body for audit/debugging regardless of how well the parsed columns hold up.
  `empresa_id` is nullable and resolved by matching `comprador_email` against `empresas.email` —
  **will be null for most `PURCHASE_APPROVED` events** (the buyer hasn't signed up yet at purchase
  time) and is only expected to resolve by the time a cancellation/refund/chargeback arrives, if
  ever. RLS enabled with no policies, same as every other table (service_role bypasses it; that's
  fine, n8n is the only writer).
- **Deactivation logic**: on `PURCHASE_CANCELED`/`PURCHASE_REFUNDED`/`PURCHASE_CHARGEBACK`, if
  `empresa_id` resolved (i.e. the buyer had already signed up with the same e-mail as the Hotmart
  purchase), `Desativar Empresa (Supabase)` sets that empresa's `ativo = false`. **Known
  limitation, accepted by design**: this only works if the buyer's signup e-mail matches their
  Hotmart purchase e-mail exactly — no other correlation exists (no shared account id between
  Hotmart and this app). A buyer who signs up with a different e-mail than they bought with won't
  be caught by a later refund/chargeback.
- **`ativo = false` already blocks access — no changes needed to the other 10 workflows.**
  Initially assumed (wrongly, before actually re-reading the deployed JSON) that `buildAuthPrefix()`
  didn't check `ativo` and that blocking access would require touching all 10 workflows the same
  way the matriz/filial work did. Re-checking the actual node — `Resolver Empresa`, the very first
  Supabase lookup in the shared prefix — shows its filter is already `access_token eq AND ativo eq
  true`, in every one of the 10 workflows (confirmed identical across all of them, same
  `buildAuthPrefix()` origin). So a deactivated empresa's `access_token` already fails to resolve
  at all — `Checar Empresa Token` sees zero rows and returns `{encontrada:false}`, same 401 path as
  a wrong token. **Verified live** (2026-09-21): created a disposable test empresa directly via
  SQL, confirmed `listar-categorias` with its token returned `200` while `ativo=true`, flipped it
  to `ativo=false` via SQL, same token then got `401 "Token de acesso invalido"` from the same
  endpoint — then deleted the test empresa. No code changed for this; it was already correct.
- **Full end-to-end verification, 2026-09-21** (real HOTTOK, synthetic but shape-accurate
  payloads, all test data cleaned up via SQL afterward — same pattern used everywhere else in this
  project): a `PURCHASE_APPROVED` event landed correctly in `hotmart_eventos` with every field
  parsed (evento, status, transacao_hotmart, produto, comprador_nome/email, valor); resending the
  identical event returned `{"sucesso":true,"duplicado":true}` and did not create a second row;
  a `PURCHASE_CANCELED` event against a disposable empresa sharing the buyer's e-mail resolved
  `empresa_id` correctly, flipped `ativo` to `false`, and that empresa's `access_token` immediately
  started returning `401` on an unrelated endpoint (`listar-categorias`) — confirming the whole
  chain (webhook → dedupe → e-mail match → deactivation → auth enforcement) works, not just each
  piece in isolation. Combined with Hotmart's own real test traffic (previous bullet), every stage
  of this integration has now been exercised end-to-end. **No remaining known gap** — the only
  thing left is watching `hotmart_eventos` after the first genuine paying customer, purely as a
  sanity check, not because anything is expected to be broken.

### Matriz/filial

Added 2026-09-15, after the user asked specifically for "my empresa can see all its branches"
and confirmed the tradeoffs (touches every workflow; negligible perf cost — one extra indexed
lookup, only on requests that actually specify an override). Two-level only: `empresas.matriz_id`
(nullable self-FK) — null means independent or *is* a matriz; set means "is a filial of that row."
A filial cannot itself have filiais (enforced in `11-onboarding`'s `Checar Matriz` node, not by a
DB constraint — checks the target's own `matriz_id is null` before allowing it to be used as a
new empresa's matriz).

**How a matriz acts on a filial's behalf**: its own `access_token` stays the single credential
(no separate "matriz mode" token). Any request to any of the 10 `buildAuthPrefix()` workflows can
include `empresa_id` (body field on POST, query param on GET) naming a *different* empresa than
the one the token resolves to. The extended prefix (in `n8n_lib.mjs`, replacing the old
token-only version):

```
Token Presente? →(false) Responder Token Ausente (401)
  →(true) Resolver Empresa (by access_token) → Checar Empresa Token (Code: {empresa_id, empresa: <full row>})
  → Empresa Encontrada? →(false) Responder Token Invalido (401)
    →(true) Determinar Alvo (Code: reads body/query.empresa_id; if absent or === token's own id,
             {precisaVerificar:false, empresa_id: token's, empresa: token's row};
             else {precisaVerificar:true, empresa_id_alvo, empresa_token_id})
    → Precisa Verificar Alvo? →(true, index 0) Resolver Empresa Alvo (by id+ativo)
        → Checar Permissao Filial (Code: permitido = alvo.matriz_id === empresa_token_id)
        → Permitido? →(true) Checar Empresa   →(false) Responder Sem Permissao (403)
      →(false, index 1) Checar Empresa   ← both paths converge here
```

- **The convergence trick**: the final node is deliberately named `Checar Empresa` — same name
  the old (pre-matriz) prefix used for token resolution — specifically so every downstream
  workflow's existing `$('Checar Empresa').first().json.empresa_id` (and now, other fields too;
  see below) keeps working with **zero changes to the 10 individual workflow build scripts**. Only
  `n8n_lib.mjs` changed; re-running every script picked up the new prefix automatically. This is
  why the token-resolution step itself got renamed to `Checar Empresa Token` — freeing up
  `Checar Empresa` to mean "the final resolved empresa for this request" instead of "the token's
  empresa." `Checar Empresa`'s body is now just `{ encontrada: true, empresa_id: $json.empresa_id,
  ...$json.empresa }` — it spreads the *entire resolved empresa row* through, not just the id, so
  anything downstream that wants `nome`/`moeda`/`slug`/etc. of whichever empresa is actually being
  acted on can read it from the same node it already references (used by `10-empresa-info`).
  Fan-in (two different IF branches both targeting the same node name) is a normal, supported n8n
  pattern here — exactly one branch fires per request since they're mutually exclusive, so
  `Checar Empresa` runs exactly once regardless of which path was taken.
- **Bug caught during this work, now fixed**: n8n IF-node output index 0 is the *true* branch,
  index 1 is *false* (confirmed and relied on throughout this project). The first version of
  `Precisa Verificar Alvo?`'s wiring had this backwards — index 0 (true, "needs verification") was
  wired to `Checar Empresa` (skip) and index 1 (false, "no override") was wired to `Resolver
  Empresa Alvo` (go verify), which crashed *every* request, including ones with no override at
  all, on `invalid input syntax for type bigint: "undefined"` (from `empresa_id_alvo` being
  undefined). Caught immediately by testing (`empresa-info` and `listar-categorias` both returned
  HTTP 200 with an empty body — silent-looking failure, only visible via `GET
  /api/v1/executions/{id}?includeData=true`'s `resultData.error`, not from the HTTP response
  itself). The exact same inversion was independently made in `11-onboarding`'s new `Tem Matriz?`
  IF node and fixed the same way. **If you add a new IF node to this codebase, double-check which
  index is wired to which branch before assuming it's right** — this bug produced no error at the
  HTTP layer, only in the n8n execution log.
- **Permission check is per-request, not cached**: every call re-verifies `alvo.matriz_id ===
  token's empresa_id` against the live DB row — a filial removed from a matriz (if that ever
  becomes possible; no workflow does it today) would lose matriz access on the very next request,
  no token rotation needed.
- **Security properties verified by testing** (all with real created-then-deleted matriz/filial
  pairs, not just read-through of the logic): matriz token + filial's `empresa_id` → succeeds,
  writes land on the filial (confirmed by then reading them back with the *filial's own* token);
  unrelated empresa's token + filial's `empresa_id` → 403; filial's own token + its matriz's
  `empresa_id` → 403 (a filial is never anyone's matriz); matriz token + a totally unrelated
  empresa's `empresa_id` → 403; matriz token + its *own* `empresa_id` explicitly → identical to
  omitting it entirely (no-op case, confirmed working).
- **`10-empresa-info`'s `filiais` list** is what the frontend's switcher renders — see "Matriz
  switcher" under Frontend below.

### Frontend (`frontend/index.html`)

Single static file, vanilla JS, Tailwind via CDN, no build step. Gated behind a token screen
(`#appGate`, hidden/shown via the `hidden` Tailwind class, never real navigation) — see "Auth"
below for how the token itself works; nothing else in the page loads until `iniciarApp()` runs.
All API calls go through one `api(path, {method, query, body})` helper in the `CONFIG.API_BASE` =
`https://n8n.engenhariadedadosn8n.shop/webhook/financeiro` namespace, which attaches the stored
token as the `X-Empresa-Token` header on every call automatically — no call site needs to remember
auth, and none of them send `slug` anywhere (there's nothing left in this project that reads it).
`api()` accepts an `empresaId` option that, when passed, overrides `state.empresaAtivaId` for
*that one call only* — attached as `empresa_id` (query for GET, body for POST). Without it, falls
back to `state.empresaAtivaId`. This explicit-override-beats-shared-state design is deliberate:
see the "no shared-mutable-state race" note below.

**Matriz multi-select switcher** (extended 2026-09-15 from an earlier single-select version — the
user explicitly asked to view several empresas' data *combined*, not just switch one at a time).
State: `state.empresaHome` (`{id, nome}`, captured once from the token's own identity, never
changes), `state.empresasDisponiveis` (`[{id, nome}]` = home + every filial, constant per
session), `state.empresasSelecionadasIds` (array, **always ≥ 1** — enforced in the checkbox
handler, which silently re-checks a box if unchecking it would leave zero selected), and
`state.empresaAtivaId` (only meaningful — and only set — when exactly one id is selected; `null`
whenever 2+ are, which is what forces every multi-fetch loop to pass `empresaId` explicitly rather
than accidentally relying on stale shared state).

- **UI**: `#botaoSeletorEmpresa` (hidden unless `empresasDisponiveis.length > 1`) toggles
  `#painelSeletorEmpresa`, a checkbox list (one per available empresa, "(própria)" suffix on
  home). A document-level click listener closes the panel on any click outside it —
  **when testing this by driving the page programmatically, close the panel (click elsewhere)
  before clicking anything else in the header/nav**, since the open panel visually overlaps that
  area and a coordinate-based click can land on a checkbox instead of, say, the "Resumo" tab
  (this happened during testing — not a bug, just a reason to prefer `find`/ref-based clicks or an
  explicit close-panel step over blind coordinates here).
- **Single selected (the common case, and the only case for any empresa with no filiais)**:
  behavior is unchanged from before this feature existed — `state.empresaAtivaId` is set, one
  `empresa-info` call populates `state.empresa` and the header (nome/slug), and
  `[data-form-empresa-unica]`-marked elements (the lançamento form, and the categoria/conta
  creation forms — see below) are visible.
- **2+ selected → combined view, read-only**: `state.empresaAtivaId` is set to `null`;
  `#avisoMultiEmpresa` ("visualização somada... selecione só uma pra adicionar") and
  `#colEmpresaHeader` (an extra "Empresa" column in the lançamentos table) become visible; every
  `[data-form-empresa-unica]` element (lançamento form + both cadastro forms in Categorias &
  Contas) is hidden — creating a new row while 2+ empresas are selected is deliberately not
  supported, since which empresa it would belong to is ambiguous. `carregarCategorias()`,
  `carregarContas()`, and `carregarTransacoes()` each loop over `empresasSelecionadasIds`, calling
  `api(path, { empresaId: id })` once per id and concatenating the results (tagging each
  transação with `_empresaId` for the "Empresa" column and for `excluir-transacao`, which needs to
  know which empresa a given row belongs to once `state.empresaAtivaId` is no longer reliable).
  `carregarResumo()` does the same per-empresa loop and **sums** `totais` client-side, prefixes
  each `saldo_por_conta`/`por_categoria` row with the empresa's nome (own + filiais share one flat
  `contas`/`categorias` id space — Postgres `identity` columns are global per table, not
  per-empresa, so no id collisions are possible when merging — but nomes like "Caixa" or "Vendas"
  very plausibly repeat across companies, hence the prefix). Totals are summed **per moeda**
  (`totais_por_moeda`), never across currencies — see "Moeda por conta" below.
- **No shared-mutable-state race**: the multi-fetch loops inside `carregarCategorias()` /
  `carregarContas()` / `carregarTransacoes()` / `carregarResumo()` run under `Promise.all` (or
  sequential `await` in a loop) — if `empresaId` were threaded through a shared field like the old
  single-select `state.empresaAtivaId` instead of passed as an explicit `api()` option, concurrent
  calls could read each other's in-flight mutation and attach the wrong empresa_id to a request.
  This is *why* `api()` grew the explicit `empresaId` parameter during this change rather than
  reusing the existing shared-state mechanism for multi-select too.
- **Persistence**: `localStorage` key `financeiro_empresa_ativa_id` now stores a JSON array of
  ids (was a single number before this change — `getEmpresasSelecionadasSalvas()` tolerates a lone
  number for backward compatibility, treating it as a 1-element array). `carregarEmpresa()` on
  boot filters the saved array down to ids that are still in the fresh `empresasDisponiveis` list
  (handles a filial being unlinked since last visit, *and* a completely different token logging in
  on the same browser leaving behind a saved selection that means nothing to it — confirmed by
  testing both). If filtering leaves zero valid ids, falls back to `[home.id]`. `clearToken()`
  (logout) also clears this key.

**"Copiar categorias da matriz"** (2026-12-30, `#btnCopiarCategorias`): frontend-only, no new workflow.
Visible only when a matriz token has exactly one filial selected. Reads both lists, then calls
`criar-categoria` with an explicit `empresaId` for each (tipo, nome) the filial lacks, 4 at a time;
a partial failure is resumed by clicking again. One-off copy: later renames in the matriz don't
propagate. Verified in a browser against disposable empresas (copy, repeat, partial failure, filial token).

Client-side joins: `state.categorias`/`state.contas` are loaded once on boot and looked up by id
(`nomeCategoria()`/`nomeConta()`) to render names in the lançamentos table and resumo — the backend
returns bare `categoria_id`/`conta_id` on every transação, by design (`listar-transacoes` doesn't
join). If `criar-categoria`/`criar-conta` are called from elsewhere, the frontend's cached lists go
stale until next reload — there's no realtime sync.

Deletion uses a native `confirm()` before calling `excluir-transacao` — fine for a real user, but
means this page **cannot be driven through Claude in Chrome (or similar) past that point**: clicking
excluir blocks the tab on a modal dialog. Test deletes against the API directly (`curl`) instead of
through the UI.

Verified live (2026-09-15, server via `python -m http.server` — `file://` doesn't work here since
Chrome's `null` origin still needs the webhook's fetch calls to succeed, which local static-file
serving avoids relying on entirely): empresa header/moeda loaded correctly, created a real
transação through the form (select-filtering by tipo→categoria confirmed working), it appeared in
the table with joined conta/categoria names, Resumo tab's totals and saldo-por-conta matched the
transactions present, Categorias & Contas tab listed seeded data correctly. Also verified after
Fase 4 landed: wrong token shows an inline error and does not store anything, correct token
unlocks and persists across a reload, `?token=...` in the URL logs in and then strips itself from
the address bar, "trocar código de acesso" clears `localStorage` and returns to the gate (its
`.click()` didn't register through a couple of raw-coordinate clicks from the browser-automation
tool during testing — confirmed via direct DOM inspection that this was a click-targeting issue in
that tool, not a bug in the handler, which fired correctly once triggered). Test data was cleaned
up via direct API/SQL calls afterward, not through the UI (see confirm() note above re: deletes).
Also verified after adding public signup: nome→slug auto-fill, duplicate-slug error rendering,
panel toggling both directions, and the full loop (signup → real email received → link → logged
into the freshly-created empresa with its default categorias/conta present).

Also verified after adding the matriz switcher (single-select version, since superseded): switcher
hidden for an empresa with no filiais (`demo`); visible and correctly populated for a matriz;
switching to a filial updates nome/slug/categorias/contas/transacoes all at once and a lançamento
created there lands on the filial (confirmed via the filial's *own* token separately); switching
back shows zero lançamentos (no leak); choice persists across reload; a filial's own token ignores
a stale matriz-scoped `localStorage` value from a prior session.

Also verified after extending to multi-select (real matriz + 2 filiais, each seeded with one
transação): checking a 2nd/3rd box switches into combined view — "N empresas selecionadas" header,
"Empresa" column appears in the lançamentos table with the right name per row, `#avisoMultiEmpresa`
shows and `#cardNovoLancamento`/the two cadastro forms all hide; Resumo's totals summed correctly
(R$100+R$200 receitas = R$300 across two companies, confirmed by direct addition) and
`saldo_por_conta`/`por_categoria` rows carried the right empresa-name prefix per row; unchecking
back down to one selection restored the ordinary single-empresa view (form visible again, no
"Empresa" column). One non-bug caught while testing: with the checkbox panel left open, a
coordinate-based click meant for the "Resumo" tab landed on a checkbox underneath it instead
(unchecked a filial) — confirms the "close the panel first" testing note above; the page's own
click-outside-closes-panel handling was not itself at fault.

### Dashboard (formerly "Resumo" tab)

Renamed and redesigned 2026-09-15 on explicit user request ("como power bi" — style it like a BI
tool), with an explicit "show me before production" ask honored by building a standalone,
data-free mock (`preview_dashboard.html`, scratchpad-only, never committed) rendered via
Claude-in-Chrome screenshots before touching the real file or deploying.

- **Only the visible label changed to "Dashboard"** — `data-tab="resumo"`, `id="tab-resumo"`,
  `carregarResumo()`, `resumoInicio`/`resumoFim`/`btnAtualizarResumo` element ids, and the backend
  `resumo-periodo` endpoint name are all still "resumo" internally, deliberately left alone (no
  reason to touch working, unrelated-to-display internal naming for a label-only rename).
- **Chart.js** (`chart.umd.min.js`, UMD build) loaded from cdnjs, **exact path matters**:
  `https://cdnjs.cloudflare.com/ajax/libs/Chart.js/4.4.0/chart.umd.min.js` — note the capital
  `Chart.js` in the path (lowercase `chart.js` 404s on cdnjs) and pin `4.4.0` specifically (`4.4.4`
  doesn't exist on cdnjs and 404s too) — confirmed by testing both wrong variants failing before
  landing on this one.
- **Layout**: 4 KPI tiles (Receitas, Despesas, Saldo, Lançamentos — each a white card with a
  colored top border: emerald/red/olive/gold) → a donut (Receitas x Despesas) + grouped bar chart
  (Receitas/Despesas per categoria) side by side → a horizontal bar chart (saldo por conta, bar
  turns red instead of olive when a conta's saldo is negative) → the original "Totais por
  categoria" table kept below the charts as the detail view (typical BI pattern: visual summary on
  top, drillable table underneath) — the table itself is unchanged from before this redesign.
- **`totalLancamentos` KPI is a new data need**: `resumo-periodo` doesn't return a transaction
  count, so `carregarResumo()` now also calls `listar-transacoes` (same period query) per selected
  empresa and sums `.length` — one extra API call per empresa in the loop, same "call per empresa,
  concatenate" pattern already used by `carregarCategorias()`/`carregarContas()`/
  `carregarTransacoes()`.
- **Chart instances are tracked in a module-level `graficos` object** (`{receitaDespesa,
  categorias, saldoConta}`) and explicitly `.destroy()`ed before every re-render in
  `carregarResumo()` (via `destruirGrafico()`) — Chart.js throws if you construct a new `Chart` on
  a `<canvas>` that already has one attached, which happens every time this tab is revisited or
  "Atualizar"/a filter change re-runs `carregarResumo()`.
- **Category order and labels** (2026-12-30): category lists, the chart and the detail table all sort
  with `compararNomeCategoria()` (numeric, chart-of-accounts order; unnumbered after, "—" last). The
  chart axis shows only the number (`rotuloCurtoCategoria()`), the tooltip the full name.
- **Colors reuse the existing palette + semantic conventions**, not new ones: `CORES.receita`
  (`#059669`, matches the existing `emerald` badges) and `CORES.despesa` (`#dc2626`, matches
  existing `red` badges) for anything receita/despesa-coded, `CORES.primaria` (`#1E3A2F`) for
  neutral/positive bars (saldo por conta), `CORES.dourado` (`#D4AF37`) only on the Lançamentos KPI
  tile's top border — consistent with the "gold used surgically" rule from the color palette
  change above.
- Verified against live data (2026-09-28, during the Supabase migration): KPIs/charts matched the
  real lançamentos, and the combined matriz+filial view summed correctly. **Bug found and fixed
  then**: changing the empresa selection while the Dashboard tab was already open didn't reload
  it (`recarregarTudo()` only reloaded categorias/contas/transações; `carregarResumo()` ran only on
  tab click / "Atualizar") — `recarregarTudo()` now also calls `carregarResumo()` when
  `#tab-resumo` is the active panel.

### Color palette

Changed 2026-09-15 from the earlier professional navy theme (slate-800/900) to a luxury
wealth-management palette, on explicit user request with 4 exact hex values — applied via Tailwind
arbitrary-value classes (`bg-[#...]`, `text-[#...]`) since none of these map to a stock Tailwind
color:
- **Primary** (`#1E3A2F`, dark olive green) — every primary action button (`Entrar`, `Cadastrar`,
  `Adicionar`, the categoria/conta `+` buttons), `hover:bg-[#16281F]` (a manually darkened shade,
  not a Tailwind-generated one, since arbitrary hex values have no built-in hover scale).
- **Secondary/accent** (`#D4AF37`, champagne gold) — used *only* for the active tab's bottom
  border in `.tab-btn.active` (see the `<style>` block), matching the user's own framing ("usado
  cirurgicamente em detalhes") — deliberately not used anywhere else (no gold buttons/backgrounds).
- **Background** (`#FDFBF7`, soft sand) — `<body>`.
- **Main text** (`#111111`, charcoal) — `<body>` text color plus every heading (`text-slate-900`
  was replaced with this everywhere it appeared).
- **Deliberately left unchanged**: secondary/muted text and borders (`text-slate-500`/`400`,
  `border-slate-200`/`100`) and the semantic receita/despesa colors (`emerald`/`red` for
  income/expense badges and totals) — the user's request specified only these 4 roles, and
  green/red for receita/despesa is a separate semantic convention, not part of the brand palette.
- Verified by rendering the gate screen locally (`python -m http.server` + browser screenshot):
  sand background, olive buttons/heading, charcoal text all confirmed. The authenticated app view
  (`#app`) reuses the exact same Tailwind classes verified on the gate screen, so it wasn't
  re-screenshotted individually.

### Auth (Fase 4 — done)

**Token per empresa**, not Supabase Auth — chosen because nothing in this project implies
multiple, individually-logged-in employees per empresa; it's "the company's owner (or the 1-2
people who use this) has the company's access credential," closer to an API key than a user
account. Revisit toward Supabase Auth only if per-user login/audit trail becomes an actual
requirement — that's a bigger rework (login/signup UI, password reset, a user↔empresa link table,
JWT verification in every workflow instead of one header check), not a tweak of this scheme.

How it works end to end:
- `empresas.access_token` (`text not null unique`) is the **only** thing any workflow uses to
  resolve the empresa — see the "superseded" note under Tenant identification above. Generated as
  `XXXX-XXXX-XXXX` (12 chars, since 2026-12-30; older ones are `fin_` + 32 hex and stay valid; the backend matches exactly, the frontend's `normalizarCodigo()` fixes case and dashes before sending); `11-onboarding` (Fase 5) generates a fresh one for every new
  empresa automatically — there's still no rotation workflow for an *existing* empresa's token
  (see "known gaps" below).
- The frontend sends it as the `X-Empresa-Token` header on every request (see "Frontend" above).
  It's captured once via the `#appGate` screen (typed in, or via `?token=...` in a URL you hand
  the client), stored in `localStorage` (key `financeiro_access_token`), and reused until
  "trocar código de acesso" clears it.
- Every workflow's shared auth prefix responds **401** (not 404) for both "no header sent" and
  "header doesn't match any empresa" — deliberately not distinguishing the two in the response
  message content beyond "ausente" vs "invalido", so a caller can't use the error to enumerate
  valid tokens.
- **Verified as the actual acceptance test from the plan** ("empresa A não consegue, nem trocando
  o slug, ver dados da empresa B"): created a second empresa with its own token, called
  `criar-transacao` using empresa A's token while also sending `"slug": "empresab"` in the body —
  the transaction was created under empresa A (`empresa_id` from the token), not B. `slug` in a
  request body/query is now inert.
- **Still not done / known gaps**: no rotation or revocation workflow (only a direct SQL
  `update empresas set access_token = ...`); no rate limiting on the token check itself (a brute
  force against `access_token` isn't mitigated beyond the token's own entropy); the token is a
  bearer credential with no expiry — treat leaking one as equivalent to leaking that empresa's
  data, same as an API key.

### Explicitly out of scope for v1 (Fase 6)

Bank statement import (OFX/CSV) — `transacoes.origem` (`manual`/`importado`) already exists for
this. Also out of scope: recurring transactions, billing/plan limits.

## Shared n8n instance

The n8n instance (`n8n.engenhariadedadosn8n.shop`) hosts workflows for several unrelated
projects/experiments, not just this one — expect `GET /api/v1/workflows` to return 50+ entries
with no relation to app_financeiro. Everything belonging to this project is namespaced to avoid
collisions:
- **Webhook paths** all start with `financeiro/` (e.g. `financeiro/criar-transacao`).
- **Workflow names** in the n8n UI are prefixed `financeiro - ...`.
- **Supabase credential** is a dedicated one named `Supabase - app_financeiro` (n8n credential id
  `aYsNFdB5mXwMqYVO`), pointed at this project's own Supabase project
  (`zzykcphkqgrpwdibwlov.supabase.co`) via its `service_role` key. **Do not** reuse the credentials
  named `Supabase account` / `Supabase account 2` on this n8n instance — those belong to other
  projects' Supabase databases (confirmed by testing: reusing the wrong one is a real cross-project
  data leak, not just a naming mixup).
- **Admin credential** `Admin - app_financeiro onboarding` (`httpHeaderAuth`, id
  `0Ge9oeKKwekA6ZI3`) guards only `11-onboarding` — see that workflow's entry above.
- **Hotmart credential** `Hotmart - app_financeiro` (`httpHeaderAuth`, id `b0f725B6MXursgE6`)
  guards only `13-hotmart-vendas` — see "Integração Hotmart" above; currently holds a placeholder
  value, not the real HOTTOK yet.
- No `$env.*` variables are used by these workflows (unlike some other workflows on this instance)
  — every value they need comes from the webhook payload or the credential above, so nothing
  requires editing the shared n8n container's environment.

## Deployment

This directory is its **own git repo** (`git init` run directly inside `App_Financeiro/`, not part
of the outer `workpace` repo — same pattern `App_Agendamento` already uses, see its own nested
`.git`), pushed to `github.com/cepsilva29-gif/app-financeiro`.

- **Repo is public, deliberately.** This Easypanel instance's GitHub integration can only pull
  **public** repos (no GitHub App installed — confirmed by testing: `services.app.updateSourceGithub`
  against a private repo fails with `"Cannot find public repository and your Github token is
  invalid"`). Matches the existing `app-agendamento-salao` setup. There is no real secret in this
  repo's tracked files (`.env` is git-ignored, n8n workflow JSON references credentials by
  id/name only, never by value) — going public was a deliberate, user-confirmed tradeoff, not an
  oversight.
- **Easypanel** (same instance as the n8n container, `179.197.233.123:3000`, project
  `app_financeiro`, service `frontend`): builds from this repo's `frontend/` path (`Dockerfile` →
  `nginx:alpine` serving the static SPA), source type `github`, `ref: master`. Configured via the
  Easypanel tRPC API (`POST /api/trpc/<router>.<procedure>`, bearer token from
  `POST /api/trpc/auth.login` with the Easypanel `USUARIO`/`SENHA` in `.env`) — same
  login-then-bearer-token pattern as documented for `App_Agendamento`'s Easypanel work; no browser
  login was used. `services.app.createService` (not documented anywhere findable in the panel's
  own JS bundle, unlike every other procedure used in this project — found by guessing the obvious
  name and it worked first try) creates a service; `services.app.updateSourceGithub` points it at
  a repo; `services.app.deployService` triggers a build. `autoDeploy: true` was set on the source,
  but per `App_Agendamento`'s own notes that flag doesn't reliably persist/apply — don't assume a
  `git push` alone redeploys; call `deployService` (or re-check `inspectService`'s `commit.sha`
  against the repo's latest) after pushing.
- **Live URL**: `https://app_financeiro-frontend.y7ycus.easypanel.host/` — Easypanel's own
  managed subdomain (created via `domains.createDomain` with `certificateResolver: ""`, no
  external DNS needed; this is why bringing the service up didn't require touching Cloudflare).
  Verified live in a real browser: gate screen renders, matches local testing exactly.
- **Custom domain live**: `https://financeiro.engenhariadedadosn8n.shop/` — Cloudflare A record
  (`→ 179.197.233.123`) plus a matching `domains.createDomain` entry in Easypanel for the
  `frontend` service. Both of those DNS/domain steps are **behind an explicit-confirmation gate in
  this environment** and were done by the user directly (in the Cloudflare and Easypanel dashboards
  — not by an API call from this session), after being given exact click-by-click instructions.
  One detail that diverges from every other subdomain on this zone: this record's Cloudflare proxy
  is **on** (orange cloud) — every other `*.engenhariadedadosn8n.shop` record is "DNS only". It
  still resolves and serves correctly (verified via `curl --resolve` against Cloudflare's edge IP
  and confirmed in a real browser), so this isn't broken, just inconsistent with the zone's usual
  pattern — worth knowing if a future cert/routing issue only affects this one domain and not the
  others, since proxied traffic terminates TLS at Cloudflare's edge rather than passing straight
  through to Traefik. `domains.listDomains` for this service now lists both this and the
  `y7ycus.easypanel.host` domain.
- Making the GitHub repo public was **also** behind an explicit-confirmation gate (a private→public
  visibility flip reads as a potential data-exposure action) — it happened only after the user was
  asked directly and said yes. Don't flip a repo's visibility without that same explicit ask.

## Working with this repo

- **This directory is its own git repo** (see "Deployment" above) — it is *also* physically nested
  inside the parent `workpace` directory, which is a *separate, unrelated* git repo shared with
  sibling projects. Two independent `.git` histories, one inside the other; `App_Financeiro/`'s own
  history is what matters for this project, `workpace`'s only sees it (if at all) as an opaque
  directory. Don't confuse `git status`/`git log` output from one with the other — always confirm
  which repo a shell is actually in before trusting its output.
- **`.env` in this directory holds real, live infrastructure credentials** (Hostinger, Easypanel,
  Cloudflare, Supabase, n8n — including a Supabase Management API personal access token and this
  project's n8n API key) — not placeholders. It's excluded via `.gitignore`; never remove that
  entry or commit a real `.env`. Use `.env.example` as the template for what variables are
  expected, without real values.
- **Applying schema changes**: there's no local Postgres/CLI — `supabase/schema.sql` was applied to
  the live project via the Supabase Management API (`POST
  /v1/projects/zzykcphkqgrpwdibwlov/database/query`) using the `token:` (personal access token,
  `sbp_...`) in `.env`, not a direct psql connection (no DB password is stored there — the
  `postgresql://postgres:[YOUR-PASSWORD]@...` line is an unfilled placeholder). Future schema
  changes: write the migration SQL, run it the same way, and append it to `schema.sql` (or start a
  `supabase/migrations/` folder if changes get more frequent than that).
- **Editing/adding n8n workflows**: same Management-API-style approach — no browser login is used
  to manage this n8n instance; workflows are created/activated via its REST API
  (`X-N8N-API-KEY` header, the `api n8n:` token in `.env`) using `POST /api/v1/workflows` +
  `POST /api/v1/workflows/{id}/activate` (PATCHing an active workflow in place does **not**
  reliably reload it — create a new version and activate it instead). After confirming a workflow
  behaves correctly via a live webhook call, export the clean `{name, nodes, connections,
  settings}` shape into `n8n-workflows/` so the JSON in this repo stays the source of truth
  alongside what's actually deployed.
- No package manager, build step, tests, or lint config — expect this to stay that way: static
  frontend files, n8n workflow JSON as the backend source of truth. "Testing" a workflow change
  means creating/activating it via the API and exercising it end-to-end with `curl` against the
  real webhook (→ row appears in Supabase → response matches expectation) — that's how every
  workflow in `n8n-workflows/` was actually validated, including the cross-tenant-rejection cases.
