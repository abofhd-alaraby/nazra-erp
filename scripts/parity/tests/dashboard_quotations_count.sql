-- اختبار سلوكي: quotations_count في get_dashboard_overview لازم يساوي COUNT(*) من quotes.
-- المصدر: الكارت في StatsWidget.tsx:113-116 بيفتح /quotations، والراوت
-- src/routes/_app/quotations/index.tsx بيريدايركت لـ/quotes، و/quotes بتقرا quotes.
--
-- العيب اللي بيمنع الاختبار ده: غلاف get_dashboard_overview بينادي
-- _money_impl_get_dashboard_overview، والجسم ده اتجمّد يوم الـRENAME (١٦ ديسمبر)،
-- فبيقرا من quotations (جدول ميت) بدل quotes. النتيجة: العدّاد بيرجع ٠ دايمًا
-- مهما كان فيه عروض أسعار.
--
-- التشغيل: psql -v ON_ERROR_STOP=1 -f scripts/parity/tests/dashboard_quotations_count.sql
-- بينجح لو العدّاد = عدد صفوف quotes للشركة، وبيفشل بغير كده.
begin;

insert into auth.users (id, email) values ('e0000000-0000-0000-0000-0000000000a1','quotations-probe@test.local')
on conflict (id) do nothing;
insert into public.profiles (id, full_name, is_active) values ('e0000000-0000-0000-0000-0000000000a1','probe',true)
on conflict (id) do update set is_active = true;
insert into public.tenants (id, name, slug) values ('e0000000-0000-0000-0000-0000000000b1','quotations probe','quotations-probe')
on conflict (id) do nothing;
insert into public.user_tenants (user_id, tenant_id, role, is_default) values ('e0000000-0000-0000-0000-0000000000a1','e0000000-0000-0000-0000-0000000000b1','admin',true)
on conflict do nothing;
insert into public.user_roles (user_id, tenant_id, role) values ('e0000000-0000-0000-0000-0000000000a1','e0000000-0000-0000-0000-0000000000b1','admin')
on conflict do nothing;
insert into public.customers (id, tenant_id, name) values ('e0000000-0000-0000-0000-0000000000c1','e0000000-0000-0000-0000-0000000000b1','probe customer')
on conflict (id) do nothing;
-- صف في quotes (مصدر /quotes، اللي /quotations بيريدايركت عليه) وصف في quotations
-- (الجدول القديم) — الاختبار بيتأكد إن العدّاد بيتبع مصدر الصفحة مش الجدول القديم.
insert into public.quotes (tenant_id, quote_number, customer_id, quote_date, valid_until, status, subtotal, discount_amount, tax_amount, total_amount)
values ('e0000000-0000-0000-0000-0000000000b1','Q-PROBE-1','e0000000-0000-0000-0000-0000000000c1', CURRENT_DATE, CURRENT_DATE+30, 'draft', 100, 0, 0, 100)
on conflict do nothing;
insert into public.quotations (tenant_id, quotation_number, customer_id, status, subtotal, total_amount)
values ('e0000000-0000-0000-0000-0000000000b1','QT-PROBE-1','e0000000-0000-0000-0000-0000000000c1','draft',50,50)
on conflict do nothing;

set local request.jwt.claims = '{"sub":"e0000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

do $$
declare
  v_reported bigint;
  v_real     bigint;
begin
  select (public.get_dashboard_overview() ->> 'quotations_count')::bigint into v_reported;
  select count(*) into v_real from public.quotes where tenant_id = 'e0000000-0000-0000-0000-0000000000b1';
  if v_real = 0 then
    raise exception 'TEST SETUP: مفيش عروض أسعار في الشركة، الاختبار مش بيقيس حاجة';
  end if;
  if v_reported is distinct from v_real then
    raise exception 'DASHBOARD_QUOTATIONS_COUNT: get_dashboard_overview رجّع % والمصدر quotes فيه %', v_reported, v_real;
  end if;
  raise notice 'OK: quotations_count = % = COUNT(*) من quotes', v_reported;
end $$;

rollback;
