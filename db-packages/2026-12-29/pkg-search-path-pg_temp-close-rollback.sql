-- =====================================================================
-- pkg-search-path-pg_temp-close · ROLLBACK
-- يقرأ آخر حالة سابقة سجّلتها حزمة التطبيق في private.nz_pkg_audit ويرجّع كل
-- دالة على مسارها المسجّل حرفيًا. المسار المسجّل null ⇒ RESET search_path.
--
-- الفرق عن النسخة السابقة: الإرجاع بيسأل «إيه اللي أنا عملته؟» من سجل
-- التطبيق، مش «إيه الشكل اللي المفروض يكون؟». فالـ٥٣ دالة اللي كان كاتب
-- السكيما مغلقها ترجع مغلقة، والدالة اللي كانت بلا مسار ترجع بلا مسار.
--
-- لو مفيش صف في السجل: الحزمة بترفض تشتغل وتقول إنها محتاجة صف تطبيق.
-- الرانر: الملف لا يحتوي \set ولا BEGIN ولا COMMIT. المعاملة مسؤولية الرانر.
-- =====================================================================

DO $pkg$
DECLARE
  v_pre     jsonb;
  v_n       int;
  v_i       int;
  v_rec     record;
  v_changed int := 0;
  v_bad     int;
  v_names   text;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('pkg-search-path-pg_temp-close'));

  SELECT pre_state INTO v_pre
    FROM private.nz_pkg_audit
   WHERE pkg = 'pkg-search-path-pg_temp-close'
   ORDER BY id DESC
   LIMIT 1;

  IF v_pre IS NULL THEN
    RAISE EXCEPTION 'P_RB_NOAUDIT مفيش صف في private.nz_pkg_audit للحزمة — الإرجاع محتاج حالة سابقة مسجّلة، مش تخمين';
  END IF;

  v_n := coalesce(jsonb_array_length(v_pre), 0);
  RAISE NOTICE 'P_RB_SCOPE الحالة المسجّلة فيها % دالة', v_n;

  FOR v_i IN 0 .. v_n - 1 LOOP
    SELECT * INTO v_rec FROM jsonb_to_record(v_pre -> v_i) AS x(nsp text, fn text, args text, path text);

    IF v_rec.path IS NULL OR v_rec.path = '' THEN
      EXECUTE format('ALTER FUNCTION %I.%I(%s) RESET search_path', v_rec.nsp, v_rec.fn, v_rec.args);
      RAISE NOTICE 'P_RB_CHANGED %.%(%): -> RESET search_path', v_rec.nsp, v_rec.fn, v_rec.args;
    ELSE
      EXECUTE format('ALTER FUNCTION %I.%I(%s) SET search_path TO %s', v_rec.nsp, v_rec.fn, v_rec.args, v_rec.path);
      RAISE NOTICE 'P_RB_CHANGED %.%(%): -> %', v_rec.nsp, v_rec.fn, v_rec.args, v_rec.path;
    END IF;
    v_changed := v_changed + 1;
  END LOOP;

  RAISE NOTICE 'P_RB_OK % دالة رجعت لمسارها المسجّل', v_changed;

  -- تحقّق: كل دالة في السجل مسارها الحالي = المسجّل
  SELECT count(*), string_agg(x.nsp||'.'||x.fn, ', ') INTO v_bad, v_names
    FROM jsonb_to_recordset(v_pre) AS x(nsp text, fn text, args text, path text)
    JOIN pg_proc p ON p.proname = x.fn
    JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = x.nsp
   WHERE pg_get_function_identity_arguments(p.oid) = x.args
     AND coalesce((SELECT trim(split_part(c,'=',2))
                     FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
                    WHERE c LIKE 'search_path=%' LIMIT 1), '') IS DISTINCT FROM coalesce(x.path, '');

  IF v_bad <> 0 THEN
    RAISE EXCEPTION 'P_RB_FAIL % دالة مسارها مش زي المسجّل: %', v_bad, v_names;
  END IF;

  RAISE NOTICE 'P_RB_OK كل دالة في السجل مسارها مطابق للمسجّل';
END
$pkg$;
