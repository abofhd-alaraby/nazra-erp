-- money_gate_baseline: a one-row guard table read by the money gate, not a client table.
--
-- Measured, 2027-01-02: on the published database the table has RLS on, one SELECT
-- policy and no write policy, so a write is refused by RLS even though authenticated
-- still holds arwd. On a build from main the table has RLS off and authenticated holds
-- arwd — so a deploy from main opens it. The cause is 20261230060000, which creates the
-- table with no `enable row level security`. This file closes the repository side, and
-- closes it twice: RLS on, and no client privilege at all.
alter table public.money_gate_baseline enable row level security;

drop policy if exists money_gate_baseline_read on public.money_gate_baseline;
create policy money_gate_baseline_read on public.money_gate_baseline
  for select to service_role using (true);

revoke all on table public.money_gate_baseline from anon, authenticated;
grant select, insert, update, delete on table public.money_gate_baseline to service_role;
