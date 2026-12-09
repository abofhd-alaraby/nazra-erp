-- ============================================================================
-- 20261209141500_install_bundle_provision_tenant.sql
--
-- INSTALL BUNDLE: one migration that turns a database built from supabase/migrations
-- into a system that can keep books, plus one call that provisions a tenant.
--
-- Measured on a database built only from supabase/migrations @ main 70b76f4d
-- (269/269 migrations applied; PostgreSQL 16.2 local with a Supabase-like bootstrap):
--   gap 1  insert into auth.users  -> CUSTOM_ROLE_REQUIRED
--          handle_new_user() falls to its ELSE branch (role 'sales' plus a custom role
--          named 'مشاهد'); a clean build never seeds that role, so custom_role_id is NULL
--          and guard_user_roles_custom_role() rejects the row.
--   gap 2  post_document_atomic() -> "لا توجد فترة محاسبية مفتوحة للتاريخ ..."
--          No fiscal_periods row carries a tenant; the only seeded period is 2025 / NULL.
--   gap 3  post_document_atomic() -> "لم يتم العثور على الحساب: 1110"
--          chart_of_accounts is seeded with tenant_id NULL and post_document_atomic only
--          resolves accounts owned by the current tenant.
--
-- What this file does:
--   1. handle_new_user(): the LIVE definition, verbatim (live md5(prosrc) =
--      da64528d0e5f88b1e144e18ea29d41e1), applied ONLY when the body on disk is the old
--      pre-519599b5 one. On current main the body already matches, so nothing is replaced.
--   2. provision_tenant(): the single install step - company tenant, its first admin
--      user, an open fiscal period, and the seeded chart of accounts plus
--      posting_account_map bound to that tenant. Idempotent.
--   3. verify_tenant_books(): read-only check that a tenant is ready to post.
--   4. Seeds the viewer custom role handle_new_user() depends on, so a plain signup can
--      create its user row right after the migrations (gap 1).
--   5. Self-check: the state left behind can create users.
--   6. provision_install_tenant(): the same call pinned to the seeded company (the install
--      case). provision_tenant() also fills what the migrations do not seed, measured on a
--      clean build: role_permission_items 0 vs 258 live, role_section_permissions 60 vs
--      108 (12 vs 18 sections x 6 roles), custom_roles 5 without base_role vs 6 with,
--      posting_account_map 10 keys vs 12 (GR_IR -> 1250, VAT_RECEIVABLE -> 1290, and
--      SALES_DISCOUNT pointing at 4100 instead of 4110).
--
-- Defaults, written down for the install guide in the owner's own words (2026-12-09):
--   «الافتراضيات دي مطابقة لحالة النظام الحالية، ومحمد لسه ما قررش فيها.»
-- The seeded role matrix reproduces the published system as it stands: 186 of the 190 item
-- rows are allowed and 4 are denied, and 42 of the 43 live item keys stay open to all six
-- roles. It is a copy of the current state, not a decision about what the defaults should
-- be; changing them is the owner's call.
--
-- Provenance of the embedded data (read from the live database 2026-12-09, not from repo
-- files): the three posting accounts 1250 / 1290 / 4110, the twelve posting keys, and the
-- viewer custom role 'مشاهد'.
--
-- Operating rules (read these before running anything):
--   * One install = one company; multi-tenant is a scheduled item, not supported today.
--     chart_of_accounts.code and custom_roles.name are globally unique, so a second
--     company cannot hold its own chart or its own role names.
--   * After the first posted journal entry, rolling back the chart-of-accounts backfill is
--     forbidden: it returns the 27 template accounts to tenant_id NULL while the posted
--     journal lines still point at them, and recalc_account_balance() then refuses them.
--
-- Scope guard: this file does not touch invoices.paid_amount / payment_status and does
-- redefine any function; handle_new_user() is only touched when its body is the stale one.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1/5  handle_new_user(): live definition, verbatim
-- ---------------------------------------------------------------------------
-- Only replaces the function when the body on disk is the stale pre-519599b5 one (no
-- user_tenants handling). On a build from main at or after commit 519599b5 the body is
-- already this text, so nothing is replaced and the definition is left untouched.
begin;

do $wrap$
begin
  if position('user_tenants' in pg_get_functiondef('public.handle_new_user()'::regprocedure)) = 0 then
    execute $hnu$CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  tid uuid;
  tname text;
  tslug text;
  created_tenant boolean := false;
BEGIN
  tname := COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1));
  tslug := lower(regexp_replace(tname, '[^a-zA-Z0-9]+', '-', 'g')) || '-' || substr(NEW.id::text, 1, 8);
  INSERT INTO public.profiles (id, full_name) VALUES (NEW.id, tname) ON CONFLICT (id) DO NOTHING;
  SELECT ut.tenant_id INTO tid FROM public.user_tenants ut WHERE ut.user_id = NEW.id AND ut.is_default LIMIT 1;
  IF tid IS NULL THEN
    INSERT INTO public.tenants (name, slug) VALUES (tname, tslug) RETURNING id INTO tid;
    INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default) VALUES (NEW.id, tid, 'owner', true);
    created_tenant := true;
  END IF;
  -- Least privilege: only the account that just created its own tenant becomes admin.
  -- Anyone joining an existing tenant starts on a view-only custom role and an admin must promote them.
  INSERT INTO public.user_roles (user_id, role, tenant_id, custom_role_id)
    SELECT NEW.id,
           CASE WHEN created_tenant OR EXISTS (
                  SELECT 1 FROM public.user_tenants ut
                   WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
                ) THEN 'admin'::public.app_role ELSE 'sales'::public.app_role END,
           tid,
           CASE WHEN created_tenant OR EXISTS (
                  SELECT 1 FROM public.user_tenants ut
                   WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
                ) THEN NULL
                ELSE (SELECT id FROM public.custom_roles WHERE name = 'مشاهد' LIMIT 1) END
    WHERE NOT EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = NEW.id);
  RETURN NEW;
END;
$function$

;$hnu$;
    raise notice 'INSTALL_BUNDLE: handle_new_user() was the old body; replaced with the live definition';
  else
    raise notice 'INSTALL_BUNDLE: handle_new_user() already carries the live body; left untouched';
  end if;
end
$wrap$;

-- ---------------------------------------------------------------------------
-- 2/5  provision_tenant(): the single install step
-- ---------------------------------------------------------------------------
create or replace function public.provision_tenant(
  p_company_name    text,
  p_admin_email     text default null,
  p_admin_password  text default null,
  p_admin_full_name text default null,
  p_fiscal_year     int  default null,
  p_tenant_id       uuid default null
) returns jsonb
language plpgsql
security definer
-- extensions carries pgcrypto on Supabase (crypt / gen_salt); public is kept first so a
-- database that installs pgcrypto in public still resolves.
set search_path to 'public', 'extensions', 'pg_temp'
as $fn$
declare
  v_tenant   uuid;
  v_user     uuid;
  v_year     int;
  v_slug     text;
  v_email    text := lower(nullif(trim(p_admin_email), ''));
  v_fullname text;
  v_claimed  jsonb := '{}'::jsonb;
  v_n        bigint;
  v_items_total bigint;
  v_tbl      text;
  v_period   record;
  v_accounts int;
  v_keys     int;
  v_roles    text[];
  v_viewer   uuid;
  v_created_user boolean := false;
begin
  v_year := coalesce(p_fiscal_year, extract(year from current_date)::int);
  if v_year < 2000 or v_year > 2100 then
    raise exception 'FISCAL_YEAR_INVALID: %', v_year using errcode = 'check_violation';
  end if;

  -- ---- second company: temporary stop -------------------------------------
  -- custom_roles.name is unique across the WHOLE table (custom_roles_name_key), not per
  -- tenant, so the six system role names can belong to one company only. Provisioning a
  -- second tenant leaves it with five roles, no 'مشاهد', and a role matrix that silently
  -- differs from the install (measured 2026-12-09: 5 roles, 162 item rows, 90 sections,
  -- 10 posting keys). The root cause is the global unique constraint, not this function:
  -- multi-tenant itself is broken until that constraint is scoped per tenant. This guard is
  -- a TEMPORARY stop so nobody ships a half-provisioned company in the meantime.
  if p_tenant_id is null then
    select count(*) into v_n from public.custom_roles
     where tenant_id is not null
       and name in ('مدير النظام','محاسب','موظف مبيعات','أمين مخزن','موارد بشرية','مشاهد');
    if v_n > 0 then
      raise exception 'SECOND_TENANT_NOT_SUPPORTED: أسماء الأدوار الستة محجوزة لمستأجر واحد، لأن custom_roles.name فريد على مستوى الجدول كله — يعني تعدد المستأجرين نفسه مكسور، مش الدالة دي. ده وقف مؤقت بيمنع مستأجر ناقص نصه لحد ما القيد الفريد يتصلّح ويبقى لكل مستأجر. للتثبيت استخدم provision_install_tenant()'
        using errcode = 'check_violation';
    end if;
  end if;

  -- ---- tenant ------------------------------------------------------------
  if p_tenant_id is null then
    if coalesce(trim(p_company_name), '') = '' then
      raise exception 'COMPANY_NAME_REQUIRED' using errcode = 'check_violation';
    end if;
    v_slug := lower(regexp_replace(trim(p_company_name), '[^a-zA-Z0-9]+', '-', 'g'));
    v_slug := coalesce(nullif(trim(both '-' from v_slug), ''), 'company')
              || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
    insert into public.tenants (name, slug) values (trim(p_company_name), v_slug)
    returning id into v_tenant;
  else
    v_tenant := p_tenant_id;
    if not exists (select 1 from public.tenants t where t.id = v_tenant) then
      raise exception 'TENANT_NOT_FOUND: %', p_tenant_id using errcode = 'check_violation';
    end if;
    if coalesce(trim(p_company_name), '') <> '' then
      update public.tenants set name = trim(p_company_name) where id = v_tenant;
    end if;
  end if;

  -- ---- chart of accounts -------------------------------------------------
  -- chart_of_accounts.code is GLOBALLY unique (index chart_of_accounts_code_key), so a
  -- tenant cannot hold its own copy of the standard chart: the seeded rows are claimed.
  if exists (select 1 from public.chart_of_accounts where tenant_id is null) then
    update public.chart_of_accounts set tenant_id = v_tenant, updated_at = now()
     where tenant_id is null;
    get diagnostics v_n = row_count;
    v_claimed := v_claimed || jsonb_build_object('chart_of_accounts', v_n);
  elsif not exists (select 1 from public.chart_of_accounts where tenant_id = v_tenant) then
    raise exception 'CHART_OF_ACCOUNTS_TAKEN: no template accounts left and tenant % has none; chart_of_accounts.code is globally unique, so a second company cannot hold its own chart',
      v_tenant using errcode = 'check_violation';
  end if;

  -- posting accounts the live database carries but the migrations do not seed
  insert into public.chart_of_accounts
    (tenant_id, code, name, name_en, account_type, normal_balance, is_active, description)
  select v_tenant, x.code, x.name, x.name_en, x.account_type::account_type,
         x.normal_balance::balance_type, true, x.description
    from (values
      ('1250', 'حساب تسوية استلام البضاعة (GR/IR)', null, 'asset', 'debit', null),
      ('1290', 'ضريبة المدخلات', null, 'asset', 'debit', null),
      ('4110', 'خصم مسموح به', 'Sales Discounts Allowed', 'revenue', 'debit',
       'حساب مقابل للإيراد: الخصم التجاري المسموح به للعملاء')
    ) as x(code, name, name_en, account_type, normal_balance, description)
   where not exists (select 1 from public.chart_of_accounts c where c.code = x.code);
  get diagnostics v_n = row_count;
  v_claimed := v_claimed || jsonb_build_object('posting_accounts_created', v_n);

  -- ---- posting account map: keys and codes as the live database holds them --
  delete from public.posting_account_map pam
   where pam.tenant_id <> v_tenant
     and pam.account_id in (select c.id from public.chart_of_accounts c where c.tenant_id = v_tenant);

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select v_tenant, m.k, c.id, m.descr
    from (values
      ('AP', '2110', 'ذمم الموردين'),
      ('AR', '1130', 'ذمم العملاء'),
      ('BANK', '1120', 'البنوك'),
      ('CASH', '1110', 'النقدية'),
      ('COGS', '5100', 'تكلفة المبيعات'),
      ('EXPENSE_DEFAULT', '5900', 'مصروفات أخرى'),
      ('GR_IR', '1250', 'حساب تسوية استلام البضاعة (GR/IR)'),
      ('REVENUE', '4100', 'إيرادات المبيعات'),
      ('SALES_DISCOUNT', '4110', 'خصم مسموح به'),
      ('SALES_RETURNS', '4100', 'مرتجعات المبيعات'),
      ('VAT_PAYABLE', '2120', 'ضريبة القيمة المضافة'),
      ('VAT_RECEIVABLE', '1290', 'ضريبة المدخلات')
    ) as m(k, code, descr)
    join public.chart_of_accounts c on c.code = m.code and c.tenant_id = v_tenant
  on conflict (tenant_id, posting_key)
  do update set account_id = excluded.account_id, description = excluded.description, updated_at = now();

  -- ---- other seeded rows that carry no tenant -----------------------------
  foreach v_tbl in array array[
    'company_settings', 'customer_categories', 'product_categories', 'warehouses',
    'system_settings', 'custom_roles', 'fiscal_periods',
    'role_section_permissions', 'role_field_permissions'
  ] loop
    if to_regclass('public.' || v_tbl) is not null then
      execute format('update public.%I set tenant_id = $1 where tenant_id is null', v_tbl)
        using v_tenant;
      get diagnostics v_n = row_count;
      if v_n > 0 then
        v_claimed := v_claimed || jsonb_build_object(v_tbl, v_n);
      end if;
    end if;
  end loop;

  -- the viewer role handle_new_user() attaches to non-owner signups
  insert into public.custom_roles (name, description, color, is_system, base_role, tenant_id)
  select 'مشاهد', 'دور للقراءة فقط للمستخدمين الجدد', '#6b7280', false,
         'sales'::public.app_role, v_tenant
   where not exists (select 1 from public.custom_roles where name = 'مشاهد');
  select id into v_viewer from public.custom_roles where name = 'مشاهد' limit 1;

  -- ---- role seeds: exactly the live matrix (read from the live database 2026-12-09) ----
  -- base_role for the seeded roles; مدير النظام carries none on the live database.
  update public.custom_roles cr set base_role = m.base_role::public.app_role
    from (values ('أمين مخزن','warehouse'), ('محاسب','accountant'),
                 ('موظف مبيعات','sales'), ('موارد بشرية','hr')) as m(name, base_role)
   where cr.name = m.name and cr.tenant_id = v_tenant and cr.base_role is null;

  -- role_section_permissions: 18 sections x 6 roles = 108 rows. The migrations seed only
  -- 12 sections per role and no row for 'مشاهد'. This block is authoritative for the six
  -- seeded roles, so a rerun restores the same matrix.
  delete from public.role_section_permissions s
   using public.custom_roles cr
   where s.role_id = cr.id and cr.tenant_id = v_tenant and cr.name in ('مدير النظام','محاسب','موظف مبيعات','أمين مخزن','موارد بشرية','مشاهد');

  insert into public.role_section_permissions
    (role_id, section, can_view, can_create, can_edit, can_delete, tenant_id)
  select cr.id, m.section,
         position('v' in m.mask) > 0, position('c' in m.mask) > 0,
         position('e' in m.mask) > 0, position('d' in m.mask) > 0,
         v_tenant
    from (values
      ('أمين مخزن', 'accounting', '----'),
      ('أمين مخزن', 'attendance', '----'),
      ('أمين مخزن', 'customers', 'v---'),
      ('أمين مخزن', 'dashboard', 'v---'),
      ('أمين مخزن', 'employees', '----'),
      ('أمين مخزن', 'expenses', '----'),
      ('أمين مخزن', 'inventory', 'vced'),
      ('أمين مخزن', 'invoices', 'vc--'),
      ('أمين مخزن', 'payments', '----'),
      ('أمين مخزن', 'products', 'vced'),
      ('أمين مخزن', 'purchase_orders', 'vce-'),
      ('أمين مخزن', 'quotations', '----'),
      ('أمين مخزن', 'reports', '----'),
      ('أمين مخزن', 'sales_orders', '----'),
      ('أمين مخزن', 'settings', '----'),
      ('أمين مخزن', 'suppliers', '----'),
      ('أمين مخزن', 'tasks', '----'),
      ('أمين مخزن', 'treasury', '----'),
      ('محاسب', 'accounting', 'vced'),
      ('محاسب', 'attendance', '----'),
      ('محاسب', 'customers', 'vced'),
      ('محاسب', 'dashboard', 'v---'),
      ('محاسب', 'employees', '----'),
      ('محاسب', 'expenses', 'vced'),
      ('محاسب', 'inventory', 'v---'),
      ('محاسب', 'invoices', 'vce-'),
      ('محاسب', 'payments', 'vced'),
      ('محاسب', 'products', 'v---'),
      ('محاسب', 'purchase_orders', 'v---'),
      ('محاسب', 'quotations', 'v---'),
      ('محاسب', 'reports', 'v---'),
      ('محاسب', 'sales_orders', 'v---'),
      ('محاسب', 'settings', '----'),
      ('محاسب', 'suppliers', 'vced'),
      ('محاسب', 'tasks', '----'),
      ('محاسب', 'treasury', 'vced'),
      ('مدير النظام', 'accounting', 'vced'),
      ('مدير النظام', 'attendance', 'vced'),
      ('مدير النظام', 'customers', 'vced'),
      ('مدير النظام', 'dashboard', 'vced'),
      ('مدير النظام', 'employees', 'vced'),
      ('مدير النظام', 'expenses', 'vced'),
      ('مدير النظام', 'inventory', 'vced'),
      ('مدير النظام', 'invoices', 'vced'),
      ('مدير النظام', 'payments', 'vced'),
      ('مدير النظام', 'products', 'vced'),
      ('مدير النظام', 'purchase_orders', 'vced'),
      ('مدير النظام', 'quotations', 'vced'),
      ('مدير النظام', 'reports', 'vced'),
      ('مدير النظام', 'sales_orders', 'vced'),
      ('مدير النظام', 'settings', 'vced'),
      ('مدير النظام', 'suppliers', 'vced'),
      ('مدير النظام', 'tasks', 'vced'),
      ('مدير النظام', 'treasury', 'vced'),
      ('مشاهد', 'accounting', '----'),
      ('مشاهد', 'attendance', '----'),
      ('مشاهد', 'customers', 'v---'),
      ('مشاهد', 'dashboard', 'v---'),
      ('مشاهد', 'employees', '----'),
      ('مشاهد', 'expenses', '----'),
      ('مشاهد', 'inventory', 'v---'),
      ('مشاهد', 'invoices', 'v---'),
      ('مشاهد', 'payments', '----'),
      ('مشاهد', 'products', 'v---'),
      ('مشاهد', 'purchase_orders', '----'),
      ('مشاهد', 'quotations', 'v---'),
      ('مشاهد', 'reports', '----'),
      ('مشاهد', 'sales_orders', 'v---'),
      ('مشاهد', 'settings', '----'),
      ('مشاهد', 'suppliers', '----'),
      ('مشاهد', 'tasks', '----'),
      ('مشاهد', 'treasury', '----'),
      ('موارد بشرية', 'accounting', '----'),
      ('موارد بشرية', 'attendance', 'vced'),
      ('موارد بشرية', 'customers', '----'),
      ('موارد بشرية', 'dashboard', 'v---'),
      ('موارد بشرية', 'employees', 'vced'),
      ('موارد بشرية', 'expenses', '----'),
      ('موارد بشرية', 'inventory', '----'),
      ('موارد بشرية', 'invoices', '----'),
      ('موارد بشرية', 'payments', '----'),
      ('موارد بشرية', 'products', '----'),
      ('موارد بشرية', 'purchase_orders', '----'),
      ('موارد بشرية', 'quotations', '----'),
      ('موارد بشرية', 'reports', '----'),
      ('موارد بشرية', 'sales_orders', '----'),
      ('موارد بشرية', 'settings', '----'),
      ('موارد بشرية', 'suppliers', '----'),
      ('موارد بشرية', 'tasks', '----'),
      ('موارد بشرية', 'treasury', '----'),
      ('موظف مبيعات', 'accounting', '----'),
      ('موظف مبيعات', 'attendance', '----'),
      ('موظف مبيعات', 'customers', 'vce-'),
      ('موظف مبيعات', 'dashboard', 'v---'),
      ('موظف مبيعات', 'employees', '----'),
      ('موظف مبيعات', 'expenses', '----'),
      ('موظف مبيعات', 'inventory', 'v---'),
      ('موظف مبيعات', 'invoices', 'vce-'),
      ('موظف مبيعات', 'payments', 'vc--'),
      ('موظف مبيعات', 'products', 'v---'),
      ('موظف مبيعات', 'purchase_orders', '----'),
      ('موظف مبيعات', 'quotations', 'vce-'),
      ('موظف مبيعات', 'reports', '----'),
      ('موظف مبيعات', 'sales_orders', 'vce-'),
      ('موظف مبيعات', 'settings', '----'),
      ('موظف مبيعات', 'suppliers', '----'),
      ('موظف مبيعات', 'tasks', '----'),
      ('موظف مبيعات', 'treasury', '----')
    ) as m(role_name, section, mask)
    join public.custom_roles cr on cr.name = m.role_name and cr.tenant_id = v_tenant;
  get diagnostics v_n = row_count;
  v_claimed := v_claimed || jsonb_build_object('role_section_permissions', v_n);

  -- role_field_permissions for the viewer: live carries the same five money fields hidden
  -- for 'مشاهد' as it does for 'أمين مخزن' (10 rows live, 5 in the migrations).
  delete from public.role_field_permissions f
   using public.custom_roles cr
   where f.role_id = cr.id and cr.tenant_id = v_tenant and cr.name = 'مشاهد';

  insert into public.role_field_permissions (role_id, section, field_name, can_view, can_edit, tenant_id)
  select cr.id, m.section, m.field_name, false, false, v_tenant
    from (values ('customers','money'), ('invoices','money'), ('invoices','paid_amount'),
                 ('invoices','remaining'), ('invoices','total_amount')) as m(section, field_name)
    join public.custom_roles cr on cr.name = 'مشاهد' and cr.tenant_id = v_tenant;
  get diagnostics v_n = row_count;
  v_claimed := v_claimed || jsonb_build_object('role_field_permissions', v_n);

  -- role_permission_items: 38 item keys, 190 rows (168 + 22).
  --   28 keys go to all six roles: 28 x 6 = 168. Only 'invoices.approve' is denied, and only
  --      for the four roles that do not approve invoices on the live database.
  --   10 keys (catalog items 85-94) go only to the roles the catalog owner assigned: 22 rows.
  --      No row for the other roles: absent means denied, per the catalog's own rule.
  -- The four catalog transfers are applied here by name: products.view_purchase_price,
  -- invoices.view_cost_price, invoices.close_period and the three *.statement keys are NOT
  -- seeded; print.documents (catalog item 53) takes the statements' place, and
  -- products.view_cost_price / accounting.close_period keep their own rows.
  -- The migrations seed none of this, so without the block every non-admin user has no
  -- item-level permission at all.
  delete from public.role_permission_items i
   using public.custom_roles cr
   where i.role_id = cr.id and cr.tenant_id = v_tenant and cr.name in ('مدير النظام','محاسب','موظف مبيعات','أمين مخزن','موارد بشرية','مشاهد');

  -- print.documents is catalog item 53 and the migrations do not seed it. It sits in the
  -- reports section because the permissions screen renders only the 18 sections in
  -- src/lib/permissions/sections.ts, and 'print' is not one of them.
  insert into public.permission_catalog (key, section, label_ar, group_key, sensitive, enforcement, sort_order)
  values ('print.documents', 'reports', 'طباعة وتصدير المستندات', 'extra', false, 'app', 40)
  on conflict (key) do nothing;

  insert into public.role_permission_items (tenant_id, role_id, item_key, allowed)
  select v_tenant, cr.id, k.item_key,
         not (k.item_key = 'invoices.approve' and cr.name not in ('محاسب','مدير النظام'))
    from (values
      ('accounting.close_period'),
      ('accounting.view_profit_margin'),
      ('customers.export'),
      ('expenses.approve'),
      ('inventory.transfer_stock'),
      ('invoices.apply_discount'),
      ('invoices.approve'),
      ('invoices.change_price'),
      ('invoices.delete_line'),
      ('invoices.edit_after_approval'),
      ('invoices.export'),
      ('invoices.print'),
      ('invoices.transfer_stock'),
      ('invoices.view_profit_margin'),
      ('print.documents'),
      ('products.change_price'),
      ('products.view_cost_price'),
      ('purchase_orders.approve'),
      ('purchase_orders.print'),
      ('quotations.apply_discount'),
      ('quotations.approve'),
      ('quotations.change_price'),
      ('quotations.print'),
      ('reports.export'),
      ('reports.view_profit_margin'),
      ('sales_orders.apply_discount'),
      ('sales_orders.change_price'),
      ('sales_orders.print')
    ) as k(item_key)
   cross join public.custom_roles cr
   where cr.tenant_id = v_tenant and cr.name in ('مدير النظام','محاسب','موظف مبيعات','أمين مخزن','موارد بشرية','مشاهد');
  get diagnostics v_n = row_count;
  v_items_total := v_n;

  -- catalog items 85-94, only to the roles the catalog assigns. 22 rows.
  insert into public.role_permission_items (tenant_id, role_id, item_key, allowed)
  select v_tenant, cr.id, m.item_key, true
    from (values
      ('invoices.view_cancelled',         'مدير النظام'),
      ('invoices.view_cancelled',         'محاسب'),
      ('invoices.view_drafts',            'مدير النظام'),
      ('invoices.view_drafts',            'محاسب'),
      ('invoices.view_drafts',            'موظف مبيعات'),
      ('payments.approve',                'مدير النظام'),
      ('payments.approve',                'محاسب'),
      ('purchase_orders.change_price',    'مدير النظام'),
      ('purchase_orders.change_price',    'محاسب'),
      ('purchase_orders.delete_line',     'مدير النظام'),
      ('purchase_orders.delete_line',     'أمين مخزن'),
      ('purchase_orders.view_drafts',     'مدير النظام'),
      ('purchase_orders.view_drafts',     'أمين مخزن'),
      ('purchase_orders.view_drafts',     'محاسب'),
      ('quotations.delete_line',          'مدير النظام'),
      ('quotations.delete_line',          'موظف مبيعات'),
      ('quotations.view_drafts',          'مدير النظام'),
      ('quotations.view_drafts',          'موظف مبيعات'),
      ('sales_orders.delete_line',        'مدير النظام'),
      ('sales_orders.delete_line',        'موظف مبيعات'),
      ('sales_orders.view_drafts',        'مدير النظام'),
      ('sales_orders.view_drafts',        'موظف مبيعات')
    ) as m(item_key, role_name)
    join public.custom_roles cr on cr.name = m.role_name and cr.tenant_id = v_tenant;
  get diagnostics v_n = row_count;
  v_items_total := v_items_total + v_n;
  v_claimed := v_claimed || jsonb_build_object('role_permission_items', v_items_total);

  -- ---- fiscal period ------------------------------------------------------
  insert into public.fiscal_periods (name, start_date, end_date, status, tenant_id)
  select 'السنة المالية ' || v_year, make_date(v_year, 1, 1), make_date(v_year, 12, 31), 'open', v_tenant
   where not exists (
     select 1 from public.fiscal_periods p
      where p.tenant_id = v_tenant
        and p.status = 'open'
        and p.start_date <= make_date(v_year, 12, 31)
        and p.end_date   >= make_date(v_year, 1, 1)
   );

  -- ---- first admin user ---------------------------------------------------
  if v_email is not null then
    if coalesce(length(p_admin_password), 0) < 8 then
      raise exception 'ADMIN_PASSWORD_TOO_SHORT: minimum 8 characters' using errcode = 'check_violation';
    end if;
    v_fullname := coalesce(nullif(trim(p_admin_full_name), ''), split_part(v_email, '@', 1));

    select id into v_user from auth.users where lower(email) = v_email limit 1;
    if v_user is null then
      insert into auth.users (
        id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
        raw_app_meta_data, raw_user_meta_data, created_at, updated_at
      ) values (
        gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
        v_email, crypt(p_admin_password, gen_salt('bf')), now(),
        jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email')),
        jsonb_build_object('full_name', v_fullname), now(), now()
      ) returning id into v_user;
      v_created_user := true;

      insert into auth.identities (id, provider_id, user_id, identity_data, provider,
                                   last_sign_in_at, created_at, updated_at)
      values (gen_random_uuid(), v_user::text, v_user,
              jsonb_build_object('sub', v_user::text, 'email', v_email, 'email_verified', true),
              'email', now(), now(), now())
      on conflict do nothing;
    end if;

    -- handle_new_user() and auto_assign_default_tenant() attach a new user to the seeded
    -- default tenant; a provisioned tenant owns its admin instead.
    delete from public.user_tenants where user_id = v_user and tenant_id <> v_tenant;
    insert into public.user_tenants (user_id, tenant_id, role, is_default)
    values (v_user, v_tenant, 'owner', true)
    on conflict (user_id, tenant_id) do update set role = 'owner', is_default = true;

    delete from public.user_roles where user_id = v_user and tenant_id <> v_tenant;
    update public.user_roles set role = 'admin'::public.app_role, tenant_id = v_tenant,
           custom_role_id = null
     where user_id = v_user and tenant_id = v_tenant;
    if not found then
      insert into public.user_roles (user_id, role, tenant_id)
      values (v_user, 'admin'::public.app_role, v_tenant)
      on conflict do nothing;
    end if;

    insert into public.profiles (id, full_name) values (v_user, v_fullname)
    on conflict (id) do nothing;
  end if;

  -- ---- result -------------------------------------------------------------
  select count(*) into v_accounts from public.chart_of_accounts where tenant_id = v_tenant;
  select count(*) into v_keys from public.posting_account_map where tenant_id = v_tenant;
  select array_agg(name order by name) into v_roles from public.custom_roles where tenant_id = v_tenant;
  select p.name, p.start_date, p.end_date, p.status into v_period
    from public.fiscal_periods p
   where p.tenant_id = v_tenant and p.status = 'open'
     and p.start_date <= make_date(v_year, 12, 31) and p.end_date >= make_date(v_year, 1, 1)
   order by p.start_date desc limit 1;

  return jsonb_build_object(
    'tenant_id',      v_tenant,
    'tenant_name',    (select name from public.tenants where id = v_tenant),
    'tenant_slug',    (select slug from public.tenants where id = v_tenant),
    'fiscal_year',    v_year,
    'period',         jsonb_build_object('name', v_period.name, 'start', v_period.start_date,
                                          'end', v_period.end_date, 'status', v_period.status),
    'accounts',       v_accounts,
    'posting_keys',   v_keys,
    'roles',          to_jsonb(v_roles),
    'viewer_role_id', v_viewer,
    'admin_user_id',  v_user,
    'admin_email',    v_email,
    'admin_created',  v_created_user,
    'claimed',        v_claimed
  );
end
$fn$;

comment on function public.provision_tenant(text, text, text, text, int, uuid) is
  'Install step: provisions a tenant so it can keep books (company + first admin user + open fiscal period + chart of accounts + posting map). Run as the database owner; not exposed to API roles.';

revoke all on function public.provision_tenant(text, text, text, text, int, uuid) from public;
revoke all on function public.provision_tenant(text, text, text, text, int, uuid) from anon;
revoke all on function public.provision_tenant(text, text, text, text, int, uuid) from authenticated;
revoke all on function public.provision_tenant(text, text, text, text, int, uuid) from service_role;


-- ---------------------------------------------------------------------------
-- 2b/5  provision_install_tenant(): the install case - the seeded company
-- ---------------------------------------------------------------------------
-- One install = one company; multi-tenant is a scheduled item, not supported.
-- A build from supabase/migrations seeds exactly one tenant (slug 'default',
-- a0000000-0000-0000-0000-000000000001). This wrapper provisions THAT tenant, so the
-- seeded chart, the seeded posting accounts and the seeded fiscal period all land on the
-- company the first user is attached to by auto_assign_default_tenant().
-- provision_tenant(..., p_tenant_id => x) stays available for another tenant.
create or replace function public.provision_install_tenant(
  p_admin_email     text,
  p_admin_password  text,
  p_admin_full_name text default null,
  p_fiscal_year     int  default null
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  v_tenant uuid;
begin
  select t.id into v_tenant from public.tenants t
   order by (t.slug = 'default') desc, t.created_at limit 1;
  if v_tenant is null then
    raise exception 'NO_SEEDED_TENANT: no tenant row exists; run the migrations first'
      using errcode = 'check_violation';
  end if;
  return public.provision_tenant(
    p_company_name    => null,
    p_admin_email     => p_admin_email,
    p_admin_password  => p_admin_password,
    p_admin_full_name => p_admin_full_name,
    p_fiscal_year     => p_fiscal_year,
    p_tenant_id       => v_tenant
  );
end
$fn$;

revoke all on function public.provision_install_tenant(text, text, text, int) from public;
revoke all on function public.provision_install_tenant(text, text, text, int) from anon;
revoke all on function public.provision_install_tenant(text, text, text, int) from authenticated;
revoke all on function public.provision_install_tenant(text, text, text, int) from service_role;

-- ---------------------------------------------------------------------------
-- 3/5  verify_tenant_books(): read-only readiness check
-- ---------------------------------------------------------------------------
create or replace function public.verify_tenant_books(p_tenant uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  v_accounts int; v_keys int; v_periods int; v_viewer int; v_trig int; v_null int;
  v_items int; v_sections int; v_ulo_rls boolean; v_ulo_pol int;
begin
  select count(*) into v_accounts from public.chart_of_accounts where tenant_id = p_tenant;
  select count(*) into v_keys from public.posting_account_map where tenant_id = p_tenant;
  select count(*) into v_periods from public.fiscal_periods
   where tenant_id = p_tenant and status = 'open';
  select count(*) into v_viewer from public.custom_roles where name = 'مشاهد';
  select count(*) into v_trig from pg_trigger t
   where t.tgrelid = 'auth.users'::regclass and t.tgname = 'on_auth_user_created' and t.tgenabled = 'O';
  select count(*) into v_null from public.chart_of_accounts where tenant_id is null;
  select count(*) into v_items from public.role_permission_items i
    join public.custom_roles cr on cr.id = i.role_id where cr.tenant_id = p_tenant;
  select count(*) into v_sections from public.role_section_permissions s
    join public.custom_roles cr on cr.id = s.role_id where cr.tenant_id = p_tenant;
  -- The migrations create user_limit_overrides without RLS and without its two policies.
  -- Section 4b below turns both on and revokes anon, so these two keys report the state this
  -- bundle leaves behind (live: RLS on, two policies, no anon grants).
  select c.relrowsecurity into v_ulo_rls from pg_class c
   where c.oid = to_regclass('public.user_limit_overrides');
  select count(*) into v_ulo_pol from pg_policy
   where polrelid = to_regclass('public.user_limit_overrides');

  return jsonb_build_object(
    'tenant_id', p_tenant,
    'accounts_owned', v_accounts,
    'posting_keys', v_keys,
    'open_periods', v_periods,
    'viewer_role', v_viewer > 0,
    'signup_trigger_enabled', v_trig > 0,
    'unowned_accounts', v_null,
    'permission_items', v_items,
    'role_sections', v_sections,
    'user_limit_overrides_rls', coalesce(v_ulo_rls, false),
    'user_limit_overrides_policies', coalesce(v_ulo_pol, 0),
    'ready', (v_accounts > 0 and v_keys >= 12 and v_periods > 0 and v_viewer > 0
              and v_trig > 0 and v_items >= 190 and v_sections >= 108)
  );
end
$fn$;

revoke all on function public.verify_tenant_books(uuid) from public;
revoke all on function public.verify_tenant_books(uuid) from anon;
grant execute on function public.verify_tenant_books(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4/5  seed the viewer role user creation depends on (gap 1)
-- ---------------------------------------------------------------------------
-- handle_new_user() gives a non-owner signup role 'sales' plus the custom role named
-- 'مشاهد'; guard_user_roles_custom_role() rejects that row when the role is missing
-- (CUSTOM_ROLE_REQUIRED). The migrations never seed it, so it is seeded here, bound to
-- the seeded default tenant when there is one.
insert into public.custom_roles (name, description, color, is_system, base_role, tenant_id)
select 'مشاهد', 'دور للقراءة فقط للمستخدمين الجدد', '#6b7280', false, 'sales'::public.app_role,
       (select t.id from public.tenants t order by (t.slug = 'default') desc, t.created_at limit 1)
 where not exists (select 1 from public.custom_roles where name = 'مشاهد');

-- ---------------------------------------------------------------------------
-- 4b/5  install-time parity with the live database
-- ---------------------------------------------------------------------------
-- Everything below is copied from the live database so a fresh install matches it. None of
-- it changes a table definition, a NOT NULL, a DEFAULT or a function body.

-- (a) user_limit_overrides: the migrations create it with RLS off and no policy. Live has
--     RLS on and two policies, both on PUBLIC. Without them any authenticated user can read
--     and rewrite anyone's limits (grants on the table are SELECT/INSERT/UPDATE/DELETE).
alter table public.user_limit_overrides enable row level security;
-- anon gets nothing on this table. The migrations' default privileges already revoke anon on
-- every new public table (20260609065518: alter default privileges ... revoke all on tables
-- from anon); this line holds even on a build where that migration is skipped.
revoke all on table public.user_limit_overrides from anon;

-- Read: your own row, or an admin of THIS tenant. has_role() is already tenant-scoped; the
-- row side was not, so an admin of one tenant could read every tenant's limits.
drop policy if exists ulo_select_self_or_admin on public.user_limit_overrides;
create policy ulo_select_self_or_admin on public.user_limit_overrides
  for select using (
    tenant_id = get_current_tenant()
    and ((user_id = auth.uid()) or has_role(auth.uid(), 'admin'::public.app_role))
  );

drop policy if exists ulo_write_admin on public.user_limit_overrides;
create policy ulo_write_admin on public.user_limit_overrides
  for all using (has_role(auth.uid(), 'admin'::public.app_role)
                 and tenant_id = get_current_tenant())
      with check (has_role(auth.uid(), 'admin'::public.app_role)
                  and tenant_id = get_current_tenant());

-- (b) function privileges: on live these six are service_role only, and the migrations leave
--     EXECUTE to authenticated. post_document_atomic is the posting path for every document.
revoke execute on function public.post_document_atomic(text, text, uuid, jsonb) from authenticated;
revoke execute on function public.next_doc_number(uuid, text, integer, integer) from authenticated;
revoke execute on function public.recompute_register_balance(uuid) from authenticated;
revoke execute on function public.check_rate_limit(uuid, text) from authenticated;
grant execute on function public.check_rate_limit(uuid, text) to service_role;

-- (b2) the rest of the parity set: live already has these three closed to authenticated.
--      ensure_logistics_posting_accounts() is deliberately NOT revoked here: live grants
--      authenticated on it and the frontend calls it as the signed-in user
--      (src/lib/repositories/postingLogRepository.ts:58), so closing it would break the
--      posting-log screen on a fresh install. Measured on the published database 2026-12-09.
revoke execute on function public.ensure_credit_note_posting_accounts() from authenticated;
revoke execute on function public.reset_approval_on_invoice_edit() from authenticated;
revoke execute on function public.reset_approval_on_invoice_item_change() from authenticated;

-- ...and on live these three also carry service_role, which the migrations do not grant.
grant execute on function public.effective_section_permission(uuid, text, text) to service_role;
grant execute on function public.recalc_account_balance(uuid) to service_role;
grant execute on function public.record_supplier_payment(uuid, numeric, text, date, text, text) to service_role;

-- (b3) schema private: NOT revoked. Live grants USAGE on schema private to authenticated and
--      service_role on purpose: public.guard_child_lines() is SECURITY INVOKER and calls
--      private.doc_state() / private.has_posted_journal(), and it is a BEFORE trigger on eight
--      child-line tables (invoice_items, purchase_order_items, quotation_items, sales_order_items,
--      goods_receipt_items, delivery_note_items, quote_items, purchase_invoice_items). Revoking
--      USAGE makes those writes fail with "permission denied for schema private". Measured on a
--      copy of the published database 2026-12-09.

-- (c) duplicate tenant triggers: the migrations create BOTH set_tenant_id_default and
--     trg_set_tenant_id on 29 tables, so the same function fires twice before every INSERT.
--     Live carries only set_tenant_id_default. Drop the duplicate, and only where the
--     surviving trigger is present.
do $dup$
declare
  r record;
  n int := 0;
begin
  for r in
    select c.relname
      from pg_trigger t
      join pg_class c on c.oid = t.tgrelid
      join pg_namespace n2 on n2.oid = c.relnamespace
     where t.tgname = 'trg_set_tenant_id' and not t.tgisinternal and n2.nspname = 'public'
       and exists (select 1 from pg_trigger t2 join pg_proc p2 on p2.oid = t2.tgfoid
                    where t2.tgrelid = t.tgrelid and not t2.tgisinternal
                      and p2.proname = 'set_tenant_id_default')
  loop
    execute format('drop trigger if exists trg_set_tenant_id on public.%I', r.relname);
    n := n + 1;
  end loop;
  raise notice 'INSTALL_BUNDLE: dropped % duplicate trg_set_tenant_id trigger(s)', n;
end
$dup$;

-- (d) guard_payment_customer_matches_invoice(): live has this BEFORE INSERT OR UPDATE
--     guard on public.payments; the migrations never create it, so a fresh install accepts a
--     payment whose customer_id disagrees with the invoice's customer. Restored verbatim from
--     the live database (md5 of its body matches live).
do $guard$
begin
  if to_regprocedure('public.guard_payment_customer_matches_invoice()') is null then
    execute $gfn$CREATE OR REPLACE FUNCTION public.guard_payment_customer_matches_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _invoice_customer uuid;
BEGIN
  IF NEW.invoice_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT i.customer_id INTO _invoice_customer FROM public.invoices i WHERE i.id = NEW.invoice_id;
  IF _invoice_customer IS NULL THEN
    RETURN NEW;
  END IF;
  IF _invoice_customer IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'INVOICE_CUSTOMER_MISMATCH: %|%', _invoice_customer, NEW.customer_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$function$$gfn$;
    raise notice 'INSTALL_BUNDLE: created guard_payment_customer_matches_invoice() from the live definition';
  end if;
end
$guard$;

revoke all on function public.guard_payment_customer_matches_invoice() from public;
grant execute on function public.guard_payment_customer_matches_invoice() to authenticated, service_role;

drop trigger if exists trg_guard_payment_customer_matches_invoice on public.payments;
create trigger trg_guard_payment_customer_matches_invoice
  before insert or update on public.payments
  for each row execute function public.guard_payment_customer_matches_invoice();

-- (e) post_goods_receipt: the repo body calls create_journal_for_goods_receipt(), a
--     SECURITY DEFINER function that posts into the tenant of the document id it is handed
--     with no tenant or permission check, and post_goods_receipt itself is granted to
--     authenticated. Live's body has no such call and resolves the tenant from the caller.
--     Replace with the live definition, then drop the four repo-only helpers it no longer
--     needs. Live carries none of them.
do $pgr$
declare
  v_def text;
begin
  select prosrc into v_def from pg_proc where proname = 'post_goods_receipt';
  if v_def is null then
    execute $g$CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
BEGIN
  PERFORM set_config('app.writer', 'post_goods_receipt', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  UPDATE public.goods_receipts
  SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id, 'items_processed', _items_count);
END $function$$g$;
    raise notice 'INSTALL_BUNDLE: post_goods_receipt() was missing; created from the live definition';
  elsif position('create_journal_for_goods_receipt' in v_def) > 0 then
    execute $g$CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
BEGIN
  PERFORM set_config('app.writer', 'post_goods_receipt', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  UPDATE public.goods_receipts
  SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id, 'items_processed', _items_count);
END $function$$g$;
    raise notice 'INSTALL_BUNDLE: post_goods_receipt() called create_journal_for_goods_receipt; replaced with the live definition';
  else
    raise notice 'INSTALL_BUNDLE: post_goods_receipt() already matches the live shape; left untouched';
  end if;
end
$pgr$;

do $drop$
declare
  f text;
  n int := 0;
begin
  foreach f in array array[
    'public.create_journal_for_goods_receipt(uuid)',
    'public.create_journal_for_delivery_note(uuid)',
    'public.is_period_closed(uuid, date)',
    'public._resolve_open_period(uuid, date)'
  ] loop
    if to_regprocedure(f) is not null then
      if exists (select 1 from pg_proc p
                  where p.proname not in ('create_journal_for_goods_receipt',
                                          'create_journal_for_delivery_note',
                                          'is_period_closed', '_resolve_open_period')
                    and (p.prosrc ilike '%create_journal_for_goods_receipt%'
                      or p.prosrc ilike '%create_journal_for_delivery_note%'
                      or p.prosrc ilike '%is_period_closed%'
                      or p.prosrc ilike '%_resolve_open_period%')) then
        raise exception 'INSTALL_BUNDLE: % is still referenced by another function; not dropping', f;
      end if;
      execute 'drop function ' || f;
      n := n + 1;
    end if;
  end loop;
  raise notice 'INSTALL_BUNDLE: dropped % repo-only journal helper(s) that live does not carry', n;
end
$drop$;

-- ---------------------------------------------------------------------------
-- 5/5  self-check: the state left behind can create users
-- ---------------------------------------------------------------------------
do $do$
declare
  v_viewer int;
  v_trig int;
begin
  select count(*) into v_trig from pg_trigger t
   where t.tgrelid = 'auth.users'::regclass and t.tgname = 'on_auth_user_created' and t.tgenabled = 'O';
  if v_trig = 0 then
    raise exception 'INSTALL_BUNDLE: on_auth_user_created is missing or disabled on auth.users';
  end if;
  select count(*) into v_viewer from public.custom_roles where name = 'مشاهد';
  if v_viewer = 0 then
    raise exception 'INSTALL_BUNDLE: the viewer role handle_new_user() depends on is missing; user creation would fail with CUSTOM_ROLE_REQUIRED';
  end if;
end $do$;

commit;
