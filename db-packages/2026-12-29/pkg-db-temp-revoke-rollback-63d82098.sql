-- =====================================================================
-- pkg-db-temp-revoke · ROLLBACK
-- يقرأ آخر حالة سابقة من private.nz_pkg_audit ويرجّع منح TEMP زي ما كانت:
--   · anon وauthenticated يستعيدوا TEMP لو كانوا واخدينه.
--   · PUBLIC يستعيد TEMP لو كان المنح ضمنيًا وقت التطبيق.
--   · ويتراجع عن أي منح لم نضفه.
--
-- ملاحظة: REVOKE على datacl = NULL بيخلّي الـACL صريحًا، فالرجوع بيرجّع
--   المنح بالحرف لكن التمثيل يفضل صريحًا. الفرق شكلي؛ القيمة الأصلية في السجل.
--
-- الرانر: لا \set ولا BEGIN ولا COMMIT.
-- =====================================================================

DO $pkg$
DECLARE
  v_pre    jsonb;
  v_db     text;
  v_role   text;
  v_before jsonb;
  v_acl_pre  text;
  v_acl_now  text;
  v_now    boolean;
  v_want   boolean;
  v_n      int := 0;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('pkg-db-temp-revoke'));

  SELECT pre_state INTO v_pre
    FROM private.nz_pkg_audit
   WHERE pkg = 'pkg-db-temp-revoke'
   ORDER BY id DESC
   LIMIT 1;

  IF v_pre IS NULL THEN
    RAISE EXCEPTION 'P_RB_NOAUDIT مفيش صف في private.nz_pkg_audit للحزمة — الإرجاع محتاج الحالة المسجّلة';
  END IF;

  v_db := v_pre ->> 'db';
  IF v_db IS DISTINCT FROM current_database() THEN
    RAISE EXCEPTION 'P_RB_WRONGDB السجل لـ% وإحنا على %', v_db, current_database();
  END IF;

  RAISE NOTICE 'P_RB_SCOPE db=% datacl_قبل=% public_had_temp=%',
    v_db, coalesce(v_pre ->> 'datacl', 'NULL'), v_pre ->> 'public_had_temp';

  v_before := coalesce(v_pre -> 'temp_before', '{}'::jsonb);

  IF (v_pre ->> 'public_had_temp')::boolean THEN
    EXECUTE format('GRANT TEMP ON DATABASE %I TO PUBLIC', v_db);
    RAISE NOTICE 'P_RB_CHANGED TEMP رجع لـPUBLIC على %', v_db;
    v_n := v_n + 1;
  ELSE
    RAISE NOTICE 'P_RB_NOTE PUBLIC ما كانش عنده TEMP قبل الحزمة — ما اتمنحش';
  END IF;

  FOR v_role IN SELECT jsonb_object_keys(v_before) LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role);
    v_want := (v_before ->> v_role)::boolean;
    v_now  := has_database_privilege(v_role, v_db, 'TEMP');
    CONTINUE WHEN v_want = v_now;
    IF v_want THEN
      EXECUTE format('GRANT TEMP ON DATABASE %I TO %I', v_db, v_role);
    ELSE
      EXECUTE format('REVOKE TEMP ON DATABASE %I FROM %I', v_db, v_role);
    END IF;
    RAISE NOTICE 'P_RB_CHANGED % TEMP: % -> %', v_role, v_now, v_want;
    v_n := v_n + 1;
  END LOOP;

  -- تحقّق: كل دور في السجل حالته = المسجّلة
  FOR v_role IN SELECT jsonb_object_keys(v_before) LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role);
    v_want := (v_before ->> v_role)::boolean;
    v_now  := has_database_privilege(v_role, v_db, 'TEMP');
    IF v_now <> v_want THEN
      RAISE EXCEPTION 'P_RB_FAIL % حالته % والمسجّل %', v_role, v_now, v_want;
    END IF;
  END LOOP;

  -- مقارنة صريحة للـACL: الرجوع بيرجّع السلوك؛ التمثيل مش مضمون إنه يرجع.
  v_acl_pre := v_pre ->> 'datacl';
  SELECT array_to_string(datacl, ',') INTO v_acl_now FROM pg_database WHERE datname = v_db;
  IF v_acl_pre IS NOT DISTINCT FROM v_acl_now THEN
    RAISE NOTICE 'P_RB_ACL مطابق حرفيًا: %', coalesce(v_acl_now, 'NULL');
  ELSE
    RAISE NOTICE 'P_RB_ACL **مش مطابق حرفيًا** — السلوك مطابق، التمثيل مختلف.';
    RAISE NOTICE 'P_RB_ACL قبل: %', coalesce(v_acl_pre, 'NULL (منح ضمني لـPUBLIC)');
    RAISE NOTICE 'P_RB_ACL بعد: %', coalesce(v_acl_now, 'NULL');
    RAISE NOTICE 'P_RB_ACL الفرق شكلي: نفس الصلاحيات الفعلية، لكن الـACL بقى صريحًا بدل ضمنيًا. متعتبرهوش تطابقًا.';
  END IF;

  RAISE NOTICE 'P_RB_OK % تعديل — كل الأدوار رجعت لحالتها المسجّلة', v_n;
END
$pkg$;
