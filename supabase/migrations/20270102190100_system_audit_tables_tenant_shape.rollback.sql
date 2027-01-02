-- rollback of 20270102190100: the columns, the index and the three keys, in reverse.
drop index if exists public.ix_invite_attempts_tenant;
alter table public.repair_metrics_snapshot drop column if exists tenant_unresolved;
alter table public.invite_redemption_attempts drop column if exists tenant_unresolved;
alter table public.repair_metrics_snapshot drop constraint if exists repair_metrics_snapshot_tenant_fk;
alter table public.invite_redemption_attempts drop constraint if exists invite_redemption_attempts_tenant_fk;
alter table public.app_denial_log drop constraint if exists app_denial_log_tenant_fk;
