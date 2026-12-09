-- 20261209150000_revoke_authenticated_posting_helpers.sql
-- ============================================================================
-- DELIBERATE TIGHTENING, NOT PARITY WITH THE PUBLISHED DATABASE.
--
-- Measured on the published database 2026-12-09: nine functions differ from the
-- repository in EXECUTE grants, and one more (ensure_credit_note_posting_accounts) is open
-- to authenticated there as well. This migration closes ten of them, on the repository AND
-- on the published database in the same batch. It only narrows; it opens nothing.
--
-- ensure_logistics_posting_accounts() is deliberately left open: the published database
-- grants authenticated on it and the frontend calls it as the signed-in user
-- (src/lib/repositories/postingLogRepository.ts:58). Closing it breaks that screen.
--
-- Six functions: EXECUTE was granted to authenticated by
-- 20261204089000_revoke_public_execute.sql (or by the default privileges set in
-- 20261204270000_default_privileges_functions.sql). On the published database these are
-- service_role only, and post_document_atomic is the posting path for every document.
--   post_document_atomic · next_doc_number · recompute_register_balance · check_rate_limit
--   reset_approval_on_invoice_edit · reset_approval_on_invoice_item_change
--
-- One more, added on the owner's decision because it is SECURITY DEFINER and writes to
-- chart_of_accounts: ensure_credit_note_posting_accounts
--
-- Three functions: the published database also carries service_role, the repository does
-- not. Added here so both sides match.
--   effective_section_permission · recalc_account_balance · record_supplier_payment
--
-- Precondition checked before shipping: none of these eleven is called from the frontend
-- through supabase.rpc() except post_document_atomic, record_supplier_payment and
-- check_rate_limit (src/lib/financial-engine/dispatcher.ts:100,
-- src/lib/services/supplierService.ts:64, src/hooks/useRateLimit.ts:40). Those three call
-- sites run under the signed-in user's client, so on the published database they already
-- fail with permission denied. The server path is supabase/functions/_shared/posting.ts:112
-- (service-role client) and keeps working. Reverting this migration restores the
-- pre-change grants exactly.
-- ============================================================================

begin;

revoke execute on function public.post_document_atomic(text, text, uuid, jsonb) from authenticated;
revoke execute on function public.next_doc_number(uuid, text, integer, integer) from authenticated;
revoke execute on function public.recompute_register_balance(uuid) from authenticated;
revoke execute on function public.check_rate_limit(uuid, text) from authenticated;
revoke execute on function public.reset_approval_on_invoice_edit() from authenticated;
revoke execute on function public.reset_approval_on_invoice_item_change() from authenticated;

revoke execute on function public.ensure_credit_note_posting_accounts() from authenticated;

grant execute on function public.check_rate_limit(uuid, text) to service_role;
grant execute on function public.effective_section_permission(uuid, text, text) to service_role;
grant execute on function public.recalc_account_balance(uuid) to service_role;
grant execute on function public.record_supplier_payment(uuid, numeric, text, date, text, text) to service_role;

commit;

-- Rollback (restores the pre-change state on the published database):
--   grant execute on function public.post_document_atomic(text, text, uuid, jsonb) to authenticated;
--   grant execute on function public.next_doc_number(uuid, text, integer, integer) to authenticated;
--   grant execute on function public.recompute_register_balance(uuid) to authenticated;
--   grant execute on function public.check_rate_limit(uuid, text) to authenticated;
--   grant execute on function public.reset_approval_on_invoice_edit() to authenticated;
--   grant execute on function public.reset_approval_on_invoice_item_change() to authenticated;
--   grant execute on function public.ensure_credit_note_posting_accounts() to authenticated;
--   (ensure_logistics_posting_accounts was never revoked, so nothing to restore)
--   revoke execute on function public.effective_section_permission(uuid, text, text) from service_role;
--   revoke execute on function public.recalc_account_balance(uuid) from service_role;
--   revoke execute on function public.record_supplier_payment(uuid, numeric, text, date, text, text) from service_role;
