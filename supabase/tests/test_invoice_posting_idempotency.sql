-- معرّفات محجوبة من المستودع العام — قيم وهمية صريحة، تتحدد من الهدف وقت التشغيل
\set ON_ERROR_STOP off
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000002","role":"authenticated"}';
select 'journals_before: ' || count(*)::text from journals where description ilike '%PINV-20261204-0001%';
select 'call1: ' || coalesce(post_purchase_invoice('00000000-0000-4000-8000-000000000001'::uuid)::text, 'null');
select 'call2: ' || coalesce(post_purchase_invoice('00000000-0000-4000-8000-000000000001'::uuid)::text, 'null');
select 'journals_after: ' || count(*)::text from journals where description ilike '%PINV-20261204-0001%';
rollback;
