-- ACC-01 — ربط الأكواد اليتيمة بأبيهم داخل نفس المستأجر.
--
-- نطاق مضبوط: 1250 (GR/IR) و1290 (ضريبة المدخلات) تحت 1100 (الأصول المتداولة)،
-- و4120 (مرتجع مبيعات) تحت 4100 (إيرادات المبيعات).
--
-- مفيش لمس لأي حساب تاني. ومفيش ربط بين مستأجرين: الربط دائمًا p.tenant_id = c.tenant_id.
-- مفيش تغيير في أي رقم مالي — parent_id بيأثر على شكل التجميع في التقارير بس.
--
-- تصحيح ٢٠٢٦-١٢-٣١: الحزمة كانت بتشترط v_before = 6 بالظبط، وده رقم على بيانات
-- المنشورة. على قاعدة مبنية من الصفر عدد الصفوف مختلف (أو صفر)، فالحزمة كانت
-- بترمي ACC01_UNEXPECTED_SCOPE وتوقف بناء القاعدة. الرقم الثابت على بيانات مش
-- موجودة مش فحص — ده تعطيل.
--
-- البديل: الحزمة بتضمن وجود الحسابات الخمسة بنفسها (بمفتاح وجود، مش بافتراض)،
-- وبعدين تربط. الشرط النهائي هو الثابت الحقيقي: مفيش صف مستهدف بلا أب.

begin;

do $$
declare
  v_seeded int := 0;
  v_bound  int := 0;
  v_left   int;
  v_list   text;
begin
  -- ١أ) الآباء أولًا: 1100 و 4100 لكل مستأجر. مفتاح الوجود = (tenant_id, code).
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance)
  select t.id, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type
    from public.tenants t
    cross join (values
      ('1100', 'الأصول المتداولة',   'asset',   'debit'),
      ('4100', 'إيرادات المبيعات',   'revenue', 'credit')
    ) as v(code, name, atype, nbal)
   where not exists (
     select 1 from public.chart_of_accounts c
      where c.tenant_id = t.id and c.code = v.code);
  get diagnostics v_seeded = row_count;

  -- ١ب) الأبناء: 1250 و 1290 تحت 1100، و 4120 تحت 4100 — نفس المستأجر.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, parent_id)
  select t.id, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, p.id
    from public.tenants t
    cross join (values
      ('1250', 'حساب تسوية استلام البضاعة (GR/IR)', 'asset',   'debit',  '1100'),
      ('1290', 'ضريبة المدخلات',                     'asset',   'debit',  '1100'),
      ('4120', 'مرتجع مبيعات',                       'revenue', 'debit',  '4100')
    ) as v(code, name, atype, nbal, parent_code)
    join public.chart_of_accounts p
      on p.tenant_id = t.id and p.code = v.parent_code
   where not exists (
     select 1 from public.chart_of_accounts c
      where c.tenant_id = t.id and c.code = v.code);
  get diagnostics v_left = row_count;
  v_seeded := v_seeded + v_left;

  -- ٢) الربط: الصفوف الموجودة أصلًا وبلا أب.
  update public.chart_of_accounts c
     set parent_id = p.id,
         updated_at = now()
    from public.chart_of_accounts p
   where c.code in ('1250','1290')
     and c.parent_id is null
     and p.code = '1100'
     and p.tenant_id = c.tenant_id;
  get diagnostics v_bound = row_count;

  update public.chart_of_accounts c
     set parent_id = p.id,
         updated_at = now()
    from public.chart_of_accounts p
   where c.code = '4120'
     and c.parent_id is null
     and p.code = '4100'
     and p.tenant_id = c.tenant_id;
  get diagnostics v_left = row_count;
  v_bound := v_bound + v_left;

  -- ٣) الثابت الحقيقي: مفيش صف مستهدف بلا أب.
  select count(*), string_agg(coalesce(tenant_id::text,'-') || ':' || code, ', ')
    into v_left, v_list
    from public.chart_of_accounts c
   where c.code in ('1250','1290','4120') and c.parent_id is null;

  raise notice 'ACC01: % صف اتزرع · % صف اتربط · % صف لسه بلا أب', v_seeded, v_bound, v_left;

  if v_left <> 0 then
    raise exception 'ACC01_INCOMPLETE: % صف بلا أب — %', v_left, v_list;
  end if;
end $$;

commit;
