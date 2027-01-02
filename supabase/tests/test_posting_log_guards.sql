-- test_posting_log_guards.sql
-- سجل الترحيل المفروض للقراءة فقط. الاختبار بيفصل الصلاحيات عن الحارس: RLS مقفولة وممنوحة
-- الصلاحية، فاللي بيمنع هو التريجر مش الـRLS.
-- قبل الميجريشن: UPDATE وDELETE وTRUNCATE كلهم بينجحوا والسجل بيتفرّغ.
-- بعد الميجريشن: UPDATE/DELETE يرفضوا POSTING_LOG_ROW_WRITE_FORBIDDEN · TRUNCATE يرفض
-- TRUNCATE_FORBIDDEN · الصفوف بتفضل · service_role لسه بيمسح عادي.
-- التشغيل: psql -d <db> -f supabase/tests/test_posting_log_guards.sql
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"role":"authenticated"}',true);
do $$
declare t uuid := 'a0000000-0000-0000-0000-000000000001'; n int; r text; v text;
begin
  insert into public.document_posting_log(tenant_id, document_type, document_id, document_number, status)
    values (t,'invoice','00000000-0000-0000-0000-0000000000aa','DPL-T1','posted'),
           (t,'invoice','00000000-0000-0000-0000-0000000000ab','DPL-T2','posted');
  raise notice 'صفوف قبل: %', (select count(*) from public.document_posting_log where tenant_id=t);
  -- بنفصل الصلاحيات عن الحارس: RLS مقفولة ومنحنا الصلاحية، فاللي بيمنع هو التريجر نفسه مش RLS
  alter table public.document_posting_log disable row level security;
  grant update, delete, truncate on public.document_posting_log to authenticated;
  set local role authenticated;
  r := 'اتعدّل';
  begin
    update public.document_posting_log set reason='تعديل' where tenant_id=t;
    get diagnostics n = row_count;
    r := 'اتعدّل '||n||' صف';
  exception when others then r := 'مرفوض: '||SQLERRM;
  end;
  raise notice 'UPDATE: %', r;
  r := 'اتمسح';
  begin
    delete from public.document_posting_log where tenant_id=t;
    get diagnostics n = row_count;
    r := 'اتمسح '||n||' صف';
  exception when others then r := 'مرفوض: '||SQLERRM;
  end;
  raise notice 'DELETE: %', r;
  r := 'اتفرّغ';
  begin
    truncate public.document_posting_log;
    r := 'اتفرّغ';
  exception when others then r := 'مرفوض: '||SQLERRM;
  end;
  raise notice 'TRUNCATE: %', r;
  reset role;
  raise notice 'صفوف بعد: %', (select count(*) from public.document_posting_log where tenant_id=t);
  set local role service_role;
  delete from public.document_posting_log where tenant_id=t and document_number='DPL-T1';
  get diagnostics n = row_count;
  raise notice 'service_role مسح % صف (المفروض 1)', n;
  reset role;
end $$;
rollback;
