-- مرتجع المبيعات على حسابه المقابل 4120، مش على حساب الإيراد 4100.
--
-- العيب: posting_account_map كان بيوجّه SALES_RETURNS لـ4100 (إيرادات المبيعات)،
-- فمرتجع مبيعات كان بيترحّل على نفس حساب الإيراد ويرفعه بدل ما يخفضه. الشجرة على
-- المنشورة فيها 4120 «مرتجع مبيعات» بنوع revenue ورصيد طبيعي debit — أي حساب مقابل
-- جاهز، فالمشكلة كانت في التوجيه وفي إن الشجرة اللي بينشئها التجهيز مش فيها 4120.
--
-- التغيير: (١) 4120 يتزرع لكل مستأجر عنده خريطة مفاتيح، (٢) المفتاح بيتحوّل لـ4120،
-- (٣) private.seed_posting_accounts بتزرع 4120 وتوجّه المفتاح ليه، فالشركة الجديدة
-- بتطلع صح من أول يوم.
--
-- ملاحظة على الترتيب: الحزمة دي بتعيد تعريف seed_posting_accounts بالكامل. لو رجعت،
-- لازم ترجع قبل حزمة PURCHASE_DISCOUNT (5950) لأنها بتعيد تعريف نفس الدالة بعدها.

-- (١) الحساب
insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance, is_active)
select distinct m.tenant_id, '4120', 'مرتجع مبيعات', 'Sales Returns',
       'revenue'::public.account_type, 'debit'::public.balance_type, true
  from public.posting_account_map m
 where not exists (select 1 from public.chart_of_accounts c
                    where c.tenant_id = m.tenant_id and c.code = '4120');

-- (٢) التوجيه للمستأجرين الموجودين
update public.posting_account_map m
   set account_id = c.id, updated_at = now()
  from public.chart_of_accounts c
 where c.tenant_id = m.tenant_id
   and c.code = '4120'
   and m.posting_key = 'SALES_RETURNS'
   and m.account_id is distinct from c.id;

-- (٣) التجهيز الجديد
create or replace function private.seed_posting_accounts(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _mapped integer;
begin
  if _tid is null then
    raise exception 'NO_TENANT: مفيش شركة' using errcode = '42501';
  end if;

  -- The four accounts the standard chart does not carry. 1140 (inventory) already exists there.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select _tid, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)', 'asset',     'debit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',    'liability', 'credit'),
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit'),
      ('4110',  'خصم مبيعات مسموح به',       'revenue',   'credit'),
      ('4120',  'مرتجع مبيعات',               'revenue',   'debit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = _tid and c.code = v.code);

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select _tid, m.pkey, c.id, m.descr
    from (values
      ('CASH',             '1110',  'النقدية في الصندوق'),
      ('BANK',             '1120',  'الحسابات البنكية'),
      ('AR',               '1130',  'ذمم العملاء (مدينون)'),
      ('AP',               '2110',  'ذمم الموردين (دائنون)'),
      ('REVENUE',          '4100',  'إيرادات المبيعات'),
      ('VAT_PAYABLE',      '2120',  'ضريبة القيمة المضافة'),
      ('SALES_RETURNS',    '4120',  'مردودات المبيعات (حساب مقابل)'),
      ('COGS',             '5100',  'تكلفة البضاعة المباعة'),
      ('EXPENSE_DEFAULT',  '5900',  'مصروفات أخرى — افتراضي'),
      ('SALES_DISCOUNT',   '4110',  'خصم مبيعات مسموح به'),
      ('INVENTORY',        '1140',  'المخزون'),
      ('VAT_RECEIVABLE',   '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
      ('GR_IR_CLEARING',   '2.1.5', 'بضاعة في الطريق (وسيط)'),
      ('PURCHASE_DISCOUNT','4.2.2', 'خصم المشتريات المكتسب'),
      ('GR_IR',            '2.1.5', 'بضاعة في الطريق (وسيط)')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;

  select count(*) into _mapped
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
   where m.tenant_id = _tid;

  return _mapped;
end;
$fn$;

comment on function private.seed_posting_accounts(uuid) is
  'Seeds every posting key the code calls for one tenant, idempotently, and returns how many keys resolve to an account of that tenant.';

-- ---------------------------------------------------------------------------
-- 2. Verify per key, not by counting rows
-- ---------------------------------------------------------------------------;

-- تحقق: أي مستأجر عنده المفتاح لازم يشاور على 4120 بعد الترحيل
do $chk$
declare _bad int;
begin
  select count(*) into _bad
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id
   where m.posting_key = 'SALES_RETURNS' and c.code <> '4120';
  if _bad > 0 then
    raise exception 'RETURNS_4120_FAIL: % صف لسه بيوجّه SALES_RETURNS على غير 4120', _bad;
  end if;
end
$chk$;
