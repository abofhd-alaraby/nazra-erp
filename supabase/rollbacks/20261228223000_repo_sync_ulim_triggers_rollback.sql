-- rollback — الترتيب إلزامي: التريجرين الأول، وبعدهم الدوال.
-- رجوع ميجريشن الدوال لوحده بيفشل والتريجرين موجودين (dependent objects).
drop trigger if exists zzz_guard_invoice_ceiling on public.invoices;
drop trigger if exists zzz_guard_customer_credit_ceiling on public.customers;
