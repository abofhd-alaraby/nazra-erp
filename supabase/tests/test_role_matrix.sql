-- معرّفات محجوبة من المستودع العام — قيم وهمية صريحة، تتحدد من الهدف وقت التشغيل
\set ON_ERROR_STOP off
-- Role matrix on data access: same tenant, different roles.
\echo '=== admin'
begin; set local role authenticated; set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated"}';
select 'customers='||(select count(*) from customers)::text||' invoices='||(select count(*) from invoices)::text||' journals='||(select count(*) from journals)::text||' suppliers='||(select count(*) from suppliers)::text||' expenses='||(select count(*) from expenses)::text;
rollback;

\echo '=== accountant'
begin; set local role authenticated; set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000003","role":"authenticated"}';
select 'customers='||(select count(*) from customers)::text||' invoices='||(select count(*) from invoices)::text||' journals='||(select count(*) from journals)::text||' suppliers='||(select count(*) from suppliers)::text||' expenses='||(select count(*) from expenses)::text;
select 'tenant='||coalesce(get_current_tenant()::text,'null');
rollback;

\echo '=== sales'
begin; set local role authenticated; set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated"}';
select 'customers='||(select count(*) from customers)::text||' invoices='||(select count(*) from invoices)::text||' journals='||(select count(*) from journals)::text||' suppliers='||(select count(*) from suppliers)::text||' expenses='||(select count(*) from expenses)::text;
select 'tenant='||coalesce(get_current_tenant()::text,'null');
rollback;
