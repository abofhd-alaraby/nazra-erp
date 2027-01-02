-- 20270102120000_auth_schema_usage_grants.sql
-- القاعدة المنشورة: anon و authenticated و service_role عندهم USAGE على schema auth.
-- بناء من الترحيلات: التلاتة مالهمش USAGE. auth.uid() نفسها EXECUTE=true، لكن النداء بيفشل
-- بـpermission denied for schema auth لأن الـschema نفسه مقفول.
-- الأثر المقيس: الدوال invoker اللي بتنادي auth.uid() مباشرة. ثلاث دوال كده، اتنين منهم ممنوحين
-- لـauthenticated، ومنهم invoice_posting_state(uuid) اللي بترمي permission denied على بناء نضيف
-- بينما بترمي ACCOUNT_INACTIVE على المنشورة.
-- مش متأثر (مقيس): سياسات RLS اللي فيها auth.uid() مباشرة (١٧٣ سياسة) بتشتغل عادي،
-- والدوال SECURITY DEFINER اللي بتستخدمه بتشتغل عادي.

grant usage on schema auth to anon, authenticated, service_role;
