-- 20270102130000_posting_log_guards.sql
-- تريجرين موجودين على القاعدة المنشورة وغايبين عن المستودع، على public.document_posting_log:
--   dpl_guard_row     BEFORE UPDATE OR DELETE  → nz_dpl_guard_row
--   dpl_no_truncate   BEFORE TRUNCATE          → nz_dpl_no_truncate
-- سجل الترحيل المفروض للقراءة فقط: من غيرهم أي حد عنده صلاحية على الجدول يقدر يعدّل أو يمسح
-- أو يفرّغ السجل، والبناء كله يفضل شكله سليم.
-- النصان منسوخان من pg_get_functiondef على المنشورة كما هما.

CREATE OR REPLACE FUNCTION public.nz_dpl_guard_row()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if current_user in ('postgres', 'service_role') then
    return coalesce(new, old);
  end if;
  raise exception 'POSTING_LOG_ROW_WRITE_FORBIDDEN' using errcode = '42501',
    hint = 'سجل الترحيل للقراءة فقط.';
end
$function$

;
CREATE OR REPLACE FUNCTION public.nz_dpl_no_truncate()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if current_user in ('postgres', 'service_role') then
    return null;
  end if;
  raise exception 'TRUNCATE_FORBIDDEN' using errcode = '42501',
    hint = 'المسح الكامل ممنوع على هذا الجدول.';
end
$function$

;
revoke all on function public.nz_dpl_guard_row() from public;
revoke all on function public.nz_dpl_guard_row() from anon, authenticated;
revoke all on function public.nz_dpl_no_truncate() from public;
revoke all on function public.nz_dpl_no_truncate() from anon, authenticated;

drop trigger if exists dpl_guard_row on public.document_posting_log;
create trigger dpl_guard_row
  before delete or update on public.document_posting_log
  for each row execute function public.nz_dpl_guard_row();

drop trigger if exists dpl_no_truncate on public.document_posting_log;
create trigger dpl_no_truncate
  before truncate on public.document_posting_log
  for each statement execute function public.nz_dpl_no_truncate();
