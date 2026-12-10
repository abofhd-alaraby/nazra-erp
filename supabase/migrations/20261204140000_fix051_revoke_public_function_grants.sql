-- FIX-051 (prepared, NOT applied yet): no function in public should be callable without a login.
--
-- Measured on the test database:
--   20 functions still carried EXECUTE for PUBLIC, which PostgREST exposes to the anon key:
--   19 trigger helpers plus guard_profile_activation (SECURITY DEFINER) and
--   storage_tenant_from_path. has_function_privilege('anon', ...) returned true for all 20.
--   The functions named in the audit (user_permission_matrix, check_permission_item,
--   effective_permission_item, effective_section_permission_full, enforce_invoice_permissions,
--   enforce_invoice_item_permissions, explicit_section_deny) already have an explicit ACL of
--   postgres + authenticated only, so anon cannot execute them here. That part of the audit
--   may still hold on the old live database; it does not hold on this one.
--
-- Why the grant back to authenticated: those 20 functions have no explicit ACL, so
-- authenticated was executing them *through* PUBLIC. Revoking PUBLIC alone would also take
-- them away from authenticated and break storage policies (24 of them call
-- storage_tenant_from_path) and the number generators that trigger functions call as the
-- invoking user. Each function is therefore granted back to authenticated explicitly.
--
-- Additive in effect: no function is dropped or redefined, no table touched. anon loses
-- execute; authenticated keeps exactly what it had.

revoke execute on function public.enforce_quote_totals_consistency() from public, anon;
revoke execute on function public.generate_cash_transaction_number() from public, anon;
revoke execute on function public.generate_credit_note_number() from public, anon;
revoke execute on function public.generate_delivery_note_number() from public, anon;
revoke execute on function public.generate_expense_number() from public, anon;
revoke execute on function public.generate_goods_receipt_number() from public, anon;
revoke execute on function public.generate_journal_number() from public, anon;
revoke execute on function public.generate_payment_number() from public, anon;
revoke execute on function public.generate_purchase_invoice_number() from public, anon;
revoke execute on function public.guard_credit_note_items_immutable() from public, anon;
revoke execute on function public.guard_profile_activation() from public, anon;
revoke execute on function public.protect_journal_reversals_append_only() from public, anon;
revoke execute on function public.protect_posted_dn() from public, anon;
revoke execute on function public.protect_posted_gr() from public, anon;
revoke execute on function public.protect_posted_pinv() from public, anon;
revoke execute on function public.storage_tenant_from_path(_name text) from public, anon;
revoke execute on function public.sync_fiscal_period_status() from public, anon;
revoke execute on function public.update_journal_totals() from public, anon;
revoke execute on function public.update_updated_at_column() from public, anon;
revoke execute on function public.validate_journal_balance() from public, anon;

grant execute on function public.enforce_quote_totals_consistency() to authenticated;
grant execute on function public.generate_cash_transaction_number() to authenticated;
grant execute on function public.generate_credit_note_number() to authenticated;
grant execute on function public.generate_delivery_note_number() to authenticated;
grant execute on function public.generate_expense_number() to authenticated;
grant execute on function public.generate_goods_receipt_number() to authenticated;
grant execute on function public.generate_journal_number() to authenticated;
grant execute on function public.generate_payment_number() to authenticated;
grant execute on function public.generate_purchase_invoice_number() to authenticated;
grant execute on function public.guard_credit_note_items_immutable() to authenticated;
grant execute on function public.guard_profile_activation() to authenticated;
grant execute on function public.protect_journal_reversals_append_only() to authenticated;
grant execute on function public.protect_posted_dn() to authenticated;
grant execute on function public.protect_posted_gr() to authenticated;
grant execute on function public.protect_posted_pinv() to authenticated;
grant execute on function public.storage_tenant_from_path(_name text) to authenticated;
grant execute on function public.sync_fiscal_period_status() to authenticated;
grant execute on function public.update_journal_totals() to authenticated;
grant execute on function public.update_updated_at_column() to authenticated;
grant execute on function public.validate_journal_balance() to authenticated;

-- Guard: fail the migration if a function PostgREST can actually call is still
-- reachable with the anon key. Two exclusions, both deliberate:
--   * trigger functions: PostgREST never exposes a function that returns trigger, and a
--     later migration that adds one must not fail here for that reason.
--   * extension member functions (pg_depend.deptype = 'e'): they belong to an extension, not
--     to the application surface. Without this exclusion the guard also counts pgcrypto /
--     pg_trgm / uuid-ossp when a project installs them into schema public, and it fails a
--     build that is fine. Measured 2026-12-10: 77 extension functions in public on a local
--     build, 0 application functions. Every application function is still counted below.
do $do$ declare n int; begin
  select count(*) into n
  from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'public' and p.prokind = 'f'
    and p.prorettype <> 'pg_catalog.trigger'::regtype
    and not exists (
      select 1 from pg_depend d
       where d.classid = 'pg_proc'::regclass
         and d.objid = p.oid
         and d.deptype = 'e'
    )
    and has_function_privilege('anon', p.oid, 'EXECUTE');
  if n > 0 then
    raise exception 'still anon-executable through the API in public: % function(s)', n;
  end if;
end $do$;
