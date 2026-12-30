-- 20261230090000_rls_and_truncate_guards.sql
--
-- الغرض: نقل حماية سجلي التدقيق والنشاط كاملة من القاعدة المنشورة إلى المستودع،
-- وإغلاق انحراف RLS على user_limit_overrides. البناء من main @ 973c63f ناقص
-- الكائنات دي كلها (صفر ذكر لأي اسم منها في supabase/).
--
-- المصدر: project duturldzxmligtqhnzwx (المنشورة) — مش مكتوب باليد.
--   التريجرات الستة : pg_get_triggerdef
--   الدوال السبع    : pg_get_functiondef
--   بصمات الدوال على المنشورة بعد التطبيق لازم تطابق:
--     audit_trail_append_only()                    secdef=f  pg_catalog              297772f5c1c03e5f301090a6d60dde9c
--     activity_logs_append_only()                  secdef=t  pg_catalog, public     d01178462a86b761de9ded945cbb8376
--     activity_logs_retention_allowed()            secdef=f  pg_catalog, public     5e8f7e15f4bb5a0f0d5ad81e963ec795
--     purge_old_audit_records()                    secdef=t  pg_catalog              bbdb55527d8f50b4e2d2ab89387393b9
--     purge_old_activity_logs(uuid,int,int)        secdef=t  pg_catalog, public     3e28cca6fc60f8cc39fe731f8f25d8e3
--     purge_orphan_activity_logs(int,int)          secdef=t  pg_catalog, public     1d2a8b1746317cc6a79ecd8150800f3a
--     run_activity_logs_retention(uuid,int,int)    secdef=t  pg_catalog, public     70fab7ea578b003f1369f57629f85ab6
--
-- نطاق الحماية، مقول صريح: الحارس بيوقف أي دور مش مالك. المالك نفسه يقدر
-- يشيل التريجر، ومفيش حارس يمنع المالك. مسار الاحتفاظ الوحيد هو الدوال
-- المذكورة، وكلها بتتحقق من session_user مش من current_user.
--
-- مفيش كتابة على المنشورة. الحزمة دي بتتطبق على بناء، أو على قاعدة قياس.



-- ---------------------------------------------------------------------------
-- 0) الدور المشترك nazra_retention — كائن على مستوى العنقود، مش قاعدة البيانات.
--    المنشورة: rolcanlogin=f · rolinherit=f · rolsuper=f · rolcreatedb=f ·
--    rolcreaterole=f · rolbypassrls=f · postgres عضو فيه بـadmin_option=t.
-- ---------------------------------------------------------------------------
do $role$
begin
  if not exists (select 1 from pg_roles where rolname = 'nazra_retention') then
    execute 'create role nazra_retention nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls';
  end if;
  if not pg_has_role('postgres', to_regrole('nazra_retention'), 'MEMBER') then
    execute 'grant nazra_retention to postgres with admin option';
  end if;
end
$role$;

-- ---------------------------------------------------------------------------
-- 1) public.activity_logs_retention_allowed() — من pg_get_functiondef
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.activity_logs_retention_allowed()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_owner text;
  v_role oid;
begin
  select pg_get_userbyid(c.relowner) into v_owner
    from pg_class c where c.oid = 'public.activity_logs'::regclass;
  -- The owner path is decided before the shared role is looked at, on purpose: if the role is
  -- missing, the owner must still be able to run retention, and the answer must not depend on the
  -- order of the conditions below.
  if session_user = v_owner then
    return true;
  end if;
  -- A missing role is a refusal, not an error: pg_has_role() would raise 42704 and turn a
  -- "you may not purge" into a crash. to_regrole() answers NULL instead.
  v_role := to_regrole('nazra_retention');
  if v_role is null then
    return false;
  end if;
  return pg_has_role(session_user, v_role, 'MEMBER');
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2) public.purge_old_audit_records() — من pg_get_functiondef
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.purge_old_audit_records()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
begin
  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '1825 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;

-- ---------------------------------------------------------------------------
-- 3) public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000) — من pg_get_functiondef
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.purge_old_activity_logs(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_tenant is null then
    raise exception 'TENANT_REQUIRED: purge_old_activity_logs needs an explicit tenant' using errcode = '22023';
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- The flag is transaction-local, but a raise inside the loop would leave it 'on' for the rest of
  -- the transaction, and anything else running there could then delete log rows. So it is cleared on
  -- the way out of a failure too, before the error is passed on.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id = p_tenant
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;

-- ---------------------------------------------------------------------------
-- 4) public.purge_orphan_activity_logs(p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000) — من pg_get_functiondef
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.purge_orphan_activity_logs(p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_total integer := 0;
  v_n integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;
  if p_retention_days is null or p_retention_days < 30 then
    raise exception 'RETENTION_FLOOR: % day(s) is below the 30-day floor', p_retention_days using errcode = '22023';
  end if;
  if p_batch is null or p_batch < 100 or p_batch > 50000 then
    raise exception 'BATCH_RANGE: % is outside 100..50000', p_batch using errcode = '22023';
  end if;

  -- Same guard on the flag as purge_old_activity_logs: cleared on the failure path too.
  perform set_config('nazra.activity_retention', 'on', true);
  begin
    loop
      delete from public.activity_logs
       where id in (select a.id
                      from public.activity_logs a
                     where a.tenant_id is null
                       and a.created_at < now() - make_interval(days => p_retention_days)
                     order by a.created_at
                     limit p_batch);
      get diagnostics v_n = row_count;
      v_total := v_total + v_n;
      exit when v_n = 0;
    end loop;
  exception when others then
    perform set_config('nazra.activity_retention', 'off', true);
    raise;
  end;
  perform set_config('nazra.activity_retention', 'off', true);

  return v_total;
end;
$function$;

-- ---------------------------------------------------------------------------
-- 5) public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000) — من pg_get_functiondef
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.run_activity_logs_retention(p_tenant uuid, p_retention_days integer DEFAULT 365, p_batch integer DEFAULT 5000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_tenant_deleted integer;
  v_orphan_deleted integer;
  v_disabled text;
  v_present integer;
begin
  if not public.activity_logs_retention_allowed() then
    raise exception 'PERMISSION_DENIED: retention runs only as the table owner or as a member of nazra_retention (session_user = %)', session_user
      using errcode = 'ZA002',
            hint = case when to_regrole('nazra_retention') is null
                        then 'the shared role nazra_retention does not exist in this cluster; retention is refused until it is created (runbook: shared cluster-level role)'
                        else 'retention runs only as the table owner or as a member of nazra_retention' end;
  end if;

  v_tenant_deleted := public.purge_old_activity_logs(p_tenant, p_retention_days, p_batch);
  v_orphan_deleted := public.purge_orphan_activity_logs(p_retention_days, p_batch);

  select count(*),
         string_agg(t.tgname, ', ') filter (where t.tgenabled <> 'O')
    into v_present, v_disabled
    from pg_trigger t
   where t.tgrelid = 'public.activity_logs'::regclass
     and t.tgname in ('activity_logs_no_update','activity_logs_no_delete','activity_logs_no_truncate')
     and not t.tgisinternal;

  if v_present <> 3 then
    raise exception 'GUARD_MISSING: % of 3 guard triggers present after the purge', v_present using errcode = 'ZA003';
  end if;
  if v_disabled is not null then
    raise exception 'GUARD_DISABLED: % not enabled after the purge', v_disabled using errcode = 'ZA003';
  end if;

  return jsonb_build_object('tenant_rows_deleted', v_tenant_deleted,
                            'orphan_rows_deleted', v_orphan_deleted,
                            'guard', 'enabled');
end;
$function$;

-- ---------------------------------------------------------------------------
-- 6) public.audit_trail_append_only() — من pg_get_functiondef
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.audit_trail_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
begin
  -- This function is NOT SECURITY DEFINER, so current_user here is the role that is really
  -- running the statement. current_user alone is NOT enough, and that was a measured hole: the
  -- dedicated path is a SECURITY DEFINER caller, so by the time its DELETE reaches this trigger the
  -- effective user is the owner, and SET ROLE moves current_user too. The identity test therefore
  -- has to be on session_user, which SET ROLE cannot change and which stays the role that actually
  -- connected, even through a SECURITY DEFINER call.
  --
  -- The single dedicated path: public.purge_old_audit_records() sets this flag for its own
  -- transaction and runs as the table owner. Two things must both hold, and each is checked rather
  -- than assumed: session_user is the table owner or a member of the dedicated retention role
  -- (nazra_retention: no login, no privileges on this table, EXECUTE on that one function), and the
  -- retention function is owned by the same owner as the table (so the definer call cannot be
  -- repointed at another owner's function). A client can set the flag, but its session_user is
  -- neither, so the gate stays shut. TRUNCATE never takes this branch.
  --
  -- SCOPE OF THIS GUARANTEE, stated plainly: the guard stops NON-OWNER roles. It does not stop the
  -- owner role, and it cannot: the owner can drop the trigger. That is why the retention runs under
  -- a role that is not the owner, and why the ownership question is recorded as a follow-up.
  if tg_op = 'DELETE'
     and current_setting('nazra.audit_retention', true) = 'on'
     and (session_user = (select pg_get_userbyid(c.relowner)
                            from pg_class c
                           where c.oid = 'public.audit_trail'::regclass)
          -- to_regrole() instead of the role name: if the role is absent, pg_has_role() with a NULL
          -- oid is NULL, so the gate refuses with its own exception instead of raising "role does
          -- not exist". A missing role must read as a refusal, not as a broken guard.
          or pg_has_role(session_user, to_regrole('nazra_retention'), 'MEMBER'))
     and exists (select 1
                   from pg_proc p
                   join pg_class c on c.oid = 'public.audit_trail'::regclass
                  where p.oid = 'public.purge_old_audit_records()'::regprocedure
                    and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner))
  then
    return old;
  end if;

  -- P0001, not 42501: a caller must be able to tell the append-only refusal apart from a plain
  -- privilege refusal, which is what PostgreSQL raises with 42501. The two are different events.
  raise exception 'audit_trail append-only: % مرفوض', tg_op
    using errcode = 'P0001',
          hint = 'audit_trail refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.purge_old_audit_records(). A hard DELETE of a company is refused here '
                 'on purpose; archiving a company is a separate package.';
end;
$function$;

-- ---------------------------------------------------------------------------
-- 7) public.activity_logs_append_only() — من pg_get_functiondef
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.activity_logs_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  if tg_op = 'DELETE'
     and current_setting('nazra.activity_retention', true) = 'on'
     and public.activity_logs_retention_allowed()
     and (select count(*)
            from pg_proc p
            join pg_class c on c.oid = 'public.activity_logs'::regclass
           where p.oid = any (array[to_regprocedure('public.purge_old_activity_logs(uuid,integer,integer)'),
                                    to_regprocedure('public.purge_orphan_activity_logs(integer,integer)')])
             and pg_get_userbyid(p.proowner) = pg_get_userbyid(c.relowner)) = 2
  then
    return old;
  end if;

  raise exception 'activity_logs append-only: % مرفوض', tg_op
    using errcode = 'ZA001',
          hint = 'activity_logs refuses UPDATE, DELETE and TRUNCATE. Retention runs only through '
                 'public.run_activity_logs_retention(tenant, days).';
end;
$function$;

-- ---------------------------------------------------------------------------
-- 5) صلاحيات الدوال — مطابقة للمنشورة بالحرف:
--    الدالتين الحارستين + activity_logs_retention_allowed: postgres فقط، وPUBLIC مسحوب.
--    دوال الاحتفاظ الأربعة: postgres + nazra_retention.
-- ---------------------------------------------------------------------------
revoke all on function public.audit_trail_append_only() from public;
revoke all on function public.activity_logs_append_only() from public;
revoke all on function public.activity_logs_retention_allowed() from public;
revoke all on function public.purge_old_audit_records() from public;
revoke all on function public.purge_old_activity_logs(uuid, integer, integer) from public;
revoke all on function public.purge_orphan_activity_logs(integer, integer) from public;
revoke all on function public.run_activity_logs_retention(uuid, integer, integer) from public;

grant execute on function public.purge_old_audit_records() to nazra_retention;
grant execute on function public.purge_old_activity_logs(uuid, integer, integer) to nazra_retention;
grant execute on function public.purge_orphan_activity_logs(integer, integer) to nazra_retention;
grant execute on function public.run_activity_logs_retention(uuid, integer, integer) to nazra_retention;

-- ---------------------------------------------------------------------------
-- 6) الستة تريجرات — كل تعريف من pg_get_triggerdef على المنشورة.
--    الثلاثة الأوَل صفّية (UPDATE/DELETE)، والثالث بيشوف TRUNCATE لأنه STATEMENT.
-- ---------------------------------------------------------------------------
drop trigger if exists audit_trail_no_update on public.audit_trail;
create trigger audit_trail_no_update
  before update on public.audit_trail
  for each row execute function public.audit_trail_append_only();

drop trigger if exists audit_trail_no_delete on public.audit_trail;
create trigger audit_trail_no_delete
  before delete on public.audit_trail
  for each row execute function public.audit_trail_append_only();

drop trigger if exists audit_trail_no_truncate on public.audit_trail;
create trigger audit_trail_no_truncate
  before truncate on public.audit_trail
  for each statement execute function public.audit_trail_append_only();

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
-- 7) user_limit_overrides: تفعيل RLS — السياستين من 20261230072000 مش بيتطبقوا
--    غير بعد السطر ده.
-- ---------------------------------------------------------------------------
alter table if exists public.user_limit_overrides enable row level security;

