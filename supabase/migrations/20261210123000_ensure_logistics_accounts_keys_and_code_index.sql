-- 20261210123000_ensure_logistics_accounts_keys_and_code_index.sql — ensure_logistics: النوع الصح + مفتاح GR_IR + فهرس (tenant_id, code) — sha256(الأسطر ٢..N) = 722f174c921eaef62c2fca07074bcd7bf3e533090337ba96fc2427ce9d460b50
-- ============================================================================
--  ensure_logistics_posting_accounts: النوع الصح + مفتاح GR_IR + فهرس لكل شركة
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  التلاتة اللي بيتصلحوا:
--  ١) الجسم بيستخدم النوع public.normal_balance_type وهو مش موجود في القاعدة
--     (اسمه balance_type) → 42704، والـEXCEPTION WHEN OTHERS بيحوّله لرد
--     {"success": false}. يعني زرار «إعداد حسابات الترحيل» بيرجّع فشل دايمًا.
--  ٢) المفتاح اسمه GR_IR_CLEARING، وcreate_journal_for_goods_receipt بيقرأ
--     'GR_IR' — يعني حتى لو الحساب اتعمل، القيد مش هيلاقيه.
--  ٣) chart_of_accounts_code_key قيد UNIQUE على (code) لوحده → شركة تانية
--     مش تقدر تعمل نفس الأكواد.
--
--  اللي بيتغير في الجسم: الاسم balance_type، والمفتاح GR_IR بدل
--  GR_IR_CLEARING. باقي الجسم زي ما هو بالحرف، وINVENTORY موجود أصلًا.
--  اللي مش بيتغير: EXCEPTION WHEN OTHERS بيفضل — الزرار بيعتمد على شكل الرد
--  {success, error, sqlstate}، وشيله بيغيّر عقد الواجهة (مش جزء من الإصلاح).
--
--  مقيس قبل الكتابة على المنشورة: صفر تكرار في (tenant_id, code) · ٣٠ حساب
--  كلها في شركة واحدة · مفيش FK على chart_of_accounts(code) (الأربعة على id) ·
--  مفيش ON CONFLICT (code) في الحي · مفيش كائن بينادي القيد القديم بالاسم.
--
--  الإثبات جوّه الملف وبيرجع: قبل/بعد للدالة، قبل/بعد لنفس الإدخال على الفهرس،
--  شركة أ وشركة ب بنفس الأكواد في نفس المعاملة، وقيد إيصال استلام حقيقي.
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
--  ٠) «قبل»
-- ---------------------------------------------------------------------------
select 'قبل' as phase,
       md5(p.prosrc) as md5_prosrc,
       octet_length(p.prosrc) as bytes,
       (p.prosrc like '%normal_balance_type%') as has_wrong_type,
       (p.prosrc like '%GR_IR_CLEARING%') as has_old_key,
       (select pg_get_constraintdef(c.oid) from pg_constraint c
         where c.conrelid = 'public.chart_of_accounts'::regclass
           and c.conname = 'chart_of_accounts_code_key') as code_key
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'ensure_logistics_posting_accounts';

select 'تكرار (tenant_id, code)' as check, count(*) as n
  from (select tenant_id, code from public.chart_of_accounts
         group by 1, 2 having count(*) > 1) d;

--  قبل-١: الزرار على شركة عندها admin — المفروض يفشل
savepoint s_before_fn;
do $before_fn$
declare
  v_user uuid; v_tenant uuid; v_res jsonb;
begin
  select ut.user_id, ut.tenant_id into v_user, v_tenant
    from public.user_tenants ut
   where exists (select 1 from public.user_roles ur
                  where ur.user_id = ut.user_id and ur.tenant_id = ut.tenant_id
                    and ur.role = 'admin')
   order by ut.tenant_id
   limit 1;
  if v_user is null then
    raise notice 'قبل-دالة: مفيش شركة عندها admin — متخطّى';
    return;
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  v_res := public.ensure_logistics_posting_accounts();
  raise notice 'قبل-دالة: شركة % ردّت %', substr(v_tenant::text, 1, 8), v_res;
end
$before_fn$;
rollback to savepoint s_before_fn;

--  قبل-٢: نفس الكود في شركة تانية — المفروض يترفض 23505
savepoint s_before_idx;
do $before_idx$
declare
  v_tenant_b uuid; v_code text;
begin
  select t.tenant_id into v_tenant_b
    from (select tt.id as tenant_id from public.tenants tt) t
   where t.tenant_id <> (select t2.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t2
                          order by t2.tenant_id limit 1)
   order by t.tenant_id limit 1;
  select ca.code into v_code
    from public.chart_of_accounts ca
   where ca.tenant_id = (select t.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t
                          order by t.tenant_id limit 1)
   order by ca.code limit 1;
  if v_tenant_b is null or v_code is null then
    raise notice 'قبل-فهرس: مفيش شركة تانية أو مفيش أكواد — متخطّى';
    return;
  end if;
  begin
    insert into public.chart_of_accounts
      (tenant_id, code, name, account_type, normal_balance, is_active)
    values (v_tenant_b, v_code, 'probe', 'asset', 'debit', true);
    raise notice 'قبل-فهرس: الإدخال عدّى والمتوقع كان رفض — كود %', v_code;
  exception when unique_violation then
    raise notice 'قبل-فهرس: اترفض 23505 زي المتوقع — كود %', v_code;
  end;
end
$before_idx$;
rollback to savepoint s_before_idx;

-- ---------------------------------------------------------------------------
--  ١) الجسم
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  -- Definitions: (posting_key, code, arabic_name, account_type, normal_balance)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR',             '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    -- Skip if already mapped
    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    -- Try find existing account by code
    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    -- Create if missing
    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    -- Map it
    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$;

-- ---------------------------------------------------------------------------
--  ٢) القيد الفريد لكل شركة
-- ---------------------------------------------------------------------------
alter table public.chart_of_accounts
  drop constraint if exists chart_of_accounts_code_key;
alter table public.chart_of_accounts
  add constraint chart_of_accounts_code_key unique (tenant_id, code);

--  بعد-فهرس: نفس الإدخال اللي اترفض فوق — المفروض يعدّي دلوقتي
savepoint s_after_idx;
do $after_idx$
declare
  v_tenant_b uuid; v_code text; v_ok boolean := false;
begin
  select t.tenant_id into v_tenant_b
    from (select tt.id as tenant_id from public.tenants tt) t
   where t.tenant_id <> (select t2.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t2
                          order by t2.tenant_id limit 1)
   order by t.tenant_id limit 1;
  select ca.code into v_code
    from public.chart_of_accounts ca
   where ca.tenant_id = (select t.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t
                          order by t.tenant_id limit 1)
   order by ca.code limit 1;
  if v_tenant_b is null or v_code is null then
    raise notice 'بعد-فهرس: مفيش شركة تانية أو مفيش أكواد — متخطّى';
    return;
  end if;
  begin
    insert into public.chart_of_accounts
      (tenant_id, code, name, account_type, normal_balance, is_active)
    values (v_tenant_b, v_code, 'probe', 'asset', 'debit', true);
    v_ok := true;
  exception when unique_violation then
    v_ok := false;
  end;
  raise notice 'بعد-فهرس: نفس الكود % في شركة تانية — عدّى=%', v_code, v_ok;
  if not v_ok then
    raise exception 'بعد-فهرس فشل: الكود % لسه مرفوض عبر الشركات', v_code;
  end if;
end
$after_idx$;
rollback to savepoint s_after_idx;

-- ---------------------------------------------------------------------------
--  ٣) شركة أ وشركة ب بنفس الأكواد (في نفس المعاملة) + قيد إيصال استلام
-- ---------------------------------------------------------------------------
savepoint s_proof;
do $proof$
declare
  v_a uuid; v_b uuid; v_ua uuid; v_ub uuid;
  v_res jsonb; v_na int; v_nb int; v_ma int; v_mb int;
  v_rid uuid; v_jr jsonb; v_gt uuid;
begin
  select t.tenant_id,
         (select ut.user_id
            from public.user_tenants ut
           where ut.tenant_id = t.tenant_id
             and exists (select 1 from public.user_roles ur
                          where ur.user_id = ut.user_id
                            and ur.tenant_id = ut.tenant_id
                            and ur.role = 'admin')
           order by ut.user_id limit 1)
    into v_a, v_ua
    from (select distinct ut.tenant_id from public.user_tenants ut
           where exists (select 1 from public.user_roles ur
                          where ur.user_id = ut.user_id
                            and ur.tenant_id = ut.tenant_id
                            and ur.role = 'admin')) t
   order by t.tenant_id limit 1;

  select t.tenant_id,
         (select ut.user_id
            from public.user_tenants ut
           where ut.tenant_id = t.tenant_id
             and exists (select 1 from public.user_roles ur
                          where ur.user_id = ut.user_id
                            and ur.tenant_id = ut.tenant_id
                            and ur.role = 'admin')
           order by ut.user_id limit 1)
    into v_b, v_ub
    from (select distinct ut.tenant_id from public.user_tenants ut
           where exists (select 1 from public.user_roles ur
                          where ur.user_id = ut.user_id
                            and ur.tenant_id = ut.tenant_id
                            and ur.role = 'admin')) t
   order by t.tenant_id offset 1 limit 1;

  if v_a is null then
    raise exception 'الإثبات مش ممكن: مفيش شركة عندها admin';
  end if;

  -- شركة أ
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_ua, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  v_res := public.ensure_logistics_posting_accounts();
  perform set_config('role', 'none', true);
  raise notice 'شركة أ %: %', substr(v_a::text, 1, 8), v_res;
  if coalesce((v_res ->> 'success')::boolean, false) is not true then
    raise exception 'شركة أ فشلت: %', v_res;
  end if;

  -- شركة ب بنفس الأكواد، من غير ما نشيل اللي شركة أ عملته
  if v_b is null then
    raise notice 'شركة ب: مفيش شركة تانية عندها admin — متخطّى';
  else
    perform set_config('request.jwt.claims',
                       json_build_object('sub', v_ub, 'role', 'authenticated')::text, true);
    perform set_config('role', 'authenticated', true);
    v_res := public.ensure_logistics_posting_accounts();
    perform set_config('role', 'none', true);
    raise notice 'شركة ب %: %', substr(v_b::text, 1, 8), v_res;
    if coalesce((v_res ->> 'success')::boolean, false) is not true then
      raise exception 'شركة ب فشلت: %', v_res;
    end if;
  end if;

  select count(*) into v_na from public.chart_of_accounts where tenant_id = v_a;
  select count(*) into v_ma from public.posting_account_map where tenant_id = v_a;
  select count(*) into v_nb from public.chart_of_accounts where tenant_id = v_b;
  select count(*) into v_mb from public.posting_account_map where tenant_id = v_b;
  raise notice 'حسابات: أ=% ب=% | مفاتيح الترحيل: أ=% ب=%', v_na, v_nb, v_ma, v_mb;

  if v_b is not null and (v_nb < 4 or v_mb < 4) then
    raise exception 'شركة ب ناقصة: حسابات % مفاتيح %', v_nb, v_mb;
  end if;
  if v_na < 4 or v_ma < 4 then
    raise exception 'شركة أ ناقصة: حسابات % مفاتيح %', v_na, v_ma;
  end if;

  -- قيد إيصال استلام حقيقي على أي شركة عندها admin
  select gr.id, gr.tenant_id into v_rid, v_gt from public.goods_receipts gr
   where gr.status = 'posted'
     and exists (select 1 from public.user_tenants ut
                  where ut.tenant_id = gr.tenant_id and ut.is_default = true)
   order by gr.created_at limit 1;
  select ut.user_id into v_ua from public.user_tenants ut
   where ut.tenant_id = v_gt and ut.is_default = true limit 1;
  if v_rid is null or v_ua is null then
    raise notice 'قيد الاستلام: مفيش إيصال مرحّل على شركة عندها admin — متخطّى';
  else
    perform set_config('request.jwt.claims',
                       json_build_object('sub', v_ua, 'role', 'authenticated')::text, true);
    perform set_config('role', 'authenticated', true);
    v_jr := public.create_journal_for_goods_receipt(v_rid);
    perform set_config('role', 'none', true);
    raise notice 'قيد الاستلام %: %', substr(v_rid::text, 1, 8), v_jr;
    if v_jr::text like '%missing_account_mapping%' then
      raise exception 'قيد الاستلام رجّع missing_account_mapping: %', v_jr;
    end if;
  end if;
end
$proof$;
rollback to savepoint s_proof;

-- ---------------------------------------------------------------------------
--  ٤) «بعد» + تحقق نهائي (أي شرط مش متحقق بيمنع الـcommit)
-- ---------------------------------------------------------------------------
select 'بعد' as phase,
       md5(p.prosrc) as md5_prosrc,
       octet_length(p.prosrc) as bytes,
       (p.prosrc like '%normal_balance_type%') as has_wrong_type,
       (p.prosrc like '%GR_IR_CLEARING%') as has_old_key,
       (select pg_get_constraintdef(c.oid) from pg_constraint c
         where c.conrelid = 'public.chart_of_accounts'::regclass
           and c.conname = 'chart_of_accounts_code_key') as code_key
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'ensure_logistics_posting_accounts';

do $verify$
declare
  v_def text; v_src text;
begin
  select pg_get_constraintdef(c.oid) into v_def
    from pg_constraint c
   where c.conrelid = 'public.chart_of_accounts'::regclass
     and c.conname = 'chart_of_accounts_code_key';
  if v_def is null or v_def not like '%(tenant_id, code)%' then
    raise exception 'تحقق فشل: القيد مش (tenant_id, code) — %', coalesce(v_def, 'NULL');
  end if;

  select p.prosrc into v_src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ensure_logistics_posting_accounts';
  if v_src like '%normal_balance_type%' then
    raise exception 'تحقق فشل: النوع الغلط لسه في الجسم';
  end if;
  if v_src like '%GR_IR_CLEARING%' then
    raise exception 'تحقق فشل: المفتاح القديم لسه في الجسم';
  end if;
  if position('''GR_IR''' in v_src) = 0 then
    raise exception 'تحقق فشل: مفتاح GR_IR مش في الجسم';
  end if;
  if position('''INVENTORY''' in v_src) = 0 then
    raise exception 'تحقق فشل: مفتاح INVENTORY مش في الجسم';
  end if;

  if not has_function_privilege('authenticated',
        to_regprocedure('public.ensure_logistics_posting_accounts()'), 'EXECUTE') then
    raise exception 'تحقق فشل: authenticated مش عنده EXECUTE على الزرار';
  end if;

  raise notice 'كل التحققات عدّت';
end
$verify$;

commit;
