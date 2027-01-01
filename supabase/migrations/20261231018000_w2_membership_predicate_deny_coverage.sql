-- ============================================================================
-- W2-08 · شرط العضوية: قرار غير رامٍ + تغطية رفض صريحة في السياسات
-- ----------------------------------------------------------------------------
-- مراجعة #93، الاعتراض الحاجز ١: `public.has_role(uuid, app_role)` بترمي
-- `PERMISSION_SCOPE_DENIED` جوّه شرط سياسة على `public.user_roles`
-- (20260426090048:15 و:20 و:34). أي استثناء جوّه شرط سياسة بيوقف الجملة كلها،
-- فـ«صفر صفوف» بتتحوّل لخطأ، وعمليات مشروعة لأدمن شرعي بتتعامل كأنها خارج النطاق.
--
-- الإصلاح من ناحيتين، والاتنين مطلوبين مع بعض:
--   (أ) الشرط بقى قرار: `has_role` بترجّع false بدل ما ترمي (20261231011000).
--   (ب) **تغطية رفض صريحة**: مع قرار بدل استثناء، `NOT has_role(صف)` بقى ممكن
--       يقلب السماح. فالسياستان مابقتاش تعتمد على نفي دالة، بقى فيهما شرط
--       إيجابي `private.w2_role_row_writable(user_id, tenant_id)` بيرجّع true
--       بس لما يكون الهدف عضوًا معروفًا في **نفس** شركة الصف ومش أدمن فيها.
--       أي حالة مش متحققة (عضوية مجهولة، شركة مختلفة، هدف أدمن) ⇒ false = رفض.
-- حالة الخروج: نفس معاملة الملف. تراجع: supabase/rollbacks/..._rollback.sql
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
  if exists (select 1 from private.w2_policy_snapshot where run_tag = 'W2-08') then
    raise exception 'W2-08: اللقطة موجودة بالفعل — مش هكتب فوق الأساس';
  end if;
end $$;

insert into private.w2_policy_snapshot (run_tag, schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check)
select 'W2-08', p.schemaname, p.tablename, p.policyname, p.permissive, p.roles, p.cmd, p.qual, p.with_check
from pg_policies p
where p.schemaname = 'public' and p.tablename = 'user_roles'
  and p.policyname in ('user_roles_update_admin_tenant','user_roles_delete_admin_tenant');

insert into private.w2_policy_snapshot (run_tag, schemaname, tablename, policyname, existed)
select 'W2-08', 'public', 'user_roles', v.pn, false
from (values ('user_roles_update_admin_tenant'),('user_roles_delete_admin_tenant')) v(pn)
where not exists (select 1 from pg_policies p
                   where p.schemaname='public' and p.tablename='user_roles' and p.policyname = v.pn);

-- (ب) الشرط الإيجابي: fail-closed
create or replace function private.w2_role_row_writable(_target uuid, _tenant uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select _tenant is not null
     and _target is not null
     and _tenant = public.get_current_tenant()
     and exists (select 1 from public.user_roles m
                  where m.user_id = _target and m.tenant_id = _tenant)
     and not exists (select 1 from public.user_roles m
                      where m.user_id = _target and m.tenant_id = _tenant
                        and m.role = 'admin'::public.app_role);
$function$;
revoke all on function private.w2_role_row_writable(uuid, uuid) from public, anon;
-- (مراجعة #93) الشرط بيتنفّذ بصلاحية المستدعي جوّه السياسة، فلازم يكون قابل للتنفيذ
-- لـauthenticated. الدالة definer وغير رامية وفشل-مغلقة، فمنحها ما بيوسّعش وصول.
grant execute on function private.w2_role_row_writable(uuid, uuid) to authenticated;

drop policy if exists user_roles_update_admin_tenant on public.user_roles;
create policy user_roles_update_admin_tenant
on public.user_roles
for update
to authenticated
using (
  tenant_id = public.get_current_tenant()
  and public.has_role(auth.uid(), 'admin'::public.app_role)
  and private.w2_role_row_writable(user_id, tenant_id)
)
with check (
  tenant_id = public.get_current_tenant()
  and role <> 'admin'::public.app_role
  and private.w2_role_row_writable(user_id, tenant_id)
);

drop policy if exists user_roles_delete_admin_tenant on public.user_roles;
create policy user_roles_delete_admin_tenant
on public.user_roles
for delete
to authenticated
using (
  tenant_id = public.get_current_tenant()
  and public.has_role(auth.uid(), 'admin'::public.app_role)
  and private.w2_role_row_writable(user_id, tenant_id)
);

-- بوابة: (١) الشرط مابيرميش على هدف برّه النطاق — نداء حقيقي بهوية مستخدم
--       (٢) السياسات مابقتش تعتمد على نفي دالة، وفيها الشرط الإيجابي
do $$
declare _v boolean; _st text; _msg text; _qual text;
begin
  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000ee', true);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    _v := public.has_role('00000000-0000-0000-0000-0000000000dd'::uuid, 'admin'::public.app_role);
    reset role;
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      reset role;
      raise exception 'W2-08 فشل: has_role لسه بترمي على هدف برّه النطاق (state=%, msg=%)', _st, _msg;
  end;
  if _v is distinct from false then
    raise exception 'W2-08 فشل: has_role رجّعت % لهدف برّه النطاق بدل false', _v;
  end if;

  if private.w2_role_row_writable('00000000-0000-0000-0000-0000000000dd'::uuid, null) then
    raise exception 'W2-08 فشل: شرط الكتابة سمح بشركة null (لازم فشل مغلق)';
  end if;

  select qual into _qual from pg_policies
   where schemaname='public' and tablename='user_roles' and policyname='user_roles_update_admin_tenant';
  if _qual is null or _qual !~ 'w2_role_row_writable' then
    raise exception 'W2-08 فشل: سياسة التحديث بلا شرط رفض إيجابي';
  end if;
  if _qual ~ 'NOT public\.has_role\(user_id' then
    raise exception 'W2-08 فشل: السياسة لسه بتعتمد على نفي has_role (قلب السماح)';
  end if;

  raise notice 'W2-08: has_role قرار غير رامٍ · السياستان بتغطية رفض صريحة';
end $$;

commit;
