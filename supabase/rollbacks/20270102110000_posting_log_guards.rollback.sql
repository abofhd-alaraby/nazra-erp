-- rollback: 20270102110000_posting_log_guards
drop trigger if exists dpl_no_truncate on public.document_posting_log;
drop trigger if exists dpl_guard_row on public.document_posting_log;
drop function if exists public.nz_dpl_no_truncate();
drop function if exists public.nz_dpl_guard_row();
