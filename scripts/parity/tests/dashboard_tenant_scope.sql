-- اختبار سلوكي: نطاق الشركة في get_dashboard_overview — البنود والمنتجات.
--
-- الفكرة: الأرقام اللي بتتحسب من invoice_items لازم تتحسب على صفوف الشركة النشطة بس.
-- الاختبار بيزوّد صف في شركة تانية ويقارن: الأرقام لازم تفضل زي ما هي.
-- وبعدين بيزوّد بند في شركتي بيشاور على منتج شركة تانية: حقول الهامش تتحجب (NULL)
-- بدل ما تتحسب على بيانات مش بتاعتي.
--
-- التشغيل: psql -v ON_ERROR_STOP=1 -f scripts/parity/tests/dashboard_tenant_scope.sql
-- محلي بس: أي اتصال بعنوان عام بيترفض قبل أي تعديل بيانات.
do $$
declare _addr inet := inet_server_addr();
begin
  if _addr is not null and not (
       _addr << inet '127.0.0.0/8' or _addr << inet '10.0.0.0/8'
    or _addr << inet '172.16.0.0/12' or _addr << inet '192.168.0.0/16'
    or _addr = '::1'::inet) then
    raise exception 'dashboard_tenant_scope: اتصال بعنوان عام (%) — مفيش تعديل بيانات', _addr;
  end if;
end $$;

begin;

insert into public.tenants(id,name,slug,is_active) values
 ('d1000000-0000-0000-0000-0000000000a1','نطاق أ','scope-a',true),
 ('d1000000-0000-0000-0000-0000000000b2','نطاق ب','scope-b',true) on conflict (id) do nothing;
insert into public.products(id,name,tenant_id,is_active) values
 ('d1000000-0000-0000-0000-0000000000c1','صنف أ','d1000000-0000-0000-0000-0000000000a1',true),
 ('d1000000-0000-0000-0000-0000000000c2','صنف ب','d1000000-0000-0000-0000-0000000000b2',true) on conflict (id) do nothing;
insert into public.customers(id,name,tenant_id,is_active) values
 ('d1000000-0000-0000-0000-0000000000d1','عميل أ','d1000000-0000-0000-0000-0000000000a1',true),
 ('d1000000-0000-0000-0000-0000000000d2','عميل ب','d1000000-0000-0000-0000-0000000000b2',true) on conflict (id) do nothing;
insert into public.invoices(id,invoice_number,status,approval_status,tenant_id,total_amount,subtotal,customer_id) values
 ('d1000000-0000-0000-0000-0000000000e1','SCOPE-A-1','pending','pending','d1000000-0000-0000-0000-0000000000a1',100,100,'d1000000-0000-0000-0000-0000000000d1'),
 ('d1000000-0000-0000-0000-0000000000e2','SCOPE-B-1','pending','pending','d1000000-0000-0000-0000-0000000000b2',5000,5000,'d1000000-0000-0000-0000-0000000000d2') on conflict (id) do nothing;
insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id) values
 ('d1000000-0000-0000-0000-0000000000f1','d1000000-0000-0000-0000-0000000000e1','d1000000-0000-0000-0000-0000000000c1',1,100,100,'d1000000-0000-0000-0000-0000000000a1') on conflict (id) do nothing;
insert into auth.users(id,email) values ('d1000000-0000-0000-0000-000000000001','scope-admin@test.local') on conflict (id) do nothing;
insert into public.profiles(id,full_name,is_active) values ('d1000000-0000-0000-0000-000000000001','scope admin',true) on conflict (id) do update set is_active = true;
insert into public.user_tenants(user_id,tenant_id,role,is_default) values
 ('d1000000-0000-0000-0000-000000000001','d1000000-0000-0000-0000-0000000000a1','admin',true) on conflict do nothing;
insert into public.user_roles(user_id,tenant_id,role) values
 ('d1000000-0000-0000-0000-000000000001','d1000000-0000-0000-0000-0000000000a1','admin') on conflict do nothing;

-- الاعتماد بيتطلب هوية مستخدم (تريجر APPROVAL_PERMISSION_REQUIRED)، فبيتعمل بعد المستخدم.
-- الاعتماد بيتطلب هوية مستخدم (تريجر APPROVAL_PERMISSION_REQUIRED)، والتريجرات نفسها
-- مش موضوع الاختبار — فالتحديث بيتم بلا تريجرات جوه المعاملة وبس.
set local session_replication_role = replica;
update public.invoices set status='approved', approval_status='approved' where id='d1000000-0000-0000-0000-0000000000e1';
set local session_replication_role = origin;

do $$
declare
  v_a1 jsonb; v_a2 jsonb; v_a3 jsonb;
  v_tenant text;
begin
  if to_regprocedure('public.get_dashboard_overview()') is null then
    raise notice 'SKIP: get_dashboard_overview مش موجود في البناء';
    return;
  end if;
  set local request.jwt.claims = '{"sub":"d1000000-0000-0000-0000-000000000001","role":"authenticated"}';

  v_a1 := public.get_dashboard_overview();
  v_tenant := v_a1 #>> '{tenant,id}';
  if v_tenant is distinct from 'd1000000-0000-0000-0000-0000000000a1' then
    raise exception 'SCOPE_TENANT (%): اللوحة مارجعتش شركة المستخدم', coalesce(v_tenant,'-');
  end if;

  -- ١) صف في شركة تانية: الأرقام مابتتغيّرش
  insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id)
  values ('d1000000-0000-0000-0000-0000000000f2','d1000000-0000-0000-0000-0000000000e2','d1000000-0000-0000-0000-0000000000c2',1,5000,5000,'d1000000-0000-0000-0000-0000000000b2');
  v_a2 := public.get_dashboard_overview();
  if (v_a2 ->> 'gross_margin_value') is distinct from (v_a1 ->> 'gross_margin_value') then
    raise exception 'SCOPE_LEAK_MARGIN: بند شركة تانية غيّر الهامش (% → %)', v_a1 ->> 'gross_margin_value', v_a2 ->> 'gross_margin_value';
  end if;
  if (v_a2 ->> 'invoices_count') is distinct from (v_a1 ->> 'invoices_count') then
    raise exception 'SCOPE_LEAK_COUNT: بند شركة تانية غيّر عدّاد الفواتير';
  end if;

  -- ٢) بند في شركتي بيشاور على منتج شركة تانية: الهامش يتحجب، واللوحة تفضل ترجع.
  -- البند بيتضاف بلا تريجرات: تريجر البنود بيرجّع الفاتورة لحالة "مش معتمدة"
  -- لحظة إضافة بند، وساعتها الفاتورة بتخرج من مجموعة صفوف الهامش والاختبار
  -- بيقيس مجموعة فاضية (0.00) بدل ما يقيس بندًا جوّه المجموعة.
  set local session_replication_role = replica;
  insert into public.invoice_items(id,invoice_id,product_id,quantity,unit_price,total_price,tenant_id)
  values ('d1000000-0000-0000-0000-0000000000f3','d1000000-0000-0000-0000-0000000000e1','d1000000-0000-0000-0000-0000000000c2',1,100,100,'d1000000-0000-0000-0000-0000000000a1');
  set local session_replication_role = origin;
  v_a3 := public.get_dashboard_overview();
  if (v_a3 ->> 'gross_margin_value') is not null then
    raise exception 'SCOPE_CROSS_TENANT_MARGIN: بند على منتج شركة تانية والهامش لسه رقم (%)', v_a3 ->> 'gross_margin_value';
  end if;
  if (v_a3 ->> 'error') is not null then
    raise exception 'SCOPE_HARD_FAIL: اللوحة رجعت خطأ بدل حجب الحقول (%)', v_a3 ->> 'error';
  end if;

  raise notice 'OK: نطاق الشركة سليم — صف شركة تانية ماغيّرش الأرقام، والبند المختلط حجب الهامش واللوحة رجعت';
end $$;

rollback;
