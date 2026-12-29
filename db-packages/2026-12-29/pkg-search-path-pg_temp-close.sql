-- =====================================================================
-- pkg-search-path-pg_temp-close · APPLY
-- الغرض: إغلاق باب pg_temp أمام كل دالة SECURITY DEFINER في (public, private).
--
-- لماذا لا توجد قائمة أرقام ولا قائمة دوال هنا:
--   الحزمة تتحرك على الكتالوج لحظة التنفيذ. نفس الملف ينزل على البناء وعلى
--   المنشورة. القائمة المقيسة موجودة كوثيقة مراجعة:
--   pkg-search-path-pg_temp-close-review.sql
--
-- الميكانيكا: نحذف أي pg_temp من مكانه في المسار الحالي، ثم نضيفه مرة واحدة
--   في الآخر. ترتيب بقية العناصر كما هو.
--   public              -> public, pg_temp
--   public, extensions  -> public, extensions, pg_temp
--   pg_catalog          -> pg_catalog, pg_temp
--   pg_temp, public     -> public, pg_temp        (pg_temp الأول كان بيتحفظ في
--                                                    مكانه فالناتج يفضل مفتوح)
--   لا نستبدل بقية المسار، فدلالة تحليل الأسماء غير pg_temp ماتتغيّرش.
--
-- الحالة الوحيدة التي نختار فيها مسارًا بدل أن نُلحق: دالة definer بلا
--   search_path إطلاقًا. نضع لها pg_catalog, public, pg_temp، ونطبع اسمها في
--   P_NULLCFG. تظهر في وثيقة المراجعة بـ action = 'set:no-path'.
--
-- ما تصلحه الحزمة: اسم موجود في سكيما على المسار لا يمكن خطفه بـ pg_temp.
-- ما لا تصلحه، ومقصود أن يقال صريحًا: اسم لا يوجد في أي سكيما على المسار
--   سيُحلّ من pg_temp رغم ذلك. «صفر دالة بلا pg_temp آخرًا» ≠ «صفر سطح خطف».
--
-- الحالة السابقة تُسجَّل في private.nz_pkg_audit قبل التعديل، في نفس المعاملة،
--   والإرجاع يقرأها ويرجّع كل دالة على مسارها المسجّل (null ⇒ RESET).
--
-- حد على الادعاء، مقيس بالتفصيل: النطاق بيتقاس لحظة التنفيذ، لكن النسخة
--   المحلية اللي اتعمل عليها الاختبار ناقصة عن المنشورة بـ٥٢ دالة:
--     public   ٢١٠ مقابل ٢٥٤  ⇒ ناقص ٤٤
--     private   ١٠ مقابل ١٨   ⇒ ناقص ٨
--     الإجمالي ٢٢٠ مقابل ٢٧٢  ⇒ ناقص ٥٢
--   الثمانية هي فرق private وحده، مش الفرق كله. الاتنين في private حراس
--   (can_view_money وأخواتها)؛ الـ٤٤ في public دوال موجودة على المنشورة
--   ومش في الريبو.
--   يعني الاختبار أثبت الميكانيكا والرجوع، **مش التغطية**:
--   P_APPLY_OK N/N معناها N من الـN اللي اتقاسوا، مش N من الـ٢٧٢.
--
-- مبدأ يُقرأ قبل الأرقام: التماثل ≠ الأمان.
--   البوابة بتثبت إن البيئتين متطابقتين، مش إن أي واحدة منهم سليمة.
--   أي كائن جديد مفتوح على الاتنين بيعدّي أخضر.
--
-- متطلب مسبق: private.nz_pkg_audit موجود (migration-private-nz-pkg-audit.sql).
--   الحزمة ما بتنشئهاش وما بتفترضش شكله: لو الجدول ناقص، تفشل بصوت عالي.
--
-- الرانر: الملف لا يحتوي \set ولا BEGIN ولا COMMIT. المعاملة مسؤولية الرانر.
-- =====================================================================

DO $pkg$
DECLARE
  v_scope     int;
  v_targets   jsonb;
  v_n         int;
  v_i         int;
  v_rec       record;
  v_path      text;
  v_newpath   text;
  v_elems     text[];
  v_elem      text;
  v_changed   int := 0;
  v_nullcfg   int := 0;
  v_onlytemp  int := 0;
  v_closed    int;
  v_left      int;
  v_twice     int;
  v_before    jsonb;
  v_after     jsonb;
  v_bad       text;
BEGIN
  -- قفل: تطبيقان متزامنان مايتداخلوش
  PERFORM pg_advisory_xact_lock(hashtext('pkg-search-path-pg_temp-close'));

  SELECT count(*) INTO v_scope
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE p.prosecdef AND n.nspname IN ('public','private');
  RAISE NOTICE 'P_SCOPE definer في (public,private) = %', v_scope;

  SELECT jsonb_object_agg(x.k, x.v) INTO v_before FROM (
    SELECT n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' AS k,
           md5(p.prosrc) AS v
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE p.prosecdef AND n.nspname IN ('public','private')) x;

  -- الأهداف: مسارها لا ينتهي بـ pg_temp، أو بلا مسار إطلاقًا
  SELECT jsonb_agg(jsonb_build_object(
           'nsp',  n.nspname,
           'fn',   p.proname,
           'args', pg_get_function_identity_arguments(p.oid),
           'path', (SELECT trim(split_part(c,'=',2)) FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
                     WHERE c LIKE 'search_path=%' LIMIT 1)
         ) ORDER BY n.nspname, p.proname, pg_get_function_identity_arguments(p.oid))
    INTO v_targets
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE p.prosecdef AND n.nspname IN ('public','private')
     AND NOT EXISTS (
           SELECT 1 FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
            WHERE c LIKE 'search_path=%'
              AND trim(split_part(c,'=',2)) ~ '(^|, )pg_temp$');

  v_n := coalesce(jsonb_array_length(v_targets), 0);
  v_closed := v_scope - v_n;
  RAISE NOTICE 'P_PRE_OPEN = %   P_PRE_CLOSED (pg_temp آخرًا قبل الحزمة) = %', v_n, v_closed;

  -- الحالة السابقة تُسجَّل قبل أي تعديل، في نفس المعاملة
  IF v_n > 0 THEN
    INSERT INTO private.nz_pkg_audit(pkg, pre_state)
    VALUES ('pkg-search-path-pg_temp-close', v_targets);
    RAISE NOTICE 'P_AUDIT سجّلنا الحالة السابقة لـ% دالة (id = %)',
      v_n, (SELECT max(id) FROM private.nz_pkg_audit WHERE pkg = 'pkg-search-path-pg_temp-close');
  ELSE
    RAISE NOTICE 'P_NOOP كل دوال النطاق مغلقة بالفعل — لا شيء يتغيّر';
  END IF;

  FOR v_i IN 0 .. v_n - 1 LOOP
    SELECT * INTO v_rec FROM jsonb_to_record(v_targets -> v_i) AS x(nsp text, fn text, args text, path text);
    v_path := v_rec.path;

    IF v_path IS NULL OR v_path = '' THEN
      v_newpath := 'pg_catalog, public, pg_temp';
      v_nullcfg := v_nullcfg + 1;
      RAISE NOTICE 'P_NULLCFG %.%(%) — بلا search_path، المسار المختار: %',
        v_rec.nsp, v_rec.fn, v_rec.args, v_newpath;
    ELSE
      v_elems := string_to_array(v_path, ',');
      v_newpath := '';
      FOREACH v_elem IN ARRAY v_elems LOOP
        v_elem := trim(v_elem);
        -- pg_temp بيتشال من مكانه، ويتحط مرة واحدة في الآخر
        IF v_elem = '' OR v_elem = 'pg_temp' THEN CONTINUE; END IF;
        v_newpath := v_newpath || CASE WHEN v_newpath = '' THEN '' ELSE ', ' END || quote_ident(v_elem);
      END LOOP;
      IF v_newpath = '' THEN
        v_newpath := 'pg_catalog, public';
        v_onlytemp := v_onlytemp + 1;
        RAISE NOTICE 'P_ONLYTEMP %.%(%) — مسارها pg_temp فقط، المسار المختار: %, pg_temp',
          v_rec.nsp, v_rec.fn, v_rec.args, v_newpath;
      END IF;
      v_newpath := v_newpath || ', pg_temp';
    END IF;

    EXECUTE format('ALTER FUNCTION %I.%I(%s) SET search_path TO %s',
                   v_rec.nsp, v_rec.fn, v_rec.args, v_newpath);
    v_changed := v_changed + 1;
    RAISE NOTICE 'P_CHANGED %.%(%): % -> %', v_rec.nsp, v_rec.fn, v_rec.args,
      coalesce(v_path,'(none)'), v_newpath;
  END LOOP;

  IF v_changed <> v_n THEN
    RAISE EXCEPTION 'P_APPLY_FAIL غيّرنا % والمفتوح كان %', v_changed, v_n;
  END IF;
  RAISE NOTICE 'P_APPLY_OK % / %   (بلا مسار: % · pg_temp فقط: %)', v_changed, v_n, v_nullcfg, v_onlytemp;

  -- P_POST ١: صفر دالة لا ينتهي مسارها بـ pg_temp — على نفس نطاق الحزمة
  SELECT count(*) INTO v_left
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE p.prosecdef AND n.nspname IN ('public','private')
     AND NOT EXISTS (
           SELECT 1 FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
            WHERE c LIKE 'search_path=%'
              AND trim(split_part(c,'=',2)) ~ '(^|, )pg_temp$');
  IF v_left <> 0 THEN
    RAISE EXCEPTION 'P_POST_FAIL باقي % دالة مفتوحة في النطاق (public,private)', v_left;
  END IF;

  -- P_POST ٢: pg_temp مرة واحدة بالظبط، آخر المسار.
  -- ده الفحص اللي بيمسك «pg_temp, public, pg_temp»: النهاية سليمة والبداية مفتوحة.
  SELECT count(*) INTO v_twice
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   CROSS JOIN unnest(coalesce(p.proconfig,'{}'::text[])) c
   WHERE p.prosecdef AND n.nspname IN ('public','private')
     AND c LIKE 'search_path=%'
     AND (SELECT count(*) FROM regexp_matches(split_part(c,'=',2), 'pg_temp', 'g')) > 1;
  IF v_twice <> 0 THEN
    SELECT string_agg(DISTINCT n.nspname||'.'||p.proname, ', ') INTO v_bad
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     CROSS JOIN unnest(coalesce(p.proconfig,'{}'::text[])) c
     WHERE p.prosecdef AND n.nspname IN ('public','private')
       AND c LIKE 'search_path=%'
       AND (SELECT count(*) FROM regexp_matches(split_part(c,'=',2), 'pg_temp', 'g')) > 1;
    RAISE EXCEPTION 'P_POST_FAIL pg_temp متكرر في مسار % دالة: %', v_twice, v_bad;
  END IF;
  RAISE NOTICE 'P_POST_OK صفر دالة مفتوحة وصفر تكرار pg_temp في (public,private) من % دالة definer', v_scope;

  -- P_POST ٣: الأجسام ما اتغيّرتش
  SELECT jsonb_object_agg(x.k, x.v) INTO v_after FROM (
    SELECT n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' AS k,
           md5(p.prosrc) AS v
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE p.prosecdef AND n.nspname IN ('public','private')) x;
  IF v_before IS DISTINCT FROM v_after THEN
    SELECT string_agg(b.key, ', ') INTO v_bad
      FROM jsonb_each_text(v_before) b
     WHERE v_after -> b.key IS DISTINCT FROM to_jsonb(b.value);
    RAISE EXCEPTION 'P_BODY_CHANGED أجسام اتغيّرت: %', coalesce(v_bad,'(?)');
  END IF;
  RAISE NOTICE 'P_POST_OK صفر تغيير في الأجسام (% دالة)', v_scope;
END
$pkg$;
