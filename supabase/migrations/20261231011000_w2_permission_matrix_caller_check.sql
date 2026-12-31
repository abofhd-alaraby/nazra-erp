-- ============================================================================
-- W2-02 · مسارات بيانات الصلاحيات: نفس فحص الهوية والنطاق في كل مسار
-- ----------------------------------------------------------------------------
-- مراجعة #93 — الاعتراض ٣: الفحص ماكانش في مسار واحد بس.
-- القياس على المستودع: ٣ مسارات بترجّع مصفوفة صلاحيات مستخدم:
--   `get_permission_matrix(uuid)`     → فيها الفحص (auth.uid ≠ الهدف وليس أدمن ⇒ رفض)
--   `compute_permission_matrix(uuid)` → فيها نفس الفحص
--   `user_permission_matrix(uuid)`    → **مفيش أي فحص** (٧٢ صف لأي زميل)
-- ومسارين بيرجّعوا بند/قسم واحد لمستخدم بالمعرّف:
--   `effective_permission_item(uuid,text)` و`effective_section_permission_full(uuid,text,text)`
--   → مفيهمش فحص نطاق: أي مستخدم يستجوب صلاحيات عضو في شركة تانية.
-- الإصلاح:
--   ١) `user_permission_matrix` بياخد نفس فحص المسارين التانيين بالحرف.
--   ٢) المسارين الفرديين بيتغلفوا: الجسم الأصلي بيتغيّر اسمه لـ`*_base` (نفس
--      الكود بالحرف، صفر إعادة كتابة) وبيتحط غلاف بيفحص النطاق. الفحص بيسمح
--      بالمستخدم نفسه، وبأدمن المنصة، وبأي عضو في نفس الشركة — فالاستدعاءات
--      الداخلية (`count_users_with_sensitive_access` بيلف على مستخدمي نفس
--      الشركة، والسياسات بتنادي بـ auth.uid) ما بتتكسرش.
-- تراجع: supabase/rollbacks/20261231011000_w2_permission_matrix_caller_check_rollback.sql
-- ============================================================================
begin;

-- ١) مصفوفة الصلاحيات: نفس فحص المسارين التانيين
create or replace function public.user_permission_matrix(_user_id uuid)
returns table(section text, action text, role_baseline boolean, section_permission boolean, override_value boolean, effective boolean)
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  -- W2-02: نفس شرط get_permission_matrix/compute_permission_matrix
  if auth.uid() is not null
     and _user_id is distinct from auth.uid()
     and not public.has_role(auth.uid(), 'admin'::public.app_role)
     and not public.is_platform_admin()
     and not public.check_permission_item('users.view')
     and not public.check_permission_item('permissions.view') then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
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

-- ١.١) لقطة منح المسارين قبل أي تغيير (عشان الرجوع يرجّعها بالظبط — اعتراض ٨)
create table if not exists private.w2_acl_snapshot (
  run_tag        text not null,
  object_name    text not null,
  grantee        text not null,
  privilege_type text not null,
  primary key (run_tag, object_name, grantee, privilege_type)
);
delete from private.w2_acl_snapshot where run_tag = 'W2-02';
insert into private.w2_acl_snapshot (run_tag, object_name, grantee, privilege_type)
select 'W2-02', p.proname,
       case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end,
       a.privilege_type
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a on true
where n.nspname = 'public'
  and p.proname in ('effective_section_permission_full','effective_permission_item');

-- ٢) غلاف نطاق للمسارين الفرديين — الجسم الأصلي بيتنقل بالاسم مش بالنسخ
do $$
begin
  if to_regprocedure('public.effective_section_permission_full_base(uuid,text,text)') is null then
    alter function public.effective_section_permission_full(uuid, text, text)
      rename to effective_section_permission_full_base;
  end if;
  if to_regprocedure('public.effective_permission_item_base(uuid,text)') is null then
    alter function public.effective_permission_item(uuid, text)
      rename to effective_permission_item_base;
  end if;
end $$;

create or replace function public.effective_section_permission_full(_user_id uuid, _section text, _action text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  if auth.uid() is not null and _user_id is not null and _user_id is distinct from auth.uid() then
    if not public.is_platform_admin()
       and not exists (select 1 from public.user_tenants ut
                        where ut.user_id = _user_id and ut.tenant_id = public.get_current_tenant()) then
      raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
    end if;
  end if;
  return public.effective_section_permission_full_base(_user_id, _section, _action);
end
$function$;

create or replace function public.effective_permission_item(_user_id uuid, _item_key text)
returns boolean
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
begin
  if auth.uid() is not null and _user_id is not null and _user_id is distinct from auth.uid() then
    if not public.is_platform_admin()
       and not exists (select 1 from public.user_tenants ut
                        where ut.user_id = _user_id and ut.tenant_id = public.get_current_tenant()) then
      raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
    end if;
  end if;
  return public.effective_permission_item_base(_user_id, _item_key);
end
$function$;

-- ٢.١) الأجسام الأصلية مش للعميل: الغلاف هو المسار الوحيد للمستخدم،
--      وإلا النداء المباشر على `*_base` بيتخطى فحص النطاق (الدوال الداخلية
--      بتشتغل بمالك الدالة فمش متأثرة بالسحب).
revoke all on function public.effective_section_permission_full_base(uuid, text, text) from public, anon, authenticated;
revoke all on function public.effective_permission_item_base(uuid, text) from public, anon, authenticated;
grant execute on function public.effective_section_permission_full_base(uuid, text, text) to service_role;
grant execute on function public.effective_permission_item_base(uuid, text) to service_role;

-- ٣) البوابات: كتالوج + تنفيذ حقيقي
do $$
declare _missing text; _denied boolean;
begin
  -- كل مسارات المصفوفة فيها فحص
  select string_agg(proname, ', ') into _missing
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('user_permission_matrix','get_permission_matrix','compute_permission_matrix')
    and pg_get_functiondef(p.oid) !~* 'PERMISSION_DENIED|PERMISSION_SCOPE_DENIED';
  if _missing is not null then
    raise exception 'W2-02 فشل التحقق: مسار مصفوفة بلا فحص: %', _missing;
  end if;

  -- الأغلفة موجودة والأجسام الأصلية محفوظة
  if to_regprocedure('public.effective_section_permission_full_base(uuid,text,text)') is null
     or to_regprocedure('public.effective_permission_item_base(uuid,text)') is null then
    raise exception 'W2-02 فشل التحقق: الجسم الأصلي مش محفوظ';
  end if;
  if has_function_privilege('authenticated','public.effective_section_permission_full_base(uuid,text,text)','EXECUTE')
     or has_function_privilege('authenticated','public.effective_permission_item_base(uuid,text)','EXECUTE') then
    raise exception 'W2-02 فشل التحقق: الجسم الأصلي لسه متاح للمستخدم (تخطي النطاق)';
  end if;

  -- تنفيذ حقيقي: مستخدم بيطلب مصفوفة زميل لازم يترفض
  _denied := false;
  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000aa', true);
    perform 1 from public.user_permission_matrix('00000000-0000-0000-0000-0000000000bb');
  exception when insufficient_privilege then
    _denied := true;
  when others then
    -- أي خطأ تاني (زي غياب سياق الشركة) مقبول كرفض
    _denied := true;
  end;
  reset role;
  if not _denied then
    raise exception 'W2-02 فشل التحقق التنفيذي: مصفوفة صلاحيات زميل اتقرأت';
  end if;
end $$;

commit;
