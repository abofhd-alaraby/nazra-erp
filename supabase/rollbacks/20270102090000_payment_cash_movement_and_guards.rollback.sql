-- rollback: 20270102090000_payment_cash_movement_and_guards
drop trigger if exists trg_guard_payment_customer_matches_invoice on public.payments;
drop trigger if exists trg_nz_payment_requires_approved_invoice on public.payments;
drop trigger if exists trg_sync_payment_cash_movement on public.payments;

drop function if exists public.guard_payment_customer_matches_invoice();
drop function if exists public.nz_payment_requires_approved_invoice();
drop function if exists public.sync_payment_cash_movement();

-- الفهرس قد يكون موجود قبل الميجريشن على قاعدة منشورة؛ التراجع بيسيبه
-- لأن الميجريشن بيعمله IF NOT EXISTS فمش معروف إن كان هو اللي أنشأه.
