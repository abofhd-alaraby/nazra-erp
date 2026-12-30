-- rollback: 20261230101000_repo_missing_constraints_indexes
drop index if exists public.idx_invoices_warehouse;
alter table if exists public.chart_of_accounts drop constraint if exists chart_of_accounts_code_key;
