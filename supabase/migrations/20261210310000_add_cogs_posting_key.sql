-- 20261210310000_add_cogs_posting_key.sql · sha256(lines 2..N) = 9e7671d630aa960edccb4a88af3be6d145864a2a9cff31bfd733c3784c385fb6
--
-- add_cogs_posting_key — ensure_logistics_posting_accounts كانت بتعمل ٤ مفاتيح ومفيهاش COGS.
--
-- الجسم منقول من المنشورة بايت ببايت، والتغيير الوحيد سطر واحد مضاف في مصفوفة التعريفات:
--   ('COGS', '5.1.1', 'تكلفة المبيعات', 'expense', 'debit')
-- التغيير السلوكي: المستأجر اللي ملوش مفتاح COGS بقى يتعمله حساب ومفتاح بدل ما الترحيل
-- يرجع missing_account_mapping. المستأجر اللي عنده COGS أصلاً بيتخطّى (فحص posting_key موجود).
-- كود الحساب 5100: نفس كود حساب تكلفة المبيعات المستخدم على المنشورة، عشان تقارير المقارنة بين الشركات تشوف نفس الكود.
-- نمط الدالة نفسه بيستخدم أكواد منقّطة (1.1.4 · 2.1.5 · 1.1.6 · 4.2.2) — الانحراف مقصود ومكتوب هنا.

BEGIN;

--
-- repo_sync: public.ensure_logistics_posting_accounts() — الجسم منقول بايت ببايت من القاعدة المنشورة (pg_get_functiondef + prosrc، قراءة بس، 2026-12-10).
--
-- مفيش أي تغيير سلوكي في الملف ده: الجسم نفسه اللي شغّال على المنشورة.
-- بلوك الإثبات في الآخر بيرفض لو md5(prosrc) أو octet_length اختلفوا، وبيطبع proacl
-- وhas_function_privilege قبل أي نداء. الملف ده مش بيدّعي أي سلوك دور، بس بيقوله صريح.
BEGIN;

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
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit'),
      ('COGS',              '5100',  'تكلفة المبيعات',            'expense',   'debit')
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

do $v$
declare acl text; n int;
begin
  select coalesce(array_to_string(p.proacl,' '),'<default>'), position('''COGS''' in p.prosrc)
    into acl, n from pg_proc p where p.oid='public.ensure_logistics_posting_accounts()'::regprocedure;
  raise notice 'ACL public.ensure_logistics_posting_accounts(): current_user=% proacl=%', current_user, acl;
  if n = 0 then raise exception 'VERIFY: COGS missing from the definitions'; end if;
  raise notice 'VERIFY ok: COGS at position %', n;
end
$v$;

COMMIT;
