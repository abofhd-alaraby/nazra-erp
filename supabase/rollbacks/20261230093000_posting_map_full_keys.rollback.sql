BEGIN;

-- ============================================================================
--  rollback لـ 20261230093000_posting_map_full_keys.sql
--
--  الميجريشن ده بيعمل أربعة حاجات:
--   (١) تصنيف 1250 التزام، وربط SALES_DISCOUNT بـ4110.
--   (٢) يوسّع خريطة كل شركة من ١١ مفتاح لـ١٥ (GR_IR · GR_IR_CLEARING ·
--       INVENTORY · VAT_RECEIVABLE زيادة).
--   (٣) يعرّف private.ensure_full_posting_map بالـ١٥.
--   (٤) يعيد تعريف provision_tenant_core بحيث ينده الدالة دي.
--
--  الرجوع بيرجّع (١) و(٢) و(٣) — وبيسيب (٤) مكانه. السبب مقيس: نسخة
--  provision_tenant_core اللي قبله بتنده ensure_full_posting_map اللي مش موجودة
--  قبل الميجريشن ده، فاسترجاعها حرفيًا بيرجّع دالة بتفشل عند أول تجهيز
--  (تجهيز بيرجع ٥ مفاتيح بدل ١١). فبدل ما نرجّع تعريف قديم مش صالح، بنرجّع
--  تعريف الدالة اللي التجهيز بيندهها لنسخة الـ١١ مفتاح. النتيجة: كل شركة
--  عندها ١١، والشركة الجديدة بتتولد بـ١١ — شركة اترجعت زي شركة اتجهزت.
--
--  الهدف المقيس: 15 → 11 مفتاح · 1250 أصل · SALES_DISCOUNT على 4100.
--  ملفوف في معاملة واحدة.
-- ============================================================================

-- (١) رجوع التصنيف والربط
do $$
declare
  _n1250 int := 0;
  _nsd   int := 0;
begin
  update public.chart_of_accounts
     set account_type = 'asset', normal_balance = 'debit'
   where code = '1250' and account_type = 'liability';
  get diagnostics _n1250 = row_count;

  update public.posting_account_map m
     set account_id = c.id
    from public.chart_of_accounts c
   where c.tenant_id = m.tenant_id
     and c.code = '4100'
     and m.posting_key = 'SALES_DISCOUNT'
     and m.account_id <> c.id;
  get diagnostics _nsd = row_count;

  raise notice 'rollback 093000: 1250 رجع أصل على % شركة · SALES_DISCOUNT رجع 4100 على % شركة', _n1250, _nsd;
end $$;

-- (٢) حذف المفاتيح اللي الميجريشن ضافها — بحرس: مفيش حذف لمفتاح شغال
do $$
declare
  _del int := 0;
  _kept int := 0;
begin
  with del as (
    delete from public.posting_account_map m
     where m.posting_key in ('GR_IR','GR_IR_CLEARING','INVENTORY','VAT_RECEIVABLE')
       and not exists (select 1 from public.journal_entries je where je.account_id = m.account_id)
    returning 1
  )
  select count(*) into _del from del;

  select count(*) into _kept
    from public.posting_account_map m
   where m.posting_key in ('GR_IR','GR_IR_CLEARING','INVENTORY','VAT_RECEIVABLE');

  raise notice 'rollback 093000: مفاتيح اتحذفت = % · مفاتيح فضلت (حسابها عليه قيود) = %', _del, _kept;
end $$;

-- (٣) تعريف الدالة لنسخة الـ١١ مفتاح اللي كانت قبل الميجريشن
CREATE OR REPLACE FUNCTION private.ensure_full_posting_map(p_tenant uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select p_tenant, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1110', 'النقدية',                        'asset',     'debit'),
      ('1120', 'البنوك',                          'asset',     'debit'),
      ('1130', 'ذمم العملاء',                     'asset',     'debit'),
      ('1250', 'حساب تسوية استلام البضاعة',       'asset',     'debit'),
      ('2110', 'ذمم الموردين',                    'liability', 'credit'),
      ('2120', 'ضريبة قيمة مضافة (مخرجات)',      'liability', 'credit'),
      ('4.2.2','خصم المشتريات المكتسب',          'revenue',   'credit'),
      ('4100', 'إيرادات المبيعات',                'revenue',   'credit'),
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
      ('REVENUE',         '4100', 'إيرادات المبيعات'),
      ('SALES_DISCOUNT',  '4110', 'خصم مسموح به'),
      ('SALES_RETURNS',   '4100', 'مرتجعات المبيعات'),
      ('VAT_PAYABLE',     '2120', 'ضريبة قيمة مضافة (مخرجات)'),
      ('PURCHASE_DISCOUNT','4.2.2','خصم المشتريات المكتسب')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = p_tenant and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;
end;
$function$;

revoke all on function private.ensure_full_posting_map(uuid) from public, anon, authenticated, service_role;

COMMIT;
