BEGIN;

-- rollback for 20261230180000_posting_map_all_keys.sql
-- ١. بيرجّع تعريف ensure_full_posting_map (١٠ مفاتيح) زي ما كان.
-- ٢. بيشيل صفوف التلات مفاتيح اللي الحزمة بتضيفهم على المنشورة
--    (INVENTORY · VAT_RECEIVABLE · PURCHASE_DISCOUNT) — بشرط إن حسابها مفيش عليه
--    أي قيد محاسبي، وإن الشركة عندها ١٥ مفتاح.
--    GR_IR_CLEARING مابتتشالش عن قصد: موجود قبل الحزمة على شركتين في المنشورة،
--    والحذف كان هيمسح صف قائم مش من الحزمة.
--    لو أي حساب اتستخدم في قيد، الصف بيفضل (وقف آمن: مفيش حذف لمفتاح شغال).
-- ٣. الحسابات اللي اتعملت مابتتحذفش: حذف حساب من الدليل قرار مالك، مش قرار rollback.
do $$
declare
  _deleted int := 0;
  _kept int := 0;
begin
  -- صفوف الخريطة نفسها مابتتمسحش هنا. شكل الـ١٥ مفتاح بيملكه 20261230093000،
  -- والرجوع بتاعه هو اللي بيرجّع الشركات لـ١١. لو الرجوع ده مسح الصفوف،
  -- الشركات القائمة كانت هترجع ١١ والتجهيز يفضل يدي ١٥ — يعني شركة اترجعت
  -- مش زي شركة اتجهزت. الرجوع هنا بيمسح سجل الباكفيل بتاعه بس.
  delete from public.posting_map_backfill_log
   where backfill_run = 'b7c1e0d4-0000-4000-8000-000000180001';
  get diagnostics _deleted = row_count;
  raise notice 'rollback: صفوف سجل الباكفيل اتحذفت = % (صفوف الخريطة اتسابت زي ما هي)', _deleted;

  select count(*) into _kept from public.posting_map_backfill_log;
  raise notice 'rollback: صفوف باقية في السجل = %', _kept;
end $$;
CREATE OR REPLACE FUNCTION private.ensure_full_posting_map(p_tenant uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select p_tenant, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1110', 'النقدية',                        'asset',     'debit'),
      ('1120', 'البنوك',                          'asset',     'debit'),
      ('1130', 'ذمم العملاء',                     'asset',     'debit'),
      ('1250', 'حساب تسوية استلام البضاعة',       'liability', 'credit'),
      ('2110', 'ذمم الموردين',                    'liability', 'credit'),
      ('2120', 'ضريبة قيمة مضافة (مخرجات)',      'liability', 'credit'),
      ('4110', 'خصم مسموح به',                    'revenue',   'debit'),
      ('5100', 'تكلفة المبيعات',                  'expense',   'debit'),
      ('5900', 'مصروفات أخرى',                    'expense',   'debit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = p_tenant and c.code = v.code);

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select p_tenant, m.pkey, c.id, m.descr
    from (values
      ('CASH',            '1110', 'النقدية'),
      ('BANK',            '1120', 'البنوك'),
      ('AR',              '1130', 'ذمم العملاء'),
      ('AP',              '2110', 'ذمم الموردين'),
      ('COGS',            '5100', 'تكلفة المبيعات'),
      ('EXPENSE_DEFAULT', '5900', 'مصروفات أخرى'),
      ('GR_IR',           '1250', 'حساب تسوية استلام البضاعة'),
      ('REVENUE',         '4100', 'إيرادات المبيعات'),
      ('SALES_DISCOUNT',  '4110', 'خصم مسموح به'),
      ('VAT_PAYABLE',     '2120', 'ضريبة قيمة مضافة (مخرجات)')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = p_tenant and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;
end $function$;

drop table if exists public.posting_map_backfill_log;

COMMIT;
