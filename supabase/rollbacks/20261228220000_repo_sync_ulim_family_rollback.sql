-- rollback ميجريشن الدوال.
-- ⚠️ مش مكتفي بذاته: لو التريجرين لسه موجودين، الـdrop بيفشل. نفّذ رجوع التريجرين الأول.
drop function if exists public.ulim_effective(numeric, numeric);
drop function if exists public.ulim_state(numeric, numeric);
drop function if exists public.ulim_is_service_call();
drop function if exists public.ulim_guard_invoice_ceiling();
drop function if exists public.ulim_guard_customer_credit_ceiling();
