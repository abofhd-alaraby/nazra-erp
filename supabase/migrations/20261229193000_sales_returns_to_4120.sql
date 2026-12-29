-- 20261229193000_sales_returns_to_4120
--
-- قرار محمد («أعمل الصح») على بند 236ب: مرتجعات المبيعات حساب لوحده.
--
-- الحساب 4120 «مرتجع مبيعات» موجود في الدليل. المشكلة كانت إن مفتاح
-- SALES_RETURNS في posting_account_map بيشاور على 4100 (إيرادات المبيعات)،
-- فالمرتجع بيتخصم من نفس حساب الإيراد بدل ما يبان في حسابه.
--
-- ١. الزرع: SALES_RETURNS -> 4120، و4120 بيتزرع قبل الخريطة جوه نفس الدالة
--    (لو بعده الـjoin مش هيلاقيه والخريطة تطلع ناقصة).
-- ٢. المستأجرين الموجودين: 4120 يتزرع لو ناقص، والخريطة تتحول لـ4120.
-- ٣. صف القرار NAZRA-DEC-236B يتقفل: decided_by + decided_at + نص القرار.
--    القفل ده هو اللي بيرجّع التكرار DEFECT لو حد رجّع الخريطة لـ4100.
--
-- القيد التصحيحي للمرتجعات المرحّلة قبل القرار: ميجريشن منفصلة، لأنه بيكتب
-- قيود على بيانات قائمة ومحتاج قياس على بيانات حقيقية الأول.

CREATE OR REPLACE FUNCTION private.seed_tenant_chart(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _n   int := 0;
  _acc int := 0;
begin
  if p_tenant_id is null then
    raise exception 'SEED_CHART_NO_TENANT' using errcode = '22023';
  end if;

  -- (و) دليل الحسابات: نفس الـ٢٧ حساب القياسي اللي بيزرعه 20260203063444،
  --     بس بـ tenant_id الشركة. (الحسابات المزروعة القديمة بـNULL مش بتتلمس.)
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance, description)
  values
    (p_tenant_id, '1000', 'الأصول', 'Assets', 'asset', 'debit', 'إجمالي الأصول'),
    (p_tenant_id, '1100', 'الأصول المتداولة', 'Current Assets', 'asset', 'debit', 'الأصول المتداولة'),
    (p_tenant_id, '1110', 'النقدية', 'Cash', 'asset', 'debit', 'النقدية في الصندوق'),
    (p_tenant_id, '1120', 'البنوك', 'Banks', 'asset', 'debit', 'الأرصدة البنكية'),
    (p_tenant_id, '1130', 'ذمم العملاء', 'Accounts Receivable', 'asset', 'debit', 'المستحقات من العملاء'),
    (p_tenant_id, '1140', 'المخزون', 'Inventory', 'asset', 'debit', 'المخزون السلعي'),
    (p_tenant_id, '1150', 'مصروفات مدفوعة مقدماً', 'Prepaid Expenses', 'asset', 'debit', 'مصروفات مدفوعة مقدماً'),
    (p_tenant_id, '2000', 'الخصوم', 'Liabilities', 'liability', 'credit', 'إجمالي الخصوم'),
    (p_tenant_id, '2100', 'الخصوم المتداولة', 'Current Liabilities', 'liability', 'credit', 'الخصوم المتداولة'),
    (p_tenant_id, '2110', 'ذمم الموردين', 'Accounts Payable', 'liability', 'credit', 'المستحقات للموردين'),
    (p_tenant_id, '2120', 'ضريبة القيمة المضافة', 'VAT Payable', 'liability', 'credit', 'ضريبة القيمة المضافة المستحقة'),
    (p_tenant_id, '2130', 'مصروفات مستحقة', 'Accrued Expenses', 'liability', 'credit', 'مصروفات مستحقة الدفع'),
    (p_tenant_id, '3000', 'حقوق الملكية', 'Equity', 'equity', 'credit', 'حقوق الملكية'),
    (p_tenant_id, '3100', 'رأس المال', 'Capital', 'equity', 'credit', 'رأس المال المدفوع'),
    (p_tenant_id, '3200', 'الأرباح المحتجزة', 'Retained Earnings', 'equity', 'credit', 'الأرباح المحتجزة'),
    (p_tenant_id, '4000', 'الإيرادات', 'Revenue', 'revenue', 'credit', 'إجمالي الإيرادات'),
    (p_tenant_id, '4100', 'إيرادات المبيعات', 'Sales Revenue', 'revenue', 'credit', 'إيرادات المبيعات'),
    (p_tenant_id, '4200', 'إيرادات الخدمات', 'Service Revenue', 'revenue', 'credit', 'إيرادات الخدمات'),
    (p_tenant_id, '4900', 'إيرادات أخرى', 'Other Revenue', 'revenue', 'credit', 'إيرادات متنوعة'),
    (p_tenant_id, '5000', 'المصروفات', 'Expenses', 'expense', 'debit', 'إجمالي المصروفات'),
    (p_tenant_id, '5100', 'تكلفة المبيعات', 'Cost of Sales', 'expense', 'debit', 'تكلفة البضاعة المباعة'),
    (p_tenant_id, '5200', 'مصروفات الرواتب', 'Salary Expenses', 'expense', 'debit', 'مصروفات الرواتب والأجور'),
    (p_tenant_id, '5300', 'مصروفات الإيجار', 'Rent Expenses', 'expense', 'debit', 'مصروفات الإيجار'),
    (p_tenant_id, '5400', 'مصروفات المرافق', 'Utilities Expenses', 'expense', 'debit', 'مصروفات الكهرباء والماء'),
    (p_tenant_id, '5500', 'مصروفات النقل', 'Transportation Expenses', 'expense', 'debit', 'مصروفات النقل والشحن'),
    (p_tenant_id, '5600', 'مصروفات التسويق', 'Marketing Expenses', 'expense', 'debit', 'مصروفات الإعلان والتسويق'),
    (p_tenant_id, '5900', 'مصروفات أخرى', 'Other Expenses', 'expense', 'debit', 'مصروفات متنوعة');
  get diagnostics _n = row_count;
  _acc := _n;

  update public.chart_of_accounts c set parent_id = p.id
    from public.chart_of_accounts p
   where c.tenant_id = p_tenant_id and p.tenant_id = p_tenant_id
     and ((c.code = '1100' and p.code = '1000')
       or (c.code in ('1110','1120','1130','1140','1150') and p.code = '1100')
       or (c.code = '2100' and p.code = '2000')
       or (c.code in ('2110','2120','2130') and p.code = '2100')
       or (c.code in ('3100','3200') and p.code = '3000')
       or (c.code in ('4100','4200','4900') and p.code = '4000')
       or (c.code in ('5100','5200','5300','5400','5500','5600','5900') and p.code = '5000'));

  -- (ز) حسابات الترحيل: نفس تعريفات ensure_logistics_posting_accounts و
  --     ensure_credit_note_posting_accounts، مكتوبة هنا بشكل مباشر.
  --     ليه مش بنناديهم؟ لأنهم بيقروا auth.uid() من الجلسة (فمش قابلين للنداء من
  --     مسار بياخد الهوية كوسيط)، وبيرجّعوا {success:false} بدل ما يرفعوا استثناء —
  --     يعني فشلهم كان هيعدّي التجهيز بشركة من غير خريطة ترحيل. هنا الفشل بيرفع.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select p_tenant_id, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1.1.4', 'المخزون',                   'asset',     'debit'),
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)', 'asset',     'debit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',    'liability', 'credit'),
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = p_tenant_id and c.code = v.code);

  -- مرتجعات المبيعات: الحساب 4100 الموجود في الدليل القياسي هو «إيرادات المبيعات»،
  -- ودالة ensure_credit_note_posting_accounts الحالية بتستخدمه هو نفسه لـSALES_RETURNS.
  -- الحزمة بتكرر نفس السلوك بدل ما تخترع حساب عكسي جديد — ده قرار محاسبي مش قرار حزمة.
    -- 4120 لازم يكون موجود قبل الخريطة، وإلا الـjoin مش هيلاقيه (قرار 236ب).
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance)
  values (p_tenant_id, '4120', 'مرتجع مبيعات', 'Sales Returns', 'revenue', 'debit')
  on conflict do nothing;

insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select p_tenant_id, m.pkey, c.id, m.descr
    from (values
      ('INVENTORY',         '1.1.4', 'المخزون'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب'),
      ('SALES_RETURNS',     '4120',  'مرتجعات المبيعات')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = p_tenant_id and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;


  -- (و-٢) الحسابات الخمسة اللي على المنشورة ومش في الزرع القديم (2026-12-29).
  --       الأكواد والأسماء والأنواع مسحوبة من الكتالوج الحيّ بالحرف.
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance)
  values
    (p_tenant_id, '1250', 'حساب تسوية استلام البضاعة (GR/IR)', null, 'asset', 'debit'),
    (p_tenant_id, '1290', 'ضريبة المدخلات', null, 'asset', 'debit'),
    (p_tenant_id, '3300', 'أرصدة افتتاحية', 'Opening balances', 'equity', 'credit'),
    (p_tenant_id, '4110', 'خصم مسموح به', 'Sales Discounts Allowed', 'revenue', 'debit'),
    (p_tenant_id, '4120', 'مرتجع مبيعات', 'Sales Returns', 'revenue', 'debit')
  on conflict do nothing;

  -- (ز-٢) خريطة الترحيل الكاملة: ١٤ مفتاح زي الحيّة بالحرف. المفاتيح الخمسة اللي
  --       الحزمة القديمة بتزرعها بتفضل زي ما هي (on conflict do nothing)، والناقص
  --       التسعة بيتضاف بأرقام حسابات المنشورة: CASH→1110 · BANK→1120 · AR→1130 ·
  --       AP→2110 · COGS→5100 · EXPENSE_DEFAULT→5900 · GR_IR→1250 · REVENUE→4100 ·
  --       SALES_DISCOUNT→4110.
  --       من غير المفاتيح دي `_payment_row_and_journal` (وبالتالي أي دفعة نقدية أو
  --       بنكية) بترمي «لم يتم العثور على الحساب: CASH/BANK/AR».
  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select p_tenant_id, m.pkey, c.id, m.descr
    from (values
      ('CASH',            '1110', 'النقدية'),
      ('BANK',            '1120', 'البنوك'),
      ('AR',              '1130', 'ذمم العملاء'),
      ('AP',              '2110', 'ذمم الموردين'),
      ('COGS',            '5100', 'تكلفة المبيعات'),
      ('EXPENSE_DEFAULT', '5900', 'مصروفات أخرى'),
      ('GR_IR',           '1250', 'حساب تسوية استلام البضاعة (GR/IR)'),
      ('REVENUE',         '4100', 'إيرادات المبيعات'),
      ('SALES_DISCOUNT',  '4110', 'خصم مسموح به')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = p_tenant_id and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;

  select count(*) into _n from public.chart_of_accounts where tenant_id = p_tenant_id;


  -- VAT_PAYABLE: كان ناقص من مسار التجهيز. الحساب 2120 بيتزرع في الدليل،
  -- والمفتاح بيتربط بيه. قبل كده أي فاتورة عليها tax_amount كانت بتدوّر على
  -- مفتاح مش موجود، وposting_map_health كانت بتقول MISSING_KEY.
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance, is_active)
  select p_tenant_id, '2120', 'ضريبة القيمة المضافة (مخرجات)', 'VAT Payable', 'liability', 'credit', true
  where not exists (select 1 from public.chart_of_accounts c
                     where c.tenant_id = p_tenant_id and c.code = '2120');

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select p_tenant_id, 'VAT_PAYABLE', c.id, 'ضريبة قيمة مضافة (مخرجات)'
    from public.chart_of_accounts c
   where c.tenant_id = p_tenant_id and c.code = '2120'
  on conflict (tenant_id, posting_key) do nothing;

  return jsonb_build_object(
    'accounts',      _n,
    'posting_keys',  (select count(*) from public.posting_account_map m where m.tenant_id = p_tenant_id)
  );
end
$function$;



-- ٢) المستأجرين الموجودين
insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance)
select t.id, '4120', 'مرتجع مبيعات', 'Sales Returns', 'revenue', 'debit'
  from public.tenants t
 where not exists (select 1 from public.chart_of_accounts c
                    where c.tenant_id = t.id and c.code = '4120');

update public.posting_account_map m
   set account_id = c.id
  from public.chart_of_accounts c
 where m.posting_key = 'SALES_RETURNS'
   and c.tenant_id = m.tenant_id
   and c.code = '4120'
   and m.account_id <> c.id;

-- ٣) قفل القرار
update public.posting_map_decision_register
   set status = 'resolved',
       decided_by = 'محمد',
       decided_at = now(),
       summary = summary || ' القرار (29 ديسمبر): مرتجعات المبيعات حساب لوحده — SALES_RETURNS -> 4120. اتنفذ، والصف اتقفل. لو التكرار رجع، posting_map_health بترجّع DEFECT والـgate بترمي.'
 where decision_ref = 'NAZRA-DEC-236B';
