-- test_auth_schema_usage.sql
-- بيثبت العيب والإصلاح في نفس النداء: على بناء من الترحيلات بلا الـgrant، الدالة invoker اللي
-- بتنادي auth.uid() بترمي «permission denied for schema auth»؛ وبعد الـgrant بترمي ACCOUNT_INACTIVE
-- زي المنشورة بالحرف (المستخدم مش موجود في auth.users).
-- التشغيل: psql -d <db> -f supabase/tests/test_auth_schema_usage.sql
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select public.invoice_posting_state('00000000-0000-0000-0000-0000000000ff') as نتيجة;
rollback;
