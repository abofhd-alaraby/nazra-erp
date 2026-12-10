-- 20261210130000_ensure_logistics_type_and_keys_only.sql — ensure_logistics: النوع الصح + مفتاح GR_IR — من غير أي لمس للفهرس — sha256(الأسطر ٢..N) = 386395051299ef1ebeb94e3eddf840e6baf44d9594b8a45465baa24272c755d8
-- ============================================================================
--  ensure_logistics_posting_accounts: النوع الصح + مفتاح GR_IR
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  بيصلح حاجتين في الجسم بس، ومش بيلمس أي قيد أو فهرس:
--  ١) الجسم بيستخدم النوع public.normal_balance_type وهو مش موجود (اسمه
--     balance_type) → 42704، والـEXCEPTION WHEN OTHERS بيحوّله لرد
--     {"success": false}. يعني زرار «إعداد حسابات الترحيل» بيرجّع فشل دايمًا.
--  ٢) المفتاح اسمه GR_IR_CLEARING، وcreate_journal_for_goods_receipt بيقرأ
--     'GR_IR' — يعني حتى لو الحساب اتعمل، القيد مش هيلاقيه.
--
--  اللي بيتغير في الجسم: balance_type، وGR_IR بدل GR_IR_CLEARING.
--  باقي الجسم زي ما هو بالحرف، وINVENTORY موجود أصلًا، والـEXCEPTION WHEN
--  OTHERS بيفضل لأن الزرار بيعتمد على شكل الرد {success, error, sqlstate}.
--
--  مش بيتغير: chart_of_accounts_code_key ولا أي كائن تاني. القيد بيفضل زي ما هو.
-- ============================================================================

begin;

select 'قبل' as phase,
       md5(p.prosrc) as md5_prosrc,
       octet_length(p.prosrc) as bytes,
       (p.prosrc like '%normal_balance_type%') as has_wrong_type,
       (p.prosrc like '%GR_IR_CLEARING%') as has_old_key
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'ensure_logistics_posting_accounts';

--  قبل: الزرار على شركة عندها admin — المفروض يفشل
savepoint s_before_fn;
do $before_fn$
declare v_user uuid; v_tenant uuid; v_res jsonb;
begin
  select ut.user_id, ut.tenant_id into v_user, v_tenant
    from public.user_tenants ut
   where exists (select 1 from public.user_roles ur
                  where ur.user_id = ut.user_id and ur.tenant_id = ut.tenant_id
                    and ur.role = 'admin')
   order by ut.tenant_id limit 1;
  if v_user is null then
    raise notice 'قبل: مفيش شركة عندها admin — متخطّى';
    return;
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  v_res := public.ensure_logistics_posting_accounts();
  perform set_config('role', 'none', true);
  raise notice 'قبل: شركة % ردّت %', substr(v_tenant::text, 1, 8), v_res;
end
$before_fn$;
rollback to savepoint s_before_fn;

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

--  بعد: نفس الشركة — المفروض تنجح
savepoint s_after_fn;
do $after_fn$
declare v_user uuid; v_tenant uuid; v_res jsonb; v_accounts int; v_maps int;
begin
  select ut.user_id, ut.tenant_id into v_user, v_tenant
    from public.user_tenants ut
   where exists (select 1 from public.user_roles ur
                  where ur.user_id = ut.user_id and ur.tenant_id = ut.tenant_id
                    and ur.role = 'admin')
   order by ut.tenant_id limit 1;
  if v_user is null then
    raise notice 'بعد: مفيش شركة عندها admin — متخطّى';
    return;
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  v_res := public.ensure_logistics_posting_accounts();
  perform set_config('role', 'none', true);
  select count(*) into v_accounts from public.chart_of_accounts where tenant_id = v_tenant;
  select count(*) into v_maps from public.posting_account_map where tenant_id = v_tenant;
  raise notice 'بعد: شركة % ردّت % | حسابات % | مفاتيح %',
    substr(v_tenant::text, 1, 8), v_res, v_accounts, v_maps;
  if coalesce((v_res ->> 'success')::boolean, false) is not true then
    raise exception 'بعد فشل: %', v_res;
  end if;
  if v_maps < 1 then
    raise exception 'بعد فشل: مفيش مفاتيح ترحيل للشركة';
  end if;
end
$after_fn$;
rollback to savepoint s_after_fn;

select 'بعد' as phase,
       md5(p.prosrc) as md5_prosrc,
       octet_length(p.prosrc) as bytes,
       (p.prosrc like '%normal_balance_type%') as has_wrong_type,
       (p.prosrc like '%GR_IR_CLEARING%') as has_old_key
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname = 'ensure_logistics_posting_accounts';

do $verify$
declare v_src text;
begin
  select p.prosrc into v_src from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ensure_logistics_posting_accounts';
  if v_src like '%normal_balance_type%' then raise exception 'تحقق فشل: النوع الغلط لسه'; end if;
  if v_src like '%GR_IR_CLEARING%' then raise exception 'تحقق فشل: المفتاح القديم لسه'; end if;
  if position('''GR_IR''' in v_src) = 0 then raise exception 'تحقق فشل: GR_IR مش موجود'; end if;
  if position('''INVENTORY''' in v_src) = 0 then raise exception 'تحقق فشل: INVENTORY مش موجود'; end if;
  if not has_function_privilege('authenticated',
       to_regprocedure('public.ensure_logistics_posting_accounts()'), 'EXECUTE') then
    raise exception 'تحقق فشل: authenticated مش عنده EXECUTE';
  end if;
  raise notice 'كل التحققات عدّت';
end
$verify$;

commit;
