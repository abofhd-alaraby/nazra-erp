-- rollback for 20261230090000_rls_and_truncate_guards.sql
--
-- بيرجّع الدلتا بالظبط: الستة تريجرات · الدوال السبع · صلاحياتها · RLS على
-- user_limit_overrides.
--
-- الدور nazra_retention مقصود ما بيتشالش: هو كائن على مستوى العنقود، مش على
-- مستوى قاعدة البيانات، وممكن يكون موجود قبل الحزمة ومستخدم من حاجة تانية.
-- بعد سقوط الدوال بيفضل دور بلا صلاحيات ولا وظيفة — مش خطر، ومش من حق
-- تراجع قاعدة بيانات يشيل كائن عنقودي. لو عايز تشيله، ده قرار منفصل بأمر صريح.
--
-- الترتيب: التريجرات الأول (وإلا drop function هيفشل)، بعدين الدوال، بعدين RLS.


drop trigger if exists audit_trail_no_update on public.audit_trail;
drop trigger if exists audit_trail_no_delete on public.audit_trail;
drop trigger if exists audit_trail_no_truncate on public.audit_trail;
drop trigger if exists activity_logs_no_update on public.activity_logs;
drop trigger if exists activity_logs_no_delete on public.activity_logs;
drop trigger if exists activity_logs_no_truncate on public.activity_logs;

drop function if exists public.audit_trail_append_only();
drop function if exists public.activity_logs_append_only();
drop function if exists public.activity_logs_retention_allowed();
drop function if exists public.purge_old_activity_logs(uuid, integer, integer);
drop function if exists public.purge_orphan_activity_logs(integer, integer);
drop function if exists public.run_activity_logs_retention(uuid, integer, integer);
drop function if exists public.purge_old_audit_records();

alter table if exists public.user_limit_overrides disable row level security;

