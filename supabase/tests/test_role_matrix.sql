\set ON_ERROR_STOP off
-- Role matrix on data access: same tenant, different roles.
\echo '=== admin'
begin; set local role authenticated; set local request.jwt.claims = '{"sub":"52b4cf9a-c07c-41ac-8796-1fe0fe4d0a4e","role":"authenticated"}';
select 'customers='||(select count(*) from customers)::text||' invoices='||(select count(*) from invoices)::text||' journals='||(select count(*) from journals)::text||' suppliers='||(select count(*) from suppliers)::text||' expenses='||(select count(*) from expenses)::text;
rollback;

\echo '=== accountant'
begin; set local role authenticated; set local request.jwt.claims = '{"sub":"61f80fbb-3081-4a56-8a67-5c246efb2721","role":"authenticated"}';
select 'customers='||(select count(*) from customers)::text||' invoices='||(select count(*) from invoices)::text||' journals='||(select count(*) from journals)::text||' suppliers='||(select count(*) from suppliers)::text||' expenses='||(select count(*) from expenses)::text;
select 'tenant='||coalesce(get_current_tenant()::text,'null');
rollback;

\echo '=== sales'
begin; set local role authenticated; set local request.jwt.claims = '{"sub":"342bf2d6-cc17-4fec-b27f-e83c767912ea","role":"authenticated"}';
select 'customers='||(select count(*) from customers)::text||' invoices='||(select count(*) from invoices)::text||' journals='||(select count(*) from journals)::text||' suppliers='||(select count(*) from suppliers)::text||' expenses='||(select count(*) from expenses)::text;
select 'tenant='||coalesce(get_current_tenant()::text,'null');
rollback;
