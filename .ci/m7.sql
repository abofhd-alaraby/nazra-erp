\set ON_ERROR_STOP off
create temp table r(seq serial, test text, expected text, actual text, ok boolean);
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h10-admin@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Platform Admin"}'),
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h10-owner@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}'),
 ('cccccccc-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000000','h10-owner2@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner Two"}');
insert into public.platform_admins(user_id, role, is_active) values ('ffffffff-0000-0000-0000-000000000006','super_admin',true);
do $$
declare _j jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  _j := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H10 Co A','Owner One','h10-a',14);
  _j := public.platform_provision_tenant_for_owner('cccccccc-0000-0000-0000-000000000003','H10 Co B','Owner Two','h10-b',14);
end $$;

-- ===== check_financial_limit سلوك =====
do $$
declare _b boolean; _t1 uuid; _t2 uuid; _msg text;
begin
  select tenant_id into _t1 from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  select tenant_id into _t2 from public.user_tenants where user_id='cccccccc-0000-0000-0000-000000000003';
  perform set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002', true);
  perform set_config('request.jwt.claims', json_build_object('sub','bbbbbbbb-0000-0000-0000-000000000002','role','authenticated')::text, true);

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002','not_a_limit',10) into _b;
    insert into r(test,expected,actual,ok) values ('UNKNOWN_LIMIT_TYPE يرمي','استثناء', 'رجّع '||coalesce(_b::text,'null'), false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('UNKNOWN_LIMIT_TYPE يرمي','استثناء', left(_msg,70), _msg like '%UNKNOWN_LIMIT_TYPE%');
  end;

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', _t2, 'invoice', 10) into _b;
    insert into r(test,expected,actual,ok) values ('_tenant مختلف عن الجلسة مرفوض','استثناء','رجّع '||coalesce(_b::text,'null'), false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('_tenant مختلف عن الجلسة مرفوض','استثناء', left(_msg,70), _msg not like '%null%' and _msg <> '');
  end;

  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002','invoice',10) into _b;
    insert into r(test,expected,actual,ok) values ('النسخة 3-باراميتر بترمي AMBIGUOUS_TENANT','AMBIGUOUS_TENANT','رجّع '||coalesce(_b::text,'null'), false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('النسخة 3-باراميتر بترمي AMBIGUOUS_TENANT','AMBIGUOUS_TENANT', left(_msg,70), _msg like '%AMBIGUOUS_TENANT%');
  end;
end $$;

-- مستخدم موقوف
do $$
declare _b boolean; _msg text; _t1 uuid;
begin
  select tenant_id into _t1 from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  perform set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002', true);
  perform set_config('request.jwt.claims', json_build_object('sub','bbbbbbbb-0000-0000-0000-000000000002','role','authenticated')::text, true);
  update public.profiles set is_active = false where id='bbbbbbbb-0000-0000-0000-000000000002';
  begin
    select public.check_financial_limit('bbbbbbbb-0000-0000-0000-000000000002', _t1, 'invoice', 10) into _b;
    insert into r(test,expected,actual,ok) values ('مستخدم موقوف مرفوض','استثناء','رجّع '||coalesce(_b::text,'null'), false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('مستخدم موقوف مرفوض','استثناء', left(_msg,70), _msg like '%INACTIVE%' or _msg like '%ACCOUNT_INACTIVE%' or _msg like '%PERMISSION%');
  end;
  update public.profiles set is_active = true where id='bbbbbbbb-0000-0000-0000-000000000002';
end $$;

-- ===== عزل الكتابة: جلسة شركة أ تعدّل صفوف شركة ب =====
do $$
declare _admin uuid := 'ffffffff-0000-0000-0000-000000000006'; _t2 uuid; _n int; _msg text;
begin
  select tenant_id into _t2 from public.user_tenants where user_id='cccccccc-0000-0000-0000-000000000003';
  perform set_config('request.jwt.claim.sub', _admin::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',_admin,'role','authenticated')::text, true);
  perform public.platform_enter_tenant((select tenant_id from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002'));
  begin
    update public.customers set name = name where tenant_id = _t2;
    get diagnostics _n = row_count;
    insert into r(test,expected,actual,ok) values ('جلسة أ تعدّل صفوف ب','استثناء أو 0 صف', _n||' صف', _n=0);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('جلسة أ تعدّل صفوف ب','استثناء أو 0 صف', left(_msg,70), true);
  end;
  perform public.platform_leave_tenant();
end $$;

-- ===== الأرشفة بتقفل الجلسة =====
do $$
declare _admin uuid := 'ffffffff-0000-0000-0000-000000000006'; _t1 uuid; _v uuid; _msg text; _sess int;
begin
  select tenant_id into _t1 from public.user_tenants where user_id='bbbbbbbb-0000-0000-0000-000000000002';
  perform set_config('request.jwt.claim.sub', _admin::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',_admin,'role','authenticated')::text, true);
  perform public.platform_enter_tenant(_t1);
  perform public.platform_archive_tenant(_t1, 'H10 Co A');
  select public.get_current_tenant() into _v;
  insert into r(test,expected,actual,ok) values ('بعد الأرشفة: get_current_tenant()','null', coalesce(_v::text,'null'), _v is null);
  select count(*) into _sess from public.platform_tenant_sessions where tenant_id=_t1;
  insert into r(test,expected,actual,ok) values ('بعد الأرشفة: صفوف الجلسة على الشركة','0', _sess::text, _sess=0);
  begin
    perform public.platform_enter_tenant(_t1);
    insert into r(test,expected,actual,ok) values ('دخول شركة مؤرشفة مرفوض','TENANT_ARCHIVED','مرّ',false);
  exception when others then
    get stacked diagnostics _msg = message_text;
    insert into r(test,expected,actual,ok) values ('دخول شركة مؤرشفة مرفوض','TENANT_ARCHIVED', left(_msg,70), _msg like '%TENANT_ARCHIVED%');
  end;
end $$;

select seq as "#", test as "الفحص", expected as "المتوقع", actual as "اللي حصل",
       case when ok then 'نجح' else 'فشل' end as "النتيجة" from r order by seq;
