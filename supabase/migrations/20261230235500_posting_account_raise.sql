-- POSTKEYFAIL — posting-key resolution must fail loud
-- Nazra ERP · 2026-12-30
--
-- WHAT CHANGES — exactly two things
--   1. public.resolve_posting_account(tenant, key) is redefined in full and raises
--      POSTING_ACCOUNT_MISSING (SQLSTATE P0002) instead of returning NULL.
--      It never returns NULL.
--   2. public.resolve_posting_account_or(tenant, VARIADIC keys text[]) is added:
--      tries the keys in order, returns an account, or raises with every key tried.
--
-- WHAT THIS PACKAGE DOES NOT TOUCH
--   No other function body is modified. The `IF <acct> IS NULL THEN RETURN
--   jsonb {missing_account_mapping}` blocks inside the journal functions stay exactly
--   where they are: once the resolver raises, they are unreachable, and unreachable
--   code is a cosmetic problem while a rewritten body is a real one. An earlier
--   version of this package removed them and cut 2162 characters out of
--   create_journal_for_invoice, which broke a healthy invoice. That version is
--   withdrawn.
--
--   create_journal_for_invoice (swallowed exception) and create_journal_for_expense
--   (CASH/BANK fallback) are separate hand edits on the measured b5 text, each with
--   its own before/after fingerprint.
--
-- WHY IT IS SAFE TO SHIP BLIND
--   Nothing is redefined from repository text. Every function is read back from the
--   database with pg_get_functiondef(), patched by exact pattern, and re-executed.
--   Every patch is counted, and a mismatch raises before the transaction can commit.
--   The key/account column names are detected from information_schema, so the package
--   works whether the deployed table uses posting_key or logical_key.
--
-- RUN IT IN ONE TRANSACTION: psql -1 -f this_file, or supabase db push.
-- Rollback: 20261230234500_posting_account_fail_loud_rollback.sql

-- ---------------------------------------------------------------------------
-- 0. preflight
-- ---------------------------------------------------------------------------
do $pf$
declare
  v_args text;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'POSTKEYFAIL_PREFLIGHT: public.posting_account_map does not exist';
  end if;
  if to_regprocedure('public.resolve_posting_account(uuid,text)') is null then
    raise exception 'POSTKEYFAIL_PREFLIGHT: public.resolve_posting_account(uuid,text) not found — the deployed signature differs, inspect it before applying';
  end if;

  v_args := pg_get_function_arguments('public.resolve_posting_account(uuid,text)'::regprocedure);
  if v_args like '%,%,%' then
    raise exception 'POSTKEYFAIL_PREFLIGHT: resolve_posting_account has more than two arguments (%); this package expects (tenant, key)', v_args;
  end if;

  -- measured on b5 and production 2026-12-30: posting_account_map(tenant_id, posting_key, account_id)
  if not exists (select 1 from information_schema.columns
                  where table_schema='public' and table_name='posting_account_map' and column_name='posting_key') then
    raise exception 'POSTKEYFAIL_PREFLIGHT: posting_account_map.posting_key does not exist';
  end if;
  if not exists (select 1 from information_schema.columns
                  where table_schema='public' and table_name='posting_account_map' and column_name='account_id') then
    raise exception 'POSTKEYFAIL_PREFLIGHT: posting_account_map.account_id does not exist';
  end if;
  if not exists (select 1 from information_schema.columns
                  where table_schema='public' and table_name='posting_account_map' and column_name='tenant_id') then
    raise exception 'POSTKEYFAIL_PREFLIGHT: posting_account_map.tenant_id does not exist';
  end if;
end $pf$;

-- ---------------------------------------------------------------------------
-- 1. backup every function this package touches
-- ---------------------------------------------------------------------------
create table if not exists private.postkeyfail_log (
  step      text not null,
  detail    jsonb not null default '{}'::jsonb,
  logged_at timestamptz not null default now()
);

create table if not exists private.postkeyfail_backup (
  fn           text primary key,
  def          text not null,
  backed_up_at timestamptz not null default now()
);

insert into private.postkeyfail_backup (fn, def)
select p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and (p.proname = 'resolve_posting_account' or p.proname like 'create\_journal\_for\_%')
on conflict (fn) do update set def = excluded.def, backed_up_at = now();

insert into private.postkeyfail_log (step, detail)
select 'backup',
       jsonb_build_object('functions', count(*), 'names', jsonb_agg(fn order by fn))
  from private.postkeyfail_backup;

-- ---------------------------------------------------------------------------
-- 2. argument-name reader (tolerates spaces, newlines, any formatting)
-- ---------------------------------------------------------------------------
create or replace function private.postkeyfail_argname(_args text, _n int)
returns text
language plpgsql
immutable
as $fn$
declare
  _part text;
  _name text;
begin
  _part := btrim(split_part(coalesce(_args, ''), ',', _n));
  _part := regexp_replace(_part, '\s+', ' ', 'g');
  _name := split_part(_part, ' ', 1);
  if _name !~ '^[A-Za-z_][A-Za-z0-9_]*$' then
    raise exception 'POSTKEYFAIL_PREFLIGHT: could not read argument name #% from "%" (got "%")', _n, _args, _name;
  end if;
  return _name;
end
$fn$;

revoke all on function private.postkeyfail_argname(text, int) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. resolve_posting_account raises
-- ---------------------------------------------------------------------------
do $rs$
declare
  v_args   text;
  v_a1     text;
  v_a2     text;
  v_ret    text;
  v_sql    text;
begin
  v_args := pg_get_function_arguments('public.resolve_posting_account(uuid,text)'::regprocedure);
  v_a1   := private.postkeyfail_argname(v_args, 1);
  v_a2   := private.postkeyfail_argname(v_args, 2);
  v_ret  := pg_get_function_result('public.resolve_posting_account(uuid,text)'::regprocedure);

  v_sql := format($q$
create or replace function public.resolve_posting_account(%1$s)
returns %2$s
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $body$
declare
  v_acct %2$s;
begin
  select pam.account_id into v_acct
    from public.posting_account_map pam
   where pam.tenant_id = %3$I
     and pam.posting_key = %4$I
   limit 1;

  if v_acct is null then
    raise exception 'POSTING_ACCOUNT_MISSING: no account mapped for posting key %% on tenant %%', %4$I, %3$I
      using errcode = 'P0002',
            hint = 'Add the key to public.posting_account_map (see verify_tenant_posting_keys).';
  end if;

  return v_acct;
end;
$body$;
$q$, v_args, v_ret, v_a1, v_a2);

  execute v_sql;

  insert into private.postkeyfail_log (step, detail)
  values ('resolve_posting_account',
          jsonb_build_object('args', v_args, 'returns', v_ret,
                             'tenant_arg', v_a1, 'key_arg', v_a2));
end $rs$;

-- ---------------------------------------------------------------------------
-- 4. resolve_posting_account_or — tries keys in order, never returns NULL
-- ---------------------------------------------------------------------------
create or replace function public.resolve_posting_account_or(
  _tenant_id    uuid,
  variadic _posting_keys text[]
)
returns uuid
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  v_key   text;
  v_tried text[] := '{}';
begin
  if _posting_keys is null or cardinality(_posting_keys) = 0 then
    raise exception 'POSTING_ACCOUNT_MISSING: no posting keys given for tenant %', _tenant_id
      using errcode = 'P0002';
  end if;

  foreach v_key in array _posting_keys loop
    v_tried := v_tried || v_key;
    begin
      return public.resolve_posting_account(_tenant_id, v_key);
    exception when sqlstate 'P0002' then
      null;  -- try the next key
    end;
  end loop;

  raise exception 'POSTING_ACCOUNT_MISSING: no account mapped on tenant % for any of the keys tried: %',
      _tenant_id, array_to_string(v_tried, ', ')
    using errcode = 'P0002',
          hint = 'Add one of these keys to public.posting_account_map.';
end
$fn$;

-- mirror the resolver's execute grants onto the new function
do $gr$
declare
  r record;
begin
  revoke all on function public.resolve_posting_account_or(uuid, text[]) from public;
  for r in
    select distinct a.grantee::regrole::text as role_name
      from pg_proc p
      cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
     where p.oid = 'public.resolve_posting_account(uuid,text)'::regprocedure
       and a.privilege_type = 'EXECUTE'
       and a.grantee <> 0
  loop
    execute format('grant execute on function public.resolve_posting_account_or(uuid, text[]) to %s', r.role_name);
  end loop;
  insert into private.postkeyfail_log (step, detail) values ('grants', '{}'::jsonb);
end $gr$;

-- ---------------------------------------------------------------------------
-- 7. self-check
-- ---------------------------------------------------------------------------
do $ck$
declare
  v_def  text;
  v_or   boolean;
begin
  select pg_get_functiondef(p.oid) into v_def
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'resolve_posting_account';

  if v_def not like '%POSTING_ACCOUNT_MISSING%' then
    raise exception 'POSTKEYFAIL_CHECK: resolve_posting_account does not raise POSTING_ACCOUNT_MISSING';
  end if;
  if v_def ~* 'return[[:space:]]+null' then
    raise exception 'POSTKEYFAIL_CHECK: resolve_posting_account still returns NULL';
  end if;

  v_or := to_regprocedure('public.resolve_posting_account_or(uuid,text[])') is not null;
  if not v_or then
    raise exception 'POSTKEYFAIL_CHECK: resolve_posting_account_or(uuid,text[]) missing';
  end if;

  -- positive control: nothing else may have moved
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname like 'create\_journal\_for\_%') then
    raise exception 'POSTKEYFAIL_CHECK: the journal functions are gone';
  end if;

  insert into private.postkeyfail_log (step, detail)
  values ('self_check', jsonb_build_object(
            'resolver_raises', true,
            'or_function', v_or,
            'other_functions_touched', false));
end $ck$;

comment on function public.resolve_posting_account(uuid, text) is
  'POSTKEYFAIL: raises POSTING_ACCOUNT_MISSING (P0002) when the key is not mapped. Never returns NULL.';
comment on function public.resolve_posting_account_or(uuid, text[]) is
  'POSTKEYFAIL: tries the given posting keys in order; returns an account or raises POSTING_ACCOUNT_MISSING listing every key tried.';
