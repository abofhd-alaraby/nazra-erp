-- The three system-written audit tables get the shape every other tenant-scoped table
-- has: a foreign key to the company, an index on tenant_id, and a NOT NULL boolean that
-- says when the company could not be resolved. They keep no client write path.
--
-- app_denial_log already carries tenant_unresolved (a written column, 20261227120000);
-- the other two get it generated, so it cannot drift from tenant_id.
do $fk$
begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.app_denial_log'::regclass
                    and conname = 'app_denial_log_tenant_fk') then
    alter table public.app_denial_log add constraint app_denial_log_tenant_fk
      foreign key (tenant_id) references public.tenants(id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.invite_redemption_attempts'::regclass
                    and conname = 'invite_redemption_attempts_tenant_fk') then
    alter table public.invite_redemption_attempts add constraint invite_redemption_attempts_tenant_fk
      foreign key (tenant_id) references public.tenants(id) on delete restrict;
  end if;
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.repair_metrics_snapshot'::regclass
                    and conname = 'repair_metrics_snapshot_tenant_fk') then
    alter table public.repair_metrics_snapshot add constraint repair_metrics_snapshot_tenant_fk
      foreign key (tenant_id) references public.tenants(id) on delete restrict;
  end if;
end
$fk$;

-- ON DELETE RESTRICT, deliberately: an audit row outlives the company it names.
-- Deleting a company that has audit rows fails, and that is the intended behaviour:
-- it takes a written migration, not a cascade inside another operation.
alter table public.invite_redemption_attempts
  add column if not exists tenant_unresolved boolean not null
  generated always as (tenant_id is null) stored;
alter table public.repair_metrics_snapshot
  add column if not exists tenant_unresolved boolean not null
  generated always as (tenant_id is null) stored;

create index if not exists ix_invite_attempts_tenant
  on public.invite_redemption_attempts (tenant_id);
