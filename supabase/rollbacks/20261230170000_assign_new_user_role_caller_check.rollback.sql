-- rollback لـ20261230170000_assign_new_user_role_caller_check.sql
-- بيرجّع الجسم القديم (بلا فحص مستدعي) والمنح القديم.
-- مفيش begin ولا commit: الرانر بيملك المعاملة.

create or replace function public.assign_new_user_role(
  p_user_id   uuid,
  p_tenant_id uuid,
  p_is_owner  boolean
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_name text := case when p_is_owner then 'مدير النظام' else 'مشاهد' end;
  v_role public.app_role := case when p_is_owner then 'admin'::public.app_role else 'sales'::public.app_role end;
  v_id uuid;
begin
  if p_user_id is null or p_tenant_id is null then
    raise exception 'ASSIGN_INPUT_NULL: user أو tenant فاضي' using errcode = '42501';
  end if;

  select cr.id into v_id
    from public.custom_roles cr
   where cr.name = v_name
     and (cr.tenant_id = p_tenant_id or cr.tenant_id is null)
   order by (cr.tenant_id = p_tenant_id) desc nulls last,
            cr.is_system desc nulls last,
            cr.created_at
   limit 1;

  if v_id is null then
    raise exception 'CUSTOM_ROLE_MISSING: الدور المخصص «%» مش موجود، فمينفعش أسند للمستخدم دور مخصص', v_name
      using errcode = '42501';
  end if;

  if exists (select 1 from public.user_roles where user_id = p_user_id) then
    return null;
  end if;

  insert into public.user_roles (user_id, role, tenant_id, custom_role_id)
  values (p_user_id, v_role, p_tenant_id, v_id);
  return v_id;
end;
$$;

grant execute on function public.assign_new_user_role(uuid, uuid, boolean) to authenticated;
grant execute on function public.assign_new_user_role(uuid, uuid, boolean) to service_role;
