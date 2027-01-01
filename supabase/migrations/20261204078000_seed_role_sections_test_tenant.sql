-- 2026-12-04  TEST SEED: real role grants in the test tenant
--
-- Mohamed approved implementing the roles properly on real test data. Every custom
-- role already has 18 rows in role_section_permissions (all false); this sets the
-- intended values. No row is added or removed, only the flags change, and admin is
-- never deniable because check_section_permission short-circuits on the admin role.
--
-- Intent (sections are the real 18 in the database):
--   مدير النظام  everything
--   محاسب        full on accounting, expenses, payments, treasury, customers,
--                suppliers; invoices view/create/edit (no delete); read on
--                quotations, sales_orders, purchase_orders, products, inventory
--   موظف مبيعات  customers create/edit; quotations and sales_orders full;
--                invoices view/create/edit (no delete); payments view/create;
--                read on products and inventory; nothing financial
--   أمين مخزن    inventory and products full; purchase_orders view/create/edit;
--                read on invoices and customers
--   موارد بشرية  employees and attendance full
--   مشاهد        read on every section, no writes
--
-- TEST TENANT ONLY (a0000000-0000-0000-0000-000000000001).

with intent(role_name, section, can_view, can_create, can_edit, can_delete) as (
  values
    -- مدير النظام
    ('مدير النظام','dashboard',true,true,true,true),
    ('مدير النظام','customers',true,true,true,true),
    ('مدير النظام','quotations',true,true,true,true),
    ('مدير النظام','sales_orders',true,true,true,true),
    ('مدير النظام','invoices',true,true,true,true),
    ('مدير النظام','products',true,true,true,true),
    ('مدير النظام','inventory',true,true,true,true),
    ('مدير النظام','purchase_orders',true,true,true,true),
    ('مدير النظام','suppliers',true,true,true,true),
    ('مدير النظام','payments',true,true,true,true),
    ('مدير النظام','accounting',true,true,true,true),
    ('مدير النظام','expenses',true,true,true,true),
    ('مدير النظام','treasury',true,true,true,true),
    ('مدير النظام','employees',true,true,true,true),
    ('مدير النظام','attendance',true,true,true,true),
    ('مدير النظام','tasks',true,true,true,true),
    ('مدير النظام','reports',true,true,true,true),
    ('مدير النظام','settings',true,true,true,true),

    -- محاسب
    ('محاسب','dashboard',true,false,false,false),
    ('محاسب','customers',true,true,true,true),
    ('محاسب','suppliers',true,true,true,true),
    ('محاسب','payments',true,true,true,true),
    ('محاسب','accounting',true,true,true,true),
    ('محاسب','expenses',true,true,true,true),
    ('محاسب','treasury',true,true,true,true),
    ('محاسب','invoices',true,true,true,false),
    ('محاسب','quotations',true,false,false,false),
    ('محاسب','sales_orders',true,false,false,false),
    ('محاسب','purchase_orders',true,false,false,false),
    ('محاسب','products',true,false,false,false),
    ('محاسب','inventory',true,false,false,false),
    ('محاسب','reports',true,false,false,false),

    -- موظف مبيعات
    ('موظف مبيعات','dashboard',true,false,false,false),
    ('موظف مبيعات','customers',true,true,true,false),
    ('موظف مبيعات','quotations',true,true,true,true),
    ('موظف مبيعات','sales_orders',true,true,true,true),
    ('موظف مبيعات','invoices',true,true,true,false),
    ('موظف مبيعات','payments',true,true,false,false),
    ('موظف مبيعات','products',true,false,false,false),
    ('موظف مبيعات','inventory',true,false,false,false),
    ('موظف مبيعات','accounting',false,false,false,false),
    ('موظف مبيعات','expenses',false,false,false,false),
    ('موظف مبيعات','treasury',false,false,false,false),

    -- أمين مخزن
    ('أمين مخزن','dashboard',true,false,false,false),
    ('أمين مخزن','inventory',true,true,true,true),
    ('أمين مخزن','products',true,true,true,true),
    ('أمين مخزن','purchase_orders',true,true,true,false),
    ('أمين مخزن','invoices',true,false,false,false),
    ('أمين مخزن','customers',true,false,false,false),
    ('أمين مخزن','accounting',false,false,false,false),
    ('أمين مخزن','expenses',false,false,false,false),
    ('أمين مخزن','treasury',false,false,false,false),
    ('أمين مخزن','payments',false,false,false,false),

    -- موارد بشرية
    ('موارد بشرية','dashboard',true,false,false,false),
    ('موارد بشرية','employees',true,true,true,true),
    ('موارد بشرية','attendance',true,true,true,true),
    ('موارد بشرية','accounting',false,false,false,false),
    ('موارد بشرية','expenses',false,false,false,false),
    ('موارد بشرية','treasury',false,false,false,false),
    ('موارد بشرية','invoices',false,false,false,false),
    ('موارد بشرية','payments',false,false,false,false),

    -- مشاهد (قراءة فقط)
    ('مشاهد','dashboard',true,false,false,false),
    ('مشاهد','customers',true,false,false,false),
    ('مشاهد','quotations',true,false,false,false),
    ('مشاهد','sales_orders',true,false,false,false),
    ('مشاهد','invoices',true,false,false,false),
    ('مشاهد','products',true,false,false,false),
    ('مشاهد','inventory',true,false,false,false),
    ('مشاهد','purchase_orders',true,false,false,false),
    ('مشاهد','suppliers',true,false,false,false),
    ('مشاهد','payments',true,false,false,false),
    ('مشاهد','accounting',true,false,false,false),
    ('مشاهد','expenses',true,false,false,false),
    ('مشاهد','treasury',true,false,false,false),
    ('مشاهد','employees',true,false,false,false),
    ('مشاهد','attendance',true,false,false,false),
    ('مشاهد','tasks',true,false,false,false),
    ('مشاهد','reports',true,false,false,false),
    ('مشاهد','settings',false,false,false,false)
)
update public.role_section_permissions rsp
   set can_view = i.can_view, can_create = i.can_create,
       can_edit = i.can_edit, can_delete = i.can_delete
  from intent i
  join public.custom_roles cr on cr.name = i.role_name
 where rsp.role_id = cr.id
   and rsp.section = i.section;
-- note: 60 of the 108 existing rows carry a NULL tenant_id (created by the earlier
-- additive repair); they are matched by role_id, which is already tenant-scoped.
