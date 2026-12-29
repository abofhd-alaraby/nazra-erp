-- 20261229165000_role_section_baseline_explicit
--
-- المشكلة: 20261204074000_role_section_baseline بتبني الحالة المعروفة الصح
-- للصلاحيات بـ`select distinct ... from pg_policies`. يعني القايمة مشتقة من
-- نص سياسات RLS، فأي اختلاف في نص qual/with_check بين إصدارات PostgreSQL
-- بيغيّر عدد الصفوف — وبعدين 20261216151000_invoice_money_rpc_gate بيرفض
-- بـBASELINE_MISSING لأنه بيدوّر على صف مش موجود.
--
-- المقاس: PostgreSQL 16.2 → ٤٦ صف والبناء بيكمل. PostgreSQL 17.12 → صفر صف
-- والبناء بيسقط عند (accountant, invoices, view). نفس الملفات، نظامين مختلفين
-- في مين مسموح له يشوف إيه.
--
-- الحل: القايمة بقت مكتوبة صريحة. الأربعين صف دول مسحوبين من بناء 16.2 على
-- بيئة الريبو (local_supabase_env.sql)، أعمدة كاملة وقيم حرفية.
--
-- الميجريشن القديمة ما اتلمستش: التاريخ بيتكتب مش بيتشال. الاستنتاج فضل فيها
-- كأثر تاريخي، والقايمة الصريحة دي هي المرجع من دلوقتي. أي تعديل مستقبلي في
-- الصلاحيات بيتعمل بقايمة صريحة، مش باستنتاج.
--
-- on conflict do nothing: على 16.2 الصفوف موجودة خلاص فالملف ما بيعملش حاجة،
-- وعلى 17.12 بيكمّل الناقص.

insert into public.role_section_baseline (role, section, action, source) values ('accountant', 'customers', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('accountant', 'invoices', 'edit', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('accountant', 'invoices', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('accountant', 'payments', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('accountant', 'purchase_orders', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('accountant', 'suppliers', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'customers', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'customers', 'delete', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'customers', 'edit', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'customers', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'employees', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'employees', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'inventory', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'invoices', 'delete', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'invoices', 'edit', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'invoices', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'payments', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'products', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'products', 'delete', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'products', 'edit', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'products', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'purchase_orders', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'quotations', 'delete', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'quotations', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'sales_orders', 'delete', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'sales_orders', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'suppliers', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('admin', 'suppliers', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('hr', 'employees', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('hr', 'employees', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'customers', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'customers', 'edit', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'customers', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'inventory', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'invoices', 'edit', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'invoices', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'products', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'quotations', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('sales', 'sales_orders', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('warehouse', 'inventory', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('warehouse', 'products', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('warehouse', 'products', 'edit', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('warehouse', 'products', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('warehouse', 'purchase_orders', 'view', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('warehouse', 'suppliers', 'create', 'policy') on conflict do nothing;
insert into public.role_section_baseline (role, section, action, source) values ('warehouse', 'suppliers', 'view', 'policy') on conflict do nothing;
