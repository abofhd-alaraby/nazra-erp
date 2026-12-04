-- FIX-036, second pass: the three journal helpers that were still executable by
-- `authenticated`. They are called by the event-dispatcher (service role) and by nobody
-- in the browser, so EXECUTE goes to service_role only, like the five fixed before.
--
-- Deliberately NOT revoked, and the reason (checked in code before touching them):
--   post_purchase_invoice    called by src/lib/repositories/logisticsRepository.ts as the
--                            signed-in user, and already guards with
--                            check_section_permission(uid,'purchase_orders','edit').
--   record_supplier_payment  called by src/lib/services/supplierService.ts as the
--                            signed-in user, and already guards on suppliers/edit.
-- Revoking those two would break posting a purchase invoice and recording a supplier
-- payment for everyone, so the in-function guards stay as the protection.

revoke execute on function public.create_journal_for_purchase_invoice(uuid) from authenticated;
revoke execute on function public.create_journal_for_supplier_payment(uuid) from authenticated;
revoke execute on function public.reverse_journal_for_credit_note(uuid) from authenticated;

grant execute on function public.create_journal_for_purchase_invoice(uuid) to service_role;
grant execute on function public.create_journal_for_supplier_payment(uuid) to service_role;
grant execute on function public.reverse_journal_for_credit_note(uuid) to service_role;
