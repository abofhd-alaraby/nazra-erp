-- ============================================================================
-- W2-02 · user_permission_matrix: مصفوفة صلاحيات أي زميل كانت متاحة لأي عضو
-- ----------------------------------------------------------------------------
-- القياس قبل: الدالة SECURITY DEFINER وممنوحة لـ authenticated، وجسمها فيه
--   صفر إشارة لـ auth.uid() ⇒ أي عضو عادي بيناديها بـ _user_id لأي زميل
--   في نفس الشركة وياخد مصفوفة صلاحياته كاملة (baseline + section + override + effective).
-- الإصلاح: المستدعي لازم يكون صاحب المصفوفة، أو أدمن شركة، أو أدمن منصة،
--   أو حامل صلاحية عرض المستخدمين. غير كده 42501.
-- تراجع: supabase/rollbacks/20261231011000_w2_permission_matrix_caller_check_rollback.sql
-- ============================================================================
create or replace function public.user_permission_matrix(_user_id uuid)
returns table(section text, action text, role_baseline boolean, section_permission boolean, override_value boolean, effective boolean)
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  -- W2-02: بوابة الهوية والصلاحية
  if auth.uid() is null then
    raise exception 'W2_AUTH_REQUIRED: الهوية مطلوبة' using errcode = '42501';
  end if;
  if _user_id is distinct from auth.uid()
     and not (
       public.has_role(auth.uid(), 'admin'::public.app_role)
       or public.is_platform_admin()
       or public.check_permission_item('users.view')
       or public.check_permission_item('permissions.view')
     ) then
    raise exception 'W2_FORBIDDEN: مصفوفة صلاحيات زميل متاحة لصاحبها أو للأدمن فقط' using errcode = '42501';
  end if;

  return query
  select s.section, a.action,
         exists (select 1 from public.role_section_baseline b
                  where b.role = ur.role and b.section = s.section and b.action = a.action) as role_baseline,
         coalesce((select case a.action
                            when 'view' then rsp.can_view when 'create' then rsp.can_create
                            when 'edit' then rsp.can_edit else rsp.can_delete end
                     from public.role_section_permissions rsp
                    where rsp.role_id = ur.custom_role_id and rsp.section = s.section
                    limit 1), false) as section_permission,
         (select case a.action
                   when 'view' then upo.can_view when 'create' then upo.can_create
                   when 'edit' then upo.can_edit else upo.can_delete end
            from public.user_permission_overrides upo
           where upo.user_id = _user_id and upo.section = s.section
             and upo.tenant_id = public.get_current_tenant()
           limit 1) as override_value,
         public.effective_section_permission_full(_user_id, s.section, a.action) as effective
  from public.user_roles ur
  cross join (values
    ('dashboard'),('customers'),('quotations'),('sales_orders'),('invoices'),
    ('products'),('inventory'),('purchase_orders'),('suppliers'),('payments'),
    ('accounting'),('expenses'),('treasury'),('employees'),('attendance'),
    ('tasks'),('reports'),('settings')
  ) as s(section)
  cross join (values ('view'),('create'),('edit'),('delete')) as a(action)
  where ur.user_id = _user_id
    and ur.tenant_id = public.get_current_tenant();
end
$function$;

-- بوابة تحقق: الدالة لازم تكون فيها بوابة الهوية
do $$
begin
  if pg_get_functiondef('public.user_permission_matrix(uuid)'::regprocedure) !~* 'W2-02' then
    raise exception 'W2-02 فشل التحقق: البوابة مش موجودة في جسم الدالة';
  end if;
end $$;
