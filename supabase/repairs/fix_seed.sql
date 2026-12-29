-- supabase/repairs/fix_seed.sql — النسخة ٢ (مسار التعبئة المسمّى)
--
-- **محتاج اتصال مالك (postgres عبر psql).** مش بيتشغّل من التطبيق ولا بمفتاح service_role:
-- التعبئة مسموحة لدور التشغيل بس (tenant_guard_config.ops_role، افتراضي postgres)،
-- والدالة fill_tenant_id مسحوبة الصلاحية من public/anon/authenticated/service_role.
-- لو حد شغّله بدور تاني، بيفشل بصوت عالي — مش بيعدّي بصمت.
--
-- الفرق عن النسخة القديمة: مفيش `UPDATE … SET tenant_id` مباشر.
-- كل تعبئة بتمرّ من public.fill_tenant_id، وده اللي بيسجّلها في audit_trail
-- (changed_fields = {tenant_id}، db_role = current_user، user_id = NULL).
--
-- استبدل :tenant_id بمعرّف الشركة الفعلي.

\set ON_ERROR_STOP on

begin;

select 'chart_of_accounts'      as table_name, public.fill_tenant_id('public.chart_of_accounts'::regclass,      :'tenant_id'::uuid) as filled
union all select 'product_categories',  public.fill_tenant_id('public.product_categories'::regclass,  :'tenant_id'::uuid)
union all select 'customer_categories', public.fill_tenant_id('public.customer_categories'::regclass, :'tenant_id'::uuid)
union all select 'system_settings',     public.fill_tenant_id('public.system_settings'::regclass,     :'tenant_id'::uuid)
union all select 'warehouses',          public.fill_tenant_id('public.warehouses'::regclass,          :'tenant_id'::uuid)
union all select 'custom_roles',        public.fill_tenant_id('public.custom_roles'::regclass,        :'tenant_id'::uuid)
union all select 'fiscal_periods',      public.fill_tenant_id('public.fiscal_periods'::regclass,      :'tenant_id'::uuid)
union all select 'company_settings',    public.fill_tenant_id('public.company_settings'::regclass,    :'tenant_id'::uuid)
order by 1;

-- تحقق: مفيش صفوف بلا شركة في الثمانية
do $$
declare _left integer;
begin
  -- نفس نطاق الكتابة بالحرف: fill_tenant_id بتستثني صف مفتاح البوابة، فالعد لازم يستثنيه كمان.
  select count(*) into _left from (
    select 1 from public.chart_of_accounts      where tenant_id is null
    union all select 1 from public.product_categories  where tenant_id is null
    union all select 1 from public.customer_categories where tenant_id is null
    union all select 1 from public.system_settings     where tenant_id is null
                                                         and setting_key is distinct from 'restore_import'
    union all select 1 from public.warehouses          where tenant_id is null
    union all select 1 from public.custom_roles        where tenant_id is null
    union all select 1 from public.fiscal_periods      where tenant_id is null
    union all select 1 from public.company_settings    where tenant_id is null
  ) s;
  if _left <> 0 then
    raise exception 'FIX_SEED_INCOMPLETE: % صف لسه بلا شركة', _left;
  end if;
  raise notice 'FIX_SEED OK: مفيش صفوف بلا شركة في الثمانية';
end $$;

commit;
