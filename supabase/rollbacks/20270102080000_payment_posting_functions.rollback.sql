-- تراجع 20270102080000: إزالة دوال ترحيل الدفعة.
--
-- الانتباه: التراجع بيرجّع المستودع للحالة اللي كان فيها — دوال مش موجودة
-- وكل دفعة بتفشل على أي قاعدة مبنية منه.
--
-- لا BEGIN/COMMIT هنا: المشغّل بيملك المعاملة.

drop function if exists public.create_payment_posted(jsonb);
drop function if exists public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid);
drop function if exists public._assert_cash_register(uuid, uuid);
