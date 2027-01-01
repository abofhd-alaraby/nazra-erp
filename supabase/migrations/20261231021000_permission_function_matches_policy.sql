-- ============================================================================
-- W2-11 · توحيد إجابة الصلاحية: الدالة تتبع السياسة، مش العكس
-- ----------------------------------------------------------------------------
-- القياس (١ يناير ٢٠٢٧، جلسة مستخدم حقيقي): للسيلز على `customers`:
--   `effective_section_permission_full` = t  ·  RLS = 0 صف.
-- السبب: السياسات بتستخدم `check_section_permission` → `effective_section_permission`
-- (بدون خط أساس)، بينما `_full` كانت بترجّع `role_section_baseline OR section_perm`.
-- يعني الدالة بتوعد بحاجة والسياسة بتمنعها — نفس المستخدم، نفس اللحظة.
--
-- المرجع: **السياسة** (حد التنفيذ الفعلي). الإصلاح هنا في الدالة: بتشيل خط الأساس،
-- فبقت `_full` و`check_section_permission` بيدّوا نفس الجواب لكل (مستخدم، قسم، فعل).
-- ما اتعملش: توسيع السياسة لتورّث خط الأساس — ده كان هيزوّد وصول بلا قرار.
-- تراجع: supabase/rollbacks/20261231021000_permission_function_matches_policy_rollback.sql
-- ============================================================================
begin;

create schema if not exists private;
create table if not exists private.w2_definition_snapshot (
  run_tag text not null, object_name text not null, signature text, definition text,
  primary key (run_tag, object_name)
);
alter table private.w2_definition_snapshot add column if not exists existed boolean not null default true;

do $$
begin
  if exists (select 1 from private.w2_definition_snapshot where run_tag = 'W2-11') then
    raise exception 'W2-11: اللقطة موجودة بالفعل — مش هكتب فوق الأساس';
  end if;
end $$;

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-11', p.oid::regprocedure::text, p.oid::regprocedure::text, pg_get_functiondef(p.oid), true
from pg_proc p where p.oid = to_regprocedure('public.effective_section_permission_full(uuid,text,text)');

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_definition_snapshot where run_tag = 'W2-11';
  if _n <> 1 then raise exception 'W2-11: سجل ناقص — % صف بدل ١', _n; end if;
end $$;

CREATE OR REPLACE FUNCTION public.effective_section_permission_full(_user_id uuid, _section text, _action text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_role public.app_role;
  v_custom uuid;
  v_section_perm boolean := false;
  v_override boolean;
begin
  -- W2-02 (مراجعة #93): قاعدة الإفصاح الموحّدة
  if not private.w2_can_read_permission_data(_user_id) then
    raise exception 'PERMISSION_SCOPE_DENIED' using errcode = '42501';
  end if;

  -- the admin can never be denied anything inside the tenant
  if public.has_role(_user_id, 'admin'::public.app_role) then
    return true;
  end if;

  v_tenant := public.get_current_tenant();

  select role, custom_role_id into v_role, v_custom
    from public.user_roles
   where user_id = _user_id and tenant_id = v_tenant
   limit 1;

  if v_role is null then
    return false;
  end if;

  if v_custom is not null then
    select case lower(_action)
             when 'view' then can_view when 'create' then can_create
             when 'edit' then can_edit else can_delete end
      into v_section_perm
      from public.role_section_permissions
     where role_id = v_custom and section = _section
     limit 1;
  end if;

  select case lower(_action)
           when 'view' then can_view when 'create' then can_create
           when 'edit' then can_edit else can_delete end
    into v_override
    from public.user_permission_overrides
   where user_id = _user_id and section = _section and tenant_id = v_tenant
   limit 1;

  -- an explicit deny wins over everything except the admin
  if v_override is not null and v_override = false then
    return false;
  end if;

  if v_override is true then
    return true;
  end if;

  -- (١ يناير ٢٠٢٧) **السياسة هي المرجع**: RLS بيستخدم `check_section_permission`
  -- → `effective_section_permission` (من غير خط أساس)، والدالة دي كانت بترجّع
  -- `baseline OR section_perm`. النتيجة كانت إجابة مختلفة لنفس السؤال: الدالة
  -- بتقول «مسموح» والقراءة الفعلية بترجّع صفر صف. اتشال خط الأساس من هنا.
  return coalesce(v_section_perm, false);
end
$function$;

-- بوابة: (١) الدالة مابقتش تقرا خط الأساس (٢) لسه بترجّع قرار لهدف غير معروف
do $$
declare _d text; _v boolean;
begin
  select pg_get_functiondef('public.effective_section_permission_full(uuid,text,text)'::regprocedure) into _d;
  if _d ~ 'role_section_baseline' then
    raise exception 'W2-11 فشل: الدالة لسه بتقرا role_section_baseline — مش موحّدة مع السياسة';
  end if;
  _v := public.effective_section_permission_full('00000000-0000-0000-0000-0000000000ff'::uuid,'customers','view');
  if _v is not false then
    raise exception 'W2-11 فشل: الدالة رجّعت % لمستخدم غير معروف بدل false', _v;
  end if;
  raise notice 'W2-11: الدالة بقت تطابق السياسة (مفيش خط أساس)';
end $$;

commit;
