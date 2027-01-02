-- 20270102150000_posting_keys_and_chart_owner.sql
--
-- ONE FILE. THE RUNNER OWNS THE TRANSACTION, NOT THIS FILE.
--
-- The runner is the Supabase CLI. `db-gates.yml:58` runs `npx --yes supabase@2 db reset --yes`,
-- which is a FLOATING range, not a pinned version. Measured on 2 Jan 2027 in this environment:
--   npx --yes supabase@2 --version  ->  2.122.1   (the CLI also prints "v3.8.0 available")
-- The trace below is for 2.122.1, the version `@2` resolved to on that date. If the range resolves
-- to a different version later, this trace has to be redone - it is dated, not permanent.
--
--   supabase/cli@v2.122.1 · apps/cli-go/pkg/migration/apply.go:72
--     -> migration.ExecBatch(ctx, conn)
--   supabase/cli@v2.122.1 · apps/cli-go/pkg/migration/file.go:154
--     -> conn.PgConn().ExecBatch(ctx, batch).ReadAll()
--   supabase/cli@v2.122.1 · apps/cli-go/go.mod pins github.com/jackc/pgconn v1.14.3, whose
--   pgconn.go:1764 says:
--     "ExecBatch executes all the queries in batch in a single round-trip. Execution is implicitly
--      transactional unless a transaction is already in progress or SQL contains transaction
--      control statements."
--
-- So the file must NOT carry BEGIN/COMMIT: a COMMIT inside the file turns off the implicit
-- transaction and commits early, which is the opposite of atomicity. Whether this file is applied
-- as one transaction is the runner's decision and this file cannot check it: the CLI batch is
-- implicitly transactional, `psql -f` without `-1` is not. The file makes no cross-file atomicity
-- claim. The one place it claims no gap is the guard block in section 1, where the trigger and the
-- constraint drop are one statement - that holds on any runner. Between statements, the gap is the
-- runner's.
--
-- WHAT WAS MEASURED LOCALLY, AND WHAT WAS NOT: atomicity was measured with `psql
-- --single-transaction`, a local client that owns the transaction - it is not the CLI and it is
-- not the published database. `supabase_migrations.schema_migrations` does not exist in the local
-- build at all (the local builder applies files with psql). Searching the repository for this
-- version is not a check of the applied-migration log: the version is absent from main and from the
-- 59 open pull requests, and the applied-migration log on the published database is NOT measured -
-- this agent has no access to it.
--
-- SCOPE (two writes, both in this file; section numbers below follow the index at section 1)
--   * every chart account with no owner is given the default company - section 0;
--   * a newly provisioned company gets an account for every posting key the code calls -
--     sections 1 to 5.
--
-- WHAT IT DOES NOT DO, deliberately, because each is a separate accounting decision:
--   * it does not re-point an existing key: a company whose SALES_DISCOUNT sits on 4100 keeps it
--     on 4100, and one whose INVENTORY sits on 1.1.4 keeps it there. Moving either changes where
--     money posts for companies already trading. The list below names what a NEW company gets.
--   * it deletes no account and moves no balance.
--   * it does not touch ensure_logistics_posting_accounts or the provisioning body.
--
-- MEASURED ON A CLEAN BUILD FROM main 53d740a9: 27 ownerless accounts; provisioning seeded five
-- keys (INVENTORY, VAT_RECEIVABLE, GR_IR_CLEARING, PURCHASE_DISCOUNT, SALES_RETURNS), so a sales
-- invoice, a payment, an expense and a delivery all failed after provisioning reported success.
-- posting_account_map_key_chk allowed fourteen keys and the seed inserts a fifteenth, so the seed
-- raised "violates check constraint posting_account_map_key_chk" every time.
--
-- BEFORE YOU APPLY THIS: three things it changes for everything else that runs.
--
--   * THE LOCK, AND WHAT IT DEPENDS ON. `alter table public.posting_account_map drop constraint`
--     takes ACCESS EXCLUSIVE on that table. How long it holds it is not this file's to promise: a
--     runner that applies the file in one transaction holds it until the end of the file, a runner
--     that applies statement by statement (psql -f without -1) releases it at the end of the
--     statement. The ordering that keeps the table guarded does not depend on either: the trigger
--     is created and the constraint dropped inside one DO block, which is one statement, so the
--     table is never unguarded - it is guarded twice for the length of that block. Apply it in a
--     quiet window, not during a posting run.
--
--   * THE FILE IS ONLY ATOMIC IF THE RUNNER MAKES IT SO. Nothing here opens a transaction. If the
--     runner applies statement by statement and the file fails after the rename but before the
--     wrapper exists, the database is left with provision_tenant_core_impl and no
--     provision_tenant_core - provisioning gone, not broken loudly. On a transactional runner the
--     whole file rolls back. Check which one you have before applying; the file cannot check it.
--
--   * EVERY INSERT INTO public.tenants IS COMPLETED NOW. The deferred constraint trigger seeds the
--     fifteen keys and, through private.posting_accounts_chart, the fourteen ROOT accounts those
--     keys name. It does not build a chart: no hierarchy, no parent links, nothing beyond those
--     fourteen codes. A company inserted by any path ends with the fifteen keys on the accounts the
--     list names, and the assert verifies that at commit. Any fixture, test or migration that
--     inserts a company will see fourteen accounts and fifteen map rows it did not create, and any
--     test that compares an account count or a map count will see different numbers. A company that
--     inserts its own chart keeps its own accounts: the helper adds only the codes it does not
--     find, never moves or deletes one, and never sets parent_id.
--
-- ONE LIST. The fifteen pairs live in private.posting_key_account and nowhere else in this file:
-- the guard on public.posting_account_map reads it, the chart helper reads it, the seed reads it,
-- the assert reads it.
--
-- Fifteen keys, fourteen account codes. One code carries two keys: 2.1.5 (GR_IR and
-- GR_IR_CLEARING - the same transit account seen from two sides). The assert names that share and
-- refuses any other.
--
-- TWO MAPPINGS FOLLOW main, NOT THE FIRST DRAFT OF THIS FILE: INVENTORY on 1140 (the inventory
-- account the standard chart carries) and SALES_RETURNS on 4120 (its own contra-revenue account,
-- which 20270101211500 re-points it to). The first draft named 1.1.4 and 4100; measured on a clean
-- build it gave every company a second inventory account and posted sales returns to revenue.
--
-- private.provision_tenant_core is RENAMED to private.provision_tenant_core_impl - the body,
-- whatever the published database says it is, stays exactly as it is - and a thin wrapper takes
-- the name: run the impl, seed, assert, return the impl's own report.


-- ---------------------------------------------------------------------------
-- 0. Ownerless chart accounts get the default company
-- ---------------------------------------------------------------------------
-- The standard chart is seeded once, in 20260203063444:261, by an INSERT whose column list has no
-- tenant_id at all - the table was created in that same migration, before multi-tenancy, and the
-- column arrived later as nullable (20260204082321). No migration ever filled it in.
--
-- Measured on a clean build from main 53d740a9: 27 rows with tenant_id IS NULL. Any posting run as
-- a signed-in user against those rows fails with NOT_FOUND from recalc_account_balance, because the
-- row has no company to check the balance against. The published database has 0 of them (measured
-- 2 Jan 2027), so on a database that already has an owner for every account this section does
-- nothing.

do $chart_owner$
declare
  _default_company uuid := 'a0000000-0000-0000-0000-000000000001';
  _ownerless integer;
  _filled integer;
begin
  select count(*) into _ownerless from public.chart_of_accounts where tenant_id is null;
  raise notice 'CHART_OWNER ownerless_before=%', _ownerless;

  if _ownerless = 0 then
    return;
  end if;

  if not exists (select 1 from public.tenants where id = _default_company) then
    raise exception 'CHART_OWNER_NO_DEFAULT: % account(s) have no owner and the default company % does not exist - refusing to guess an owner', _ownerless, _default_company;
  end if;

  update public.chart_of_accounts set tenant_id = _default_company where tenant_id is null;
  get diagnostics _filled = row_count;

  select count(*) into _ownerless from public.chart_of_accounts where tenant_id is null;
  raise notice 'CHART_OWNER filled=% onto=% ownerless_after=%', _filled, _default_company, _ownerless;

  if _ownerless > 0 then
    raise exception 'CHART_OWNER_LEFT: % account(s) still have no owner after the fill', _ownerless;
  end if;
end $chart_owner$;

-- ---------------------------------------------------------------------------
-- SECTION INDEX: 0 ownerless accounts · 1 the key list · 2 the chart · 3 the seed · 4 the guard · 5 the call site
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- 1. The one list, and the check that reads it
-- ---------------------------------------------------------------------------
-- A CHECK constraint cannot read a table, so the check becomes a trigger. That trades a
-- declarative guarantee for a single source of truth; the trade is deliberate, because the
-- duplication it removes is what let PURCHASE_DISCOUNT be required and forbidden at once.
--
-- KNOWN LIMIT: a trigger does not fire when session_replication_role = 'replica', which is what a
-- restore runs under. So a restored database can hold a posting_key this table does not list, and
-- nothing would have complained. That is acceptable only because the restore path must re-run
-- private.assert_posting_keys_v2(<tenant>) for every tenant once it finishes: the assert reads
-- the map, not the trigger's history, and reports what is actually there. A guard that is skipped
-- on the restore path has to be named, not discovered later.

create table if not exists private.posting_key_account (
  posting_key  text primary key,
  account_code text not null
);

insert into private.posting_key_account (posting_key, account_code) values
  ('CASH',              '1110'),
  ('BANK',              '1120'),
  ('AR',                '1130'),
  ('AP',                '2110'),
  ('REVENUE',           '4100'),
  ('VAT_PAYABLE',       '2120'),
  ('SALES_RETURNS',     '4120'),
  ('COGS',              '5100'),
  ('EXPENSE_DEFAULT',   '5900'),
  ('SALES_DISCOUNT',    '4110'),
  ('INVENTORY',         '1140'),
  ('VAT_RECEIVABLE',    '1.1.6'),
  ('GR_IR_CLEARING',    '2.1.5'),
  ('PURCHASE_DISCOUNT', '4.2.2'),
  ('GR_IR',             '2.1.5')
on conflict (posting_key) do update set account_code = excluded.account_code;

revoke all on private.posting_key_account from public, anon, authenticated, service_role;

comment on table private.posting_key_account is
  'The fifteen posting keys the code calls and the account code each one posts to. The only copy: the check on posting_account_map, the seed, the re-point and the assert all read it.';

create or replace function private.posting_key_guard()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not exists (select 1 from private.posting_key_account k where k.posting_key = NEW.posting_key) then
    raise exception 'POSTING_KEY_UNKNOWN: % مش من مفاتيح الترحيل المعروفة', NEW.posting_key
      using errcode = '23514';
  end if;
  return NEW;
end;
$fn$;

revoke all on function private.posting_key_guard() from public, anon, authenticated, service_role;

do $guard$
begin
  -- Trigger first, constraint second, in one block. The other order leaves
  -- public.posting_account_map with no guard at all for the length of one statement, and this
  -- file is applied by a runner that owns the transaction, not by the file itself.
  drop trigger if exists trg_posting_key_guard on public.posting_account_map;
  create trigger trg_posting_key_guard
    before insert or update of posting_key on public.posting_account_map
    for each row execute function private.posting_key_guard();
  alter table public.posting_account_map drop constraint if exists posting_account_map_key_chk;
end
$guard$;

-- ---------------------------------------------------------------------------
-- 2. The chart the keys point at
-- ---------------------------------------------------------------------------

create or replace function private.posting_accounts_chart(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _created integer;
begin
  if _tid is null then
    raise exception 'NO_TENANT: مفيش شركة' using errcode = '42501';
  end if;

  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select _tid, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1110',  'النقدية',                    'asset',     'debit'),
      ('1120',  'البنوك',                     'asset',     'debit'),
      ('1130',  'ذمم العملاء',                'asset',     'debit'),
      ('1140',  'المخزون',                    'asset',     'debit'),
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)',  'asset',     'debit'),
      ('2110',  'ذمم الموردين',               'liability', 'credit'),
      ('2120',  'ضريبة القيمة المضافة',       'liability', 'credit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',     'liability', 'credit'),
      ('4100',  'إيرادات المبيعات',           'revenue',   'credit'),
      ('4110',  'خصم مبيعات مسموح به',        'revenue',   'credit'),
      ('4120',  'مرتجع مبيعات (حساب مقابل)',   'revenue',   'debit'),
      ('4.2.2', 'خصم المشتريات المكتسب',      'revenue',   'credit'),
      ('5100',  'تكلفة المبيعات',             'expense',   'debit'),
      ('5900',  'مصروفات أخرى',               'expense',   'debit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = _tid and c.code = v.code);

  get diagnostics _created = row_count;
  return _created;
end;
$fn$;

comment on function private.posting_accounts_chart(uuid) is
  'Adds the fourteen ROOT accounts the fifteen keys name when the chart does not carry them: 1110, 1120, 1130, 1140, 1.1.6, 2110, 2120, 2.1.5, 4100, 4110, 4120, 4.2.2, 5100, 5900. It does not build a chart: no parents (1000, 2000, 4000, 5000 are not created or linked), no account outside that list, no name_en. Measured on a build, with the trigger off so what the impl writes could be counted alone: provision_tenant_core_impl seeds 31 accounts and five keys, and this helper then adds exactly two of them - 4110 and 4120 - for 33 accounts and fifteen keys. So it is not decoration on the provisioning path either: it is what gives a provisioned company its sales-discount and sales-returns accounts. A company created by any other path gets these fourteen roots and fifteen keys - what the posting keys need, and not a chart. Measured: such a company ends with exactly these fourteen codes, none with parent_id, and none of 1000, 2000, 4000, 5000. Never touches an account that already exists and never deletes one.';

revoke all on function private.posting_accounts_chart(uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Seed every key the code calls, on the account the list names
-- ---------------------------------------------------------------------------

create or replace function private.seed_posting_accounts_v2(_tid uuid, _repoint boolean default false)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _mapped integer;
begin
  perform private.posting_accounts_chart(_tid);

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select _tid, k.posting_key, c.id, k.posting_key
    from private.posting_key_account k
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = k.account_code
  on conflict (tenant_id, posting_key) do nothing;

  -- A key this company already maps stays where it is unless the caller says _repoint, which only
  -- the creation paths do: provision_tenant_core right after the impl, and the tenant trigger.
  -- Moving a key changes where money posts, and that decision is not provisioning's to make for a
  -- company that is already trading. For a company being created there is nothing to disturb, and
  -- leaving it is not neutral: provision_tenant_core_impl (20261228210000, lines 886 and 890) still
  -- seeds INVENTORY on 1.1.4 and SALES_RETURNS on 4100, so without the re-point every new company
  -- posts inventory to a second inventory account and returns to revenue - the two defects
  -- 20270101211500 re-points only for companies that already existed.
  if _repoint then
    update public.posting_account_map m
       set account_id = c.id
      from private.posting_key_account k
      join public.chart_of_accounts c on c.tenant_id = _tid and c.code = k.account_code
     where m.tenant_id = _tid
       and m.posting_key = k.posting_key
       and m.account_id is distinct from c.id;
  end if;

  select count(*) into _mapped
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
   where m.tenant_id = _tid;

  return _mapped;
end;
$fn$;

comment on function private.seed_posting_accounts_v2(uuid, boolean) is
  'Inserts every key in private.posting_key_account that this company does not already map, onto the account the list names, and returns the number of keys that resolve to an account of this tenant. Existing rows are moved only when the caller passes _repoint, which the creation paths do.';

revoke all on function private.seed_posting_accounts_v2(uuid, boolean) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. The guard: every key, its account, and the two declared shares
-- ---------------------------------------------------------------------------

create or replace function private.assert_posting_keys_v2(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _missing text;
  _wrong   text;
  _orphan  text;
  _shared  text;
  _expected integer;
begin
  select count(*) into _expected from private.posting_key_account;

  -- Every key in the list, mapped to an account of this tenant.
  select string_agg(k.posting_key, ', ' order by k.posting_key) into _missing
    from private.posting_key_account k
   where not exists (
     select 1 from public.posting_account_map m
       join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
      where m.tenant_id = _tid and m.posting_key = k.posting_key);

  if _missing is not null then
    raise exception 'POSTING_KEYS_MISSING: الشركة % بلا حساب للمفاتيح: %', _tid, _missing
      using errcode = '23514';
  end if;

  -- Every key sits on the account the list names, not merely on some account. Presence alone
  -- passes a company whose INVENTORY points at a second inventory account: the key is there, the
  -- count is 15, and the money posts somewhere else. Measured before this check existed: pointing
  -- INVENTORY at 1.1.4 by hand still returned 15.
  select string_agg(k.posting_key || ' على ' || c.code || ' بدل ' || k.account_code, ', '
                    order by k.posting_key) into _wrong
    from private.posting_key_account k
    join public.posting_account_map m on m.tenant_id = _tid and m.posting_key = k.posting_key
    join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
   where c.code <> k.account_code;

  if _wrong is not null then
    raise exception 'POSTING_KEY_WRONG_ACCOUNT: الشركة % بتوجّه مفاتيح لحساب غير اللي القايمة بتسميه: %', _tid, _wrong
      using errcode = '23514';
  end if;

  -- Every mapped account is a code this company's chart carries.
  select string_agg(m.posting_key, ', ') into _orphan
    from public.posting_account_map m
   where m.tenant_id = _tid
     and not exists (select 1 from public.chart_of_accounts c
                      where c.id = m.account_id and c.tenant_id = _tid);

  if _orphan is not null then
    raise exception 'POSTING_KEY_ORPHAN: الشركة % فيها مفاتيح على حسابات مش في دليلها: %', _tid, _orphan
      using errcode = '23514';
  end if;

  -- One share is the design, not a defect, and it carries its reason:
  --   * GR_IR + GR_IR_CLEARING on 2.1.5 - one goods-in-transit clearing balance, reached from
  --     two keys by nature.
  -- SALES_RETURNS is not a share: it posts to its own contra-revenue account 4120, where
  -- 20270101211500 re-points it and where a return belongs. Sharing 4100 with REVENUE raised
  -- revenue on a return instead of lowering it.
  -- Anything else on one account is a mapping that would net two lines into one and read as
  -- correct, which is how three keys sat on the revenue account unnoticed.
  select string_agg(shared.code || ' ← ' || shared.keys, '; ') into _shared
    from (
      select c.code, string_agg(m.posting_key, '+' order by m.posting_key) as keys
        from public.posting_account_map m
        join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
       where m.tenant_id = _tid
       group by c.code
      having count(*) > 1
         and not (c.code = '2.1.5' and array_agg(m.posting_key order by m.posting_key) = array['GR_IR','GR_IR_CLEARING'])
    ) shared;

  if _shared is not null then
    raise exception 'POSTING_KEY_SHARED_ACCOUNT: الشركة % فيها مفاتيح على حساب واحد بلا استثناء معلن: %', _tid, _shared
      using errcode = '23514';
  end if;

  return _expected;
end;
$fn$;

comment on function private.assert_posting_keys_v2(uuid) is
  'Raises unless every key in private.posting_key_account resolves to the account code the list names, every mapped account is a code in its chart, and no two keys share an account except the one declared share (GR_IR+GR_IR_CLEARING on 2.1.5).';

revoke all on function private.assert_posting_keys_v2(uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4b. A company created by any other path
-- ---------------------------------------------------------------------------
-- provision_tenant_core is not the only way a row lands in public.tenants. Without this, a
-- company created by a platform-admin path, a test fixture or a future caller gets zero posting
-- keys and nothing says so until a sales invoice fails. A constraint trigger deferred to commit,
-- because the chart is created after the tenant row in the same transaction.

create or replace function private.posting_keys_on_tenant_insert()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  perform private.seed_posting_accounts_v2(NEW.id, true);
  perform private.assert_posting_keys_v2(NEW.id);
  return NEW;
end;
$fn$;

revoke all on function private.posting_keys_on_tenant_insert() from public, anon, authenticated, service_role;

drop trigger if exists trg_posting_keys_on_tenant_insert on public.tenants;
create constraint trigger trg_posting_keys_on_tenant_insert
  after insert on public.tenants
  deferrable initially deferred
  for each row
  execute function private.posting_keys_on_tenant_insert();

-- ---------------------------------------------------------------------------
-- 5. The call site: rename, then wrap. No body is replaced.
-- ---------------------------------------------------------------------------

do $rename$
begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'private' and p.proname = 'provision_tenant_core')
     and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname = 'private' and p.proname = 'provision_tenant_core_impl') then
    alter function private.provision_tenant_core(uuid, text, text, text, integer)
      rename to provision_tenant_core_impl;
  end if;

  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'private' and p.proname = 'provision_tenant_core_impl')
     and exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'private' and p.proname = 'provision_tenant_core') then
    drop function private.provision_tenant_core(uuid, text, text, text, integer);
  end if;

  execute 'revoke all on function private.provision_tenant_core_impl(uuid, text, text, text, integer)
             from public, anon, authenticated, service_role';
end $rename$;

-- The revoke is inside the block above, in the same statement as the rename: a rename carries the
-- function's ACL with it, so a grant made on the old name outside the migrations would land on the
-- body that writes a company, a membership and a chart with no wrapper in front of it, and leaving
-- even one statement between the rename and the revoke leaves that window open. `revoke ... from
-- public` is what covers a role the file has never heard of: PUBLIC's default EXECUTE is held by
-- every role, so removing it removes the third role, not just the three named ones. Measured after
-- the file, for every non-system role in pg_roles: has_function_privilege(... 'EXECUTE') is false
-- everywhere but the owner, and pg_default_acl holds no entry for schema private.

-- Same parameter names and defaults as the impl it wraps. A wrapper that changes the signature
-- is not transparent: a call with three arguments stopped resolving the moment the fifth argument
-- lost its default. Production calls all five, which is why it would have shipped unnoticed.
create or replace function private.provision_tenant_core(
  _uid uuid,
  _company_name text,
  _owner_full_name text DEFAULT NULL,
  _slug text DEFAULT NULL,
  _trial_days integer DEFAULT 14)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _out jsonb;
  _new uuid;
  _keys integer;
  _pre uuid[];
begin
  -- The companies that exist before the impl runs. A row that is already here is not a row this
  -- call created, whatever its created_at says: a client that can insert into public.tenants can
  -- write created_at = now() in this same transaction and then ask to provision. Cost is one scan
  -- of tenants per provisioning, which happens once per company.
  select coalesce(array_agg(t.id), '{}'::uuid[]) into _pre from public.tenants t;

  _out := private.provision_tenant_core_impl(_uid, _company_name, _owner_full_name, _slug, _trial_days);

  -- The impl returns the provisioning report, not the id: tenant_id is in the report, and _tid is
  -- the fallback when a live definition reports something else. Both are read, neither assumed.
  -- The report is data, and the id it names has to be a company this user belongs to before
  -- anything is written inside it. The first draft fell back to _uid, which is a user id: measured
  -- on a clean build, tenants.id never equals a user id (zero rows), so the fallback could only
  -- produce a foreign-key error that reads as a chart problem - or, if the report named a real
  -- company the user is not a member of, seed and assert that company and report success. That is
  -- a write inside a company the caller has nothing to do with, so it fails closed instead.
  begin
    _new := nullif(_out ->> 'tenant_id', '')::uuid;
  exception when invalid_text_representation then
    _new := null;
  end;

  if _new is null then
    raise exception 'PROVISION_NO_TENANT_ID: التجهيز رجّع تقرير بلا tenant_id صالح — مفيش كتابة'
      using errcode = '23514',
            hint = 'اقرأ provision_tenant_core_impl: أي تعديل على شكل التقرير بيوقف التجهيز هنا، مش بعد ما يكتب.';
  end if;

  if not exists (select 1 from public.user_tenants ut
                  where ut.user_id = _uid and ut.tenant_id = _new) then
    raise exception 'PROVISION_NOT_A_MEMBER: الشركة % مش عضوية للمستخدم % — مفيش كتابة', _new, _uid
      using errcode = '42501',
            hint = 'التجهيز بيكتب جوّا شركة؛ لازم يكون المستخدم عضوًا فيها قبل الكتابة، مش بعدها.';
  end if;

  -- THREE THINGS, IN ORDER, AND WHAT EACH ONE PROVES.
  --   1) The company was not in the snapshot taken before the impl ran: it did not exist when this
  --      call started. A client that can insert into public.tenants can write created_at = now()
  --      in this same transaction and then ask to provision; that row is in the snapshot and is
  --      refused. Cost: one scan of public.tenants per provisioning, which happens once per
  --      company, not on a hot path.
  --   2) tenants.created_at is now(), the transaction's start, so the row was written in this
  --      transaction. Measured: a row inserted in the same transaction reads created_at = now()
  --      inside a subtransaction and in a plain transaction; an existing company reads false.
  --   3) What is still not proved: that THIS call wrote the row rather than another statement in
  --      the same transaction. Proving that needs an id the wrapper generates and passes into the
  --      impl, which means replacing the impl's body - and this file deliberately does not: the
  --      body stays whatever the published database holds.
  -- Not covered either way: a caller that inserts tenants with an explicit created_at in the past
  -- is refused - the direction to fail in.
  --
  -- ONE NAME PER CHECK, because the two refuse different things and a client that branches on the
  -- error name - or a log read months later - has to tell them apart. Check 1 fails when the company
  -- was already in the database before the call started: PROVISION_TENANT_PREEXISTING. Check 2 fails
  -- when the row is there but its created_at is not this transaction's now():
  -- PROVISION_TENANT_NOT_NEW_IN_TX. One name for both said only "not created", which is the one
  -- thing neither check can say on its own. Both stay on 23514, the code every other state check in
  -- this file uses.
  if _new = any(_pre) then
    raise exception 'PROVISION_TENANT_PREEXISTING: الشركة % كانت موجودة قبل النداء — التجهيز بيعمل شركة جديدة', _new
      using errcode = '23514',
            hint = 'الشركة موجودة في لقطة ما قبل النداء، فمفيش دليل إنها اتعملت في النداء ده.';
  end if;

  if not exists (select 1 from public.tenants t
                  where t.id = _new and t.created_at = now()) then
    raise exception 'PROVISION_TENANT_NOT_NEW_IN_TX: الشركة % مش متعملة في المعاملة دي — التجهيز بيعمل شركة جديدة، مش بيرجّع قديمة', _new
      using errcode = '23514',
            hint = 'صف الشركة created_at مش وقت المعاملة، يعني الشركة كانت موجودة قبل النداء.';
  end if;

  perform private.seed_posting_accounts_v2(_new, true);
  perform private.assert_posting_keys_v2(_new);

  select count(*) into _keys from public.posting_account_map where tenant_id = _new;
  return jsonb_set(coalesce(_out, '{}'::jsonb), '{posting_keys}', to_jsonb(_keys), true);
end;
$fn$;

comment on function private.provision_tenant_core(uuid, text, text, text, integer) is
  'Provisions a company, then seeds the fifteen posting keys and fails if any of them does not resolve. The body it wraps is provision_tenant_core_impl, kept as it was; the report it returns is the impl''s, with posting_keys corrected to the number actually mapped.';

revoke all on function private.provision_tenant_core(uuid, text, text, text, integer)
  from public, anon, authenticated, service_role;
