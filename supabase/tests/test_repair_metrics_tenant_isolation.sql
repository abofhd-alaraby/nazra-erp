-- test_repair_metrics_tenant_isolation.sql
-- هل repair_metrics() بتسرّب صفوف شركة لشركة تانية؟ بجلسة authenticated حقيقية، مش postgres.
-- تلات حالات: (١) النص كما هو · (٢) الدالة محوّلة SECURITY DEFINER جوّه المعاملة — الفلتر لازم يمسك
-- برضه، وده اللي بيثبت إن الحماية مش معتمدة على RLS لوحدها · (٣) service_role بلا هوية.
-- المتوقع: أدمن أ يشوف شركة أ بس (١ مستأجر) في الحالتين الأولى والتانية · service_role يشوف الكل.
-- ملاحظة: على بناء محلي ممكن تحتاج grant usage on schema auth to authenticated قبل التشغيل.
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
set local role authenticated;
select 'invoker/أدمن أ' as حالة,
       (select count(distinct tenant_id) from public.repair_metrics()) as مستأجرين,
       (select count(*) from public.repair_metrics()) as صفوف;
reset role;

-- الاختبار الحاسم: نحوّلها SECURITY DEFINER جوّه المعاملة. بالنص المنشورة (بلا فلتر) كانت هتسرّب شركة ب.
alter function public.repair_metrics() security definer;
set local role authenticated;
select 'secdef/أدمن أ' as حالة,
       (select count(distinct tenant_id) from public.repair_metrics()) as مستأجرين,
       (select count(*) from public.repair_metrics()) as صفوف;
reset role;

-- مسار الخدمة: بلا هوية، get_current_tenant() بترجّع null، فالمفروض يشوف الشركتين
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select set_config('request.jwt.claim.sub','',true);
set local role service_role;
select 'service_role' as حالة,
       (select count(distinct tenant_id) from public.repair_metrics()) as مستأجرين,
       (select count(*) from public.repair_metrics()) as صفوف;
reset role;
rollback;
