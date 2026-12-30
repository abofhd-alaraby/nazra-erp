-- 20261229164000_activity_retention_trio_from_live
--
-- التلاتة اللي بيمسحوا: purge_old_activity_logs · purge_orphan_activity_logs ·
-- run_activity_logs_retention. منقولين من الكتالوج الحيّ بالحرف، صفر تغيير
-- في السلوك: نفس بوابات الصلاحية (المالك أو عضو nazra_retention)، ونفس
-- أرضية ٣٠ يوم، ونفس حدود الدفعة ١٠٠..٥٠٠٠٠، ونفس مسح العلم على مسار الفشل.
--
-- ليه دلوقتي: activity_logs_append_only بيسمح بالحذف بس لو الاتنين
-- to_regprocedure موجودين ومملوكين لنفس مالك الجدول. من غير التلاتة دول،
-- مسار الاستثناء في الحارس مقفول للأبد.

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
