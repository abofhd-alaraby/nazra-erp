-- حارس (مراجعة #96، البند ٥): السكربت بيعدّل بيانات، فممنوع يشتغل على أي قاعدة
-- برّه قائمة المختبر المعتمدة. قاعدة Supabase المنشورة اسمها `postgres` — بتترفض.
-- حارس (مراجعة #96، البند ٥): السكربت بيعدّل بيانات. القاعدة: **محلي مقابل بعيد**،
-- مش «اسم في قايمة». الاتصال بسوكيت محلي (inet_server_addr() = NULL) أو عبر
-- loopback (127.0.0.0/8 · ::1) مسموح — ده اللي بيغطي اللاب وقاعدة الـCI
-- (`supabase start` بيطلّع DB_URL على 127.0.0.1). أي عنوان تاني = قاعدة بعيدة ⇒ رفض.
-- حارس (مراجعة #96، البند ٥): السكربت بيعدّل بيانات. القاعدة على **العنوان** مش الاسم:
-- المنشورة بتتوصل من الإنترنت يعني عنوانها **عام**، والعناوين الخاصة/اللوكل مستحيل
-- تكون المنشورة. `supabase start` بيشغّل Postgres في كونتينر، فالـjob بيوصله على
-- شبكة دوكر (172.16.0.0/12) — عشان كده النطاقات الخاصة مسموحة.
do $$
declare _addr inet := inet_server_addr();
begin
  if _addr is not null and not (
       _addr << inet '127.0.0.0/8'      -- loopback
    or _addr << inet '10.0.0.0/8'       -- RFC1918
    or _addr << inet '172.16.0.0/12'    -- RFC1918 (دوكر)
    or _addr << inet '192.168.0.0/16'   -- RFC1918
    or _addr = '::1'::inet              -- IPv6 loopback
  ) then
    raise exception 'W2-D1 fixture: اتصال بعنوان عام (%) — مفيش تعديل بيانات', _addr;
  end if;
end $$;

begin;
delete from public.invoice_items where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.invoices where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.products where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.customers where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.fiscal_periods where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.user_roles where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.custom_roles where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.user_tenants where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.tenants where id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from auth.users where id in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001');

insert into public.tenants(id,name,slug,is_active) values
 ('11111111-1111-1111-1111-111111111111','شركة أ','w2-a',true),
 ('22222222-2222-2222-2222-222222222222','شركة ب','w2-b',true);
-- (CI) auth.users على صورة Supabase الحقيقية أعمدة إلزامية زيادة عن الشيم المحلي
-- (instance_id/aud/role/created_at/updated_at) — بدونها الإدخال بيفشل على الـCI بس.
insert into auth.users(id,instance_id,aud,role,email,email_confirmed_at,created_at,updated_at) values
 ('aaaaaaaa-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','a-admin@w2.test',now(),now(),now()),
 ('aaaaaaaa-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','a-sales@w2.test',now(),now(),now()),
 ('bbbbbbbb-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','b-admin@w2.test',now(),now(),now());
insert into public.user_tenants(user_id,tenant_id,role,is_default) values
 ('aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',true),
 ('aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','sales',true),
 ('bbbbbbbb-0000-0000-0000-000000000001','22222222-2222-2222-2222-222222222222','admin',true);
insert into public.custom_roles(id,name,tenant_id,base_role,is_active) values
 ('77777777-0000-0000-0000-000000000001','W2 Sales','11111111-1111-1111-1111-111111111111','sales',true);
insert into public.user_roles(user_id,tenant_id,role,custom_role_id) values
 ('aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',null),
 ('aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','sales','77777777-0000-0000-0000-000000000001'),
 ('bbbbbbbb-0000-0000-0000-000000000001','22222222-2222-2222-2222-222222222222','admin',null);
-- (مراجعة #96) صنف بتكلفة **معروفة** (٤) جانب صنف بتكلفة غير معروفة (NULL):
-- من غير الاتنين، الاختبار مايفرّقش بين «التكلفة مش معروفة فاتحسبت صفر» و«التكلفة صفر فعلًا».
insert into public.products(id,name,tenant_id,is_active,cost_price) values
 ('99999999-0000-0000-0000-000000000001','صنف أ','11111111-1111-1111-1111-111111111111',true,null),
 ('99999999-0000-0000-0000-000000000002','صنف ب','22222222-2222-2222-2222-222222222222',true,null),
 ('99999999-0000-0000-0000-000000000003','صنف أ بتكلفة','11111111-1111-1111-1111-111111111111',true,4);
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
 ('66666666-0000-0000-0000-000000000001','w2-test','default',1000,60,true);
commit;
