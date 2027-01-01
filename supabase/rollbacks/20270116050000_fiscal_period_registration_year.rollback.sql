-- 20270116050000_fiscal_period_registration_year.rollback.sql
--
-- رجوع private.ensure_fiscal_periods لنص المنشورة (acb4338b6d7bba3a8745ed89d362a585 · 2752):
-- سنة التسجيل مابقتش بتتفتح من مسار التريجر.
-- الفترات اللي اتفتحت بالفعل مابتتشالش — الرجوع بيغيّر الدالة بس.
-- آمن لو اتشغل مرتين.
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $rollback_guard$
declare
  v_md5 text;
begin
  v_md5 := md5(pg_get_functiondef('private.ensure_fiscal_periods(uuid,uuid)'::regprocedure));
  raise notice 'ROLLBACK FISCALYEAR: db=%, md5=%', current_database(), v_md5;
  if v_md5 not in ('acb4338b6d7bba3a8745ed89d362a585', '21a4c6642f94e60b7088bfcac3d9b02b') then
    raise exception 'ROLLBACK_GUARD: ensure_fiscal_periods مش من الحزمة ولا من المنشورة (md5=%)', v_md5;
  end if;
end
$rollback_guard$;

CREATE OR REPLACE FUNCTION private.ensure_fiscal_periods(_tenant_id uuid, _run_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _years    int[] := array[2027, 2028];
  _y        int;
  _start    date;
  _end      date;
  _gap      date;
  _period   uuid;
  _pca      timestamptz;
  _fp       text;
  _slug     text;
  _existing text;
  _created  int := 0;
begin
  if _tenant_id is null then
    return 0;
  end if;

  -- L1: صف الشركة (key share) قبل أي قفل تاني — نفس ترتيب مسار التريجر
  perform 1 from public.tenants t where t.id = _tenant_id for key share;

  -- L1.5: صف الحارس (قفل صف موجود مسبقًا) — بيتعارض مهما كان مستوى العزل
  insert into private.fiscal_period_guard(tenant_id) values (_tenant_id)
    on conflict (tenant_id) do nothing;
  update private.fiscal_period_guard set tenant_id = tenant_id where tenant_id = _tenant_id;

  -- L2: قفل استشاري لكل مستأجر (الترتيب الكلي في الهيدر)
  perform pg_advisory_xact_lock(hashtext('fiscal_periods:' || _tenant_id::text));

  select t.slug into _slug from public.tenants t where t.id = _tenant_id;

  foreach _y in array _years loop
    _start := make_date(_y, 1, 1);
    _end   := make_date(_y, 12, 31);

    _gap := private.fiscal_periods_gap(_tenant_id, _start, _end);
    if _gap is null then
      continue;
    end if;

    select string_agg(fp.name || ' (' || fp.start_date::text || ' .. ' || fp.end_date::text || ') ['
                      || fp.status || case when coalesce(fp.is_closed, false) then ', is_closed' else '' end || ']', ', ')
      into _existing
      from public.fiscal_periods fp
     where fp.tenant_id  = _tenant_id
       and fp.end_date   >= _start
       and fp.start_date <= _end;

    if _existing is not null then
      raise exception 'fiscal_periods %: tenant % is not fully covered by open periods — first uncovered date %, year ends %; existing periods: % — migration stopped, nothing created; a human decides (reopen, extend or split) and the migration is rerun',
        _y, coalesce(_slug, _tenant_id::text), _gap, _end, _existing;
    end if;

    insert into public.fiscal_periods (tenant_id, name, start_date, end_date, is_closed)
    values (_tenant_id, 'السنة المالية ' || _y::text, _start, _end, false)
    returning id, created_at into _period, _pca;

    _fp := private.fiscal_period_fp(_period);

    insert into private.fiscal_period_seed_log
      (migration, run_id, tenant_id, period_id, year, start_date, end_date, row_fingerprint, period_created_at)
    values ('20261216120000_fiscal_periods_ensure_current_2027_2028', _run_id, _tenant_id, _period, _y, _start, _end, _fp, _pca);

    _created := _created + 1;
  end loop;

  return _created;
end
$function$;

do $post$
begin
  if md5(pg_get_functiondef('private.ensure_fiscal_periods(uuid,uuid)'::regprocedure)) <> 'acb4338b6d7bba3a8745ed89d362a585' then
    raise exception 'ROLLBACK_POST: بصمة ensure_fiscal_periods بعد الرجوع مختلفة';
  end if;
end
$post$;
