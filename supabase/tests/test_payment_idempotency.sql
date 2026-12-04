\set ON_ERROR_STOP off
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"52b4cf9a-c07c-41ac-8796-1fe0fe4d0a4e","role":"authenticated"}';
select 'payments_before: ' || count(*)::text from supplier_payments;
select 'journals_before: ' || count(*)::text from journals;
select 'call1: ' || coalesce((select record_supplier_payment(s.id, 100, 'cash', current_date, 'IDEM-TEST-1')::text from suppliers s limit 1), 'null');
select 'call2: ' || coalesce((select record_supplier_payment(s.id, 100, 'cash', current_date, 'IDEM-TEST-1')::text from suppliers s limit 1), 'null');
select 'payments_after: ' || count(*)::text from supplier_payments;
select 'journals_after: ' || count(*)::text from journals;
rollback;
