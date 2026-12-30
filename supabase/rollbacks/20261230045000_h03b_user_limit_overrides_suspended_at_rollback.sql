-- =====================================================================
-- H03b rollback — إسقاط suspended_at وcleared_at من user_limit_overrides
--
-- حراسة: العمودين بيقراهم check_financial_limit (النسخة اللي في الريبو
-- وفي H03). إسقاطهم والدالة لسه بتقراهم = كل نداء بيرمي. فالسكربت بيرفض
-- التنفيذ إلا لو مفيش دالة بتقرا العمود.
-- =====================================================================
begin;

do $guard$
declare _f text;
begin
  select string_agg(p.proname, ', ') into _f
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.prosrc ilike '%suspended_at%';
  if _f is not null then
    raise exception 'ROLLBACK_BLOCKED: الدوال دي لسه بتقرا suspended_at: %. رجّعها الأول أو اتصرف.', _f;
  end if;
end $guard$;

drop index if exists public.idx_user_limit_overrides_suspended;
alter table public.user_limit_overrides drop column if exists suspended_at;
alter table public.user_limit_overrides drop column if exists cleared_at;

commit;
