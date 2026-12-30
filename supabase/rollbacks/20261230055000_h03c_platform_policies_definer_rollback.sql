-- =====================================================================
-- H03c rollback — إرجاع سياسات جداول المنصة للشكل القديم
--
-- تحذير: الشكل القديم بيستعلم من platform_admins جوه سياسة **على
-- platform_admins** = لفة لا نهائية (42P17). الإرجاع بيرجّع العطل.
-- عشان كده السكربت بيرفض التنفيذ إلا لو اتطلب صريح:
--   set local app.force_h03c_rollback = 'yes';
-- =====================================================================
begin;

do $guard$
begin
  if coalesce(current_setting('app.force_h03c_rollback', true), '') <> 'yes' then
    raise exception 'ROLLBACK_BLOCKED: إرجاع H03c بيرجّع لفة لا نهائية في سياسات platform_admins. لو متأكد: set local app.force_h03c_rollback = ''yes'';';
  end if;
end $guard$;

drop policy if exists "Platform admins can view all" on public.platform_admins;
create policy "Platform admins can view all"
  on public.platform_admins
  for select
  to authenticated
  using (exists (select 1 from public.platform_admins pa
                  where pa.user_id = auth.uid() and pa.is_active = true));

drop policy if exists "Super admins can manage" on public.platform_admins;
create policy "Super admins can manage"
  on public.platform_admins
  for all
  to authenticated
  using (exists (select 1 from public.platform_admins pa
                  where pa.user_id = auth.uid() and pa.is_active = true and pa.role = 'super_admin'));

drop policy if exists "Platform admins can view audit logs" on public.platform_audit_logs;
create policy "Platform admins can view audit logs"
  on public.platform_audit_logs
  for select
  to authenticated
  using (exists (select 1 from public.platform_admins pa
                  where pa.user_id = auth.uid() and pa.is_active = true));

-- سياسة الإدخال القديمة بترجع كمان — ودي كانت بتسمح للعميل يكتب تدقيق.
drop policy if exists "Platform admins can insert audit logs" on public.platform_audit_logs;
create policy "Platform admins can insert audit logs"
  on public.platform_audit_logs
  for insert
  to authenticated
  with check (exists (select 1 from public.platform_admins pa
                       where pa.user_id = auth.uid() and pa.is_active = true));
grant insert on public.platform_audit_logs to authenticated;

commit;
