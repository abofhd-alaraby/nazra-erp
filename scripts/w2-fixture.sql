begin;
delete from public.invoice_items where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.invoices where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.products where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.customers where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
-- (قرار محمد، ١ يناير) مفيش حذف لفترات الشركة: إنشاء الشركة بيزرع فترتها المالية،
-- والحذف كان بيخلي T7 يقيس صفر صف، وإعادة الزرع بتصطدم بحارس التداخل.
delete from public.user_roles where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.role_section_permissions where role_id = '77777777-0000-0000-0000-000000000001';
delete from public.custom_roles where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.user_tenants where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from auth.users where id in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001');

-- (قرار محمد، ١ يناير) الشركة بتتعمل upsert مش حذف+إنشاء: الحذف كان بيفشل على
-- أي صف تابع (activity_logs…)، فالـfixture كان بيرجع كله ومحدش واخد باله.
insert into public.tenants(id,name,slug,is_active) values
 ('11111111-1111-1111-1111-111111111111','شركة أ','w2-a',true),
 ('22222222-2222-2222-2222-222222222222','شركة ب','w2-b',true)
 on conflict (id) do update set name = excluded.name, slug = excluded.slug, is_active = true;
insert into auth.users(id,email,email_confirmed_at) values
 ('aaaaaaaa-0000-0000-0000-000000000001','a-admin@w2.test',now()),
 ('aaaaaaaa-0000-0000-0000-000000000002','a-sales@w2.test',now()),
 ('bbbbbbbb-0000-0000-0000-000000000001','b-admin@w2.test',now());
insert into public.user_tenants(user_id,tenant_id,role,is_default) values
 ('aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',true),
 ('aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','sales',true),
 ('bbbbbbbb-0000-0000-0000-000000000001','22222222-2222-2222-2222-222222222222','admin',true);
insert into public.custom_roles(id,name,tenant_id,base_role,is_active) values
 ('77777777-0000-0000-0000-000000000001','W2 Sales','11111111-1111-1111-1111-111111111111','sales',true);
-- (قرار محمد، ١ يناير) دور بصلاحيات صفر مش تصميم — الـfixture كان مكسور.
-- `W2 Sales` بياخد صلاحيات أقسام حقيقية عشان مسار السيلز يبقى مقيس مش مفترض.
insert into public.role_section_permissions(role_id,section,can_view,can_create,can_edit,can_delete,tenant_id) values
 ('77777777-0000-0000-0000-000000000001','invoices', true,  true,  true,  false, '11111111-1111-1111-1111-111111111111'),
 ('77777777-0000-0000-0000-000000000001','customers',true,  true,  true,  false, '11111111-1111-1111-1111-111111111111'),
 ('77777777-0000-0000-0000-000000000001','quotations',true, true,  true,  false, '11111111-1111-1111-1111-111111111111'),
 ('77777777-0000-0000-0000-000000000001','sales_orders',true,true,true,  false, '11111111-1111-1111-1111-111111111111'),
 ('77777777-0000-0000-0000-000000000001','products', true,  false, false, false, '11111111-1111-1111-1111-111111111111')
 on conflict do nothing;
insert into public.user_roles(user_id,tenant_id,role,custom_role_id) values
 ('aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',null),
 ('aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','sales','77777777-0000-0000-0000-000000000001'),
 ('bbbbbbbb-0000-0000-0000-000000000001','22222222-2222-2222-2222-222222222222','admin',null);
insert into public.products(id,name,tenant_id,is_active) values
 ('99999999-0000-0000-0000-000000000001','صنف أ','11111111-1111-1111-1111-111111111111',true),
 ('99999999-0000-0000-0000-000000000002','صنف ب','22222222-2222-2222-2222-222222222222',true);
insert into public.customers(id,name,tenant_id,is_active) values
 ('88888888-0000-0000-0000-000000000001','عميل أ','11111111-1111-1111-1111-111111111111',true),
 ('88888888-0000-0000-0000-000000000002','عميل ب','22222222-2222-2222-2222-222222222222',true);
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values
 ('33333333-0000-0000-0000-000000000001','W2-A-1','pending','pending','11111111-1111-1111-1111-111111111111',100,100,'88888888-0000-0000-0000-000000000001'),
 ('33333333-0000-0000-0000-000000000002','W2-B-1','pending','pending','22222222-2222-2222-2222-222222222222',100,100,'88888888-0000-0000-0000-000000000002');
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values
 ('44444444-0000-0000-0000-000000000001','33333333-0000-0000-0000-000000000001','99999999-0000-0000-0000-000000000001',1,100,100,'11111111-1111-1111-1111-111111111111'),
 ('44444444-0000-0000-0000-000000000002','33333333-0000-0000-0000-000000000002','99999999-0000-0000-0000-000000000002',1,100,100,'22222222-2222-2222-2222-222222222222');
insert into public.rate_limit_config(id,endpoint,tier,max_requests,window_seconds,is_active) values
 ('66666666-0000-0000-0000-000000000001','w2-test','default',1000,60,true)
 on conflict (id) do update set max_requests = 1000, window_seconds = 60, is_active = true;
commit;
