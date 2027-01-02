-- test_audit_redaction.sql
-- التقنيع قبل الكتابة في جدولَي التدقيق. الاختبار بيدخل سرّين معروفين وبيدوّر عليهما
-- في الصفوف المكتوبة، مش بيفحص وجود الدالة.
-- قبل الميجريشن: 'HASH-SECRET-abc123' ظاهر في audit_trail.after_value · و'PWD-SECRET-xyz' و'KEY-SECRET-123'
-- ظاهرين في activity_logs.new_values.
-- بعد الميجريشن: الهاش مش ظاهر · api_key وpassword = null.
-- التشغيل: psql -d <db> -f supabase/tests/test_audit_redaction.sql
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"role":"service_role"}',true);
do $$
declare t uuid := 'a0000000-0000-0000-0000-000000000001'; u uuid := '00000000-0000-0000-0000-0000000000ff'; av text; nv text;
begin
  insert into public.invites(tenant_id,email,role,token_hash,invited_by,expires_at)
    values (t,'redact@x.test','sales','HASH-SECRET-abc123',u, now()+interval '1 day');
  select after_value::text into av from public.audit_trail where table_name='invites' order by created_at desc limit 1;
  raise notice 'audit_trail: %', case when av like '%HASH-SECRET-abc123%' then 'الهاش ظاهر نص صريح' else 'الهاش متقنّع' end;
  raise notice '  المحتوى: %', left(coalesce(av,'<مفيش>'),200);
  insert into public.activity_logs(tenant_id,user_id,action,entity_type,new_values)
    values (t,u,'test','probe', jsonb_build_object('password','PWD-SECRET-xyz','email','a@x.test','api_key','KEY-SECRET-123'));
  select new_values::text into nv from public.activity_logs where action='test' order by created_at desc limit 1;
  raise notice 'activity_logs: %', case when nv like '%PWD-SECRET-xyz%' or nv like '%KEY-SECRET-123%' then 'الأسرار ظاهرة' else 'الأسرار متقنّعة' end;
  raise notice '  المحتوى: %', left(coalesce(nv,'<مفيش>'),200);
end $$;
rollback;
