-- تراجع عن 20261231123000_deployment_identity.sql.
-- بيرجّع ختم migration_log لشكله القديم (applied_by/applied_at بس) ويشيل عمودين
-- الوجهة. صف الهوية والجدول بيفضلوا: الجدول نفسه مضرّش، والصف هو اللي بيخلي
-- البوابة شغالة — تراجع بيمسح أثر الحزمة، مش بيرجع الباب الخلفي.
-- لو مطلوب رجوع كامل للباب القديم، ده قرار مكتوب في حزمة تانية.
-- لا begin ولا commit: الرانر بيملك المعاملة.

create or replace function public.migration_log_stamp()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  new.applied_by := session_user;
  new.applied_at := now();
  return new;
end;
$function$;

drop index if exists public.migration_log_attempt_id_key;
alter table public.migration_log drop column if exists attempt_id;
alter table public.migration_log drop column if exists target_ref;
alter table public.migration_log drop column if exists target_host;
