-- Adds customers.clv back to the money gate: catalogue row + explicit grant for موظف مبيعات.
-- Why clv was dropped and why it returns: clv = total_purchases - total_credit_notes (net revenue,
-- no COGS term), measured 2026-12-28 14:56, so it belongs with the sales fields.
insert into public.field_catalog (section, field_name, label, hint, is_active, reader)
values ('customers','clv','القيمة مدى الحياة للعميل','صافي الإيراد: المشتريات ناقص إشعارات الدائن', true, 'client')
on conflict (section, field_name) do nothing;

insert into public.role_field_permissions (role_id, section, field_name, can_view, can_edit, tenant_id, reason)
select cr.id, 'customers', 'clv', true, false, cr.tenant_id, 'sales_work'
  from public.custom_roles cr
 where cr.name = 'موظف مبيعات'
   and not exists (select 1 from public.role_field_permissions p
                    where p.role_id = cr.id and p.section = 'customers' and p.field_name = 'clv');

do $$
declare v_cat int; v_rows int;
begin
  select count(*) into v_cat from public.field_catalog where section='customers' and field_name='clv';
  select count(*) into v_rows from public.role_field_permissions where section='customers' and field_name='clv';
  -- the grant already exists on published (measured 2026-12-28 14:56: role_field_permissions already
  -- carries customers.clv with reason sales_work), so the package only has to add the catalogue row.
  raise notice 'CLV CHECK: catalog=% (expect 1) · grants=% (expect >= 1)', v_cat, v_rows;
  if v_cat <> 1 or v_rows < 1 then
    raise exception 'CLV PACKAGE INCOMPLETE';
  end if;
end $$;
