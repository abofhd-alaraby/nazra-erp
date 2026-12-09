-- 20261209141500_install_bundle_provision_tenant.checks.sql
-- ---------------------------------------------------------------------------
-- Checks for the install bundle. Read-only except C9b, which seeds rows inside one
-- transaction and rolls the whole thing back before the script ends.
--
-- It must pass in two shapes:
--   * fresh install   : the migrations (which now include the bundle) + provision_install_tenant -> 190 item rows
--   * published copy  : the real database with the bundle applied                               -> 258 item rows
-- C9b (cross-tenant read isolation) is the exception: it fails on a database whose
-- ulo_select_self_or_admin policy still lacks the tenant condition, i.e. on the published
-- copy until the same policy shape is applied there.
-- The bundle seeds a tenant only when it provisions one, so the seed assertions run in
-- "fresh install" mode and are reported as skipped on a tenant that predates the bundle.
--
-- Every failure message starts with CHECK <id> FAILED and says what to look at.
-- ---------------------------------------------------------------------------
\pset pager off

\echo '--- snapshot ---'
select (select count(*) from public.role_permission_items i
          join public.custom_roles cr on cr.id = i.role_id
         where cr.name = 'مشاهد') as viewer_item_rows,
       (select count(*) from public.permission_catalog where key = 'print.documents') as print_documents_catalog,
       (select count(*) from public.role_permission_items
         where item_key in ('products.view_purchase_price','invoices.view_cost_price','invoices.close_period',
                            'reports.statement','customers.statement','invoices.statement')) as legacy_keys,
       (select count(*) from pg_trigger where tgname = 'trg_set_tenant_id') as duplicate_tenant_triggers,
       (select relrowsecurity from pg_class where oid = to_regclass('public.user_limit_overrides')) as ulo_rls,
       (select count(*) from pg_policy where polrelid = to_regclass('public.user_limit_overrides')) as ulo_policies;

do $checks$
declare
  v_tenant  uuid;
  v_n       int;
  v_items   int;
  v_roles   text[];
  r         text;
  v_rows    int;
  v_codes   text;
begin
  select id into v_tenant from public.tenants order by (slug = 'default') desc, created_at limit 1;
  if v_tenant is null then
    raise exception 'CHECK C0 FAILED: مفيش مستأجر. اعمل: شغّل provision_install_tenant() الأول';
  end if;

  -- C1: the three objects the bundle owns.
  select count(*) into v_n from pg_proc
   where oid in (to_regprocedure('public.provision_tenant(text,text,text,text,int,uuid)'),
                 to_regprocedure('public.provision_install_tenant(text,text,text,int)'),
                 to_regprocedure('public.verify_tenant_books(uuid)'));
  if v_n <> 3 then
    raise exception 'CHECK C1 FAILED: الحزمة لازم تعمل ٣ دوال، الموجود %', v_n;
  end if;

  -- C2: the six roles exist for the tenant, مشاهد included.
  select array_agg(name) into v_roles from public.custom_roles where tenant_id = v_tenant;
  foreach r in array array['مدير النظام','محاسب','موظف مبيعات','أمين مخزن','موارد بشرية','مشاهد'] loop
    if not (r = any(v_roles)) then
      raise exception 'CHECK C2 FAILED: الدور «%» مش على المستأجر %. اعمل: راجع بلوك custom_roles', r, v_tenant;
    end if;
  end loop;

  select count(*) into v_items from public.role_permission_items i
    join public.custom_roles cr on cr.id = i.role_id where cr.tenant_id = v_tenant;

  if v_items = 190 then
    raise notice 'CHECK C3: وضع التثبيت الجديد — % صف. فحوصات الزرع شغالة.', v_items;

    -- C4: rows per role, exactly as the catalog assigns them.
    for r, v_rows in select * from (values ('مدير النظام', 38), ('محاسب', 33), ('موظف مبيعات', 33),
                                           ('أمين مخزن', 30), ('مشاهد', 28), ('موارد بشرية', 28)) as t(r, v_rows)
    loop
      select count(*) into v_n from public.role_permission_items i
        join public.custom_roles cr on cr.id = i.role_id
       where cr.tenant_id = v_tenant and cr.name = r;
      if v_n <> v_rows then
        raise exception 'CHECK C4 FAILED: الدور «%» عنده % صف بند بدل %', r, v_n, v_rows;
      end if;
    end loop;

    -- C4b: 4 rows are denied (invoices.approve for the four non-approvers) -> 186 allowed.
    select count(*) into v_n from public.role_permission_items i
      join public.custom_roles cr on cr.id = i.role_id
     where cr.tenant_id = v_tenant and i.allowed;
    if v_n <> 186 then
      raise exception 'CHECK C4b FAILED: المسموح % صف بدل ١٨٦', v_n;
    end if;

    -- C5: print.documents exists in the catalog and is seeded to all six roles.
    select count(*) into v_n from public.role_permission_items i
      join public.custom_roles cr on cr.id = i.role_id
     where cr.tenant_id = v_tenant and i.item_key = 'print.documents' and i.allowed;
    if v_n <> 6 then
      raise exception 'CHECK C5 FAILED: print.documents مزراع لـ% أدوار بدل ٦. اعمل: راجع بلوك الزرع وصف permission_catalog', v_n;
    end if;

    -- C6: the six transferred-away keys carry no row on this tenant.
    select count(*) into v_n from public.role_permission_items i
      join public.custom_roles cr on cr.id = i.role_id
     where cr.tenant_id = v_tenant
       and i.item_key in ('products.view_purchase_price','invoices.view_cost_price','invoices.close_period',
                          'reports.statement','customers.statement','invoices.statement');
    if v_n <> 0 then
      raise exception 'CHECK C6 FAILED: % صف لسه على المفاتيح القديمة. اعمل: راجع قايمة المفاتيح في بلوك الزرع', v_n;
    end if;

    -- C7: the ten catalog items 85-94 go only to their roles (never to مشاهد or موارد بشرية).
    select count(*) into v_n from public.role_permission_items i
      join public.custom_roles cr on cr.id = i.role_id
     where cr.tenant_id = v_tenant and cr.name in ('مشاهد','موارد بشرية')
       and i.item_key in ('invoices.view_cancelled','invoices.view_drafts','payments.approve',
                          'purchase_orders.change_price','purchase_orders.delete_line','purchase_orders.view_drafts',
                          'quotations.delete_line','quotations.view_drafts','sales_orders.delete_line','sales_orders.view_drafts');
    if v_n <> 0 then
      raise exception 'CHECK C7 FAILED: % صف من البنود العشرة على «مشاهد» أو «موارد بشرية»، والجدول المعتمد بيدي صفر', v_n;
    end if;

  elsif v_items > 190 then
    raise notice 'CHECK C3: المستأجر موجود قبل الحزمة (% صف) — الحزمة مابتزرعش لمستأجر قائم، فحوصات الزرع (C4-C7) متخطاة. البنود ماتلمستش.', v_items;
  else
    raise exception 'CHECK C3 FAILED: البنود % على المستأجر، والحد الأدنى ١٩٠', v_items;
  end if;

  -- C8: sections, fields, chart, posting keys — true in both shapes.
  select count(*) into v_n from public.role_section_permissions s
    join public.custom_roles cr on cr.id = s.role_id where cr.tenant_id = v_tenant;
  if v_n <> 108 then raise exception 'CHECK C8a FAILED: الأقسام % بدل ١٠٨', v_n; end if;

  select count(*) into v_n from public.role_field_permissions f
    join public.custom_roles cr on cr.id = f.role_id where cr.tenant_id = v_tenant;
  if v_n <> 10 then raise exception 'CHECK C8b FAILED: حقول الحجب % بدل ١٠', v_n; end if;

  select count(*) into v_n from public.chart_of_accounts where tenant_id = v_tenant;
  if v_n <> 30 then raise exception 'CHECK C8c FAILED: الحسابات % بدل ٣٠', v_n; end if;

  select count(*) into v_n from public.chart_of_accounts where tenant_id is null;
  if v_n <> 0 then raise exception 'CHECK C8d FAILED: % حساب بلا مستأجر', v_n; end if;

  select string_agg(m.posting_key || '=' || c.code, ' ' order by m.posting_key) into v_codes
    from public.posting_account_map m join public.chart_of_accounts c on c.id = m.account_id
   where m.tenant_id = v_tenant;
  if v_codes is distinct from 'AP=2110 AR=1130 BANK=1120 CASH=1110 COGS=5100 EXPENSE_DEFAULT=5900 GR_IR=1250 REVENUE=4100 SALES_DISCOUNT=4110 SALES_RETURNS=4100 VAT_PAYABLE=2120 VAT_RECEIVABLE=1290' then
    raise exception 'CHECK C8e FAILED: مفاتيح الترحيل مش زي الحي: %', v_codes;
  end if;

  -- C9: parity block. user_limit_overrides carries RLS and two policies.
  if not (select relrowsecurity from pg_class where oid = to_regclass('public.user_limit_overrides')) then
    raise exception 'CHECK C9 FAILED: RLS مقفولة على user_limit_overrides';
  end if;
  select count(*) into v_n from pg_policy where polrelid = to_regclass('public.user_limit_overrides');
  if v_n <> 2 then raise exception 'CHECK C9 FAILED: سياسات user_limit_overrides = % بدل ٢', v_n; end if;
  if has_table_privilege('anon','public.user_limit_overrides','select')
     or has_table_privilege('anon','public.user_limit_overrides','insert')
     or has_table_privilege('anon','public.user_limit_overrides','update')
     or has_table_privilege('anon','public.user_limit_overrides','delete') then
    raise exception 'CHECK C9 FAILED: anon عنده صلاحية على user_limit_overrides';
  end if;

  -- C10: no duplicate tenant trigger survives.
  select count(*) into v_n from pg_trigger where tgname = 'trg_set_tenant_id';
  if v_n <> 0 then raise exception 'CHECK C10 FAILED: % trigger مكرر لسه موجود', v_n; end if;

  -- C11: the signup trigger is enabled.
  select count(*) into v_n from pg_trigger
   where tgrelid = 'auth.users'::regclass and tgname = 'on_auth_user_created' and tgenabled = 'O';
  if v_n <> 1 then raise exception 'CHECK C11 FAILED: on_auth_user_created مش مفعّل على auth.users'; end if;

  -- C12: schema private keeps USAGE for authenticated. guard_child_lines() is SECURITY
  -- INVOKER and calls private.doc_state() / private.has_posted_journal() from a BEFORE
  -- trigger on eight child-line tables, so revoking USAGE breaks those writes.
  if not has_schema_privilege('authenticated', 'private', 'USAGE') then
    raise exception 'CHECK C12 FAILED: authenticated مالوش USAGE على schema private — ده بيكسر guard_child_lines على ٨ جداول بنود';
  end if;
  if (select prosecdef from pg_proc where oid = to_regprocedure('public.guard_child_lines()')) then
    raise exception 'CHECK C12 FAILED: guard_child_lines بقت SECURITY DEFINER — فحصها بيتخطى بالكامل';
  end if;

  -- C13: the posting functions, as measured on the published database.
  for r in select unnest(array['post_document_atomic','next_doc_number','recompute_register_balance',
                               'check_rate_limit','reset_approval_on_invoice_edit',
                               'reset_approval_on_invoice_item_change','ensure_credit_note_posting_accounts'])
  loop
    if exists (select 1 from pg_proc p
                where p.pronamespace = 'public'::regnamespace and p.proname = r
                  and has_function_privilege('authenticated', p.oid, 'EXECUTE')) then
      raise exception 'CHECK C13 FAILED: authenticated لسه عنده EXECUTE على %', r;
    end if;
  end loop;
  -- these four stay open on purpose: the frontend calls them as the signed-in user
  -- (record_supplier_payment: supplierService.ts:64, ensure_logistics_posting_accounts:
  -- postingLogRepository.ts:58), and live grants authenticated on all four.
  for r in select unnest(array['effective_section_permission','recalc_account_balance',
                               'record_supplier_payment','ensure_logistics_posting_accounts'])
  loop
    if not exists (select 1 from pg_proc p
                    where p.pronamespace = 'public'::regnamespace and p.proname = r
                      and has_function_privilege('authenticated', p.oid, 'EXECUTE')) then
      raise exception 'CHECK C13 FAILED: authenticated فقد EXECUTE على % — الحي بيديها له عن قصد، والواجهة بتناديها', r;
    end if;
  end loop;

  raise notice 'CHECKS PASSED: الحزمة مطبقة صح على المستأجر %', v_tenant;
end
$checks$;


-- ---------------------------------------------------------------------------
-- C9b: cross-tenant read isolation on user_limit_overrides
-- ---------------------------------------------------------------------------
-- Seeds a second tenant and three override rows inside a transaction, reads as an admin of
-- tenant A and as a normal user of tenant A, then rolls everything back.
-- Plain SQL rather than a DO block: switching roles twice inside one plpgsql block leaves
-- the policy evaluating with a stale identity, which is a property of this harness.
-- Expected: admin A sees 2 rows and 0 from tenant B; user C sees his own row only.
-- Fails on purpose on a database whose policy predates the tenant condition.
select ur.user_id as c9b_admin, ur.tenant_id as c9b_tenant_a
  from public.user_roles ur where ur.role = 'admin' order by ur.user_id limit 1 \gset

\if :{?c9b_admin}
begin;
create temp table c9b_res(scope text primary key, total int, other_rows int) on commit drop;
grant all on c9b_res to authenticated;

insert into public.tenants(name, slug)
values ('C9b tenant B', 'c9b-' || left(md5(random()::text), 8))
returning id as c9b_tenant_b \gset

insert into auth.users(id, email) values ('00000000-0000-0000-0000-0000000000c1', 'c9b.user.c@example.test');
insert into public.profiles(id, full_name, is_active)
values ('00000000-0000-0000-0000-0000000000c1', 'C9b normal user', true)
on conflict (id) do update set is_active = true;
delete from public.user_tenants where user_id = '00000000-0000-0000-0000-0000000000c1';
insert into public.user_tenants(user_id, tenant_id, is_default)
values ('00000000-0000-0000-0000-0000000000c1', :'c9b_tenant_a', true);

insert into public.user_limit_overrides(tenant_id, user_id, max_invoice_amount) values
  (:'c9b_tenant_a', :'c9b_admin', 100),
  (:'c9b_tenant_a', '00000000-0000-0000-0000-0000000000c1', 200),
  (:'c9b_tenant_b', '00000000-0000-0000-0000-0000000000b1', 300);

set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', :'c9b_admin', 'role', 'authenticated')::text, true) is not null as c9b_admin_claims;
insert into c9b_res
select 'admin', count(*), count(*) filter (where tenant_id = :'c9b_tenant_b')
  from public.user_limit_overrides;
reset role;

set local role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000000c1', 'role', 'authenticated')::text, true) is not null as c9b_user_claims;
insert into c9b_res
select 'user', count(*), count(*) filter (where user_id <> '00000000-0000-0000-0000-0000000000c1')
  from public.user_limit_overrides;
reset role;

do $c9b$
declare r record;
begin
  select * into r from c9b_res where scope = 'admin';
  if r.other_rows > 0 then
    raise exception 'CHECK C9b FAILED: أدمن مستأجر بيشوف % صف من مستأجر تاني — السياسة ناقصة شرط المستأجر', r.other_rows;
  end if;
  if r.total <> 2 then
    raise exception 'CHECK C9b FAILED: أدمن المستأجر شايف % صف بدل ٢', r.total;
  end if;
  select * into r from c9b_res where scope = 'user';
  if r.total <> 1 then
    raise exception 'CHECK C9b FAILED: المستخدم العادي شايف % صف بدل صفه بس', r.total;
  end if;
  if r.other_rows > 0 then
    raise exception 'CHECK C9b FAILED: المستخدم العادي شايف % صف مش بتاعه', r.other_rows;
  end if;
  raise notice 'CHECK C9b PASSED: أدمن مستأجر A شاف ٢ صف وصفر من مستأجر B · مستخدم عادي شاف صفه بس';
end
$c9b$;
rollback;
\endif
