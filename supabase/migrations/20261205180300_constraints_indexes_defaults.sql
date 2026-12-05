-- 20261205180300_constraints_indexes_defaults
-- Constraints, indexes and one default that exist on the live database but in no migration
-- (most came from hand-applied scripts under supabase/repairs). Definitions read from the live catalog.
-- Idempotent: on the live database every statement is a no-op.
-- Dated after the migrations that create these tables and columns.

-- document numbers are unique per company, not globally
alter table public.sales_orders drop constraint if exists sales_orders_order_number_key;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'sales_orders_tenant_id_order_number_key'
                  and conrelid = 'public.sales_orders'::regclass) then
    alter table public.sales_orders add constraint sales_orders_tenant_id_order_number_key unique (tenant_id, order_number);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'credit_notes_tenant_id_credit_note_number_key'
                  and conrelid = 'public.credit_notes'::regclass) then
    alter table public.credit_notes add constraint credit_notes_tenant_id_credit_note_number_key unique (tenant_id, credit_note_number);
  end if;
end $$;

create unique index if not exists company_settings_one_per_tenant on public.company_settings using btree (tenant_id);
create unique index if not exists user_tenants_one_default_per_user on public.user_tenants using btree (user_id) where is_default;

alter table public.supplier_payments alter column payment_number
  set default ('PAY-' || to_char(now(), 'YYYYMMDD') || '-' || lpad(nextval('payment_seq'::regclass)::text, 4, '0'));
