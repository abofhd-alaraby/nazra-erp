-- =====================================================================
-- pkg-db-temp-revoke · APPLY
-- الغرض: منع anon وauthenticated من إنشاء جداول مؤقتة على مستوى القاعدة،
--   فيسقط باب pg_temp من أصله بدل حراسة كل دالة على حدة.
--
-- سبب وجود الحزمة (قياس، مش تقدير): في Supabase كل الأدوار بتاخد TEMP
--   **بالاسم** على القاعدة، مش عن طريق PUBLIC. فسحب TEMP من PUBLIC وحده
--   حزمة نتيجتها صفر: الباب بيفضل مفتوح والتقرير يقول «اتقفل».
--   السحب هنا بيتم من الاسمين، ومن PUBLIC كمان — لأن في بيئات (زي النسخة
--   المحلية) الـACL فاضي والمنح ضمني لـPUBLIC؛ من غير سطر PUBLIC الحالة دي
--   ما تتقفلش والفحص بيرفض. الأسماء اللي بتفقد TEMP كلها تُطبع في P_DROP.
--
-- ما لا يُلمس بقصد: service_role (دور الباك-إند) وpostgres (بينفّذ الـDDL
--   وهو سوبر يوزر). P_POST بيتأكد إن الاتنين لسه معاهم TEMP.
--
-- مبدأ يُقرأ قبل الأرقام: التماثل ≠ الأمان.
--   البوابة بتثبت إن البيئتين متطابقتين، مش إن أي واحدة منهم سليمة.
--   أي كائن جديد مفتوح على الاتنين بيعدّي أخضر.
--
-- متطلب مسبق: private.nz_pkg_audit موجود (migration-private-nz-pkg-audit.sql).
--   الحزمة ما بتنشئهاش وما بتفترضش شكله: لو الجدول ناقص، تفشل بصوت عالي.
--
-- الفحصان مش واحد: قراءة الكتالوج (has_database_privilege) بتقول إن المنح
--   اتغيّر، والتجربة الوظيفية (create temp table بدور authenticated) بتقول
--   إن السلوك اتغيّر. الحزمة بتعمل الاتنين.
--
-- الرانر: لا \set ولا BEGIN ولا COMMIT. ولازم يفتح معاملة: SET LOCAL ROLE
--   مالوش أثر برّا معاملة، والحزمة بتكتشف ده وترمي P_NO_TXN بدل ما تعدّي
--   فحصًا وهميًا.
--
-- ترتيب الفحصين الوظيفيين مقيس: authenticated الأول ثم service_role. أول temp
--   object في الجلسة بيعمل سكيما pg_temp_N مملوكة لمنشئها، وأي دور تاني بعدها
--   بياخد «permission denied for schema pg_temp_N» — رسالة مش عن منح TEMP.
--   فلو service_role اشتغل الأول، فحص authenticated بيمرّ للسبب الغلط.
-- =====================================================================

DO $pkg$
DECLARE
  v_db       text := current_database();
  v_owner    text;
  v_datacl   text;
  v_pre      jsonb;
  v_role     text;
  v_before   jsonb := '{}'::jsonb;
  v_after    jsonb := '{}'::jsonb;
  v_err      text;
  v_lost     text;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('pkg-db-temp-revoke'));

  SELECT pg_get_userbyid(datdba), array_to_string(datacl, ',')
    INTO v_owner, v_datacl
    FROM pg_database WHERE datname = v_db;
  RAISE NOTICE 'P_PRE database=% owner=% datacl=%', v_db, v_owner,
    coalesce(v_datacl, 'NULL (منح ضمني لـPUBLIC)');

  -- حالة كل دور قبل
  SELECT jsonb_object_agg(r.rolname, has_database_privilege(r.rolname, v_db, 'TEMP'))
    INTO v_before
    FROM pg_roles r
   WHERE r.rolname NOT LIKE 'pg\_%';
  RAISE NOTICE 'P_PRE_TEMP %', v_before;

  -- لو الحزمة مطبقة أصلًا: مفيش تسجيل ومفيش تعديل. تسجيل «حالة مطبقة» كأنها
  -- حالة سابقة بيخلّي الإرجاع يرجّع الحالة المطبقة نفسها، يعني إرجاع بلا أثر.
  -- شرط NOOP لازم يغطي كل ما تقصده الحزمة، مش أضيق منه: anon · authenticated
  -- · ومنح PUBLIC الضمني. الحزمة بتسحب من التلاتة، فلو PUBLIC لسه معاه TEMP
  -- فالحزمة مش مطبقة حتى لو الاسمين مقفولين.
  IF NOT EXISTS (
       SELECT 1 FROM pg_roles r
        WHERE r.rolname IN ('anon','authenticated')
          AND has_database_privilege(r.rolname, v_db, 'TEMP'))
     AND NOT (v_datacl IS NULL OR v_datacl ~ '(^|,)=[A-Za-z]*T') THEN
    RAISE NOTICE 'P_NOOP anon وauthenticated وPUBLIC مفيهم TEMP بالفعل — لا شيء يتغيّر ولا تسجيل';
    RETURN;
  END IF;

  INSERT INTO private.nz_pkg_audit(pkg, pre_state)
  VALUES ('pkg-db-temp-revoke', jsonb_build_object(
            'db', v_db,
            'owner', v_owner,
            'datacl', v_datacl,
            'public_had_temp', (v_datacl IS NULL OR v_datacl ~ '(^|,)=[A-Za-z]*T'),
            'temp_before', v_before));
  RAISE NOTICE 'P_AUDIT سجّلنا الحالة السابقة (id = %)',
    (SELECT max(id) FROM private.nz_pkg_audit WHERE pkg = 'pkg-db-temp-revoke');

  -- السحب: من الاسمين، ومن PUBLIC لأن في بيئات المنح ضمني
  FOREACH v_role IN ARRAY ARRAY['anon','authenticated'] LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role);
    EXECUTE format('REVOKE TEMP ON DATABASE %I FROM %I', v_db, v_role);
    RAISE NOTICE 'P_REVOKED TEMP من % على %', v_role, v_db;
  END LOOP;
  EXECUTE format('REVOKE TEMP ON DATABASE %I FROM PUBLIC', v_db);
  RAISE NOTICE 'P_REVOKED TEMP من PUBLIC على %', v_db;

  -- سحب PUBLIC بيسحب TEMP من كل من كان واخدها ضمنيًا. نرجّعها بالاسم لكل دور
  -- كان معاه TEMP ومش في نطاق السحب، فالأثر الصافي = anon وauthenticated فقط.
  FOR v_role IN SELECT jsonb_object_keys(v_before) LOOP
    CONTINUE WHEN v_role IN ('anon','authenticated');
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role);
    CONTINUE WHEN NOT (v_before ->> v_role)::boolean;
    CONTINUE WHEN (SELECT rolsuper FROM pg_roles WHERE rolname = v_role);
    CONTINUE WHEN has_database_privilege(v_role, v_db, 'TEMP');
    EXECUTE format('GRANT TEMP ON DATABASE %I TO %I', v_db, v_role);
    RAISE NOTICE 'P_RESTORED TEMP لـ% (كان معاه قبل، ومش في نطاق السحب)', v_role;
  END LOOP;

  -- حالة كل دور بعد
  SELECT jsonb_object_agg(r.rolname, has_database_privilege(r.rolname, v_db, 'TEMP'))
    INTO v_after
    FROM pg_roles r
   WHERE r.rolname NOT LIKE 'pg\_%';

  SELECT string_agg(b.key, ', ') INTO v_lost
    FROM jsonb_each_text(v_before) b
   WHERE (v_before ->> b.key)::boolean AND NOT (v_after ->> b.key)::boolean;
  RAISE NOTICE 'P_DROP الأدوار اللي فقدت TEMP: %', coalesce(v_lost, '(لا أحد)');
  SELECT string_agg(a.key, ', ') INTO v_lost
    FROM jsonb_each_text(v_after) a
   WHERE (v_after ->> a.key)::boolean;
  RAISE NOTICE 'P_KEEP الأدوار اللي لسه معاها TEMP: %', coalesce(v_lost, '(لا أحد)');

  -- P_POST ١: الكتالوج
  FOREACH v_role IN ARRAY ARRAY['anon','authenticated'] LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role);
    IF has_database_privilege(v_role, v_db, 'TEMP') THEN
      RAISE EXCEPTION 'P_POST_FAIL % لسه عنده TEMP على %', v_role, v_db;
    END IF;
    RAISE NOTICE 'P_POST_OK % TEMP=false', v_role;
  END LOOP;

  -- P_POST ٢: ما لمسناهوش
  FOREACH v_role IN ARRAY ARRAY['service_role','postgres'] LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role);
    IF NOT has_database_privilege(v_role, v_db, 'TEMP') THEN
      RAISE EXCEPTION 'P_POST_FAIL % فقد TEMP وهو مش في نطاق السحب', v_role;
    END IF;
    RAISE NOTICE 'P_POST_OK % TEMP=true (خارج النطاق)', v_role;
  END LOOP;

  -- P_POST ٣: السلوك — authenticated (الأول، قبل أي temp object في الجلسة)
  --
  --   الترتيب مقيس مش مُختار: أول temp object في الجلسة بيعمل سكيما pg_temp_N
  --   مملوكة للدور اللي أنشأها. بعد كده أي دور تاني بياخد
  --   «permission denied for schema pg_temp_N» — رسالة تانية تمامًا عن
  --   «permission denied to create temporary tables in database». فلو الفحص
  --   قبل أي insufficient_privilege، بيمرّ للسبب الغلط. فبنطابق الرسالة،
  --   ولو الجلسة كانت ملوّثة أصلًا بنعلن INCONCLUSIVE بدل ما ندّعي.
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    BEGIN
      EXECUTE 'SET LOCAL ROLE authenticated';
      IF current_user <> 'authenticated' THEN
        RAISE EXCEPTION 'P_NO_TXN SET LOCAL ROLE مالوش أثر (current_user=%) — الرانر لازم يفتح معاملة، والفحص الوظيفي مش صالح', current_user;
      END IF;
      EXECUTE 'CREATE TEMP TABLE _zz_temp_revoke_probe(x int)';
      RESET ROLE;
      RAISE EXCEPTION 'P_POST_FAIL authenticated قدر ينشئ temp table بعد السحب';
    EXCEPTION
      WHEN insufficient_privilege THEN
        GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
        RESET ROLE;
        IF v_err LIKE '%to create temporary tables in database%' THEN
          RAISE NOTICE 'P_POST_OK السلوك: authenticated مرفوض — %', v_err;
        ELSIF v_err LIKE '%for schema pg_temp%' THEN
          RAISE NOTICE 'P_POST_INCONCLUSIVE الجلسة كان فيها temp schema قبل الحزمة، فالرفض سببه ملكية السكيما مش منح TEMP. الحكم من فحص الكتالوج فوق.';
        ELSE
          RAISE EXCEPTION 'P_POST_FAIL الرفض مش بسبب منح TEMP: %', v_err;
        END IF;
    END;
  END IF;

  -- P_POST ٤: السلوك — service_role لسه قادر
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    BEGIN
      EXECUTE 'SET LOCAL ROLE service_role';
      IF current_user <> 'service_role' THEN
        RAISE EXCEPTION 'P_NO_TXN SET LOCAL ROLE مالوش أثر (current_user=%)', current_user;
      END IF;
      EXECUTE 'CREATE TEMP TABLE _zz_temp_service_probe(x int)';
      EXECUTE 'DROP TABLE _zz_temp_service_probe';
      RESET ROLE;
      RAISE NOTICE 'P_POST_OK السلوك: service_role لسه قادر على temp table';
    EXCEPTION
      WHEN insufficient_privilege THEN
        GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
        RESET ROLE;
        IF v_err LIKE '%for schema pg_temp%' THEN
          RAISE NOTICE 'P_POST_INCONCLUSIVE service_role: temp schema موجود من قبل ومش ملكه — مش دليل على فقد TEMP.';
        ELSE
          RAISE EXCEPTION 'P_POST_FAIL service_role فقد TEMP: %', v_err;
        END IF;
    END;
  END IF;

  RAISE NOTICE 'P_APPLY_OK TEMP مسحوب من anon وauthenticated على %', v_db;
END
$pkg$;
