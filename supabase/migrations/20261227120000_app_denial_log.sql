-- Audit trail for refused writes.
--
-- The denial hook (src/integrations/supabase/denial-hook.ts and
-- supabase/functions/_shared/denialHook.ts) calls nz_app_record_denial after a
-- PostgREST call comes back refused. Until this migration exists, the hook calls a
-- function that is not there and every report fails silently — which is why the
-- hook is not shipped without this file.
--
-- The trail is append-only: no UPDATE grant, no DELETE grant, and no write grant on
-- the table itself. Writes go through the SECURITY DEFINER function only.
--
-- What this record is NOT: the hook reports without waiting for confirmation, so a
-- stored row is "recorded", not "confirmed recorded". Correlation is by
-- correlation_id when the caller has one (the edge functions echo x-correlation-id);
-- a report without it points at the page session, not at a specific operation.

create table if not exists public.app_denial_log (
  id uuid primary key default gen_random_uuid(),
  occurred_at timestamptz not null default now(),
  tenant_id uuid,
  actor uuid,
  sqlstate text not null,
  table_name text,
  operation text,
  message text,
  correlation_id text,
  -- true when the writer had no company to name. A silent NULL is not the same fact.
  tenant_unresolved boolean not null default false,
  constraint app_denial_log_sqlstate_len check (char_length(sqlstate) between 1 and 12),
  constraint app_denial_log_message_len check (message is null or char_length(message) <= 500),
  constraint app_denial_log_table_len check (table_name is null or char_length(table_name) <= 63),
  constraint app_denial_log_operation_len check (operation is null or char_length(operation) <= 16),
  constraint app_denial_log_correlation_len check (correlation_id is null or char_length(correlation_id) <= 128)
);

create index if not exists idx_app_denial_log_occurred_at
  on public.app_denial_log (occurred_at desc);
create index if not exists idx_app_denial_log_tenant
  on public.app_denial_log (tenant_id, occurred_at desc);
create index if not exists idx_app_denial_log_correlation
  on public.app_denial_log (correlation_id) where correlation_id is not null;

alter table public.app_denial_log enable row level security;

revoke all on public.app_denial_log from anon, authenticated;
grant select on public.app_denial_log to authenticated;

drop policy if exists app_denial_log_select_admin on public.app_denial_log;
create policy app_denial_log_select_admin on public.app_denial_log
  for select to authenticated
  using (
    tenant_id = public.get_current_tenant()
    and public.has_role(auth.uid(), 'admin'::public.app_role)
  );

create or replace function public.nz_app_record_denial(
  p_sqlstate text,
  p_table text default null,
  p_operation text default null,
  p_message text default null,
  p_actor uuid default null,
  p_correlation_id text default null,
  p_tenant_id uuid default null
) returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_id uuid;
  v_tenant uuid;
begin
  if p_sqlstate is null or char_length(p_sqlstate) = 0 then
    raise exception 'DENIAL_SQLSTATE_REQUIRED' using errcode = '22023';
  end if;

  -- The company the caller named explicitly (edge functions read it from the verified
  -- token), else the company of the session. When neither resolves, the row says so.
  v_tenant := coalesce(p_tenant_id, public.get_current_tenant());

  insert into public.app_denial_log (
    tenant_id, tenant_unresolved, actor, sqlstate, table_name, operation, message, correlation_id
  ) values (
    v_tenant,
    v_tenant is null,
    coalesce(auth.uid(), p_actor),
    left(p_sqlstate, 12),
    left(p_table, 63),
    left(p_operation, 16),
    left(p_message, 500),
    left(p_correlation_id, 128)
  ) returning id into v_id;

  return v_id;
end;
$function$;

revoke all on function public.nz_app_record_denial(text, text, text, text, uuid, text, uuid) from anon;
grant execute on function public.nz_app_record_denial(text, text, text, text, uuid, text, uuid)
  to authenticated, service_role;

comment on table public.app_denial_log is
  'Append-only record of refused writes, written only through nz_app_record_denial. '
  'No UPDATE/DELETE grants. Retention is indefinite until an explicit purge policy is agreed; '
  'readable only by the tenant admin. A row here means the hook sent the report, not that the '
  'sender saw it stored.';
