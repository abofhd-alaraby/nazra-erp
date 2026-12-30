-- 20261229145000_document_posting_log_event_key.sql
-- ============================================================================
-- سبب الملف: `document_posting_log` على المنشورة فيه `event_key` و`posting_snapshot`
-- وفهرس فريد جزئي `uq_dpl_failed_event` بيستخدم `event_key`، والريبو مالوش أي
-- واحد منهم. أي كود بيكتب أو بيقرا الـevent_key بيرمي 42703 على بناء نضيف.
--
-- التعريفات مسحوبة من الكتالوج الحيّ بالحرف (2026-12-29):
--   event_key        text   nullable
--   posting_snapshot jsonb  nullable
--   unique index uq_dpl_failed_event (tenant_id, document_type, document_id, event_key)
--     where event_key is not null and status in ('failed','unknown','saved_not_posted')
--
-- ملاحظة مقاسة على الحيّ ومش بتتصلح هنا: عمود status على المنشورة default = 'success'
-- وقيد dpl_status_allowed هناك بيسمح ('posted','failed','unknown','saved_not_posted',
-- 'corrected','skipped') — يعني 'success' مش في القايمة. تعارض على الحيّ نفسه،
-- مسجّل في التقرير، ومش من شغل التثبيت ده.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

alter table public.document_posting_log add column if not exists event_key        text;
alter table public.document_posting_log add column if not exists posting_snapshot jsonb;

create unique index if not exists uq_dpl_failed_event
  on public.document_posting_log (tenant_id, document_type, document_id, event_key)
  where event_key is not null
    and status in ('failed','unknown','saved_not_posted');

comment on column public.document_posting_log.event_key is
  'مفتاح الحدث للترحيلات غير الناجحة — بيمنع تكرار نفس المحاولة. مسحوب من المنشورة 2026-12-29.';
comment on column public.document_posting_log.posting_snapshot is
  'لقطة المدخلات وقت الترحيل الفاشل، عشان إعادة المحاولة تبقى بنفس البيانات. مسحوب من المنشورة 2026-12-29.';

do $probe$
begin
  begin
    perform 1 from public.document_posting_log where event_key = 'x' limit 0;
    perform 1 from public.document_posting_log where posting_snapshot is not null limit 0;
  exception when undefined_column then
    raise exception 'DPL_EVENT_KEY_PROBE: عمود ناقص بعد الإضافة';
  end;

  if not exists (select 1 from pg_indexes where schemaname='public' and indexname='uq_dpl_failed_event') then
    raise exception 'DPL_EVENT_KEY_PROBE: uq_dpl_failed_event مش موجود';
  end if;
  raise notice 'document_posting_log: event_key + posting_snapshot + uq_dpl_failed_event';
end $probe$;
