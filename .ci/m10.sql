\set ON_ERROR_STOP off
create temp table r(seq serial, test text, expected text, actual text, ok boolean);
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h13-admin@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Super Admin"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h13-owner@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}');
insert into public.platform_admins(user_id, role, is_active) values ('ffffffff-0000-0000-0000-000000000006','super_admin',true);
do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H13 Co','Owner One','h13-co',14);
end $$;
do $$
declare _b boolean; _msg text; _t uuid;
begin
  select tenant_id into _t from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  perform set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002', true);
  perform set_config('request.jwt.claims', json_build_object('sub','bbbbbbbb-0000-0000-0000-000000000002','role','authenticated')::text, true);

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', _t, 'invoice', 100) into _b;
    insert into r(test,expected,actual,ok) values ('الرباعي','بلا استثناء',coalesce(_b::text,'null'),true);
  exception when others then get stacked diagnostics _msg=message_text;
    insert into r(test,expected,actual,ok) values ('الرباعي','بلا استثناء','استثناء: '||left(_msg,70),false); end;

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', 'invoice', 100) into _b;
    insert into r(test,expected,actual,ok) values ('الثلاثي','بلا استثناء',coalesce(_b::text,'null'),true);
  exception when others then get stacked diagnostics _msg=message_text;
    insert into r(test,expected,actual,ok) values ('الثلاثي','بلا استثناء','استثناء: '||left(_msg,70),false); end;

  begin
    select public.check_financial_limit(auth.uid(), 'invoice', 0) into _b;
    insert into r(test,expected,actual,ok) values ('شكل 20260203052132','بلا استثناء',coalesce(_b::text,'null'),true);
  exception when others then get stacked diagnostics _msg=message_text;
    insert into r(test,expected,actual,ok) values ('شكل 20260203052132','بلا استثناء','استثناء: '||left(_msg,70),false); end;

  begin
    select public.check_financial_limit(auth.uid(), 'invoice_amount', 0) into _b;
    insert into r(test,expected,actual,ok) values ('نوع invoice_amount','بلا استثناء',coalesce(_b::text,'null'),true);
  exception when others then get stacked diagnostics _msg=message_text;
    insert into r(test,expected,actual,ok) values ('نوع invoice_amount','بلا استثناء','استثناء: '||left(_msg,70),false); end;
end $$;
insert into r(test,expected,actual,ok)
select 'user_limit_overrides عمود = 11', '11',
       (select count(*)::text from information_schema.columns where table_schema='public' and table_name='user_limit_overrides'),
       (select count(*)=11 from information_schema.columns where table_schema='public' and table_name='user_limit_overrides');
insert into r(test,expected,actual,ok)
select 'suspended_at + cleared_at موجودين', '2',
       (select count(*)::text from information_schema.columns where table_schema='public' and table_name='user_limit_overrides' and column_name in ('suspended_at','cleared_at')),
       (select count(*)=2 from information_schema.columns where table_schema='public' and table_name='user_limit_overrides' and column_name in ('suspended_at','cleared_at'));
select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة" from r order by seq;
