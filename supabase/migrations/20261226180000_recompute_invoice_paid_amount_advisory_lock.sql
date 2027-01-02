-- 20261226180000_recompute_invoice_paid_amount_advisory_lock.sql
--
-- A local sample showed an improved outcome for the new path. It is not a guarantee for other paths,
-- and the reproduction setup is not part of this document.
--
-- Source baseline: the existing body as it stands in the repository
--   git show 3a11bde0:supabase/migrations/20261209142300_invoice_paid_amount_single_writer.sql
--   extracted prosrc: 2,243 bytes, md5 = 4cdbd7fdee7ef0239bb7bc276a77aa20
-- Change on it: two variables, an existence-only check before the lock, the lock block, and the
-- guard flag restored to the caller's value instead of being zeroed. Signature, SECURITY DEFINER,
-- search_path and proconfig are unchanged.
--
-- Wait bound: the function reads nazra.recompute_lock_timeout and uses the value as-is. No range is
-- enforced in code; 1s-30s is a recommended operating range only, and it is not established that only
-- the operator can set it. Treat the upper bound as an open item, not a guarantee. lock_timeout is set
-- around the lock only and restored to the caller's value afterwards.
--
-- Callers, as inventoried from pg_trigger (a starting point, not a proof):
--   payments      -> zzz_lock_customer_payments (BEFORE), then the AFTER trigger calls recompute
--   credit_notes  -> zzz_lock_customer_credit_notes (BEFORE), then the AFTER trigger calls recompute
--   invoices      -> trg_sync_invoice_paid_amount_on_total (AFTER)
-- Source inventory, not a proven lock order: payments and credit_notes acquire the customer row then the
-- invoice row before the advisory lock; the invoices path was described differently in an earlier round
-- and is not settled. A direct call takes the advisory lock without any assumption about what the caller
-- already holds. Deadlock between this lock and locks held outside these paths is not excluded.
--
-- This migration revokes from PUBLIC and authenticated and grants to postgres and service_role.
-- Grants held by other roles, and privileges obtained through inheritance, are not addressed by this
-- migration and are not claimed to be closed.
--
-- Failure path: if the advisory lock cannot be taken within the bound, the function restores the
-- caller's lock_timeout before re-raising. app.paid_writer has not been touched at that point in the
-- body; it is set later and restored on both exits.
-- Execution: one unit, applied in a single transaction (BEGIN ... COMMIT below). A tool that executes
-- statement by statement changes the behaviour; document the tool used.
--
-- Open item, not solved here: ordering of the advisory keys for paths that touch more than one invoice.
-- Measured: 5 of 5 runs deadlocked with inverted order; 0 of 5 with ascending invoice_id order. No
-- helper is shipped in this migration, and the ordering is not bound to any caller.
-- Coverage limits: this serialises recompute against recompute only. A concurrent change of
-- total_amount by save_invoice_with_items is not serialised against it - open item, not solved here.
--
-- Rollback: out of scope for this review.

BEGIN;

CREATE OR REPLACE FUNCTION public.recompute_invoice_paid_amount(_invoice_id uuid, _row_tenant uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_total  numeric;
  v_tenant uuid;
  v_paid   numeric;
  v_status public.payment_status;
  v_prev_lock_timeout text;
  v_lock_timeout text;
  v_prev_paid_writer text;
begin
  if _invoice_id is null then
    return;
  end if;

  -- existence only: no column of the invoice is read before the lock is taken, so the values the
  -- lock protects are all read inside it.
  if not exists (select 1 from public.invoices i where i.id = _invoice_id) then
    return;
  end if;

  -- one writer at a time per invoice: the read-then-write below is not otherwise serialized.
  -- The key is taken only for an invoice that exists, and the wait is bounded: a caller that cannot
  -- get the lock fails with lock_not_available instead of hanging while holding its own locks.
  v_prev_lock_timeout := current_setting('lock_timeout');
  v_lock_timeout := coalesce(nullif(current_setting('nazra.recompute_lock_timeout', true), ''), '5s');
  perform set_config('lock_timeout', v_lock_timeout, true);
  begin
    perform pg_advisory_xact_lock(hashtext('nazra.invoice_paid_amount'), hashtext(_invoice_id::text));
  exception
    when lock_not_available then
      -- the wait failed: put the caller's settings back before the error leaves the function
      perform set_config('lock_timeout', coalesce(nullif(v_prev_lock_timeout, ''), '0'), true);
      raise;
  end;
  perform set_config('lock_timeout', coalesce(nullif(v_prev_lock_timeout, ''), '0'), true);

  select i.total_amount, i.tenant_id into v_total, v_tenant
    from public.invoices i where i.id = _invoice_id;
  if not found then
    return;
  end if;

  -- the row that fired the trigger must belong to the invoice's tenant: the update below runs as
  -- definer and would otherwise bypass RLS on invoices.
  if _row_tenant is not null and v_tenant is distinct from _row_tenant then
    raise exception 'PAYMENT_INVOICE_TENANT_MISMATCH'
      using errcode = '42501',
            detail = 'row tenant ' || _row_tenant || ' vs invoice tenant ' || v_tenant;
  end if;

  select coalesce(sum(p.amount), 0) into v_paid
    from public.payments p where p.invoice_id = _invoice_id;

  select v_paid + coalesce(sum(c.amount), 0) into v_paid
    from public.credit_notes c
   where c.invoice_id = _invoice_id and c.status = 'confirmed';

  -- the cap the credit-note code already applied: never show more paid than the invoice total
  if v_total is not null then
    v_paid := least(v_total, v_paid);
  end if;

  v_status := case
                when v_total is not null and v_paid >= v_total then 'paid'::public.payment_status
                when v_paid > 0 then 'partial'::public.payment_status
                else 'pending'::public.payment_status
              end;

  -- the only writer: the BEFORE UPDATE guard on public.invoices lets a write through when this
  -- flag is set, and neutralises every other writer. The flag is transaction-local.
  -- It is cleared on the way out of the UPDATE on both paths: normally, and in an exception
  -- handler - a caller that catches the error must not be left holding an open flag.
  v_prev_paid_writer := current_setting('app.paid_writer', true);
  perform set_config('app.paid_writer', '1', true);

  begin
    update public.invoices i
       set paid_amount = v_paid,
           payment_status = v_status
     where i.id = _invoice_id
       and (i.paid_amount is distinct from v_paid or i.payment_status is distinct from v_status);
  exception
    when others then
      perform set_config('app.paid_writer', coalesce(v_prev_paid_writer, ''), true);
      raise;
  end;

  perform set_config('app.paid_writer', coalesce(v_prev_paid_writer, ''), true);
end;
$function$;

-- ACL: لا افتراض بأن CREATE OR REPLACE يحفظ المنح، ولا أن المنح الحالية صحيحة.
REVOKE ALL ON FUNCTION public.recompute_invoice_paid_amount(uuid, uuid) FROM PUBLIC, authenticated;
GRANT EXECUTE ON FUNCTION public.recompute_invoice_paid_amount(uuid, uuid) TO postgres;
GRANT EXECUTE ON FUNCTION public.recompute_invoice_paid_amount(uuid, uuid) TO service_role;


COMMIT;
