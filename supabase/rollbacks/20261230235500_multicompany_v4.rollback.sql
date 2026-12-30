-- =====================================================================
-- MULTICO v4 — تراجع الحزمة 20261230235500
-- ملفوف بـ run_package.sh أو psql -1 — الملف نفسه بلا begin/commit.
--
-- بيرجّع الكائنات الأربعة من النسخة الاحتياطية اللي الحزمة خدتها قبل أي تغيير:
--   private.provision_tenant_core · public.guard_user_tenants_single_company
--   public.switch_user_tenant · public.provision_tenant
-- ويرجّع قيد «مستخدم واحد = شركة واحدة».
--
-- ⚠ لو فيه مستخدم بأكتر من شركة، التراجع **بيوقف ويطبع العدد**: إعادة القيد
--    محتاجة قرار بشري (أنهي شركة تفضل لكل حساب).
-- ⚠ الشركات اللي اتولدت بالحزمة مش بتتمسح: دي بيانات.
-- =====================================================================
select set_config('request.jwt.claims', '{}', true);

do $chk$
declare
  _n int;
begin
  select count(*) into _n from (
    select ut.user_id from public.user_tenants ut group by ut.user_id having count(*) > 1
  ) x;
  if _n > 0 then
    raise exception 'MULTICO v4 ROLLBACK ABORTED: % مستخدم بأكتر من شركة. القرار لمين يفضل مع مين. مفيش تغيير اتعمل.', _n;
  end if;
end
$chk$;

-- ١) رجوع الكائنات الأربعة
do $restore$
declare
  _def text;
  _obj text;
begin
  for _obj in
    select distinct b.obj from private.provision_tenant_core_backup b
  loop
    select b.def into _def
      from private.provision_tenant_core_backup b
     where b.obj = _obj
     order by b.saved_at desc, b.id desc
     limit 1;
    execute _def;
    raise notice 'MULTICO v4 rollback: % رجع لنصه المحفوظ', _obj;
  end loop;
end
$restore$;

-- ٢) الحارس القديم كان بيشتغل على insert/update of user_id بس — رجّع التريجر
drop trigger if exists trg_user_tenants_single_company on public.user_tenants;
create trigger trg_user_tenants_single_company
  before insert or update of user_id on public.user_tenants
  for each row execute function public.guard_user_tenants_single_company();

-- ٣) رجوع قيد الشركة الواحدة
drop index if exists public.ux_user_tenants_one_default;
create unique index if not exists ux_user_tenants_one_per_user
  on public.user_tenants (user_id);

-- ٣-ب) شيل كائنات v4
drop function if exists public.set_writable_tenants(uuid[]);
drop function if exists private.request_header(text);
drop function if exists public.require_current_tenant(text);
drop function if exists public.current_tenant_writable(uuid);
drop function if exists private.role_can(uuid, uuid, text);
drop function if exists private.tenant_write_set(uuid);
drop function if exists private.tenant_write_order(uuid);
drop function if exists private.assert_tenant_posting_keys(uuid);
drop function if exists private.verify_tenant_posting_keys_state(uuid);
drop function if exists private.require_posting_chart_account(uuid, text, text);
drop table if exists public.user_writable_tenant;
drop table if exists private.tenant_write_freeze;
drop table if exists private.tenant_write_activity;
drop table if exists private.tenant_write_set_log;

-- ٤) شيل الواجهة والكائنات الجديدة (بعد ما رجّعنا اللي بيتكلم عليها)
drop function if exists public.create_company_for_user(text, text, text, int);
drop table if exists public.user_active_tenant;
drop table if exists private.tenant_switch_log;
drop function if exists private.verify_tenant_posting_keys(uuid);
drop function if exists private.canonical_posting_keys();
drop function if exists private.company_limit_for_user(uuid);
drop function if exists private.company_plan_code(uuid);

do $post$
declare
  _src text;
begin
  select p.prosrc into _src
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and p.proname = 'provision_tenant_core';
  if position('COMPANY_LIMIT_REACHED' in coalesce(_src,'')) > 0 then
    raise exception 'MULTICO v4 ROLLBACK FAILED: الدالة المركزية لسه معدّلة.';
  end if;
  if to_regclass('public.ux_user_tenants_one_per_user') is null then
    raise exception 'MULTICO v4 ROLLBACK FAILED: قيد الشركة الواحدة مش رجع.';
  end if;
  if to_regclass('public.ux_user_tenants_one_default') is not null then
    raise exception 'MULTICO v4 ROLLBACK FAILED: فهرس الافتراضية لسه موجود.';
  end if;
  if to_regprocedure('public.create_company_for_user(text,text,text,integer)') is not null then
    raise exception 'MULTICO v4 ROLLBACK FAILED: create_company_for_user لسه موجودة.';
  end if;
  if to_regclass('public.user_active_tenant') is not null then
    raise exception 'MULTICO v4 ROLLBACK FAILED: user_active_tenant لسه موجود.';
  end if;
  if to_regprocedure('public.require_current_tenant(text)') is not null then
    raise exception 'MULTICO v4 ROLLBACK FAILED: require_current_tenant لسه موجودة.';
  end if;
  if to_regclass('public.user_writable_tenant') is not null then
    raise exception 'MULTICO v4 ROLLBACK FAILED: user_writable_tenant لسه موجود.';
  end if;
  if to_regclass('private.tenant_write_freeze') is not null then
    raise exception 'MULTICO v4 ROLLBACK FAILED: tenant_write_freeze لسه موجود.';
  end if;
  raise notice 'MULTICO v4 rollback: الأربعة رجعوا، والقيد رجع، وكائنات v4 اتشالت.';
end
$post$;

-- ٥) شيل جداول الحزمة (بعد الفحص، لأن النسخة الاحتياطية جواه)
drop table if exists private.company_creation_log;
drop table if exists private.company_limit_override;
drop table if exists private.company_limit_by_plan;
drop table if exists private.provision_tenant_core_backup;
