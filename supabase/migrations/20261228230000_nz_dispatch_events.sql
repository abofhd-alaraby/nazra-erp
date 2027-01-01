-- DISPATCH-v1: move the event processor into the database, scheduled by pg_cron.
-- WHY: supabase/functions/event-dispatcher does the work but nothing calls it, and it needs a secret
-- this environment does not hold. 380 financial events sat unprocessed from 2026-12-26 with 0 attempts.
-- Running it in SQL removes the public endpoint and the secret entirely.
--
-- The journal functions all return {"skipped": true, "reason": "journal_exists"} when the entry is
-- already there, so replaying old events cannot double-post. Notifications are the only effect that
-- is NOT idempotent, so notification inserts happen only for events processed from now on; the
-- pre-existing backlog is marked processed without notifications (decision 2026-12-28 14:47).
create or replace function public.nz_dispatch_events(_batch int default 50)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _ev record;
  _ok int := 0;
  _fail int := 0;
  _res jsonb;
  _admin record;
begin
  for _ev in select * from public.claim_pending_events(_batch) loop
    begin
      if _ev.event_type = 'invoice.approved' then
        _res := public.create_journal_for_invoice(_ev.aggregate_id);
        -- notify only when this event actually posted something: a replayed backlog event returns
        -- skipped/journal_exists, and a two-day-old "invoice approved" notification is noise.
        if coalesce((_res->>'skipped')::boolean, false) = false then
          insert into public.notifications (tenant_id, user_id, title, message, type, link)
          select _ev.tenant_id, (_ev.payload->>'created_by')::uuid, 'فاتورة معتمدة',
                 'الفاتورة ' || coalesce(_ev.payload->>'invoice_number','') || ' اعتُمدت',
                 'success', '/invoices/' || _ev.aggregate_id::text
           where (_ev.payload->>'created_by') is not null;
        end if;

      elsif _ev.event_type = 'payment.received' then
        _res := public.create_journal_for_payment(_ev.aggregate_id);

      elsif _ev.event_type = 'expense.approved' then
        _res := public.create_journal_for_expense(_ev.aggregate_id);
        if coalesce((_res->>'skipped')::boolean, false) = false then
          insert into public.notifications (tenant_id, user_id, title, message, type)
          select _ev.tenant_id, (_ev.payload->>'created_by')::uuid, 'مصروف معتمد',
                 'المصروف ' || coalesce(_ev.payload->>'expense_number','') || ' اعتُمد',
                 'info'
           where (_ev.payload->>'created_by') is not null;
        end if;

      elsif _ev.event_type = 'customer.credit_exceeded' then
        for _admin in
          select ur.user_id from public.user_roles ur
           where ur.role = 'admin' and ur.tenant_id = _ev.tenant_id
        loop
          insert into public.notifications (tenant_id, user_id, title, message, type, link)
          values (_ev.tenant_id, _admin.user_id, 'تجاوز حد الائتمان',
                  'العميل تجاوز حد الائتمان المسموح', 'warning', '/customers');
        end loop;
        _res := jsonb_build_object('success', true);

      elsif _ev.event_type = 'stock.depleted' then
        for _admin in
          select ur.user_id from public.user_roles ur
           where ur.role = 'admin' and ur.tenant_id = _ev.tenant_id
        loop
          insert into public.notifications (tenant_id, user_id, title, message, type, link)
          values (_ev.tenant_id, _admin.user_id, 'نفاد مخزون',
                  'صنف وصل للحد الأدنى', 'warning', '/products');
        end loop;
        _res := jsonb_build_object('success', true);

      else
        _res := jsonb_build_object('success', true, 'skipped', true, 'reason', 'unknown_type');
      end if;

      if _res is not null and (_res->>'success') = 'false' then
        perform public.mark_event_processed(_ev.id, 'failed', coalesce(_res->>'error','unknown'));
        _fail := _fail + 1;
      else
        perform public.mark_event_processed(_ev.id, 'processed');
        _ok := _ok + 1;
      end if;

    exception when others then
      -- one bad event must not kill the batch
      perform public.mark_event_processed(_ev.id, 'failed', sqlerrm);
      _fail := _fail + 1;
    end;
  end loop;

  return jsonb_build_object('processed', _ok, 'failed', _fail, 'at', now());
end;
$fn$;

revoke all on function public.nz_dispatch_events(int) from public, anon, authenticated;
