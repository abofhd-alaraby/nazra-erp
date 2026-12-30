-- rollback لـ 20261230073000: يشيل الكائنات والأعمدة اللي الحزمة ضافتها.
-- بيرجّع الشكل القديم بالظبط: الأربعة كائنات تتشال، والثمانية أعمدة تتشال.
drop view  if exists public.v_invoice_totals_exceptions;
drop view  if exists public.money_gate_unguarded;
drop table if exists public.money_gate_baseline;
drop table if exists private.migration_log;

alter table public.payments             drop column if exists status;
alter table public.payments             drop column if exists cancelled_at;
alter table public.payments             drop column if exists cancelled_by;
alter table public.payments             drop column if exists cancellation_reason;
alter table public.document_posting_log drop column if exists event_key;
alter table public.document_posting_log drop column if exists posting_snapshot;
alter table public.user_limit_overrides drop column if exists suspended_at;
alter table public.user_limit_overrides drop column if exists cleared_at;
