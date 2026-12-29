-- =====================================================================
-- MIGRATION (منفصلة عن الحزم) · private.nz_pkg_audit
--
-- جدول تدقيق تستخدمه حزم الإصلاح: كل حزمة تسجّل الحالة السابقة قبل تعديلها،
-- والإرجاع يقرأ آخر صف.
--
-- لماذا private: جدول في public في Supabase بياخد منحًا افتراضية لـ
-- authenticated/anon. وpre_state فيه جرد كل دوال definer ومساراتها، وقابل
-- للكتابة: DELETE منه يمنع الإرجاع، وUPDATE لمسار pg_temp يخلّي الإرجاع
-- يفتح الدالة بدل ما يقفلها.
--
-- قياس قبل الاعتماد (نُفِّذ على النسخة المحلية):
--   · pg_db_role_setting فاضي وpgrst.db_schemas غير مضبوط في القاعدة.
--     المضبوط الحقيقي هو متغير بيئة PostgREST على المنشورة — لازم يتأكد هناك.
--   · ACL سكيما private = postgres=UC, authenticated=U, service_role=U.
--     يعني authenticated عنده USAGE على السكيما، مش محجوب عنها بالكامل.
--     فالسطر اللي بيمنع الوصول هو منح الجدول نفسه: مفيش default ACL للجداول،
--     والجدول بيتعمل بلا منح لأي دور غير المالك. الاختبار الوظيفي في نهاية
--     الملف بيثبت ده بدل ما يفترضه.
--   · وREVOKE صريح تحت، عشان الخاصية تبقى مكتوبة مش مستنتجة من غياب
--     default ACL.
--
-- مبدأ على السكيما: «private» اسم بيوعد أكتر من اللي الـACL بيديه.
--   authenticated عنده USAGE عليها فعلًا. أي جدول جديد يتحط فيها بيرث نفس
--   الافتراض، فالمنح على الجدول نفسه هو اللي بيحمي، مش اسم السكيما.
--
-- الرجوع: **مفيش رجوع، والسبب مكتوب مش مُجمَّل.** حذف الجدول بيمسح سجل كل
--   تطبيق وكل حالة سابقة — يعني بيدمّر دليل الإرجاع نفسه، فأي «رجوع» بيحذف
--   الجدول مش رجوع مكافئ. لو القرار اتلغى، الصح إسقاط الجدول بوعي مع تسجيل
--   القرار ووقته، مش سكربت رجوع بيوهم بالتطابق.
--
-- الملف ميجريشن: بيتنفّذ مرة واحدة. مش فيه IF NOT EXISTS بقصد — لو الجدول
-- موجود بشكل مختلف، الميجريشن لازم يفشل بصوت عالي، مش يعدّي.
-- =====================================================================

-- السكيما أولًا: مقيس إن private موجودة على البناء (٨ جداول · ٢١ دالة) وغير
-- مؤكد على المنشورة. السطر آمن في الحالتين: لو موجودة ما بيعملش حاجة، ولو
-- ناقصة بينشئها بمالكها الافتراضي قبل ما الجدول يتعمل.
CREATE SCHEMA IF NOT EXISTS private;

CREATE TABLE private.nz_pkg_audit (
  id         bigserial   PRIMARY KEY,
  pkg        text        NOT NULL,
  applied_at timestamptz NOT NULL DEFAULT now(),
  pre_state  jsonb
);

COMMENT ON TABLE private.nz_pkg_audit IS
  'سجل تطبيق/إرجاع حزم الإصلاح: الحالة السابقة قبل أي تعديل. تكتبه الحزم، ويقرأه الإرجاع.';

REVOKE ALL ON private.nz_pkg_audit FROM PUBLIC;

DO $rev$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r);
    EXECUTE format('REVOKE ALL ON private.nz_pkg_audit FROM %I', r);
  END LOOP;
END
$rev$;

-- الاختبار الوظيفي: authenticated لازم يُرفض
DO $mig$
DECLARE
  v_err text;
BEGIN
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    -- هوية الاختبار: مش أي insufficient_privilege = نجاح. لازم الرفض يكون صادر
    -- من الدور اللي قصدناه، مش من الجلسة وهي لسه postgres.
    IF current_user <> 'authenticated' THEN
      RAISE EXCEPTION 'MIG_FAIL SET LOCAL ROLE مالوش أثر (current_user=%) — الاختبار مش صالح', current_user;
    END IF;
    EXECUTE 'SELECT count(*) FROM private.nz_pkg_audit';
    RESET ROLE;
    RAISE EXCEPTION 'MIG_FAIL authenticated قدر يقرأ private.nz_pkg_audit';
  EXCEPTION
    WHEN insufficient_privilege THEN
      GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
      RESET ROLE;
      RAISE NOTICE 'MIG_OK authenticated مرفوض: %', v_err;
  END;
  RAISE NOTICE 'MIG_OK private.nz_pkg_audit جاهز';
END
$mig$;
