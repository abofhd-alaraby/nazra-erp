-- ROLLBACK for the permissions gate package (143000..151000), applied unintentionally at 14:5x.
-- This file has NOT been executed. Read it before running it.
--
-- WHAT IT UNDOES, IN ORDER
--   1. drops the eight public gate wrappers and renames the originals back from _money_impl_*
--   2. drops the seeding trigger + function
--   3. drops the 3-argument writer and restores nothing (no previous 3-arg version existed)
--   4. drops private.can_view_money, private.money_field_real, private.money_field_legacy,
--      private.nazra_money_gate_assert, private.public_has_execute
--   5. deletes the 52 rows this package inserted (reason is not null), keeping the 10 original rows
--   6. drops the reason column and field_permission_reasons
--   7. drops field_catalog
--
-- WHAT IT CANNOT RESTORE: nothing was overwritten in the original 10 rows (they were never updated),
-- so no data is lost by this rollback.
--
-- ORDER MATTERS: the wrappers must go before the impl functions are renamed back, and the rows must
-- go before the reason column is dropped.
\set ON_ERROR_STOP on
begin;

-- 1. wrappers out, originals back
do $$
declare r record;
begin
  for r in select unnest(array[
      'get_customer_aging(uuid)','get_customer_chart_data(uuid)',
      'get_customer_financial_summary(uuid)','get_customer_health_score(uuid)',
      'get_customer_statement(uuid,date,date)','get_dashboard_overview()',
      'get_monthly_sales_decline()','get_unpaid_invoices_summary()']) as sig
  loop
    execute format('drop function if exists public.%s', r.sig);
  end loop;
  for r in select p.oid::regprocedure as sig, p.proname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like '\_money\_impl\_%'
  loop
    execute format('alter function %s rename to %I', r.sig,
                   regexp_replace(r.proname, '^_money_impl_', ''));
  end loop;
end $$;

-- 2. seeding trigger + function
drop trigger if exists trg_seed_role_field_permissions on public.custom_roles;
drop function if exists public.seed_role_field_permissions(uuid);

-- 3. writer
drop function if exists public.save_role_field_permissions(uuid, jsonb, text);

-- 4. private helpers
drop function if exists private.can_view_money(text);
drop function if exists private.money_field_real(text);
drop function if exists private.money_field_legacy(text);
drop function if exists private.nazra_money_gate_assert();
drop function if exists private.public_has_execute(regprocedure);

-- 5. the rows this package added (the 10 originals have reason IS NULL)
delete from public.role_field_permissions where reason is not null;

-- 6. reason column + reasons table
alter table public.role_field_permissions drop constraint if exists role_field_permissions_reason_required;
alter table public.role_field_permissions drop constraint if exists role_field_permissions_reason_fk;
alter table public.role_field_permissions drop column if exists reason;
drop table if exists public.field_permission_reasons;

-- 7. catalogue
drop table if exists public.field_catalog;

-- verification
do $$
declare v_rfp int; v_cat int; v_fn int;
begin
  select count(*) into v_rfp from public.role_field_permissions;
  select count(*) into v_cat from pg_class where relname = 'field_catalog' and relnamespace = 'public'::regnamespace;
  select count(*) into v_fn from pg_proc where proname like '\_money\_impl\_%';
  raise notice 'ROLLBACK CHECK: role_field_permissions=% (expect 10) · field_catalog=% (expect 0) · leftover _money_impl_=% (expect 0)', v_rfp, v_cat, v_fn;
  if v_rfp <> 10 or v_cat <> 0 or v_fn <> 0 then
    raise exception 'ROLLBACK INCOMPLETE — rolling back the rollback';
  end if;
end $$;

commit;
