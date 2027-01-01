-- 20270116050000_fiscal_period_registration_year.sql
--
-- الغرض: مسار إنشاء الشركة يفتح **سنة التسجيل** كمان، مش ٢٠٢٧ و٢٠٢٨ بس.
--
-- القياس على المنشورة: ٦ شركات، ٥ منهم عندهم فترات، و**٣ عندهم ٢٠٢٧ و٢٠٢٨ بس
-- وصفر فترة لسنة ٢٠٢٦** — لأن private.ensure_fiscal_periods بتفتح سنتين مثبتتين
-- (array[2027, 2028])، ومسار التجهيز بس هو اللي بيفتح السنة الحالية بعدها.
-- يعني أي شركة بتتولد من غير التجهيز (تريجر/مسار المنصة) بتفضل بلا فترة للسنة
-- الحالية، وأول قيد بيتصادم مع غياب الفترة المفتوحة.
--
-- اللي بيتغير: سطر واحد — قائمة السنوات بقت سنة التسجيل (بتوقيت القاهرة) + ٢٠٢٧
-- و٢٠٢٨، من غير تكرار ومرتبة. باقي الدالة زي ما هي (نفس الحمايات والـlocks).
--
-- البصمة المرجعية على المنشورة: acb4338b6d7bba3a8745ed89d362a585 · 2752
-- بعد التطبيق: 21a4c6642f94e60b7088bfcac3d9b02b · 3142
--
-- مفيش أي كتابة على المنشورة من الملف ده.

do $guard$
declare
  v_md5 text;
begin
  v_md5 := md5(pg_get_functiondef('private.ensure_fiscal_periods(uuid,uuid)'::regprocedure));
  raise notice 'FISCALYEAR: db=%, ensure_fiscal_periods md5=%', current_database(), v_md5;
  if v_md5 not in ('acb4338b6d7bba3a8745ed89d362a585', '21a4c6642f94e60b7088bfcac3d9b02b') then
    -- قاعدة فيها بيانات = قاعدة حقيقية: الحارس بيفشل. قاعدة بناء من الصفر (مفيش
    -- مستخدمين ولا شركات) مفيش فيها «منشورة» تقارن بيها، فبتتخطى بنداء صريح
    -- SKIPPED بدل ما تعدّي في صمت.
    if exists (select 1 from auth.users) or exists (select 1 from public.tenants) then
      raise exception 'FISCALYEAR_GUARD: ensure_fiscal_periods مختلفة عن المنشورة (md5=%)', v_md5;
    end if;
    raise notice 'PHASE1_FINGERPRINT: SKIPPED fresh-build ensure_fiscal_periods md5=%', v_md5;
  end if;
end
$guard$;

CREATE OR REPLACE FUNCTION private.ensure_fiscal_periods(_tenant_id uuid, _run_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _years    int[];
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
  -- سنة التسجيل الحالية + ٢٠٢٧ و٢٠٢٨ (اللي التريجر كان بيزرعهم لوحده).
  -- قبل كده المسار ده كان بيفتح ٢٠٢٧ و٢٠٢٨ بس، فشركة اتولدت في ٢٠٢٦ كانت
  -- بتفضل بلا فترة للسنة الحالية، وأول قيد بيتصادم مع «مفيش فترة مفتوحة».
  _years := array(
    select distinct y
      from unnest(array[
        extract(year from (now() at time zone 'Africa/Cairo'))::int,
        2027, 2028
      ]) as y
     order by y
  );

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
  if md5(pg_get_functiondef('private.ensure_fiscal_periods(uuid,uuid)'::regprocedure)) <> '21a4c6642f94e60b7088bfcac3d9b02b' then
    raise exception 'FISCALYEAR_POST: البصمة بعد التطبيق مختلفة';
  end if;
  raise notice 'FISCALYEAR: سنة التسجيل بقت بتتفتح مع التريجر';
end
$post$;

-- ---------------------------------------------------------------------------
-- حارس الحالة النهائية: بعد السلسلة كلها (المصالحة ← المرحلة ١أ) الدالة الصحية
-- لازم تشوف ١٥ مفتاح. لو رجعت ١٤ (إعادة ترتيب، أو ميجريشن أحدث أعاد تعريفها)،
-- الملف بيفشل باسمه بدل ما التعديل يتمسح بصمت.
-- ---------------------------------------------------------------------------
do $final$
declare
  v_def text;
  v_md5 text;
begin
  -- الحارس ده بيفحص حالة، مش رقم ميجريشن: الدالة موجودة وبتشوف ١٥ مفتاح؟
  -- 20270116000000 بتنشئ الدالة لو حزمة المصالحة مش في البناء، فغيابها هنا معناه
  -- إن السلسلة اتكسرت — مش إن ترتيب الدمج مختلف. ولو حزمة المصالحة موجودة بأي
  -- ترقيم، نسختها هي اللي شغالة (059000 مابتكتبش فوق تعريف موجود)، والحارس ده
  -- بيحكم عليها هي.
  if to_regprocedure('public.posting_map_health(uuid)') is null then
    raise exception 'PHASE1_FINAL: public.posting_map_health(uuid) مش موجودة — 20270116000000 كان المفروض تنشئها قبل الملف ده'
      using hint = 'راجع ترتيب الميجريشنز: 20270116000000 قبل 20270116050000.';
  end if;

  v_def := pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure);
  v_md5 := md5(v_def);
  if v_md5 <> '577c8e74c590ec06c4926924863c42d0'
     and position('PURCHASE_DISCOUNT' in v_def) = 0 then
    raise exception 'PHASE1_FINAL: posting_map_health رجعت لقائمة ١٤ مفتاح بعد السلسلة (md5=%) — التعديل اتمسح', v_md5
      using hint = 'راجع ترتيب الميجريشنز: ميجريشن الحزمة دي لازم يجي بعد أي ميجريشن بيعيد تعريف الدالة.';
  end if;
  raise notice 'PHASE1_FINAL: posting_map_health بتشوف ١٥ مفتاح (md5=%)', v_md5;
end
$final$;

-- ---------------------------------------------------------------------------
-- حارس السلوك — مش حارس نص
-- ---------------------------------------------------------------------------
-- الحارس اللي فوق بيتأكد إن الاسم والقائمة موجودين. النسخة القديمة من الدالة
-- فيها الـ١٥ مفتاح برضه، فبتعدّي وهي بتعتبر REVENUE وSALES_RETURNS على 4100
-- تكراراً — يعني كل شركة سليمة بتطلع DUPLICATE_ACCOUNT.
-- فبنبني خريطة سليمة معروفة (شركة وهمية + الحسابات + الصفوف) جوه معاملة فرعية
-- بترجع لورا في كل الأحوال، وبنطلب من الدالة ترجّع صفر صفوف. لو رجّعت تكرار،
-- البناء بيفشل وبيسمّي السبب — مش بيسيب أداة تشخيص بتكدب على اللي بيقراها.
do $behaviour$
declare
  v_tid uuid := gen_random_uuid();
  v_rows int;
  v_dups int;
  v_detail text;
  v_all15 boolean := false;
begin
  if to_regprocedure('public.posting_map_health(uuid)') is null then
    raise exception 'PHASE1_BEHAVIOUR: الدالة مش موجودة — مفيش سلوك يتقاس';
  end if;

  begin
    insert into public.tenants (id, name, slug)
    values (v_tid, 'شركة فحص السلوك', 'behaviour-' || left(v_tid::text, 8));

    insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
    select v_tid, v.code, v.code, v.atype::public.account_type, v.nbal::public.balance_type, true
      from (values
        ('1110','asset','debit'), ('1120','asset','debit'), ('1130','asset','debit'),
        ('1.1.4','asset','debit'), ('1.1.6','asset','debit'), ('1140','asset','debit'),
        ('2110','liability','credit'), ('2120','liability','credit'), ('2.1.5','liability','credit'),
        ('4100','revenue','credit'), ('4110','revenue','credit'), ('4.2.2','revenue','credit'),
        ('5100','expense','debit'), ('5900','expense','debit')
      ) as v(code, atype, nbal);

    insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
    select v_tid, m.pkey, c.id, m.pkey
      from (values
        ('CASH','1110'), ('BANK','1120'), ('AR','1130'), ('AP','2110'),
        ('REVENUE','4100'), ('SALES_RETURNS','4100'),
        ('VAT_PAYABLE','2120'), ('COGS','5100'), ('EXPENSE_DEFAULT','5900'),
        ('SALES_DISCOUNT','4110'), ('INVENTORY','1.1.4'),
        ('VAT_RECEIVABLE','1.1.6'), ('GR_IR_CLEARING','2.1.5'),
        ('GR_IR','2.1.5')
      ) as m(pkey, code)
      join public.chart_of_accounts c on c.tenant_id = v_tid and c.code = m.code;

    -- PURCHASE_DISCOUNT هو المفتاح رقم ١٥، وتوسيع القيد ملك 20270102090000. لو القيد
    -- لسه ١٤، الصف بيترفض بـ23514 — وده مش عيب في الدالة، فبنسجّله كحالة مش كفشل.
    begin
      insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
      select v_tid, 'PURCHASE_DISCOUNT', c.id, 'PURCHASE_DISCOUNT'
        from public.chart_of_accounts c where c.tenant_id = v_tid and c.code = '4.2.2';
      v_all15 := true;
    exception when check_violation then
      v_all15 := false;
    end;

    select count(*) into v_rows from public.posting_map_health(v_tid);
    select count(*) into v_dups from public.posting_map_health(v_tid) where problem = 'DUPLICATE_ACCOUNT';
    select string_agg(problem || '|' || posting_key || '|' || coalesce(detail, ''), ' · ')
      into v_detail from public.posting_map_health(v_tid);

    raise exception using errcode = 'P0001', message = 'PHASE1_BEHAVIOUR_ROLLBACK';
  exception
    when sqlstate 'P0001' then
      if sqlerrm <> 'PHASE1_BEHAVIOUR_ROLLBACK' then
        raise;
      end if;
  end;

  if v_rows is null then
    raise exception 'PHASE1_BEHAVIOUR: الفحص ماوصلش لآخره — الخريطة الوهمية مبنيتش';
  end if;

  -- الشرط الأساسي: مفيش تكرار على حساب مشترك. ده اللي بيفشل على النسخة القديمة،
  -- لأنها بتعتبر REVENUE+SALES_RETURNS على 4100 تكراراً.
  if v_dups <> 0 then
    raise exception 'PHASE1_BEHAVIOUR: posting_map_health بتبلّغ عن % تكرار على خريطة سليمة (REVENUE+SALES_RETURNS على 4100 مسموح بالتصميم): %', v_dups, v_detail
      using hint = 'النسخة اللي شغالة مابتعرّفش التشارك المسموح — راجع تعريف الدالة في 20270116000000.';
  end if;

  -- والشرط الكامل لما القيد بيسمح بـ15 مفتاح (20270102090000 موجود): صفر صفوف خالص.
  if v_all15 and v_rows <> 0 then
    raise exception 'PHASE1_BEHAVIOUR: posting_map_health رجّعت % صف على خريطة 15 مفتاح سليمة: %', v_rows, v_detail;
  end if;

  raise notice 'PHASE1_BEHAVIOUR: خريطة سليمة ⇒ تكرار=0 · صفوف=% · القيد بيسمح بـ15=%', v_rows, v_all15;
end
$behaviour$;
