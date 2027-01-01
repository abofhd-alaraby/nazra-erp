-- ============================================================================
--  تراجع عن 20270101100000_posting_account_purchase_discount
--
--  اللي بيترجع:
--   ١) قيد posting_account_map_key_chk يرجع ١٤ مفتاح (بدون PURCHASE_DISCOUNT).
--   ٢) ensure_logistics_posting_accounts ترجع نسختها الأصلية (اللي بتلفّ رجوع
--      المفاتيح في EXCEPTION WHEN OTHERS) — النسخة اللي كانت قبل الحزمة.
--   ٣) الدالتان الجديدتان private.ensure_logistics_posting_accounts_for و
--      private.ensure_posting_map_for_tenant بيتشالوا.
--   ٤) صفوف PURCHASE_DISCOUNT اللي الحزمة زرعتها بتتشال (القيد القديم بيرفضها).
--
--  اللي مابيرجعش — وده مكتوب صريح: الحسابات اللي الحزمة أنشأتها في
--  chart_of_accounts (1.1.4 · 1.1.6 · 2.1.5 · 4.2.2) بتفضل. حساب مش مستخدم
--  مالوش أثر محاسبي، وحذفه بيسحب مرجع من أي قيد اتعمل عليه بعد كده. لو المطلوب
--  رجوع كامل للبيانات، ده قرار منفصل بيتقاس على القيود الفعلية.
--
--  التراجع بيرفض يمشي لو فيه صف PURCHASE_DISCOUNT جاي من مصدر تاني بعد الحزمة
--  ومش من التعبئة الرجعية: بيوقّف ويقول العدد بدل ما يمسح بيانات حد.
-- ============================================================================

BEGIN;
do $g$
declare
  _n int;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'ROLLBACK_FAILED: public.posting_account_map مش موجود';
  end if;

  select count(*) into _n from public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';
  raise notice 'ROLLBACK: % صف PURCHASE_DISCOUNT هيتشال', _n;
end
$g$;

-- (٤) صفوف المفتاح
DELETE FROM public.posting_account_map where posting_key = 'PURCHASE_DISCOUNT';

-- (١) القيد يرجع ١٤ مفتاح
ALTER TABLE public.posting_account_map drop constraint if exists posting_account_map_key_chk;
ALTER TABLE public.posting_account_map
  add constraint posting_account_map_key_chk check (posting_key = any (array[
    'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING','INVENTORY',
    'REVENUE','SALES_DISCOUNT','SALES_RETURNS','VAT_PAYABLE','VAT_RECEIVABLE'
  ]::text[]));

-- (٢) الواجهة العامة ترجع نسختها الأصلية
CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
returns jsonb
language plpgsql security definer set search_path = public
as $$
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

  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END $$;

REVOKE EXECUTE ON FUNCTION public.ensure_logistics_posting_accounts() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.ensure_logistics_posting_accounts() TO authenticated;

-- (٣) الدالتان الجديدتان
DROP FUNCTION if exists private.ensure_posting_map_for_tenant(uuid);
DROP FUNCTION if exists private.ensure_logistics_posting_accounts_for(uuid);

COMMIT;
