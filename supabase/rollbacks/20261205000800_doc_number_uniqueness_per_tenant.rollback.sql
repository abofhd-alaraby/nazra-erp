-- rollback of 20261205000800_doc_number_uniqueness_per_tenant
-- بيرجّع القيد العالمي على عمود الرقم. لو بقى فيه نفس الرقم في شركتين مختلفتين،
-- الإضافة هتفشل بـduplicate key — ده متوقع، ولازم يتنضف قبل الرجوع.
begin;
alter table public.invoices          drop constraint if exists invoices_tenant_id_invoice_number_key;
alter table public.invoices          add  constraint invoices_invoice_number_key unique (invoice_number);
alter table public.journals          drop constraint if exists journals_tenant_id_journal_number_key;
alter table public.journals          add  constraint journals_journal_number_key unique (journal_number);
alter table public.payments          drop constraint if exists payments_tenant_id_payment_number_key;
alter table public.payments          add  constraint payments_payment_number_key unique (payment_number);
alter table public.purchase_orders   drop constraint if exists purchase_orders_tenant_id_order_number_key;
alter table public.purchase_orders   add  constraint purchase_orders_order_number_key unique (order_number);
alter table public.quotations        drop constraint if exists quotations_tenant_id_quotation_number_key;
alter table public.quotations        add  constraint quotations_quotation_number_key unique (quotation_number);
alter table public.expenses          drop constraint if exists expenses_tenant_id_expense_number_key;
alter table public.expenses          add  constraint expenses_expense_number_key unique (expense_number);
alter table public.cash_transactions drop constraint if exists cash_transactions_tenant_id_transaction_number_key;
alter table public.cash_transactions add  constraint cash_transactions_transaction_number_key unique (transaction_number);
commit;
