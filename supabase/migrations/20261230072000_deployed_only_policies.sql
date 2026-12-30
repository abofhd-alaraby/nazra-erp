-- 20261230072000_deployed_only_policies.sql
-- ============================================================================
-- سبب الملف: 15 سياسة موجودة على المنشورة ومش في الريبو خالص. أي بناء من
-- الصفر بيفقدهم بصمت — يعني قاعدة جديدة بتتولد بلا حماية موجودة على اللي
-- بتشتغل فعلًا.
--
-- أخطرهم اتنين بيرفضوا الكتابة المباشرة على جدولي الفلوس:
--   public.payments.zzz_no_direct_payment_insert          (restrictive, insert, with check false)
--   public.cash_transactions.zzz_no_direct_cash_tx_insert (restrictive, insert, with check false)
-- من غيرهم، دفعة أو حركة خزنة تتنكتب مباشرة من غير المسار الذرّي.
--
-- والتلاتة عشر الباقيين: 10 سياسات قراءة بصلاحية قسم (select_perm /
-- select_own_or_admin)، و2 restrictive بـfalse على activity_logs،
-- وmoney_gate_baseline_read (permissive, using true).
--
-- التعريفات منسوخة من `pg_policies` على المنشورة بالحرف — الاسم والأمر والدور
-- والتعبير. مفيش إعادة صياغة: التعبير اللي بيتنسخ غلط بيبقى سياسة تانية بنفس
-- الاسم، وهي أسوأ من سياسة ناقصة لأنها بتقول إنها موجودة.
--
-- **الرقم:** 20261230072000 — اتغيّر من 20261230070000 لأنه كان مستخدم في حزمة
-- تانية. الفحص قبل التسليم:
--   ls supabase/migrations | grep '\.sql$' | cut -d_ -f1 | sort | uniq -d
-- لازم يطلع فاضي. حزمة برقم مكرر مش بتتسلّم.
--
-- على المنشورة: الملف no-op فعليًا (drop if exists + create بنفس التعريف).
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

drop policy if exists activity_logs_tenant_restrict_delete on public.activity_logs;
create policy activity_logs_tenant_restrict_delete on public.activity_logs as restrictive for delete to anon, authenticated
  using (false);
drop policy if exists activity_logs_tenant_restrict_update on public.activity_logs;
create policy activity_logs_tenant_restrict_update on public.activity_logs as restrictive for update to anon, authenticated
  using (false)
  with check (false);
drop policy if exists zzz_no_direct_cash_tx_insert on public.cash_transactions;
create policy zzz_no_direct_cash_tx_insert on public.cash_transactions as restrictive for insert to authenticated
  with check (false);
drop policy if exists custom_roles_select_own_or_admin on public.custom_roles;
create policy custom_roles_select_own_or_admin on public.custom_roles as permissive for select to authenticated
  using (((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR (id IN ( SELECT ur.custom_role_id
   FROM user_roles ur
  WHERE ((ur.user_id = auth.uid()) AND (ur.custom_role_id IS NOT NULL)))))));
drop policy if exists dpl_select_accounting on public.document_posting_log;
create policy dpl_select_accounting on public.document_posting_log as permissive for select to authenticated
  using (((tenant_id = get_current_tenant()) AND check_section_permission(auth.uid(), 'accounting'::text, 'view'::text)));
drop policy if exists expense_categories_select_perm on public.expense_categories;
create policy expense_categories_select_perm on public.expense_categories as permissive for select to authenticated
  using (((tenant_id = get_current_tenant()) AND (check_section_permission(auth.uid(), 'expenses'::text, 'view'::text) OR check_section_permission(auth.uid(), 'expenses'::text, 'create'::text))));
drop policy if exists money_gate_baseline_read on public.money_gate_baseline;
create policy money_gate_baseline_read on public.money_gate_baseline as permissive for select to authenticated
  using (true);
drop policy if exists zzz_no_direct_payment_insert on public.payments;
create policy zzz_no_direct_payment_insert on public.payments as restrictive for insert to authenticated
  with check (false);
drop policy if exists product_categories_select_perm on public.product_categories;
create policy product_categories_select_perm on public.product_categories as permissive for select to authenticated
  using (((tenant_id = get_current_tenant()) AND (check_section_permission(auth.uid(), 'products'::text, 'view'::text) OR check_section_permission(auth.uid(), 'inventory'::text, 'view'::text) OR check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text))));
drop policy if exists quotes_select_perm on public.quotes;
create policy quotes_select_perm on public.quotes as permissive for select to authenticated
  using (((tenant_id = ( SELECT get_current_tenant() AS get_current_tenant)) AND (( SELECT check_section_permission(auth.uid(), 'quotations'::text, 'view'::text) AS check_section_permission) OR ( SELECT check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text) AS check_section_permission) OR ( SELECT check_section_permission(auth.uid(), 'accounting'::text, 'view'::text) AS check_section_permission))));
drop policy if exists rfp_select_own_or_admin on public.role_field_permissions;
create policy rfp_select_own_or_admin on public.role_field_permissions as permissive for select to authenticated
  using (((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR (role_id IN ( SELECT ur.custom_role_id
   FROM user_roles ur
  WHERE ((ur.user_id = auth.uid()) AND (ur.custom_role_id IS NOT NULL)))))));
drop policy if exists rsp_select_own_or_admin on public.role_section_permissions;
create policy rsp_select_own_or_admin on public.role_section_permissions as permissive for select to authenticated
  using (((tenant_id = get_current_tenant()) AND (has_role(auth.uid(), 'admin'::app_role) OR (role_id IN ( SELECT ur.custom_role_id
   FROM user_roles ur
  WHERE ((ur.user_id = auth.uid()) AND (ur.custom_role_id IS NOT NULL)))))));
drop policy if exists ulo_select_self_or_admin on public.user_limit_overrides;
create policy ulo_select_self_or_admin on public.user_limit_overrides as permissive for select to public
  using (((tenant_id = get_current_tenant()) AND ((user_id = auth.uid()) OR has_role(auth.uid(), 'admin'::app_role))));
drop policy if exists ulo_write_admin on public.user_limit_overrides;
create policy ulo_write_admin on public.user_limit_overrides as permissive for all to public
  using ((has_role(auth.uid(), 'admin'::app_role) AND (tenant_id = get_current_tenant())))
  with check ((has_role(auth.uid(), 'admin'::app_role) AND (tenant_id = get_current_tenant())));
drop policy if exists warehouses_select_perm on public.warehouses;
create policy warehouses_select_perm on public.warehouses as permissive for select to authenticated
  using (((tenant_id = get_current_tenant()) AND (check_section_permission(auth.uid(), 'inventory'::text, 'view'::text) OR check_section_permission(auth.uid(), 'sales_orders'::text, 'view'::text) OR check_section_permission(auth.uid(), 'purchase_orders'::text, 'view'::text))));

-- الفحص: الخمسة عشر موجودين، كل واحد على جدوله، وبنفس الأمر والانطباق.
do $probe$
declare
  _want constant text[][] := array[
    ['activity_logs','activity_logs_tenant_restrict_delete','d','f'],
    ['activity_logs','activity_logs_tenant_restrict_update','w','f'],
    ['cash_transactions','zzz_no_direct_cash_tx_insert','a','f'],
    ['custom_roles','custom_roles_select_own_or_admin','r','t'],
    ['document_posting_log','dpl_select_accounting','r','t'],
    ['expense_categories','expense_categories_select_perm','r','t'],
    ['money_gate_baseline','money_gate_baseline_read','r','t'],
    ['payments','zzz_no_direct_payment_insert','a','f'],
    ['product_categories','product_categories_select_perm','r','t'],
    ['quotes','quotes_select_perm','r','t'],
    ['role_field_permissions','rfp_select_own_or_admin','r','t'],
    ['role_section_permissions','rsp_select_own_or_admin','r','t'],
    ['user_limit_overrides','ulo_select_self_or_admin','r','t'],
    ['user_limit_overrides','ulo_write_admin','*','t'],
    ['warehouses','warehouses_select_perm','r','t']
  ];
  _bad text := '';
  i int;
begin
  for i in 1 .. array_length(_want, 1) loop
    if not exists (
      select 1 from pg_policy p join pg_class c on c.oid = p.polrelid
       join pg_namespace n on n.oid = c.relnamespace
       where n.nspname = 'public' and c.relname = _want[i][1] and p.polname = _want[i][2]
         and p.polcmd = _want[i][3] and p.polpermissive = (_want[i][4] = 't')
    ) then
      _bad := _bad || case when _bad = '' then '' else ', ' end || _want[i][1] || '.' || _want[i][2];
    end if;
  end loop;

  if _bad <> '' then
    raise exception 'POL15_PROBE_FAILED: سياسات ناقصة أو بتعريف مختلف — %', _bad;
  end if;

  raise notice 'POL15: 15 سياسة موجودة بنفس الجدول والأمر والانطباق (منهم 2 restrictive بـfalse على جدولي الفلوس)';
end
$probe$;
