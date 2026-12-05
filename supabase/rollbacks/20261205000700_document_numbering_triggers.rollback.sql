-- Rollback for 20261205000700_document_numbering_triggers.sql
--
-- Drops the 13 number triggers and the two trigger functions this migration
-- added. The old number triggers were never dropped, so document numbering goes
-- back to exactly what it was before: the sequence triggers, gen_quote_number()
-- and the values the UI sends.
--
-- Existing document numbers are untouched either way.

begin;

drop trigger if exists zz_doc_number_invoices          on public.invoices;
drop trigger if exists zz_doc_number_sales_orders      on public.sales_orders;
drop trigger if exists zz_doc_number_purchase_orders   on public.purchase_orders;
drop trigger if exists zz_doc_number_purchase_invoices on public.purchase_invoices;
drop trigger if exists zz_doc_number_goods_receipts    on public.goods_receipts;
drop trigger if exists zz_doc_number_delivery_notes    on public.delivery_notes;
drop trigger if exists zz_doc_number_credit_notes      on public.credit_notes;
drop trigger if exists zz_doc_number_payments          on public.payments;
drop trigger if exists zz_doc_number_expenses          on public.expenses;
drop trigger if exists zz_doc_number_cash_transactions on public.cash_transactions;
drop trigger if exists zz_doc_number_quotes            on public.quotes;
drop trigger if exists zz_doc_number_quotations        on public.quotations;
drop trigger if exists zz_doc_number_journals          on public.journals;

drop function if exists public.assign_journal_number();
drop function if exists public.assign_doc_number();

commit;
