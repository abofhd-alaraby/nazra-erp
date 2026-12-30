-- 20261230170000_assign_new_user_role_caller_check.sql
--
-- إغلاق SEC-01 من فحص 2026-12-30:
-- public.assign_new_user_role(p_user_id, p_tenant_id, p_is_owner) كانت SECURITY DEFINER
-- وممنوحة لـauthenticated بلا أي فحص مستدعي، فبتسند 'admin' في أي شركة لأي مستخدم
-- مالوش صف في user_roles. (الدليل: الجسم كامل بلا auth.uid()، والمنح authenticated=X،
-- والتريجر trg_guard_user_roles_custom_role بيتحقق من تطابق custom_role.base_role بس.)
--
-- طبقتين، وكل واحدة مقاسة لوحدها:
--   (١) فحص المستدعي جوّه الدالة — أدمِن في نفس الشركة أو مسار خدمة.
--   (٢) سحب EXECUTE من authenticated/anon/public — يقفل سطح الـRPC.
--
-- المسار الشرعي الوحيد في القاعدة: public.handle_new_user بتناديها (بيتشغّل جوّه
-- تريجر auth.users، فـauth.uid() فاضي ⇒ مسار خدمة ⇒ بيعدّي).
--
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
  v_id     uuid;
  v_caller uuid := auth.uid();
begin
  if p_user_id is null or p_tenant_id is null then
    raise exception 'ASSIGN_INPUT_NULL: user أو tenant فاضي' using errcode = '42501';
  end if;

  -- (١) فحص المستدعي.
  -- نداء بلا هوية = مسار خدمة/داخلي (تريجر المصادقة، service_role، سكربت إدارة).
  -- العميل دايماً بيجيبه JWT، فـauth.uid() مش فاضي — وبالتالي بيتفحص.
  -- استعلام مباشر مش has_role(uuid, app_role, uuid): النسخة التلاتية موجودة على
  -- المنشورة ومش موجودة على بناء من main (مقيس 2026-12-30: b5 عندها صفر-أرجومنت
  -- و٢-أرجومنت بس). الاعتماد عليها كان هيكسر الحزمة على أي قاعدة مبنية من main.
  if v_caller is not null
     and not exists (
       select 1 from public.user_roles ur
        where ur.user_id = v_caller
          and ur.tenant_id = p_tenant_id
          and ur.role = 'admin'::public.app_role)
     and not exists (
       select 1 from public.user_tenants ut
        where ut.user_id = v_caller
          and ut.tenant_id = p_tenant_id
          and ut.role = 'owner')
  then
    raise exception 'CALLER_NOT_TENANT_ADMIN: المستدعي مش أدمن في الشركة %', p_tenant_id
      using errcode = '42501',
            hint = 'إسناد الدور بيتعمل من مالك الشركة أو أدمنها، أو من مسار الخدمة';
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

-- (٢) سحب سطح الـRPC. service_role بيفضل ممنوح (مسار الخدمة).
revoke execute on function public.assign_new_user_role(uuid, uuid, boolean) from authenticated;
revoke execute on function public.assign_new_user_role(uuid, uuid, boolean) from anon;
revoke execute on function public.assign_new_user_role(uuid, uuid, boolean) from public;
