-- معرّفات محجوبة من المستودع العام — قيم وهمية صريحة، تتحدد من الهدف وقت التشغيل
\set ON_ERROR_STOP off
begin;
-- Case A: brand-new signup with no tenant yet -> should become admin of its own tenant
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
values ('11111111-2222-3333-4444-555555555555','00000000-0000-0000-0000-000000000000','authenticated','authenticated','newbie-test@nazra-test.local','x',now(),'{"full_name":"اختبار - مستخدم جديد"}',now(),now());
select 'caseA_role='||coalesce((select role::text from user_roles where user_id='11111111-2222-3333-4444-555555555555'),'none');

-- Case B: invited user who already has a default tenant -> should be view-only, not admin
insert into user_tenants (user_id, tenant_id, role, is_default)
values ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','member',true);
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','invited-test@nazra-test.local','x',now(),'{"full_name":"اختبار - مستخدم مدعو"}',now(),now());
select 'caseB_role='||coalesce((select role::text from user_roles where user_id='00000000-0000-4000-8000-000000000001'),'none')
     ||' custom='||coalesce((select cr.name from user_roles ur join custom_roles cr on cr.id=ur.custom_role_id where ur.user_id='00000000-0000-4000-8000-000000000001'),'none');
rollback;
