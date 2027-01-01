-- ============================================================================
-- W2-D1 · بيانات التجهيز
-- ----------------------------------------------------------------------------
-- حارس (مراجعة #101، البند ١): السكربت بيعدّل بيانات، فمحتاج **هدفًا مؤقتًا
-- محددًا تحديدًا إيجابيًا قبل أي كتابة**. الحارس القديم كان بيستنتج الأمان من
-- خصائص الاتصال (سوكيت محلي / شبكة خاصة)، وده مش تحديد هدف: أي قاعدة على شبكة
-- خاصة كانت بتعدّي، والقاعدة نفسها ما كانتش بتقول إنها هدف تجهيز.
--
-- الشكل الجديد — تلات شروط إيجابية، كلها قبل أول كتابة:
--   ١) المشغّل بيسلّم اسم القاعدة اللي هو فاكر إنه بيكتب عليها:
--        psql -v fixture_target=<اسم القاعدة> -f scripts/w2d1-fixture.sql
--   ٢) الاسم ده لازم يطابق `current_database()` بالحرف.
--   ٣) القاعدة نفسها لازم تكون معلَّمة كهدف تجهيز: تعليق على القاعدة بنص
--      `W2D1-FIXTURE-TARGET`، بيحطه اللي بيبني القاعدة (البوابة/الهارنس)، مش
--      السكربت ده. قاعدة من غير العلامة = مفيش كتابة، حتى لو الاسم مطابق.
--   مفيش أي استنتاج من العنوان أو الشبكة أو اسم الدور.
--
-- والأثر محصور في صفوف التجهيز: قبل أي كتابة بنقيس عدد الصفوف **اللي مش بتاعت
-- التجهيز** في كل جدول السكربت بيلمسه، وبعد الكتابة بنتأكد إن العدد ما اتغيّرش.
-- لو أي جدول اتغيّر فيه صف مش بتاعنا، المعاملة كلها بتتراجع.
-- ============================================================================
\set ON_ERROR_STOP 1

\if :{?fixture_target}
  set w2d1.fixture_target = :'fixture_target';
\else
  do $$ begin
    raise exception 'W2-D1 fixture: مفيش هدف معلن — لازم -v fixture_target=<اسم القاعدة>';
  end $$;
\endif

begin;

do $$
declare
  _declared text := current_setting('w2d1.fixture_target', true);
  _marker text;
begin
  if _declared is null or btrim(_declared) = '' then
    raise exception 'W2-D1 fixture: الهدف المعلن فاضي — مفيش كتابة';
  end if;
  if _declared <> current_database() then
    raise exception 'W2-D1 fixture: الهدف المعلن (%) مش القاعدة المتصلة (%) — مفيش كتابة',
      _declared, current_database();
  end if;
  select shobj_description(oid, 'pg_database') into _marker
    from pg_database where datname = current_database();
  if _marker is distinct from 'W2D1-FIXTURE-TARGET' then
    raise exception 'W2-D1 fixture: القاعدة % مش معلَّمة كهدف تجهيز (العلامة: %) — مفيش كتابة',
      current_database(), coalesce(_marker, 'مفيش');
  end if;
end $$;

-- بصمة الأثر: صفوف مش بتاعت التجهيز في كل جدول بنلمسه. بتتقارن بعد الكتابة.
create temp table _w2d1_footprint (tbl text primary key, n bigint not null) on commit drop;
insert into _w2d1_footprint(tbl, n)
select 'invoice_items', count(*) from public.invoice_items
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'invoices', count(*) from public.invoices
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'products', count(*) from public.products
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'customers', count(*) from public.customers
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'fiscal_periods', count(*) from public.fiscal_periods
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'user_roles', count(*) from public.user_roles
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'custom_roles', count(*) from public.custom_roles
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'user_tenants', count(*) from public.user_tenants
  where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'tenants', count(*) from public.tenants
  where id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')
union all select 'auth.users', count(*) from auth.users
  where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001')
union all select 'profiles', count(*) from public.profiles
  where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001')
union all select 'rate_limit_config', count(*) from public.rate_limit_config
  where id not in ('66666666-0000-0000-0000-000000000001');

delete from public.invoice_items where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.invoices where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.products where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.customers where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.fiscal_periods where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.user_roles where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.custom_roles where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.user_tenants where tenant_id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.tenants where id in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222');
delete from public.rate_limit_config where id = '66666666-0000-0000-0000-000000000001';
delete from auth.users where id in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001');

insert into public.tenants(id,name,slug,is_active) values
 ('11111111-1111-1111-1111-111111111111','شركة أ','w2-a',true),
 ('22222222-2222-2222-2222-222222222222','شركة ب','w2-b',true);
-- (CI) auth.users على صورة Supabase الحقيقية أعمدة إلزامية زيادة عن الشيم المحلي
-- (instance_id/aud/role/created_at/updated_at) — بدونها الإدخال بيفشل على الـCI بس.
-- المستخدم الرابع (cccccccc…) عنده عضوية في شركة أ **مش محدَّدة كافتراضية**:
-- بيقيس الحالة اللي مرجع الشركة الجديد بيرفضها (is_default = true).
insert into auth.users(id,instance_id,aud,role,email,email_confirmed_at,created_at,updated_at) values
 ('aaaaaaaa-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','a-admin@w2.test',now(),now(),now()),
 ('aaaaaaaa-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','a-sales@w2.test',now(),now(),now()),
 ('bbbbbbbb-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','b-admin@w2.test',now(),now(),now()),
 ('cccccccc-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','a-nodefault@w2.test',now(),now(),now());
insert into public.profiles(id,full_name,is_active) values
 ('aaaaaaaa-0000-0000-0000-000000000001','W2 Admin',true),
 ('aaaaaaaa-0000-0000-0000-000000000002','W2 Sales',true),
 ('bbbbbbbb-0000-0000-0000-000000000001','W2 B Admin',true),
 ('cccccccc-0000-0000-0000-000000000001','W2 No Default',true)
on conflict (id) do update set is_active = excluded.is_active, full_name = excluded.full_name;
insert into public.user_tenants(user_id,tenant_id,role,is_default) values
 ('aaaaaaaa-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',true),
 ('aaaaaaaa-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','sales',true),
 ('bbbbbbbb-0000-0000-0000-000000000001','22222222-2222-2222-2222-222222222222','admin',true),
 ('cccccccc-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','admin',false);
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

-- التحقق النهائي: مفيش صف مش بتاع التجهيز اتغيّر.
do $$
declare r record;
begin
  for r in
    select f.tbl, f.n as before_n,
           case f.tbl
             when 'invoice_items' then (select count(*) from public.invoice_items where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'invoices' then (select count(*) from public.invoices where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'products' then (select count(*) from public.products where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'customers' then (select count(*) from public.customers where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'fiscal_periods' then (select count(*) from public.fiscal_periods where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'user_roles' then (select count(*) from public.user_roles where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'custom_roles' then (select count(*) from public.custom_roles where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'user_tenants' then (select count(*) from public.user_tenants where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'tenants' then (select count(*) from public.tenants where id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222'))
             when 'auth.users' then (select count(*) from auth.users where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001'))
             when 'profiles' then (select count(*) from public.profiles where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001'))
             when 'rate_limit_config' then (select count(*) from public.rate_limit_config where id not in ('66666666-0000-0000-0000-000000000001'))
           end as after_n
    from _w2d1_footprint f
  loop
    if r.before_n is distinct from r.after_n then
      raise exception 'W2-D1 fixture: % اتغيّر فيه صف مش بتاع التجهيز (% ← %) — المعاملة بترجع',
        r.tbl, r.before_n, r.after_n;
    end if;
  end loop;
  raise notice 'W2-D1 fixture: الهدف % معلن ومعلَّم · الأثر محصور في صفوف التجهيز', current_database();
end $$;

commit;
