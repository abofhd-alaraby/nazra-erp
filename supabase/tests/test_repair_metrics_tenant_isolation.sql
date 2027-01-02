-- test_repair_metrics_tenant_isolation.sql
-- هل repair_metrics() بتسرّب صفوف شركة لشركة تانية؟ بتتنفّذ بجلسة authenticated حقيقية،
-- مش بصلاحية postgres، لأن الحماية كلها RLS على chart_of_accounts وjournal_entries.
-- المتوقع: مستخدم أدمن في شركة أ بس يشوف tenant_id واحد (أ) · والمستخدم بلا دور يشوف صفر صفوف.
-- ملاحظة: على بناء محلي ممكن تحتاج grant usage on schema auth to authenticated قبل التشغيل.
-- التشغيل: psql -d <db> -f supabase/tests/test_repair_metrics_tenant_isolation.sql
begin;
select set_config('request.headers','{}',true), set_config('request.jwt.claims','{"role":"authenticated"}',true);
do $$
declare
  u1 uuid := 'b0000000-0000-0000-0000-00000000000a';
  u2 uuid := 'b0000000-0000-0000-0000-00000000000b';
  a uuid := 'c0000000-0000-0000-0000-0000000000a1';
  b uuid := 'c0000000-0000-0000-0000-0000000000b1';
  acc uuid; acc2 uuid; j uuid; v numeric; t uuid; fp uuid;
begin
  insert into auth.users(id, email, email_confirmed_at) values (u1,'a@x.test',now()),(u2,'b@x.test',now()) on conflict (id) do nothing;
  insert into public.tenants(id,name,slug) values (a,'شركة أ','co-a'),(b,'شركة ب','co-b') on conflict (id) do nothing;
  insert into public.profiles(id,full_name,is_active) values (u1,'مستخدم أ',true),(u2,'مستخدم ب',true) on conflict (id) do update set is_active=true;
  insert into public.user_tenants(user_id,tenant_id,role,is_default) values (u1,a,'owner',true),(u2,b,'owner',true) on conflict do nothing;
  insert into public.user_roles(user_id,tenant_id,role) values (u1,a,'admin'),(u2,b,'admin') on conflict do nothing;
  for i in 1..2 loop
    t := case when i=1 then a else b end; v := i*100;
    insert into public.chart_of_accounts(tenant_id,code,name,account_type,normal_balance) values
      (t,'1110','خزنة '||i,'asset','debit'), (t,'4110','إيراد '||i,'revenue','credit');
    select id into acc from public.chart_of_accounts where tenant_id=t and code='1110';
    select id into acc2 from public.chart_of_accounts where tenant_id=t and code='4110';
    select id into fp from public.fiscal_periods where tenant_id=t and current_date between start_date and end_date limit 1;
    if fp is null then insert into public.fiscal_periods(tenant_id,name,start_date,end_date,status) values (t,'سنة '||i,date_trunc('year',current_date)::date,(date_trunc('year',current_date)+interval '1 year - 1 day')::date,'open') returning id into fp; end if;
    insert into public.journals(tenant_id, fiscal_period_id, journal_date, description, is_posted) values (t, fp, current_date, 'قيد اختبار', true) returning id into j;
    insert into public.journal_entries(tenant_id, journal_id, account_id, debit_amount, credit_amount, line_number) values
      (t, j, acc, v, 0, 1), (t, j, acc2, 0, v, 2);
  end loop;
  raise notice 'قيود: أ=% ب=%', (select count(*) from public.journals where tenant_id=a), (select count(*) from public.journals where tenant_id=b);
  perform set_config('request.jwt.claim.sub', u1::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',u1,'role','authenticated')::text, true);
  raise notice 'بروفايل أ: % | is_active_member=%', (select is_active from public.profiles where id=u1), public.is_active_member(u1);
  perform set_config('request.jwt.claim.sub', u1::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub',u1,'role','authenticated')::text, true);
end $$;

grant usage on schema auth to authenticated;
grant execute on function auth.uid() to authenticated;
set local role authenticated;
select auth.uid() as who,
       (select count(distinct tenant_id) from public.repair_metrics()) as tenants_seen,
       (select count(*) from public.repair_metrics()) as rows_seen,
       (select string_agg(distinct tenant_id::text, ',') from public.repair_metrics()) as tenant_ids,
       (select string_agg(tenant_id::text||'='||value, ' · ') from public.repair_metrics() where metric='gl_cash') as gl_cash;
reset role;
rollback;
