-- ============================================================================
-- W2-09 · نهاية سلسلة التحقق صريحة، مش معتمدة على ترتيب تقييم الشروط
-- ----------------------------------------------------------------------------
-- مراجعة #93، اعتراض ١٣: سياسة `user_roles_insert_admin_tenant`
-- (20260505222500:60) بتشترط:
--     (custom_role_id IS NULL OR NOT is_admin_equivalent_custom_role(custom_role_id, tenant_id))
-- الترتيب في SQL مش مضمون: Postgres ممكن يقيّم الطرف التاني قبل الأول. والدالة
-- بترمي `PERMISSION_SCOPE_DENIED` لما الدور بتاع شركة تانية ⇒ الصف اللي
-- `custom_role_id` بتاعه NULL كان ممكن يوقف الجملة كلها بدل ما يتفلتر.
--
-- الإصلاح: شرط **قرار** غير رامٍ `private.w2_is_admin_equivalent_role(uuid, uuid)`
-- بيرجّع true (يعني «دور مكافئ للأدمن» ⇒ منع) في كل حالة مش متحققة — فشل مغلق،
-- والنتيجة ما بتبقاش معتمدة على ترتيب التقييم.
-- تراجع: supabase/rollbacks/20261231019000_w2_explicit_chain_end_rollback.sql
-- ============================================================================
begin;

create schema if not exists private;
create table if not exists private.w2_policy_snapshot (
  run_tag text not null, schemaname text not null, tablename text not null, policyname text not null,
  permissive text, roles text[], cmd text, qual text, with_check text,
  primary key (run_tag, schemaname, tablename, policyname)
);
alter table private.w2_policy_snapshot add column if not exists existed boolean not null default true;
revoke all on private.w2_policy_snapshot from public, anon, authenticated;

do $$
begin
  if exists (select 1 from private.w2_policy_snapshot where run_tag = 'W2-09') then
    raise exception 'W2-09: اللقطة موجودة بالفعل — مش هكتب فوق الأساس';
  end if;
end $$;

insert into private.w2_policy_snapshot (run_tag, schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check)
select 'W2-09', p.schemaname, p.tablename, p.policyname, p.permissive, p.roles, p.cmd, p.qual, p.with_check
from pg_policies p
where p.schemaname='public' and p.tablename='user_roles' and p.policyname='user_roles_insert_admin_tenant';

insert into private.w2_policy_snapshot (run_tag, schemaname, tablename, policyname, existed)
select 'W2-09','public','user_roles','user_roles_insert_admin_tenant', false
where not exists (select 1 from pg_policies p where p.schemaname='public' and p.tablename='user_roles'
                   and p.policyname='user_roles_insert_admin_tenant');

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_policy_snapshot where run_tag='W2-09';
  if _n <> 1 then raise exception 'W2-09: سجل ناقص — % صف بدل ١', _n; end if;
end $$;

-- الشرط كقرار: غير رامٍ، وفشل مغلق في اتجاه المنع
create or replace function private.w2_is_admin_equivalent_role(_role_id uuid, _tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select case
    when _role_id is null then false
    when _tenant_id is null then true                       -- مش قادر أتحقق ⇒ منع
    when not exists (select 1 from public.custom_roles cr
                      where cr.id = _role_id and cr.tenant_id = _tenant_id) then true  -- دور شركة تانية ⇒ منع
    else exists (select 1 from public.role_section_permissions rsp
                   join public.custom_roles cr on cr.id = rsp.role_id
                  where rsp.role_id = _role_id and cr.tenant_id = _tenant_id
                    and rsp.can_delete = true
                    and rsp.section in ('users','roles','tenants','accounting','settings'))
  end;
$function$;
revoke all on function private.w2_is_admin_equivalent_role(uuid, uuid) from public, anon;
-- نفس السبب: الشرط بيتنفّذ جوّه سياسة بصلاحية المستدعي
grant execute on function private.w2_is_admin_equivalent_role(uuid, uuid) to authenticated;

drop policy if exists user_roles_insert_admin_tenant on public.user_roles;
create policy user_roles_insert_admin_tenant on public.user_roles
  for insert to authenticated
  with check (
    tenant_id = public.get_current_tenant()
    and public.has_role(auth.uid(), 'admin'::public.app_role)
    and public.is_tenant_member(user_id, tenant_id)
    and role <> 'admin'::public.app_role
    and not private.w2_is_admin_equivalent_role(custom_role_id, tenant_id)
    and not exists (
      select 1 from public.user_roles ur
      where ur.user_id = user_roles.user_id and ur.tenant_id = user_roles.tenant_id
    )
  );

-- بوابة: (١) الشرط مابيرميش على دور برّه الشركة (٢) بيرجّع منع (true) (٣) السياسة
-- مابقتش بتنادي الدالة الرامية
do $$
declare _v boolean; _st text; _msg text; _wc text;
begin
  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000ee',true);
    perform set_config('request.jwt.claim.role','authenticated',true);
    _v := private.w2_is_admin_equivalent_role(gen_random_uuid(), gen_random_uuid());
    reset role;
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      reset role;
      raise exception 'W2-09 فشل: الشرط لسه بيرمي (state=%, msg=%)', _st, _msg;
  end;
  if _v is not true then
    raise exception 'W2-09 فشل: دور برّه الشركة رجّع % بدل منع (true)', _v;
  end if;

  select with_check into _wc from pg_policies
   where schemaname='public' and tablename='user_roles' and policyname='user_roles_insert_admin_tenant';
  if _wc is null or _wc !~ 'w2_is_admin_equivalent_role' then
    raise exception 'W2-09 فشل: السياسة مش بتستخدم الشرط الصريح';
  end if;
  if _wc ~ 'is_admin_equivalent_custom_role' then
    raise exception 'W2-09 فشل: السياسة لسه بتنادي الدالة الرامية';
  end if;

  raise notice 'W2-09: نهاية السلسلة صريحة (قرار غير رامٍ، فشل مغلق)';
end $$;

commit;
