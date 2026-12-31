-- ACC-01 — ربط الأكواد اليتيمة بأبيهم داخل نفس المستأجر.
--
-- نطاق مضبوط: 1250 (GR/IR) و1290 (ضريبة المدخلات) تحت 1100 (الأصول المتداولة)،
-- و4120 (مرتجع مبيعات) تحت 4100 (إيرادات المبيعات). الصفوف المستهدفة: 6 (3 لكل مستأجر).
--
-- مفيش لمس لأي حساب تاني. ومفيش ربط بين مستأجرين: الربط دائمًا p.tenant_id = c.tenant_id.
-- مفيش تغيير في أي رقم مالي — parent_id بيأثر على شكل التجميع في التقارير بس.

begin;

do $$
declare
  v_before int;
  v_after  int;
begin
  select count(*) into v_before
    from public.chart_of_accounts c
   where c.code in ('1250','1290','4120') and c.parent_id is null;

  if v_before <> 6 then
    raise exception 'ACC01_UNEXPECTED_SCOPE: المتوقع 6 صفوف يتيمة، الموجود %', v_before;
  end if;

  update public.chart_of_accounts c
     set parent_id = p.id,
         updated_at = now()
    from public.chart_of_accounts p
   where c.code in ('1250','1290')
     and c.parent_id is null
     and p.code = '1100'
     and p.tenant_id = c.tenant_id;

  update public.chart_of_accounts c
     set parent_id = p.id,
         updated_at = now()
    from public.chart_of_accounts p
   where c.code = '4120'
     and c.parent_id is null
     and p.code = '4100'
     and p.tenant_id = c.tenant_id;

  select count(*) into v_after
    from public.chart_of_accounts c
   where c.code in ('1250','1290','4120') and c.parent_id is null;

  if v_after <> 0 then
    raise exception 'ACC01_INCOMPLETE: % صف فضل بلا أب', v_after;
  end if;
end $$;

commit;
