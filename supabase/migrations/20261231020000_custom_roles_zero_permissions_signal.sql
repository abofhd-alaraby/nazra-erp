-- ============================================================================
-- W2-10 · إشارة الأدوار المخصصة اللي مالهاش أي صلاحيات أقسام
-- ----------------------------------------------------------------------------
-- العيب (اتكشف في مراجعة #93، ١ يناير ٢٠٢٧): `RolesPage` بتعمل الدور المخصص بـ
-- الاسم والوصف واللون بس (src/pages/admin/RolesPage.tsx:105)، والصلاحيات بتتحفظ
-- من شاشة تانية. فالدور بيوجد بنجاح وبلا صف `role_section_permissions` — ومفيش
-- إشارة. القياس: `effective_section_permission_full` بيرجّع خط أساس الدور الأساسي
-- لما مفيش صفوف، وRLS بيرجّع نفس النتيجة — يعني **الدور شغال بالافتراضي بصمت**،
-- مش معطّل. المشكلة إن الأدمن فاكر إنه عمل دورًا مخصصًا.
--
-- الإصلاح على مستوى القاعدة (بيمسك الأدوار القديمة كمان):
--   (١) `public.custom_roles_without_section_permissions()` — قارئ مقصور على
--       شركة الطلب وبوابة `admin` أو `permissions.view`.
--   (٢) تنبيه تشغيلي في `ops_check` — عشان الحالة ما تتكررش بعد ما حد ينساها.
-- تراجع: supabase/rollbacks/20261231020000_custom_roles_zero_permissions_signal_rollback.sql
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
  if exists (select 1 from private.w2_definition_snapshot where run_tag = 'W2-10') then
    raise exception 'W2-10: اللقطة موجودة بالفعل — مش هكتب فوق الأساس';
  end if;
end $$;

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-10', 'public.ops_check()', 'ops_check()', pg_get_functiondef(p.oid), true
from pg_proc p where p.oid = to_regprocedure('public.ops_check()');

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-10', 'custom_roles_without_section_permissions()', 'custom_roles_without_section_permissions()', null, false
where to_regprocedure('public.custom_roles_without_section_permissions()') is null;

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_definition_snapshot where run_tag = 'W2-10';
  if _n <> 2 then
    raise exception 'W2-10: سجل ناقص — % صف بدل ٢ (ops_check + الدالة الجديدة)', _n;
  end if;
end $$;

create or replace function public.custom_roles_without_section_permissions()
returns table (role_id uuid, role_name text, is_active boolean)
language sql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
  select cr.id, cr.name, cr.is_active
  from public.custom_roles cr
  where cr.tenant_id = public.get_current_tenant()
    and (   public.has_role(auth.uid(), 'admin'::public.app_role)
         or public.check_permission_item('permissions.view') )
    and not exists (select 1 from public.role_section_permissions rsp where rsp.role_id = cr.id)
  order by cr.created_at;
$function$;
revoke all on function public.custom_roles_without_section_permissions() from public, anon;
grant execute on function public.custom_roles_without_section_permissions() to authenticated, service_role;

CREATE OR REPLACE FUNCTION public.ops_check()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _neg int; _stale boolean; _pending int; _failed int; _failed_events bigint; _out jsonb;
  _roles_empty int;
begin
  -- (الموجة ٢، مراجعة #93) الحارس القديم كان بيقارن `current_user` بدور المستخدم، وجوّه
  -- دالة SECURITY DEFINER الـ`current_user` هو **مالك الدالة** مش المستدعي — فالمقارنة
  -- عمرها ما بتتحقق والحارس كان ميّت (اتقاس: سيلز وأدمن بيرجّعوا نفس الرد).
  -- الصح: الفحص على هوية المستدعي نفسه، والكرون بيدخل بـservice_role (auth.uid() فاضي).
  if auth.uid() is not null
     and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'ops_check: admin only' using errcode = '42501';
  end if;

  -- ١) مخزون سالب
  select count(*) into _neg from public.product_stock where quantity < 0;
  if _neg > 0 then
    perform public.ops_alert('stock_negative','critical','مخزون سالب',
      jsonb_build_object('rows', _neg));
  else
    perform public.ops_alert_clear('stock_negative');
  end if;

  -- ٢) نسخة احتياطية قديمة أو فاشلة (لو جدول السجل موجود)
  if to_regclass('public.backup_runs') is not null
     and to_regprocedure('public.backup_health()') is not null then
    select coalesce((public.backup_health())->>'alert','false')::boolean into _stale;
    if _stale then
      perform public.ops_alert('backup_stale','critical','النسخة الاحتياطية متأخرة أو فاشلة',
        public.backup_health());
    else
      perform public.ops_alert_clear('backup_stale');
    end if;
  else
    -- أخطر من النسخة المتأخرة: مفيش نظام نسخ احتياطي أصلًا
    perform public.ops_alert('backup_missing','critical','لا يوجد سجل نسخ احتياطي',
      '{}'::jsonb);
  end if;

  -- ٣) مستندات مرحلة بلا قيد (لو جدول سجل الترحيل موجود)
  if to_regclass('public.document_posting_log') is not null then
    select count(distinct l.document_id) into _pending
      from public.document_posting_log l
     where l.status is distinct from 'posted'
       and l.created_at < now() - interval '1 hour';
    if _pending > 0 then
      perform public.ops_alert('posting_pending','warning','مستندات بلا ترحيل أكثر من ساعة',
        jsonb_build_object('documents', _pending));
    else
      perform public.ops_alert_clear('posting_pending');
    end if;
  end if;

  -- ٤) فشل في الخلفية (حدث مستنزف)
  if to_regclass('public.event_dispatcher_backlog') is not null then
    select count(*), coalesce(sum(b.event_count),0) into _failed, _failed_events
      from public.event_dispatcher_backlog b
     where b.status = 'failed'
        or (b.status = 'pending' and b.oldest_event_at < now() - interval '1 hour');
    if _failed > 0 then
      perform public.ops_alert('background_failed','warning','أحداث فاشلة أو عالقة في الخلفية',
        jsonb_build_object('groups', _failed, 'events', _failed_events));
    else
      perform public.ops_alert_clear('background_failed');
    end if;
  end if;

  -- ٥) أدوار مخصصة بلا أي صلاحيات أقسام (١ يناير ٢٠٢٧): الدور بيتعمل بنجاح وبلا
  --    صلاحيات، ومستخدمينه بيلبسوا خط أساس الدور الأساسي من غير ما حد يقول.
  if to_regclass('public.custom_roles') is not null
     and to_regclass('public.role_section_permissions') is not null then
    select count(*) into _roles_empty
      from public.custom_roles cr
     where not exists (select 1 from public.role_section_permissions rsp where rsp.role_id = cr.id);
    if _roles_empty > 0 then
      perform public.ops_alert('custom_role_without_permissions','warning',
        'أدوار مخصصة بلا أي صلاحيات أقسام', jsonb_build_object('roles', _roles_empty));
    else
      perform public.ops_alert_clear('custom_role_without_permissions');
    end if;
  end if;

  select jsonb_build_object(
    'open_alerts', (select count(*) from public.ops_alerts where closed_at is null),
    'critical',    (select count(*) from public.ops_alerts where closed_at is null and severity='critical'),
    'checked_at',  now()
  ) into _out;
  return _out;
end;
$function$;

-- بوابة: (١) الدالة موجودة ومقفولة على العميل العام (٢) تنبيه ops_check بقى بيغطي الحالة
do $$
declare _d text; _rows int; _st text; _msg text;
begin
  if has_function_privilege('anon', 'public.custom_roles_without_section_permissions()', 'EXECUTE') then
    raise exception 'W2-10 فشل: الدالة متاحة لـanon';
  end if;

  select pg_get_functiondef('public.ops_check()'::regprocedure) into _d;
  if _d !~ 'custom_role_without_permissions' then
    raise exception 'W2-10 فشل: تنبيه الأدوار بلا صلاحيات مش موجود في ops_check';
  end if;

  -- نداء حقيقي بصلاحية المالك: بيرجّع صفوف بلا استثناء (العدد مش مشروط بوجود بيانات)
  _rows := (select count(*) from public.custom_roles_without_section_permissions());
  raise notice 'W2-10: الدالة شغالة (% صف على البناء الحالي) · تنبيه ops_check مثبّت', _rows;
end $$;

commit;
