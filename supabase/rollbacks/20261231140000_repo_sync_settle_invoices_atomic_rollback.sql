-- 20261231140000_repo_sync_settle_invoices_atomic_rollback.sql
--
-- رجوع `20261231140000_repo_sync_settle_invoices_atomic.sql`: بيشيل الدوال التلاتة اللي الترحيل
-- ده ضافها من الكتالوج المنشور — `settle_invoices_atomic` والمساعدتين
-- `_payment_row_and_journal` و`_assert_cash_register`.
--
-- ============================================================================
-- ترتيب الرجوع إلزامي — والترتيب ده جزء من الملف، مش حاجة تتقرا في مكان تاني:
--
--   ١) ارجع تغيير المكوّن الأول (الكوميت اللي بيخلّي شاشة تسوية الفواتير المتعددة تنادي
--      `settle_invoices_atomic`). المكوّن يرجع لطريقته القديمة: إدخال صف دفع لكل فاتورة.
--   ٢) بعد كده شغّل الملف ده.
--
-- السبب: المكوّن بينادي `settle_invoices_atomic`. لو الدالة اتشالت والمكوّن لسه بيناديها، أول
-- تسوية بترمي 42883 على المستخدم. يعني الرجوع بالترتيب الغلط مش بيرجّعنا لحالة قديمة سليمة —
-- بيكسر الشاشة. الترتيب مش تحسين، هو شرط.
--
-- ونفس الشيء في الاتجاه التاني عند إعادة التطبيق: الترحيل الأول، وبعده المكوّن.
-- ============================================================================
--
-- قبل الحذف بيتأكد إن التلات دوال لسه بنفس البصمات اللي الترحيل ركّبها. أي فرق في البصمة، أو
-- دالة مش موجودة، بيرمي خطأ وبيرجّع المعاملة كلها — مش بيحذف حاجة.
--
-- ملاحظة: `create_payment_posted` مش موجودة في سلسلة ترحيلات الريبو، فهي مش بتستدعي المساعدتين
-- على بناء من الريبو. لو حد ركّبها بعدين، الحذف ده هيسيبها بتنادي دوال مش موجودة.

BEGIN;

DO $$
DECLARE
  v_expect record;
  v_md5 text;
  v_len int;
BEGIN
  RAISE NOTICE 'repo-sync rollback | db=% | user=%', current_database(), current_user;

  FOR v_expect IN
    SELECT * FROM (VALUES
      ('settle_invoices_atomic',   'd8f09e5b4ca49fd46010cd4efe86d2b4', 5387),
      ('_payment_row_and_journal', '7c1a59dca511b9ee5fb942347b676ea3', 2631),
      ('_assert_cash_register',    '39cd73a26e83cb536a48d7df8966aa4f', 792)
    ) AS t(fn, md5, len)
  LOOP
    SELECT md5(pg_get_functiondef(p.oid)), length(pg_get_functiondef(p.oid))
      INTO v_md5, v_len
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = v_expect.fn;

    IF v_md5 IS NULL THEN
      RAISE EXCEPTION 'ROLLBACK_FUNCTION_ABSENT: % مش موجودة — مفيش حاجة تتشال، والترحيل مش مطبّق',
        v_expect.fn;
    END IF;

    IF v_md5 IS DISTINCT FROM v_expect.md5 OR v_len IS DISTINCT FROM v_expect.len THEN
      RAISE EXCEPTION 'ROLLBACK_FINGERPRINT_MISMATCH: % | متوقع % / % | موجود % / %',
        v_expect.fn, v_expect.md5, v_expect.len, v_md5, v_len;
    END IF;

    RAISE NOTICE 'fingerprint ok | % | % | %', v_expect.fn, v_md5, v_len;
  END LOOP;
END $$;

DROP FUNCTION IF EXISTS public.settle_invoices_atomic(jsonb);
DROP FUNCTION IF EXISTS public._payment_row_and_journal(uuid, uuid, numeric, text, date, text, text, uuid);
DROP FUNCTION IF EXISTS public._assert_cash_register(uuid, uuid);

DO $$
DECLARE
  v_left int;
BEGIN
  SELECT count(*) INTO v_left
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname IN ('settle_invoices_atomic','_payment_row_and_journal','_assert_cash_register');

  IF v_left <> 0 THEN
    RAISE EXCEPTION 'ROLLBACK_INCOMPLETE: % دالة لسه موجودة بعد الحذف', v_left;
  END IF;

  RAISE NOTICE 'repo-sync rollback complete | الدوال التلاتة اتشالت';
END $$;

COMMIT;
