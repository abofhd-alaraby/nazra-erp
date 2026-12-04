\set ON_ERROR_STOP off
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"52b4cf9a-c07c-41ac-8796-1fe0fe4d0a4e","role":"authenticated"}';
select 'journals_before: ' || count(*)::text from journals where description ilike '%PINV-20261204-0001%';
select 'call1: ' || coalesce(post_purchase_invoice('2860f261-a9b4-4922-b5f8-1e017cbd11e8'::uuid)::text, 'null');
select 'call2: ' || coalesce(post_purchase_invoice('2860f261-a9b4-4922-b5f8-1e017cbd11e8'::uuid)::text, 'null');
select 'journals_after: ' || count(*)::text from journals where description ilike '%PINV-20261204-0001%';
rollback;
