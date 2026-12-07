-- ============================================================================
-- FILE TYPE : reference only - a prior definition kept verbatim so the rollback can be read.
-- FILE      : supabase/reference/20261206104000_invoice_approved_definition.reference.sql
-- NOT       : a migration in this package's apply order. Never apply this file.
-- NOTE      : the text below is a migration file verbatim, kept so the rollback can be read. It is
--             reference material only and is not part of what this package applies.
--             The Rollback line inside the text below names a path that is not in this archive. That
--             path is in the repository; this archive carries the rollback for 20261206162000 only.
-- ============================================================================
-- Decision د-6, safe half (approved 2026-12-06): one definition of "approved invoice" plus a status sync.
-- This migration does NOT touch any report function. The reports are patched separately, after the
-- create-path decision (what a new invoice's approval_status should be).
-- Rollback: supabase/rollbacks/20261206104000_invoice_approved_definition.rollback.sql

create or replace function public.is_approved_invoice(_status public.document_status, _approval text)
returns boolean
language sql
immutable
set search_path to 'public'
as $f$
  select coalesce(_approval, '') = 'approved';
$f$;

comment on function public.is_approved_invoice(public.document_status, text) is
  'Single definition of an approved invoice (decision د-6): approval_status = approved. The status column is kept in sync by trg_sync_invoice_status.';

create or replace function public.sync_invoice_status()
returns trigger
language plpgsql
set search_path to 'public'
as $f$
begin
  if new.approval_status is not distinct from old.approval_status then
    return new;
  end if;
  -- never overwrite a document that is already closed
  if new.status in ('cancelled'::public.document_status, 'completed'::public.document_status) then
    return new;
  end if;
  if new.approval_status = 'approved' then
    new.status := 'approved'::public.document_status;
  elsif old.approval_status = 'approved' then
    new.status := 'pending'::public.document_status;
  end if;
  return new;
end;
$f$;

drop trigger if exists trg_sync_invoice_status on public.invoices;
create trigger trg_sync_invoice_status
  before update of approval_status on public.invoices
  for each row execute function public.sync_invoice_status();
