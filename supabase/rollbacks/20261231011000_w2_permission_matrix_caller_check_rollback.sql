-- تراجع W2-02 · بيرجّع الجسم الأصلي بالحرف وبيشيل الأغلفة (بدون ما يلمس الأجسام الأصلية)
begin;

-- ١) مصفوفة الصلاحيات: النسخة الأصلية بلا فحص
create or replace function public.user_permission_matrix(_user_id uuid)
returns table(section text, action text, role_baseline boolean, section_permission boolean, override_value boolean, effective boolean)
language plpgsql stable security definer set search_path to 'public', 'pg_temp'
as $function$
begin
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

-- ٢) نشيل الأغلفة ونرجّع الأجسام الأصلية لأسماءها
do $$
begin
  if to_regprocedure('public.effective_section_permission_full_base(uuid,text,text)') is not null then
    drop function if exists public.effective_section_permission_full(uuid, text, text);
    alter function public.effective_section_permission_full_base(uuid, text, text)
      rename to effective_section_permission_full;
  end if;
  if to_regprocedure('public.effective_permission_item_base(uuid,text)') is not null then
    drop function if exists public.effective_permission_item(uuid, text);
    alter function public.effective_permission_item_base(uuid, text)
      rename to effective_permission_item;
  end if;
end $$;

-- ٣) المنح: ترجع من اللقطة (الاسم الأصلي، بعد إعادة التسمية)
do $$
declare g record; _owner text;
begin
  if to_regclass('private.w2_acl_snapshot') is null then
    raise notice 'W2-02 rollback: مفيش لقطة منح — المنح زي ما هي';
    return;
  end if;
  for g in select object_name, grantee, privilege_type from private.w2_acl_snapshot where run_tag = 'W2-02'
  loop
    _owner := pg_get_userbyid((select proowner from pg_proc p join pg_namespace n on n.oid=p.pronamespace
                                where n.nspname='public' and p.proname = g.object_name limit 1));
    if g.grantee = _owner then
      continue;
    end if;
    if g.grantee = 'PUBLIC' then
      execute format('grant %s on function public.%I to public', g.privilege_type, g.object_name);
    else
      execute format('grant %s on function public.%I to %I', g.privilege_type, g.object_name, g.grantee);
    end if;
  end loop;
end $$;

commit;
