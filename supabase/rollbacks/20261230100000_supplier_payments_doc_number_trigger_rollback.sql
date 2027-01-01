-- rollback for 20261230100000_supplier_payments_doc_number_trigger.sql
-- بيرجّع الدلتا بالظبط: تريجر واحد. الدالة assign_doc_number() مابتتلمسش
-- لأنها مش من الحزمة دي.

drop trigger if exists zz_doc_number_supplier_payments on public.supplier_payments;
