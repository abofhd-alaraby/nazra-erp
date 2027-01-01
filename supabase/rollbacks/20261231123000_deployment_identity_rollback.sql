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

-- التراجع مايحذفش بيانات الوجهة: الأعمدة بتتنقل باسم قديم بدل ما تتشال، فالسجل
-- بيفضل يقول الوجهة اللي كل صف اتكتب عليها. الحذف النهائي حزمة تانية صريحة
-- (متدمّرة للبيانات) وقرار مكتوب.
alter table public.migration_log rename column target_ref  to legacy_target_ref;
alter table public.migration_log rename column target_host to legacy_target_host;
alter table public.migration_log rename column attempt_id  to legacy_attempt_id;
drop index if exists public.migration_log_attempt_id_key;
-- ملاحظة توافق: الرانر في نفس الشجرة بيكتب ويقرا target_ref/target_host/attempt_id.
-- بعد التراجع ده الرانر مش هيشتغل على القاعدة دي — وده مقصود: تراجع عن الحاجز مش
-- تشغيل بالحاجز نصّ. لو المطلوب رجوع كامل، ده قرار مكتوب في حزمة تانية.
