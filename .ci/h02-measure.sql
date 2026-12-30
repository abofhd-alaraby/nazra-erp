\set ON_ERROR_STOP off
\timing off
create temp table m(seq serial, test text, outcome text, detail text);
grant all on m to public;

-- ===== setup =====
-- users A..F. A is created with the signup trigger ON (gets a company).
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('aaaaaaaa-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000000','h02-signup@t.local', crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"H02 Signup User"}');

alter table auth.users disable trigger user;
insert into auth.users (id, instance_id, email, encrypted_password, email_confirmed_at, created_at, updated_at, aud, role, raw_app_meta_data, raw_user_meta_data)
values
 ('bbbbbbbb-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000000','h02-owner@t.local',   crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner One"}'),
 ('cccccccc-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000000','h02-owner2@t.local',  crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Owner Two"}'),
 ('dddddddd-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000000','h02-unconf@t.local',  crypt('x',gen_salt('bf')), null,  now(), now(),'authenticated','authenticated','{}','{"full_name":"Unconfirmed"}'),
 ('eeeeeeee-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000000','h02-member@t.local',  crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Plain Member"}'),
 ('ffffffff-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000000','h02-admin@t.local',   crypt('x',gen_salt('bf')), now(), now(), now(),'authenticated','authenticated','{}','{"full_name":"Platform Admin"}');
alter table auth.users enable trigger user;

insert into public.platform_admins(user_id, role, is_active) values ('ffffffff-0000-0000-0000-000000000006','super_admin',true);

-- ===== T1: non platform admin calls the wrapper -> must be refused =====
do $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub','eeeeeeee-0000-0000-0000-000000000005', true);
  perform set_config('request.jwt.claims', json_build_object('sub','eeeeeeee-0000-0000-0000-000000000005','role','authenticated')::text, true);
  begin
    r := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H02 Real Co');
    insert into m(test,outcome,detail) values ('T1 non-admin calls wrapper','FAIL-OPEN', coalesce(r::text,''));
  exception when others then
    insert into m(test,outcome,detail) values ('T1 non-admin calls wrapper', case when SQLSTATE='42501' then 'PASS-refused' else 'WRONG-CODE' end, SQLSTATE||' '||SQLERRM);
  end;
end $$;

-- ===== T2: platform admin provisions for himself -> core must refuse =====
do $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  begin
    r := public.platform_provision_tenant_for_owner('ffffffff-0000-0000-0000-000000000006','H02 Self Co');
    insert into m(test,outcome,detail) values ('T2 admin provisions himself','FAIL-OPEN', coalesce(r::text,''));
  exception when others then
    insert into m(test,outcome,detail) values ('T2 admin provisions himself', case when SQLERRM like '%PLATFORM_ADMIN_IS_NOT_A_TENANT%' then 'PASS-refused' else 'WRONG-CODE' end, SQLSTATE||' '||SQLERRM);
  end;
end $$;

-- ===== T3: real provisioning succeeds and is complete =====
do $$
declare r jsonb; tid uuid; v_roles int; v_acc int; v_periods int; v_keys int; v_state text; v_members int;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  begin
    r := public.platform_provision_tenant_for_owner('bbbbbbbb-0000-0000-0000-000000000002','H02 Real Co','Owner One','h02-real',14);
    tid := (r->>'tenant_id')::uuid;
    select count(*) into v_roles from public.custom_roles where tenant_id=tid;
    select count(*) into v_acc from public.chart_of_accounts where tenant_id=tid;
    select count(*) into v_periods from public.fiscal_periods where tenant_id=tid;
    select count(*) into v_keys from public.posting_account_map where tenant_id=tid;
    select count(*) into v_members from public.user_tenants where tenant_id=tid;
    v_state := r->>'subscription';
    insert into m(test,outcome,detail) values ('T3 real provisioning', 
      case when v_roles>=6 and v_acc>=31 and v_periods>=3 and v_keys>=5 and v_members=1 and v_state='trial' then 'PASS' else 'INCOMPLETE' end,
      format('tenant=%s state=%s roles=%s accounts=%s periods=%s posting_keys=%s members=%s', tid, v_state, v_roles, v_acc, v_periods, v_keys, v_members));
  exception when others then
    insert into m(test,outcome,detail) values ('T3 real provisioning','ERROR', SQLSTATE||' '||SQLERRM);
  end;
end $$;

-- ===== T4: same slug again -> refused, no half-written rows =====
do $$
declare r jsonb; before_t int; after_t int; before_u int; after_u int;
begin
  select count(*) into before_t from public.tenants;
  select count(*) into before_u from public.user_tenants;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  begin
    r := public.platform_provision_tenant_for_owner('cccccccc-0000-0000-0000-000000000003','H02 Real Co Two','Owner Two','h02-real',14);
    insert into m(test,outcome,detail) values ('T4 duplicate slug','FAIL-OPEN', coalesce(r::text,''));
  exception when others then
    select count(*) into after_t from public.tenants;
    select count(*) into after_u from public.user_tenants;
    insert into m(test,outcome,detail) values ('T4 duplicate slug',
      case when after_t=before_t and after_u=before_u then 'PASS-refused-clean' else 'REFUSED-BUT-ROWS-LEFT' end,
      format('%s | tenants %s->%s memberships %s->%s', SQLSTATE||' '||left(SQLERRM,120), before_t, after_t, before_u, after_u));
  end;
end $$;

-- ===== T5: candidates =====
do $$
declare n int; names text; cols text;
begin
  perform set_config('request.jwt.claim.sub','eeeeeeee-0000-0000-0000-000000000005', true);
  perform set_config('request.jwt.claims', json_build_object('sub','eeeeeeee-0000-0000-0000-000000000005','role','authenticated')::text, true);
  begin
    select count(*) into n from public.platform_owner_candidates(null, 25);
    insert into m(test,outcome,detail) values ('T5a candidates as non-admin','FAIL-OPEN', 'rows='||n);
  exception when others then
    insert into m(test,outcome,detail) values ('T5a candidates as non-admin', case when SQLSTATE='42501' then 'PASS-refused' else 'WRONG-CODE' end, SQLSTATE||' '||SQLERRM);
  end;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  select count(*), string_agg(email, ',' order by email) into n, names from public.platform_owner_candidates(null, 25);
  insert into m(test,outcome,detail) values ('T5b candidates as admin', 'INFO', 'rows='||n||' emails='||coalesce(names,'-'));
  select count(*) into n from public.platform_owner_candidates('Owner', 25);
  insert into m(test,outcome,detail) values ('T5c candidates search q=Owner','INFO','rows='||n);
  insert into m(test,outcome,detail) values ('T5d limit clamp','INFO',
    (select count(*)::text from public.platform_owner_candidates(null, 999)) || ' rows for _limit=999');
end $$;

-- ===== T6: core guard propagates through the wrapper (unconfirmed email) =====
do $$
declare r jsonb;
begin
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  begin
    r := public.platform_provision_tenant_for_owner('dddddddd-0000-0000-0000-000000000004','H02 Unconfirmed Co');
    insert into m(test,outcome,detail) values ('T6 unconfirmed email','FAIL-OPEN', coalesce(r::text,''));
  exception when others then
    insert into m(test,outcome,detail) values ('T6 unconfirmed email', case when SQLERRM like '%EMAIL_NOT_CONFIRMED%' then 'PASS-refused' else 'WRONG-CODE' end, SQLSTATE||' '||SQLERRM);
  end;
end $$;

-- ===== T7: user created by the signup trigger already owns a company =====
do $$
declare r jsonb; tid uuid;
begin
  select tenant_id into tid from public.user_tenants where user_id='aaaaaaaa-0000-0000-0000-000000000001' limit 1;
  perform set_config('request.jwt.claim.sub','ffffffff-0000-0000-0000-000000000006', true);
  perform set_config('request.jwt.claims', json_build_object('sub','ffffffff-0000-0000-0000-000000000006','role','authenticated')::text, true);
  begin
    r := public.platform_provision_tenant_for_owner('aaaaaaaa-0000-0000-0000-000000000001','H02 Signup Co');
    insert into m(test,outcome,detail) values ('T7 signup user has a company already','FAIL-OPEN', coalesce(r::text,''));
  exception when others then
    insert into m(test,outcome,detail) values ('T7 signup user has a company already','INFO (sequencing)', 'auto tenant='||coalesce(tid::text,'none')||' | '||SQLSTATE||' '||SQLERRM);
  end;
end $$;

-- ===== grants =====
insert into m(test,outcome,detail)
select 'G grants '||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',
       'INFO',
       coalesce((select string_agg(distinct grantee, ',' order by grantee) from information_schema.routine_privileges rp
                  where rp.routine_schema='public' and rp.routine_name=p.proname), 'none')
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname in ('platform_provision_tenant_for_owner','platform_owner_candidates','provision_tenant');

-- ===== does the wrapper duplicate core logic? =====
insert into m(test,outcome,detail)
select 'L wrapper body', 'INFO',
       format('calls_core=%s inserts_tenants=%s security_definer=%s',
              (select (pg_get_functiondef(p.oid) ilike '%provision_tenant_core%')::text from pg_proc p where p.proname='platform_provision_tenant_for_owner'),
              (select (pg_get_functiondef(p.oid) ilike '%insert into public.tenants%')::text from pg_proc p where p.proname='platform_provision_tenant_for_owner'),
              (select p.prosecdef::text from pg_proc p where p.proname='platform_provision_tenant_for_owner'));

select seq, test, outcome, detail from m order by seq;
