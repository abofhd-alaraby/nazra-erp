-- rollback of 20270102190000: back to the shape main created — RLS off, no policy.
-- The grants to service_role stay: they are additive and revoking them would take the
-- table away from the only role that reads it.
alter table public.money_gate_baseline disable row level security;
drop policy if exists money_gate_baseline_read on public.money_gate_baseline;
