\set ON_ERROR_STOP off
create temp table r(seq serial, test text, expected text, actual text, ok boolean);
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h12-admin@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Super Admin"}'),
 ('99999999-0000-0000-0000-000000000009','00000000-0000-0000-0000-000000000000','h12-support@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Support Admin"}'),
 ('88888888-0000-0000-0000-000000000008','00000000-0000-0000-0000-000000000000','h12-billing@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Billing Admin"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h12-owner@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}');
insert into public.platform_admins(user_id, role, is_active) values
 ('ffffffff-0000-0000-0000-000000000006','super_admin',true),
 ('99999999-0000-0000-0000-000000000009','support',true),
 ('88888888-0000-0000-0000-000000000008','billing',true);
do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H12 Co','Owner One','h12-co',14);
end $$;

-- (3) is_platform_owner
do $$
declare _t uuid; _j jsonb; _msg text;
begin
  select tenant_id into _t from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  perform set_config('request.jwt.claim.sub','99999999-0000-0000-0000-000000000009', true);
  perform set_config('request.jwt.claims', json_build_object('sub','99999999-0000-0000-0000-000000000009','role','authenticated')::text, true);
  begin
    _j := public.platform_enter_tenant(_t);
    insert into r(test,expected,actual,ok) values ('support: دخول جلسة','مرفوض','مرّ',false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('support: دخول جلسة','مرفوض',left(_msg,60),true);
  end;
  perform set_config('request.jwt.claim.sub','88888888-0000-0000-0000-000000000008', true);
  perform set_config('request.jwt.claims', json_build_object('sub','88888888-0000-0000-0000-000000000008','role','authenticated')::text, true);
  begin
    _j := public.platform_enter_tenant(_t);
    insert into r(test,expected,actual,ok) values ('billing: دخول جلسة','مرفوض','مرّ',false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('billing: دخول جلسة','مرفوض',left(_msg,60),true);
  end;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  begin
    _j := public.platform_enter_tenant(_t);
    insert into r(test,expected,actual,ok) values ('super_admin: دخول جلسة','ينجح',coalesce(_j->>'company','-'),(_j->>'tenant_id')=_t::text);
    perform public.platform_leave_tenant();
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('super_admin: دخول جلسة','ينجح',left(_msg,60),false);
  end;
end $$;

-- (4) check_financial_limit سلوك
do $$
declare _t uuid; _b boolean; _msg text;
begin
  select tenant_id into _t from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  perform set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002', true);
  perform set_config('request.jwt.claims', json_build_object('sub','bbbbbbbb-0000-0000-0000-000000000002','role','authenticated')::text, true);

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', _t, 'invoice', null) into _b;
    insert into r(test,expected,actual,ok) values ('_amount = null','false',coalesce(_b::text,'null'),_b is false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('_amount = null','false','استثناء: '||left(_msg,60),false);
  end;

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', _t, 'weird_type', 10) into _b;
    insert into r(test,expected,actual,ok) values ('نوع مش معروف','يرمي UNKNOWN_LIMIT_TYPE','رجّع '||coalesce(_b::text,'null'),false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('نوع مش معروف','يرمي UNKNOWN_LIMIT_TYPE',left(_msg,60),_msg like '%UNKNOWN_LIMIT_TYPE%');
  end;

  begin
    select public.check_financial_limit('ffffffff-0000-0000-0000-000000000006', _t, 'invoice', 10) into _b;
    insert into r(test,expected,actual,ok) values ('_user_id مختلف عن auth.uid()','PERMISSION_DENIED','رجّع '||coalesce(_b::text,'null'),false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('_user_id مختلف عن auth.uid()','PERMISSION_DENIED',left(_msg,60),_msg like '%PERMISSION_DENIED%');
  end;

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', _t, 'invoice', 100) into _b;
    insert into r(test,expected,actual,ok) values ('نداء سليم (الرباعي)','بلا استثناء',coalesce(_b::text,'null'),true);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('نداء سليم (الرباعي)','بلا استثناء','استثناء: '||left(_msg,70),false);
  end;

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', 'invoice', 100) into _b;
    insert into r(test,expected,actual,ok) values ('الثلاثي بيفوّض للرباعي','بلا استثناء',coalesce(_b::text,'null'),true);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('الثلاثي بيفوّض للرباعي','بلا استثناء','استثناء: '||left(_msg,70),false);
  end;
end $$;

-- (5) مسار حقيقي: نداء الدالة زي ما الريبو بيناديها
do $$
declare _b boolean; _msg text;
begin
  perform set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002', true);
  perform set_config('request.jwt.claims', json_build_object('sub','bbbbbbbb-0000-0000-0000-000000000002','role','authenticated')::text, true);
  begin
    select public.check_financial_limit(auth.uid(), 'invoice', 0) into _b;
    insert into r(test,expected,actual,ok) values ('نداء بالشكل اللي الريبو بيستخدمه','بلا استثناء',coalesce(_b::text,'null'),true);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('نداء بالشكل اللي الريبو بيستخدمه','بلا استثناء','استثناء: '||left(_msg,70),false);
  end;
end $$;

select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة" from r order by seq;
