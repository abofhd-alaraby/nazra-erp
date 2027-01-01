-- ============================================================================
-- W2-D1 · بيانات التجهيز
-- ----------------------------------------------------------------------------
-- حارس (مراجعة 101، البند ١): السكربت بيعدّل بيانات، فمحتاج **هدفًا مؤقتًا
-- محددًا تحديدًا إيجابيًا قبل أي كتابة**، وإثبات إن الهدف من نفس التشغيل ده.
--
-- الشكل — تلات شروط إيجابية قبل أول كتابة:
--   ١) المشغّل بيسلّم اسم القاعدة اللي فاكر إنه بيكتب عليها:
--        psql -v fixture_target=<اسم القاعدة> -v fixture_token=<توكن> -f scripts/w2d1-fixture.sql
--   ٢) الاسم لازم يطابق `current_database()` بالحرف، **والسيرفر لازم يكون بدأ في
--      التشغيل ده** (قاعدة من تشغيل قديم سيرفرها بدأ قبل كده)، وصف هدف التشغيل
--      لازم يكون مكتوب بعد بداية السيرفر.
--   ٣) القاعدة لازم تكون معلَّمة **بنفس التوكن**: التعليق على القاعدة لازم يساوي
--      `W2D1-FIXTURE-TARGET:<التوكن>`. اللي بيبني القاعدة بيحط العلامة بالتوكن ده
--      في نفس التشغيل، فعلامة من تشغيل قديم مش بتعدّي. مفيش استنتاج من العنوان أو
--      الشبكة أو اسم الدور.
--
-- والأثر محصور في صفوف التجهيز: قبل أي كتابة بناخد **بصمة محتوى** (md5 لكل الصفوف
-- اللي مش بتاعت التجهيز، مرتبة) في كل جدول بنلمسه، وبعد الكتابة بنقارن البصمة
-- نفسها — مش عدد الصفوف: صف يتغيّر وصف يتضاف ممكن يحافظوا على العدد.
-- ============================================================================
\set ON_ERROR_STOP 1

\if :{?fixture_target}
  set w2d1.fixture_target = :'fixture_target';
\else
  do $$ begin
    raise exception 'W2-D1 fixture: مفيش هدف معلن — لازم -v fixture_target=<اسم القاعدة>';
  end $$;
\endif
\if :{?fixture_token}
  set w2d1.fixture_token = :'fixture_token';
\else
  do $$ begin
    raise exception 'W2-D1 fixture: مفيش توكن — لازم -v fixture_token=<توكن التشغيل>';
  end $$;
\endif

begin;

do $$
declare
  _declared text := current_setting('w2d1.fixture_target', true);
  _token text := current_setting('w2d1.fixture_token', true);
  _marker text;
begin
  if _declared is null or btrim(_declared) = '' then
    raise exception 'W2-D1 fixture: الهدف المعلن فاضي — مفيش كتابة';
  end if;
  if _declared <> current_database() then
    raise exception 'W2-D1 fixture: الهدف المعلن (%) مش القاعدة المتصلة (%) — مفيش كتابة',
      _declared, current_database();
  end if;
  if _token is null or _token !~ '^[A-Za-z0-9_-]{8,64}$' then
    raise exception 'W2-D1 fixture: توكن التشغيل مش صالح (لازم ٨-٦٤ حرفًا: حروف/أرقام/-/_) — مفيش كتابة';
  end if;
  -- (مراجعة 101) الهدف نفسه لازم يكون **من التشغيل ده**، مش قاعدة قديمة اتكتب عليها وسم:
  -- السيرفر لازم يكون بدأ في التشغيل ده (قاعدة من تشغيل قديم سيرفرها بدأ قبل كده)،
  -- والوسم والصف اللي تحت لازم يكونوا مكتوبين بعده.
  if now() - pg_postmaster_start_time() > interval '2 hours' then
    raise exception 'W2-D1 fixture: السيرفر شغّال من % — مش هدف تشغيل جديد، مفيش كتابة',
      pg_postmaster_start_time();
  end if;
  select shobj_description(oid, 'pg_database') into _marker
    from pg_database where datname = current_database();
  if _marker is distinct from 'W2D1-FIXTURE-TARGET:' || _token then
    raise exception 'W2-D1 fixture: القاعدة % مش معلَّمة بتوكن التشغيل ده (العلامة: %) — مفيش كتابة',
      current_database(), coalesce(_marker, 'مفيش');
  end if;
  -- (مراجعة 101) إثبات إن الهدف نفسه اتعمل في التشغيل ده: اللي بيبني القاعدة بيسيب
  -- صف «هدف التشغيل» بالتوكن ووقت الإنشاء جوه القاعدة الجديدة. الصف لازم يكون واحد،
  -- بالتوكن ده، ومكتوب في آخر ١٥ دقيقة — يعني مش صف قديم في قاعدة قديمة.
  if to_regclass('public.w2d1_run_target') is null then
    raise exception 'W2-D1 fixture: مفيش صف هدف تشغيل في القاعدة % — الهدف مش مثبت إنه اتعمل في التشغيل ده', current_database();
  end if;
  declare
    _rows int;
    _fresh boolean;
  begin
    select count(*), bool_and(created_at > now() - interval '15 minutes')
      into _rows, _fresh
      from public.w2d1_run_target where token = _token;
    if _rows <> 1 or _fresh is not true then
      raise exception 'W2-D1 fixture: صف هدف التشغيل مش مطابق (صفوف=%, حديث=%) — مفيش كتابة', _rows, coalesce(_fresh::text, 'NULL');
    end if;
    if not exists (select 1 from public.w2d1_run_target
                    where token = _token and created_at >= pg_postmaster_start_time()) then
      raise exception 'W2-D1 fixture: صف هدف التشغيل مكتوب قبل ما السيرفر يبدأ — مش من التشغيل ده';
    end if;
  end;
end $$;

-- بصمة محتوى الصفوف اللي مش بتاعت التجهيز — بتتقارن بعد الكتابة.
create temp table _w2d1_footprint (tbl text primary key, sig text not null) on commit drop;
insert into _w2d1_footprint(tbl, sig)
select 'invoice_items', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.invoice_items t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'invoices', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.invoices t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'products', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.products t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'customers', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.customers t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'fiscal_periods', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.fiscal_periods t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'user_roles', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.user_roles t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'custom_roles', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.custom_roles t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'user_tenants', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.user_tenants t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'tenants', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.tenants t where id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s
union all select 'auth.users', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from auth.users t where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001')) s
union all select 'profiles', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.profiles t where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001')) s
union all select 'rate_limit_config', coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY')
  from (select t::text as x from public.rate_limit_config t where id <> '66666666-0000-0000-0000-000000000001') s;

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


-- التحقق النهائي: مفيش صف مش بتاع التجهيز اتغيّر (بصمة المحتوى، مش العدد).
do $$
declare r record; _now text;
begin
  for r in select tbl, sig from _w2d1_footprint loop
    _now := case r.tbl
      when 'invoice_items' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.invoice_items t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'invoices' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.invoices t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'products' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.products t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'customers' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.customers t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'fiscal_periods' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.fiscal_periods t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'user_roles' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.user_roles t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'custom_roles' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.custom_roles t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'user_tenants' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.user_tenants t where tenant_id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'tenants' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.tenants t where id not in ('11111111-1111-1111-1111-111111111111','22222222-2222-2222-2222-222222222222')) s)
      when 'auth.users' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from auth.users t where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001')) s)
      when 'profiles' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.profiles t where id not in ('aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000002','bbbbbbbb-0000-0000-0000-000000000001','cccccccc-0000-0000-0000-000000000001')) s)
      when 'rate_limit_config' then (select coalesce(md5(string_agg(x, '|' order by x)), 'EMPTY') from (select t::text as x from public.rate_limit_config t where id <> '66666666-0000-0000-0000-000000000001') s)
    end;
    if _now is distinct from r.sig then
      raise exception 'W2-D1 fixture: محتوى صفوف غير التجهيز في % اتغيّر — المعاملة بترجع', r.tbl;
    end if;
  end loop;
  raise notice 'W2-D1 fixture: الهدف % معلن ومعلَّم بتوكن التشغيل · بصمة صفوف غير التجهيز ما اتغيّرتش في % جدول', current_database(), (select count(*) from _w2d1_footprint);
  -- علامة التشغيل بتتشال بعد ما اتأكدنا منها: مابتفضلش في الشيّمة بعد التجهيز.
  drop table if exists public.w2d1_run_target;
end $$;

commit;
