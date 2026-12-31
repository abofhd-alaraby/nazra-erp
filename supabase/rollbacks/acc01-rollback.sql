-- ACC-01 rollback — يرجّع الأب لـNULL للستة صفوف بالمعرّفات المسجلة.
-- الأصل: parent_id = NULL للستة (اتأكد بالقياس قبل التطبيق).
begin;
update public.chart_of_accounts set parent_id = null, updated_at = now()
 where id in (
   '56c98526-35cf-45f9-83fa-19f30ea9b6c7',  -- 1250 · شركة أولاد الشيخ
   'abffe27e-23be-46e8-965a-08846428a5d2',  -- 1290 · شركة أولاد الشيخ
   '1e99d0a1-726a-4dcf-938c-59bfe5068770',  -- 4120 · شركة أولاد الشيخ
   'c2f4c51a-ab08-44f9-bc96-ce62e0de772b',  -- 1250 · شركة النيل للدواجن
   'fc610f0a-abe7-4f8e-b1d5-34eea2289960',  -- 1290 · شركة النيل للدواجن
   '95dc5b3a-758a-4b3c-83d3-f18cf0eab140'   -- 4120 · شركة النيل للدواجن
 );
commit;
