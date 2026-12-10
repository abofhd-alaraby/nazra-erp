-- 20261210130000_ensure_credit_note_accounts_tenant_scoped.sql — ensure_credit_note_posting_accounts: البحث عن 4100 مقيّد بالشركة — sha256(الأسطر ٢..N) = 1cbc877e9fa561306e878e2fe47cc1fd2ce0bc34d09ce19422e51e382c3fc076
-- ============================================================================
--  ensure_credit_note_posting_accounts: الحساب من نفس الشركة بس
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  العيب: السطر
--    WHERE code = '4100' AND (tenant_id = v_tenant OR tenant_id IS NULL) LIMIT 1;
--  بيدوّر بالكود من غير شرط شركة صريح. القيد القديم UNIQUE (code) كان بيضمن
--  إن '4100' موجود مرة واحدة عالميًا فالسطر كان بياخد صف واحد؛ بعد ما القيد بقى
--  UNIQUE (tenant_id, code) ممكن يبقى فيه صف لكل شركة، و`LIMIT 1` مع `OR` بيخلّي
--  القاعدة تختار، مش إحنا.
--
--  القرار: يتشال الفرع العام خالص، والبحث يبقى `tenant_id = v_tenant`.
--  السبب: الدالة نفسها بتعمل الحساب بـ`tenant_id = v_tenant` لو مش لاقياه،
--  فمش محتاجة صف عام. ومقيس على المنشورة: صفوف بـ`tenant_id IS NULL` = ٠،
--  يعني الفرع العام عمره ما اشتغل. والفرع العام كمان كان بيشتغل بس لأنه كان
--  مستحيل على شركة تعمل '4100' بتاعها تحت القيد القديم — وده بقى ممكن دلوقتي.
--
--  باقي الجسم زي ما هو بالحرف. مفيش أي تغيير تاني.
--
--  الإثبات جوّه الملف وبيرجع: بيدخل صف عام '4100' وصف '4100' للشركة في
--  savepoint، ويقيس الدالة قبل وبعد. قبل: بترجّع الصف العام (غلط). بعد:
--  بترجّع صف الشركة. وبعدها الصفوف التجريبية بتتشال.
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
--  ٠) «قبل»
-- ---------------------------------------------------------------------------
select 'قبل' as phase,
       md5(p.prosrc) as md5_prosrc,
       octet_length(p.prosrc) as bytes,
       (p.prosrc like '%tenant_id IS NULL%') as has_global_fallback
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'ensure_credit_note_posting_accounts';

select 'صفوف 4100 حالياً' as k, count(*) as n,
       count(*) filter (where tenant_id is null) as global_rows
  from public.chart_of_accounts where code = '4100';

-- ---------------------------------------------------------------------------
--  ١) صفوف تجريبية (بتتشال في الآخر)
-- ---------------------------------------------------------------------------
savepoint s_setup;
insert into public.chart_of_accounts
  (code, name, name_en, account_type, normal_balance, tenant_id, description)
values ('4100', 'مرتجعات المبيعات (عام)', 'Sales Returns (global)', 'revenue', 'debit', null, 'probe global')
on conflict do nothing;

do $setup$
declare
  v_b uuid;
begin
  select t.tenant_id into v_b
    from (select distinct ut.tenant_id from public.user_tenants ut
           where exists (select 1 from public.user_roles ur
                          where ur.user_id = ut.user_id
                            and ur.tenant_id = ut.tenant_id
                            and ur.role = 'admin')) t
   order by t.tenant_id offset 1 limit 1;
  if v_b is null then
    raise notice 'الإثبات مش ممكن: مفيش شركة تانية عندها admin';
    return;
  end if;
  insert into public.chart_of_accounts
    (code, name, name_en, account_type, normal_balance, tenant_id, description)
  values ('4100', 'مرتجعات المبيعات (شركة)', 'Sales Returns (tenant)', 'revenue', 'debit', v_b, 'probe tenant');
end
$setup$;

--  قبل-النداء: المفروض ترجّع الصف العام (ده العيب)
savepoint s_before_call;
do $before_call$
declare
  v_b uuid; v_ub uuid; v_own uuid; v_res jsonb; v_got uuid;
begin
  select t.tenant_id into v_b
    from (select distinct ut.tenant_id from public.user_tenants ut
           where exists (select 1 from public.user_roles ur
                          where ur.user_id = ut.user_id
                            and ur.tenant_id = ut.tenant_id
                            and ur.role = 'admin')) t
   order by t.tenant_id offset 1 limit 1;
  if v_b is null then return; end if;
  select ut.user_id into v_ub from public.user_tenants ut
   where ut.tenant_id = v_b and ut.is_default = true limit 1;
  select id into v_own from public.chart_of_accounts
   where tenant_id = v_b and code = '4100' limit 1;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_ub, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  v_res := public.ensure_credit_note_posting_accounts();
  perform set_config('role', 'none', true);
  v_got := (v_res ->> 'sales_returns_account_id')::uuid;
  raise notice 'قبل: رجّعت % | بتاع الشركة % | بتاع الشركة صح؟ %',
    substr(v_got::text, 1, 8), substr(v_own::text, 1, 8), (v_got = v_own);
end
$before_call$;
rollback to savepoint s_before_call;

-- ---------------------------------------------------------------------------
--  ٢) الإصلاح
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ensure_credit_note_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_acct_id uuid;
BEGIN
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant'; END IF;

  -- Sales Returns account (contra-revenue)
  SELECT id INTO v_acct_id FROM public.chart_of_accounts
  WHERE tenant_id = v_tenant AND code = '4100' LIMIT 1;

  IF v_acct_id IS NULL THEN
    INSERT INTO public.chart_of_accounts (code, name, name_en, account_type, normal_balance, tenant_id, description)
    VALUES ('4100', 'مرتجعات المبيعات', 'Sales Returns', 'revenue', 'debit', v_tenant, 'حساب عكسي للإيرادات يخصم من المبيعات')
    RETURNING id INTO v_acct_id;
  END IF;

  INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
  VALUES (v_tenant, 'SALES_RETURNS', v_acct_id, 'مرتجعات المبيعات')
  ON CONFLICT (tenant_id, posting_key) DO UPDATE SET account_id = EXCLUDED.account_id, updated_at = now();

  RETURN jsonb_build_object('success', true, 'sales_returns_account_id', v_acct_id);
END;
$function$;

-- ---------------------------------------------------------------------------
--  ٣) بعد النداء: لازم ترجّع صف الشركة
-- ---------------------------------------------------------------------------
savepoint s_after_call;
do $after_call$
declare
  v_b uuid; v_ub uuid; v_own uuid; v_res jsonb; v_got uuid;
begin
  select t.tenant_id into v_b
    from (select distinct ut.tenant_id from public.user_tenants ut
           where exists (select 1 from public.user_roles ur
                          where ur.user_id = ut.user_id
                            and ur.tenant_id = ut.tenant_id
                            and ur.role = 'admin')) t
   order by t.tenant_id offset 1 limit 1;
  if v_b is null then
    raise notice 'بعد: متخطّى (مفيش شركة تانية)';
    return;
  end if;
  select ut.user_id into v_ub from public.user_tenants ut
   where ut.tenant_id = v_b and ut.is_default = true limit 1;
  select id into v_own from public.chart_of_accounts
   where tenant_id = v_b and code = '4100' limit 1;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_ub, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  v_res := public.ensure_credit_note_posting_accounts();
  perform set_config('role', 'none', true);
  v_got := (v_res ->> 'sales_returns_account_id')::uuid;
  raise notice 'بعد: رجّعت % | بتاع الشركة % | بتاع الشركة صح؟ %',
    substr(v_got::text, 1, 8), substr(v_own::text, 1, 8), (v_got = v_own);
  if v_got is distinct from v_own then
    raise exception 'بعد فشل: رجّعت حساب مش بتاع الشركة';
  end if;
end
$after_call$;
rollback to savepoint s_after_call;

--  نشيل الصفوف التجريبية بالاسم (مش rollback، عشان ما نرجّعش استبدال الدالة)
delete from public.chart_of_accounts
 where code = '4100' and description in ('probe global', 'probe tenant');

-- ---------------------------------------------------------------------------
--  ٤) «بعد» + تحقق نهائي
-- ---------------------------------------------------------------------------
select 'بعد' as phase,
       md5(p.prosrc) as md5_prosrc,
       octet_length(p.prosrc) as bytes,
       (p.prosrc like '%tenant_id IS NULL%') as has_global_fallback
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'ensure_credit_note_posting_accounts';

do $verify$
declare v_src text;
begin
  select p.prosrc into v_src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ensure_credit_note_posting_accounts';
  if v_src like '%tenant_id IS NULL%' then
    raise exception 'تحقق فشل: الفرع العام لسه موجود';
  end if;
  if position('tenant_id = v_tenant AND code = ''4100''' in v_src) = 0 then
    raise exception 'تحقق فشل: البحث مش مقيّد بالشركة';
  end if;
  if (select count(*) from public.chart_of_accounts where tenant_id is null) > 0 then
    raise exception 'تحقق فشل: صفوف تجريبية فضلت (tenant_id IS NULL)';
  end if;
  raise notice 'كل التحققات عدّت';
end
$verify$;
-- === نهاية الملف المسجّل (الهاش فوق بيغطي لحد هنا) ===
do $log$
begin
  if to_regclass('public.migration_log') is null then
    raise notice 'migration_log مش موجود — التنفيذ ده مش مسجّل';
    return;
  end if;
  insert into public.migration_log (filename, file_sha256, file_lines, note)
  values ('20261210130000_ensure_credit_note_accounts_tenant_scoped.sql',
          'e04bdd893a057bc0b7f1b246219f2a6a1c863d96a62e666dc9a651c83cebe550',
          221,
          'ensure_credit_note_posting_accounts: البحث عن 4100 مقيّد بالشركة')
  on conflict (filename, file_sha256) do nothing;
end
$log$;

commit;
