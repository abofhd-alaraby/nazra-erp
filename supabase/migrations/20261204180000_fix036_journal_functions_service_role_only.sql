-- FIX-036 — posting a journal entry from an ordinary member.
--
-- Measured before this change, as a real viewer session (the read-only مشاهد account):
--   select public.create_journal_for_invoice(<a real invoice id>);
--   → {"error": "invoice_not_approved", "success": false}   (the function ran)
--   select public.create_journal_for_expense(<a real expense id>);
--   → ERROR: Expense not found                                (the function ran)
-- So the call reached the body: the only thing standing between a read-only member and a
-- journal posting was the business state of the document, not permission.
--
-- These five functions are SECURITY DEFINER and are called by the event-dispatcher edge
-- function, which connects with SUPABASE_SERVICE_ROLE_KEY. Nothing in the browser calls
-- them (checked: the only call sites are supabase/functions/event-dispatcher). So the
-- precise fix is to take EXECUTE away from `authenticated` and keep it for service_role:
-- the dispatcher keeps posting, and a member calling them over REST is refused by the
-- database rather than by the business rules.
--
-- Additive in effect: no function body changes, no table or policy touched.

revoke execute on function public.create_journal_for_invoice(uuid) from authenticated;
revoke execute on function public.create_journal_for_expense(uuid) from authenticated;
revoke execute on function public.create_journal_for_payment(uuid) from authenticated;
revoke execute on function public.create_journal_for_credit_note(uuid) from authenticated;
revoke execute on function public.create_journal_reversal(uuid, text, date) from authenticated;

grant execute on function public.create_journal_for_invoice(uuid) to service_role;
grant execute on function public.create_journal_for_expense(uuid) to service_role;
grant execute on function public.create_journal_for_payment(uuid) to service_role;
grant execute on function public.create_journal_for_credit_note(uuid) to service_role;
grant execute on function public.create_journal_reversal(uuid, text, date) to service_role;
