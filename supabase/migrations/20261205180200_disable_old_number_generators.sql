-- 20261205180200_disable_old_number_generators
-- Nine per-table document number triggers are DISABLED on the live database (the zz_doc_number_*
-- triggers from 20261205000700 generate the numbers now). No migration disabled them, so a database
-- built from the migrations had both sets enabled and numbered documents twice.
-- Idempotent: on the live database they are already disabled, so this changes nothing.
-- Dated after 20261205000700 so the new generators exist first.

alter table public.cash_transactions disable trigger set_cash_transaction_number;
alter table public.credit_notes disable trigger set_credit_note_number;
alter table public.delivery_notes disable trigger trg_dn_number;
alter table public.expenses disable trigger set_expense_number;
alter table public.goods_receipts disable trigger trg_gr_number;
alter table public.journals disable trigger auto_journal_number;
alter table public.payments disable trigger trg_generate_payment_number;
alter table public.purchase_invoices disable trigger trg_pinv_number;
alter table public.quotes disable trigger trg_quotes_number;
