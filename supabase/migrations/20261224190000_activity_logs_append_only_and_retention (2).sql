-- 20261224190000  activity_logs: append-only guard + tenant-scoped retention
--
-- MEASURED on the published export of 24 Dec 2026 03:37 EET (read-only session, archive
-- sha256 f4ccd6d7184314a7916201960ab4ffc73182ff715850e905ecfda91daa795f53), restored into a
-- throwaway PostgreSQL 17.12 cluster. Nothing in this file was measured against the published
-- database itself.
--
--   public.activity_logs: 232 rows — 226 under tenant a0000000-0000-0000-0000-000000000001,
--   6 with tenant_id NULL (platform-plane rows written before ph1a_fill_log_tenant existed).
--   632 kB total. Twelve columns, two of them whole-row jsonb copies:
--   old_values / new_values.
--
--   The table is fed by public.log_activity() (SECURITY DEFINER, owner postgres). Measured on the
--   restore: 22 triggers on 22 tables call it, not 13 —
--     approval_chains, approval_records, cash_transactions, chart_of_accounts, credit_notes,
--     customers, employees, expenses, invoices, journals, payments, products, purchase_orders,
--     quotations, rate_limit_config, sales_orders, sod_rules, stock_movements, suppliers,
--     tenants, user_roles, user_tenants.
--   Of those, 19 tables hold rows today and were exercised end to end (the verify script does the
--   other three by inserting a probe row). log_activity copies the whole row, so the log carries
--   the same columns those tables carry: national_id, bank_account, iban, base_salary, credit_limit.
--
--   On activity_logs itself there is exactly one trigger: set_tenant_id_default BEFORE INSERT.
--   Nothing blocks UPDATE, DELETE or TRUNCATE.
--
--   Grants measured with has_table_privilege:
--     anon           — none of the five
--     authenticated  — SELECT, INSERT, UPDATE, DELETE, TRUNCATE
--     service_role   — all five, and BYPASSRLS
--     postgres       — all five, and the table owner
--
--   Policies — six, four restrictive and two permissive:
--     activity_logs_tenant_restrict_insert  RESTRICTIVE INSERT  WITH CHECK (tenant_id = get_current_tenant())
--     activity_logs_tenant_restrict_select  RESTRICTIVE SELECT  USING      (tenant_id = get_current_tenant())
--     activity_logs_tenant_restrict_update  RESTRICTIVE UPDATE  USING      (tenant_id = get_current_tenant())
--                                                              WITH CHECK (tenant_id = get_current_tenant())
--     activity_logs_tenant_restrict_delete  RESTRICTIVE DELETE  USING      (tenant_id = get_current_tenant())
--     tenant_activity_insert                PERMISSIVE  INSERT  WITH CHECK (tenant_id = get_current_tenant()
--                                                              AND (user_id IS NULL OR user_id = auth.uid()))
--     tenant_activity_read                  PERMISSIVE  SELECT  USING      (tenant_id = get_current_tenant()
--                                                              AND (user_id = auth.uid()
--                                                                   OR has_role(auth.uid(), 'admin')))
--
--   What those six actually allow, run as the roles on the restore:
--     authenticated UPDATE   -> 0 rows. There is no permissive UPDATE policy, so the restrictive
--                               one only narrows a set that is already empty.
--     authenticated DELETE   -> 0 rows. Same shape.
--     authenticated TRUNCATE -> succeeded. RLS does not apply to TRUNCATE at all, so the grant is
--                               the whole barrier and there is no barrier.
--     authenticated INSERT (own tenant, own user_id) -> succeeded.
--     non-admin SELECT (sales user) -> 0 rows; admin SELECT -> 226 rows. tenant_activity_read is
--                               admin-only in practice: a non-admin sees only rows he wrote himself.
--     service_role DELETE    -> succeeded (BYPASSRLS).
--
--   So the open door is not shaped like a policy bug. It is the TRUNCATE grant, the service_role
--   key, and two restrictive policies that would turn writable the moment anyone adds a permissive
--   UPDATE or DELETE policy next to them.
--
-- WHAT THIS FILE DOES
--   1. Append-only guard: a trigger that raises on UPDATE, DELETE and TRUNCATE.
--   2. One retention path: purge_old_activity_logs(tenant, days) and
--      purge_orphan_activity_logs(days), both SECURITY DEFINER, both owner-only, both opening the
--      guard through a transaction-local flag.
--   3. Tightening: the UPDATE and DELETE policies become USING(false) / WITH CHECK(false), and
--      UPDATE, DELETE and TRUNCATE are revoked from authenticated. SELECT and INSERT stay as they
--      are — they are the screen read path and the only legitimate write.
--
-- WHAT THIS FILE DOES NOT DO (deliberately)
--   - public.audit_trail. Separate package on its own branch.
--   - Redaction of old_values / new_values. The log already holds national_id, bank_account, iban,
--     base_salary and credit_limit copies of 22 tables, and nothing in this file masks them. That is
--     a real exposure and it needs its own decision, not a side effect of this lock.
--   - Any change to log_activity() or to the 22 triggers that call it. INSERT is untouched.
--
-- ORDERING: after 20261205180100_policies_missing_from_migrations.sql, which recreates the four
-- restrictive policies in their loose shape. If that file is ever re-run after this one, the UPDATE
-- and DELETE policies go back to tenant-scoped and the self-check at the end of this file no longer
-- holds. Timestamp order keeps that from happening in a normal migration run.
--
-- Idempotent: create-or-replace, drop-if-exists, revoke (not conditional). Re-runnable.

-- ---------------------------------------------------------------------------
-- 1. Append-only guard
-- ---------------------------------------------------------------------------
create or replace function public.activity_logs_append_only()
 returns trigger
 language plpgsql
 set search_path to 'public'
as $function$
begin
  -- The single dedicated path. Why the identity test is on session_user: inside a SECURITY DEFINER
  -- function the effective user is the function owner, so a test on the effective user is true for
  -- every caller that can reach the definer — decoration, not a gate. session_user stays the role
  -- that actually connected, even inside a definer, so this says what it looks like it says: only a
  -- session authenticated as the table owner may delete. The second condition pins the retention
  -- function that opens the path to the same owner, so a client-owned function cannot be swapped
  -- in. TRUNCATE never takes this branch.
  if tg_op = 'DELETE'
     and current_setting('nazra.activity_retention', true) = 'on'
     and session_user = (select pg_get_userbyid(c.relowner)
                           from pg_class c
                          where c.oid = 'public.activity_logs'::regclass)
     and exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.activity_logs'::regclass
                  where p.oid = 'public.purge_old_activity_logs(uuid,integer)'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
  then
    return old;
  end if;

  raise exception 'activity_logs append-only: % مرفوض', tg_op
    using errcode = '42501',
          hint = 'activity_logs refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_activity_logs(tenant, days) or public.purge_orphan_activity_logs(days).';
end;
$function$;

drop trigger if exists activity_logs_no_update on public.activity_logs;
create trigger activity_logs_no_update
  before update on public.activity_logs
  for each row execute function public.activity_logs_append_only();

drop trigger if exists activity_logs_no_delete on public.activity_logs;
create trigger activity_logs_no_delete
  before delete on public.activity_logs
  for each row execute function public.activity_logs_append_only();

drop trigger if exists activity_logs_no_truncate on public.activity_logs;
create trigger activity_logs_no_truncate
  before truncate on public.activity_logs
  for each statement execute function public.activity_logs_append_only();

-- ---------------------------------------------------------------------------
-- 2. Retention: one path per row class, explicit tenant filter, owner only.
--
--    Retention window: 365 days (owner's decision, 24 Dec 2026). The window is a parameter, not a
--    constant, because the decision is the owner's and should not need a new migration to change.
--    30 days is the floor: below that the log stops covering a month of business.
--
--    The audit_trail package on its own branch still carries 180 days. The two must match, and this
--    file does not touch audit_trail; the mismatch is recorded in ops/notes for the owner.
--
--    The tenant filter is a required argument, not an optional one. There is no function in this
--    file that sweeps every tenant in one call; a global sweep is exactly the shape that removes one
--    company's history because another company asked for it. The six tenant_id-NULL platform rows
--    have their own function so that "everything with no tenant" is a named decision too.
--
--    What this costs the SoD check, measured not assumed: public.check_sod_violation() matches a
--    prior conflicting action by the same user on the same entity (entity_id + entity_type + action)
--    and its body carries no created_at predicate at all. It therefore has no lookback of its own:
--    the retention window IS its detection window, so a conflicting pair more than 365 days apart
--    becomes invisible. Today the whole table spans 11 days (2026-12-03 to 2026-12-13, 232 rows), so
--    no pair in the current data comes within 300 days of the cutoff.
-- ---------------------------------------------------------------------------
create or replace function public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer default 365)
 returns integer
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_deleted integer;
begin
  -- The same rule as the guard, stated where the function can enforce it on its own: a definer
  -- function runs as its owner, so without this a client that ever holds EXECUTE would delete as
  -- the owner. session_user is the role that connected, and it is the one that has to be the owner.
  if session_user <> (select pg_get_userbyid(c.relowner)
                        from pg_class c
                       where c.oid = 'public.activity_logs'::regclass) then
    raise exception 'PERMISSION_DENIED: retention runs only from a session authenticated as the table owner (session_user = %)', session_user
      using errcode = '42501';
  end if;

  if p_tenant is null then
    raise exception 'TENANT_REQUIRED: purge_old_activity_logs needs an explicit tenant' using errcode = '22023';
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;

  perform set_config('nazra.activity_retention', 'on', true);
  delete from public.activity_logs
   where tenant_id = p_tenant
     and created_at < now() - make_interval(days => p_retention_days);
  get diagnostics v_deleted = row_count;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_deleted;
end;
$function$;

create or replace function public.purge_orphan_activity_logs(p_retention_days integer default 365)
 returns integer
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_deleted integer;
begin
  if session_user <> (select pg_get_userbyid(c.relowner)
                        from pg_class c
                       where c.oid = 'public.activity_logs'::regclass) then
    raise exception 'PERMISSION_DENIED: retention runs only from a session authenticated as the table owner (session_user = %)', session_user
      using errcode = '42501';
  end if;

  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;

  perform set_config('nazra.activity_retention', 'on', true);
  delete from public.activity_logs
   where tenant_id is null
     and created_at < now() - make_interval(days => p_retention_days);
  get diagnostics v_deleted = row_count;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_deleted;
end;
$function$;

-- Reached only through the owner (the retention run) — take both away from clients. Without this
-- revoke the flag checks would be decorative: a SECURITY DEFINER function runs as its owner, so a
-- client that can EXECUTE it deletes as the owner.
revoke all on function public.purge_old_activity_logs(uuid, integer) from public;
revoke all on function public.purge_old_activity_logs(uuid, integer) from anon, authenticated;
revoke all on function public.purge_orphan_activity_logs(integer) from public;
revoke all on function public.purge_orphan_activity_logs(integer) from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Tighten the write surface
--
--    UPDATE and DELETE: the restrictive policies go from tenant-scoped to false. They were already
--    inert (no permissive policy sits next to them), so nothing that works today stops working; what
--    changes is that adding a permissive UPDATE or DELETE policy later can no longer open the table
--    by itself. The guard is the second layer, and it does not depend on policies at all.
--
--    SELECT and INSERT stay exactly as they are. SELECT is what activityLogsRepository,
--    adminMetricsRepository, supplierQueryService, customerRelationsRepo and useInvoiceDetails read;
--    INSERT is the only write the table is supposed to take, and the permissive policy pins it to
--    the caller's tenant and his own user_id.
--
--    Grants: UPDATE, DELETE and TRUNCATE come off authenticated. TRUNCATE is the one that was
--    actually reachable. anon holds nothing today and is listed so a future grant cannot slip in
--    unnoticed.
-- ---------------------------------------------------------------------------
drop policy if exists "activity_logs_tenant_restrict_update" on public.activity_logs;
create policy activity_logs_tenant_restrict_update on public.activity_logs
  as restrictive for update to anon, authenticated
  using (false) with check (false);

drop policy if exists "activity_logs_tenant_restrict_delete" on public.activity_logs;
create policy activity_logs_tenant_restrict_delete on public.activity_logs
  as restrictive for delete to anon, authenticated
  using (false);

revoke update, delete, truncate on public.activity_logs from authenticated;
revoke update, delete, truncate on public.activity_logs from anon;
revoke update, delete, truncate on public.activity_logs from public;

-- ---------------------------------------------------------------------------
-- 4. Self-checks — the migration refuses to land half-applied.
-- ---------------------------------------------------------------------------
do $check$
declare
  v_owner text;
  v_qual text;
  v_n int;
begin
  select pg_get_userbyid(c.relowner) into v_owner from pg_class c where c.oid = 'public.activity_logs'::regclass;

  -- guard triggers
  select count(*) into v_n
    from pg_trigger t
   where t.tgrelid = 'public.activity_logs'::regclass
     and not t.tgisinternal
     and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate');
  if v_n <> 3 then
    raise exception 'CHECK FAILED: expected 3 guard triggers, found %', v_n;
  end if;

  -- the guard must run as the caller and must authorize on session_user: inside a SECURITY DEFINER
  -- caller (the retention functions) current_user is the owner, so a current_user test is decoration.
  if (select p.prosecdef from pg_proc p where p.oid = 'public.activity_logs_append_only()'::regprocedure) then
    raise exception 'CHECK FAILED: activity_logs_append_only() is SECURITY DEFINER; its identity checks would be meaningless';
  end if;
  if (select p.prosrc from pg_proc p where p.oid = 'public.activity_logs_append_only()'::regprocedure) ~ 'current_user' then
    raise exception 'CHECK FAILED: the guard still mentions current_user; inside a definer caller that is the owner';
  end if;
  if (select p.prosrc from pg_proc p where p.oid = 'public.purge_old_activity_logs(uuid,integer)'::regprocedure) !~ 'session_user' then
    raise exception 'CHECK FAILED: purge_old_activity_logs() does not check session_user';
  end if;

  -- both retention functions owned by the table owner
  select count(*) into v_n
    from pg_proc p
   where p.oid in ('public.purge_old_activity_logs(uuid,integer)'::regprocedure,
                   'public.purge_orphan_activity_logs(integer)'::regprocedure)
     and pg_get_userbyid(p.proowner) = v_owner;
  if v_n <> 2 then
    raise exception 'CHECK FAILED: a retention function is not owned by the table owner (%)', v_owner;
  end if;

  -- clients cannot execute retention
  if has_function_privilege('authenticated','public.purge_old_activity_logs(uuid,integer)','EXECUTE')
     or has_function_privilege('anon','public.purge_old_activity_logs(uuid,integer)','EXECUTE')
     or has_function_privilege('authenticated','public.purge_orphan_activity_logs(integer)','EXECUTE')
     or has_function_privilege('anon','public.purge_orphan_activity_logs(integer)','EXECUTE') then
    raise exception 'CHECK FAILED: a retention function is executable by authenticated or anon';
  end if;

  -- grants: the three write paths gone, the two legitimate ones kept
  if has_table_privilege('authenticated','public.activity_logs','UPDATE')
     or has_table_privilege('authenticated','public.activity_logs','DELETE')
     or has_table_privilege('authenticated','public.activity_logs','TRUNCATE') then
    raise exception 'CHECK FAILED: authenticated still holds UPDATE/DELETE/TRUNCATE on activity_logs';
  end if;
  if not has_table_privilege('authenticated','public.activity_logs','SELECT')
     or not has_table_privilege('authenticated','public.activity_logs','INSERT') then
    raise exception 'CHECK FAILED: authenticated lost SELECT or INSERT on activity_logs';
  end if;

  -- policies: UPDATE and DELETE are false, SELECT and INSERT are still tenant-scoped
  select pg_get_expr(polqual, polrelid) into v_qual
    from pg_policy where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_update';
  if v_qual is distinct from 'false' then
    raise exception 'CHECK FAILED: activity_logs_tenant_restrict_update USING is %, expected false', coalesce(v_qual,'<null>');
  end if;
  select pg_get_expr(polqual, polrelid) into v_qual
    from pg_policy where polrelid = 'public.activity_logs'::regclass and polname = 'activity_logs_tenant_restrict_delete';
  if v_qual is distinct from 'false' then
    raise exception 'CHECK FAILED: activity_logs_tenant_restrict_delete USING is %, expected false', coalesce(v_qual,'<null>');
  end if;

  select count(*) into v_n
    from pg_policy
   where polrelid = 'public.activity_logs'::regclass
     and polname in ('activity_logs_tenant_restrict_select','activity_logs_tenant_restrict_insert',
                     'tenant_activity_read','tenant_activity_insert');
  if v_n <> 4 then
    raise exception 'CHECK FAILED: expected the 4 read/insert policies to survive untouched, found %', v_n;
  end if;
  select count(*) into v_n
    from pg_policy
   where polrelid = 'public.activity_logs'::regclass
     and polname in ('activity_logs_tenant_restrict_select','activity_logs_tenant_restrict_insert')
     and coalesce(pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid)) like '%get_current_tenant%';
  if v_n <> 2 then
    raise exception 'CHECK FAILED: a tenant-scoped read/insert policy lost its tenant filter';
  end if;

  raise notice 'CHECK OK: guard, retention path, policy tightening and grants are in place';
end
$check$;
