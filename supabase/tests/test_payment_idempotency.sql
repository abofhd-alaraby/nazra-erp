-- مسبار قديم: بيطبع أعداد ونداءين بيرجعوا null وبيخرج صفر.
-- 2027-01-02: بقى ON_ERROR_STOP on عشان ما يخرجش صفر وهو فاشل، وهو مسجل في registry.json
-- كقياس (class=measurement) بسبب إن الشركة على بناء من الريبو مش بتوصل لكل مفاتيح الترحيل.
-- الشغل الباقي: فيكستشر شركة مجهزة بالكامل، وبعدها تأكيدات: دفعتان بنفس المرجع = دفعة
-- واحدة وقيد واحد، والنداء التاني بيرجع نفس المعرّف — وبعدها يتحول لـclass=gate.
-- معرّفات محجوبة من المستودع العام — قيم وهمية صريحة، تتحدد من الهدف وقت التشغيل
\set ON_ERROR_STOP on
begin;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated"}';
select 'payments_before: ' || count(*)::text from supplier_payments;
select 'journals_before: ' || count(*)::text from journals;
select 'call1: ' || coalesce((select record_supplier_payment(s.id, 100, 'cash', current_date, 'IDEM-TEST-1')::text from suppliers s limit 1), 'null');
select 'call2: ' || coalesce((select record_supplier_payment(s.id, 100, 'cash', current_date, 'IDEM-TEST-1')::text from suppliers s limit 1), 'null');
select 'payments_after: ' || count(*)::text from supplier_payments;
select 'journals_after: ' || count(*)::text from journals;
rollback;
