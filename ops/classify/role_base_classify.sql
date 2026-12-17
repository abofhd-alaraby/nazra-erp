-- =====================================================================
-- role_base_classify.sql   (v18)
--
-- **مش ترحيل.** ده ملف تشغيل بيانات لمرة واحدة، مساره ops/classify/ بره سلسلة
-- الترحيلات. اعتماد اللقطة (20261210490000_role_base_snapshot) وحده هو اللي
-- بيدخل كترحيل سكيما؛ التصنيف ما بيتشغّلش تلقائيًا مع أي نشر.
--
-- الغرض: ملء base_role للأدوار النظامية الخمسة داخل النطاق المضبوط:
--   مدير النظام=admin · موظف مبيعات=sales · أمين مخزن=warehouse · محاسب=accountant · موارد بشرية=hr
--
-- ============ التغييرات في v18 (على v17) ============
--  ١) **سياسة الشركات المتخطّاة صريحة:** الشركة اللي مش عليها أدوار نظامية
--     **ما بتتكتبش** وبتتحسب في `skipped` — مش خطأ ومش نجاح. السطر
--     `SCOPE_SKIP_POLICY` بيطبع العدد والقاعدة، والنتيجة `PARTIAL_SUCCESS`
--     بتحملها في عدّادها. مفيش شركة بتتخطى بصمت.
--  ٢) **عدّادات موحّدة:** سطر `SCOPE` بقى فيه `already_correct` زي سطر النتيجة،
--     فمفيش نطاقين للأرقام بين المرحلتين.
--
-- ============ التغييرات في v17 (على v16) ============
--  ١) **خرج من سلسلة الترحيلات:** الملف بقى `ops/classify/role_base_classify.sql`
--     بلا رقم وقت، فمفيش أداة نشر تلقائي هتلاقيه. اللقطة وحدها هي الترحيل.
--  ٢) **`ALL` للقياس بس:** التشغيل الحقيقي بيرفض `ALL` (`SCOPE_ALL_NOT_ALLOWED`)
--     وبيطلب قائمة شركات صريحة معتمدة.
--  ٣) **تطبيع القائمة:** btrim لكل عنصر · إزالة الفراغات · رفض العناصر غير
--     الصالحة بالاسم · إزالة التكرار.
--  ٤) **تغطية الأدوار لكل شركة:** سطر `SCOPE_COVERAGE tenant=… roles=n/5 missing=…`
--     بدل مجرد «فيه دور واحد على الأقل».
--  ٥) **عدّ النطاق بالشركات بس، والصفوف العامة سطر منفصل** (`GLOBAL_ROWS`) وبتتقاس
--     في وضع ALL فقط؛ التشغيل الحقيقي ما بيكتبش صفوفًا عامة.
--  ٦) **وضع القياس مش دليل:** بيقف قبل معرّف التشغيل واللقطة والكتابة الدائمة،
--     فمخرجاته مش دليل على مسار الكتابة ولا على رجوع كامل على نسخة مسترجعة.
--
-- ============ التغييرات في v16 (على v15) ============
--  ١) **ربط البصمة صريح:** الملف بيتحقق من **شكل** nazra.pkg_sha256 بس (٦٤ hex).
--     الربط ببايتات الملف بيحصل في ops/preflight.sh فقط. التشغيل المباشر بـpsql
--     بيفقد الربط ده — البصمة بتبقى بيان مش إثبات.
--  ٢) **وضع المراجعة ما بيرميش:** dry_run بقى بيطبع تقرير كامل (بما فيه EMPTY_SCOPE
--     وMISCLASSIFIED كـDRY_RUN_WOULD_REJECT) وبيرجع، بدل ما يوقف. آمن لأن dry_run
--     ما بيكتبش أصلًا. التشغيل الحقيقي بيفضل يرمي زي ما هو.
--  ٣) **عدّ النطاق بالمستأجر مش بالصف:** approved · checked · skipped · not_found
--     كلهم **شركات**. `rows` و`global=` **صفوف**. الصفوف العامة (tenant_id IS NULL)
--     **مش داخلة** في عدّ النطاق، ومطبوعة لوحدها.
--  ٤) **دلالة state:** العمود `state` في سجل اللقطة بيدوّر **دورة الرجوع** مش دورة
--     التصنيف. `OPEN` بعد تصنيف ناجح = «مفيش رجوع اتعمل»، مش «التصنيف ناقص».
--  ٥) فحص صلاحيات الأدوار بقى بيتخطى الدور غير الموجود (to_regrole) بدل ما يفشل
--     في الفحص نفسه: دور مش موجود = «غير مقيس»، مش «فشل».
--  ٦) `tenants_with_rows` بقى `tenants_with_scope_rows` عشان ما يتقريش كـ`approved`.
--
-- ============ التغييرات في v15 (على v14) ============
--  ١) **إصلاح ثغرة dry-run:** البلوك (ب) ما كانش بيقرا nazra.dry_run، فتشغيل
--     dry_run كان بيطبع «مفيش كتابة» وبعدها بيكتب اللقطة ويصنّف فعلًا. دلوقتي
--     البلوك (ب) بيرجع قبل أي لقطة أو تحديث لو dry_run مفعّل. (مقاس على 17.12)
--  ٢) تقرير النتيجة بقى يطبع الأربعة صراحة: approved · checked · skipped · not_found.
--  ٣) الهيدر بيشير لمسار الرجوع الفعلي الواحد (ops/rollback/role_base_rollback.sql)
--     وبيفرّق بين فشل قبل التثبيت (23514) ونتيجة جزئية اتثبتت (P0001).
--
-- ============ التغييرات في v12 ============
--  ٥) النطاق بقى محاسَب مدخل بمدخل: كل شركة في القائمة ليها سطر
--     checked · skipped+reason · not_found+reason. وFULL_SUCCESS بس لما كل
--     المدخلات checked.
--  ٦) dry-run: `SET nazra.dry_run='1'` بيطبع خطة كاملة لكل شركة وكل صف، **بلا أي
--     كتابة ولا لقطة**.
--  ٧) تحقق من وجود كل شركة مسمّاة: مش موجودة = not_found في التقرير، ومش بتتحسب
--     كنجاح.
--  ٨) أثر أي قيمة غير متوقعة بيتحسب على **كامل النطاق** (شركات · صفوف · إسنادات
--     متأثرة) قبل الرفض، مش على الصف بس.
--  ٩) البصمة إجبارية، ومفيش قراءة لملفات الخادم. التحقق من البايتات في الأداة
--     اللي بتبعت الملف (ops/preflight.sh) — بتحسب sha256 للملف المحلي وتقارنه
--     بالمعتمدة قبل psql. الملف هنا بيستقبل البصمة ويتحقق من شكلها ويسجلها.
--  والرجوع: **مرجع واحد** — ops/rollback/role_base_rollback.sql (مفيش أي
--  خطوة رجوع في الملف ده، لا منفذة ولا موصوفة). وتمييز الفشل هناك:
--  SQLSTATE 23514 = فشل قبل التثبيت (صفر تغيير) · P0001 = نتيجة جزئية اتثبتت.
--  الحالة بتتخزّن في العمود state (OPEN · PARTIAL · COMPLETE) في سجل اللقطة.
--  قاموس الحالة: RESULT=DRY_RUN · NO_CHANGE_NEEDED · FULL_SUCCESS · PARTIAL_SUCCESS
--  (وملف الرجوع: ROLLBACK_COMPLETE · ROLLBACK_PARTIAL · ROLLBACK_NO_CHANGE).
--
-- ============ قواعد هذا الملف ============
--  R1: أكثر من صف custom_roles بنفس الاسم جوه نفس الشركة → AMBIGUOUS_CUSTOM_ROLE
--  R3: الصف العام (tenant_id IS NULL) نطاق مستقل، مش تعارض مع صف الشركة
--
-- ============ الأكواد ============
--  DATA_REJECTED / … → 23514 · PERMISSION_DENIED / … → 42501
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- (٠) الاعتماد على سجل الرجوع: وجود + أعمدة + قيد فريد + صلاحيات مغلقة
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_missing text := '';
  c text;
  v_cols text[] := ARRAY['run_id','role_id','tenant_id','role_name','base_role_before',
                         'base_role_after','row_xmin','pkg_version','pkg_sha256','actor',
                         'captured_at','rolled_back_at','rollback_note','rollback_actor','state','rollback_attempts'];
BEGIN
  IF to_regclass('private.role_base_snapshot') IS NULL THEN
    RAISE EXCEPTION 'DATA_REJECTED / DEPENDENCY_MISMATCH: سجل الرجوع مش موجود — طبّق 20261210490000_role_base_snapshot.sql الأول'
      USING ERRCODE = '23514';
  END IF;

  FOREACH c IN ARRAY v_cols LOOP
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema='private' AND table_name='role_base_snapshot' AND column_name=c) THEN
      v_missing := v_missing || CASE WHEN v_missing = '' THEN '' ELSE ',' END || c;
    END IF;
  END LOOP;

  IF NOT EXISTS (
    SELECT 1 FROM pg_index i JOIN pg_class t ON t.oid = i.indrelid
     WHERE t.relname = 'role_base_snapshot' AND i.indisunique
       AND (SELECT array_agg(a.attname ORDER BY a.attname)
              FROM unnest(i.indkey) k JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = k)::text
           = '{role_id,run_id}')
  THEN
    v_missing := v_missing || CASE WHEN v_missing = '' THEN '' ELSE ',' END || 'unique(run_id,role_id)';
  END IF;

  -- (v16) الدور غير الموجود بيتخطى: «غير مقيس» مش «فشل في الفحص»
  FOREACH c IN ARRAY ARRAY['authenticated','anon','service_role'] LOOP
    IF to_regrole(c) IS NOT NULL
       AND has_table_privilege(c,'private.role_base_snapshot','SELECT') THEN
      v_missing := v_missing || CASE WHEN v_missing = '' THEN '' ELSE ',' END || ('acl_open:' || c);
    END IF;
  END LOOP;

  IF v_missing <> '' THEN
    RAISE EXCEPTION 'DATA_REJECTED / DEPENDENCY_MISMATCH: سجل الرجوع مش مطابق (%)', v_missing
      USING ERRCODE = '23514';
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- (٠ب) البصمة: إجبارية، بلا أي قراءة لملفات الخادم
-- التحقق من البايتات بيحصل في الأداة اللي بتبعت الملف (ops/preflight.sh):
-- بتحسب sha256 للملف المحلي وتقارنه بالبصمة المعتمدة قبل ما تشغل psql.
-- الملف ده مش بيقرا أي ملف من نظام ملفات الخادم — بيستقبل البصمة ويتحقق إنها
-- موجودة وشكلها صالح، ويسجلها مع التشغيل.
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_sha text := nullif(btrim(coalesce(current_setting('nazra.pkg_sha256', true), '')), '');
BEGIN
  IF v_sha IS NULL OR v_sha !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'DATA_REJECTED / PKG_SHA256_MISSING: مفيش بصمة sha256 صالحة في nazra.pkg_sha256 — مفيش كتابة'
      USING ERRCODE = '23514';
  END IF;
  RAISE NOTICE 'PKG_SHA256 accepted=%', left(v_sha, 12);
END $$;

-- ---------------------------------------------------------------------
-- ---------------------------------------------------------------------
-- (أ) النطاق: قائمة شركات صريحة للتشغيل الحقيقي · ALL للقياس بس
--     _approved    = الشركات المعتمدة (القائمة المسمّاة، أو كل الشركات في وضع القياس)
--     _scope_status= سطر لكل مُدخل: checked · skipped+سبب · not_found+سبب
--     _cls         = صفوف الأدوار الخمسة اللي لقيناها في الشركات المعتمدة
-- ---------------------------------------------------------------------
CREATE TEMP TABLE _approved (tenant_id uuid PRIMARY KEY) ON COMMIT DROP;
CREATE TEMP TABLE _scope_status (tenant_id uuid, status text, reason text) ON COMMIT DROP;

CREATE TEMP TABLE _cls (
  tenant_id uuid,
  role_id uuid PRIMARY KEY,
  role_name text,
  base_before public.app_role,
  base_after public.app_role,
  will_change boolean
) ON COMMIT DROP;

DO $$
DECLARE
  v_names text[] := ARRAY['مدير النظام','موظف مبيعات','أمين مخزن','محاسب','موارد بشرية'];
  v_bases text[] := ARRAY['admin','sales','warehouse','accountant','hr'];
  v_scope_raw text := nullif(btrim(coalesce(current_setting('nazra.role_classify_scope', true), '')), '');
  v_dry boolean := lower(btrim(coalesce(current_setting('nazra.dry_run', true), '0'))) IN ('1','true','on','yes');
  v_all boolean := (upper(coalesce(v_scope_raw,'')) = 'ALL');
  v_ids uuid[]; v_entry uuid; e text; v_bad text := '';
  i int; v_cnt int; v_id uuid; v_before public.app_role;
  v_found int; v_cov int; v_missing_roles text;
  v_wrong_n int := 0; v_rows int; v_change int;
  v_global int := 0; v_global_change int := 0;
  v_checked int := 0; v_skipped int := 0; v_notfound int := 0;
  v_wrong_tenants int := 0; v_wrong_assignments int := 0; rec record;
BEGIN
  IF v_scope_raw IS NULL THEN
    RAISE EXCEPTION 'DATA_REJECTED / SCOPE_NOT_SET: مفيش نطاق مضبوط — التشغيل الحقيقي محتاج قائمة شركات صريحة، والقياس بياخد ''ALL'' أو قائمة'
      USING ERRCODE = '23514';
  END IF;

  -- (v17) ALL للقياس بس: التشغيل الحقيقي محتاج قائمة صريحة معتمدة
  IF v_all AND NOT v_dry THEN
    RAISE EXCEPTION 'DATA_REJECTED / SCOPE_ALL_NOT_ALLOWED: نطاق ALL مسموح في وضع القياس (nazra.dry_run) بس. التشغيل الحقيقي محتاج قائمة شركات صريحة معتمدة — نطاق ALL ممكن يضم شركات اتعملت بعد الموافقة'
      USING ERRCODE = '23514';
  END IF;

  IF v_all THEN
    INSERT INTO _approved SELECT tn.id FROM public.tenants tn;
  ELSE
    -- (v17) تطبيع القائمة: btrim لكل عنصر · إزالة الفراغات الفاضية · كشف العناصر الغلط · إزالة التكرار
    FOREACH e IN ARRAY string_to_array(v_scope_raw, ',') LOOP
      e := btrim(e);
      CONTINUE WHEN e = '';
      BEGIN
        v_ids := array_append(coalesce(v_ids, ARRAY[]::uuid[]), e::uuid);
      EXCEPTION WHEN others THEN
        v_bad := v_bad || CASE WHEN v_bad = '' THEN '' ELSE ',' END || e;
      END;
    END LOOP;
    IF v_bad <> '' THEN
      RAISE EXCEPTION 'DATA_REJECTED / SCOPE_NOT_SET: عناصر في النطاق مش uuid صالحة: %', v_bad
        USING ERRCODE = '23514';
    END IF;
    IF v_ids IS NULL THEN
      RAISE EXCEPTION 'DATA_REJECTED / SCOPE_NOT_SET: قائمة النطاق فاضية بعد إزالة الفراغات'
        USING ERRCODE = '23514';
    END IF;
    SELECT array_agg(DISTINCT x ORDER BY x) INTO v_ids FROM unnest(v_ids) x;

    INSERT INTO _approved SELECT tn.id FROM public.tenants tn WHERE tn.id = ANY(v_ids);

    -- (v17) المُدخل المسمّى المش موجود: بيتسجل not_found، ومش بيتحسب نجاح
    FOREACH v_entry IN ARRAY v_ids LOOP
      IF NOT EXISTS (SELECT 1 FROM _approved a WHERE a.tenant_id = v_entry) THEN
        INSERT INTO _scope_status VALUES (v_entry, 'not_found', 'TENANT_ABSENT');
        RAISE NOTICE 'SCOPE_ENTRY tenant=% status=not_found reason=TENANT_ABSENT', v_entry;
      END IF;
    END LOOP;
  END IF;

  FOR rec IN SELECT a.tenant_id FROM _approved a ORDER BY a.tenant_id LOOP
    SELECT count(*) INTO v_found
      FROM public.custom_roles cr
     WHERE cr.tenant_id = rec.tenant_id AND cr.name = ANY(v_names) AND cr.is_system IS TRUE;

    IF v_found = 0 THEN
      INSERT INTO _scope_status VALUES (rec.tenant_id, 'skipped', 'NO_SYSTEM_ROLES');
      RAISE NOTICE 'SCOPE_ENTRY tenant=% status=skipped reason=NO_SYSTEM_ROLES', rec.tenant_id;
      CONTINUE;
    END IF;

    INSERT INTO _scope_status VALUES (rec.tenant_id, 'checked', NULL);

    FOR i IN 1..array_length(v_names,1) LOOP
      SELECT count(*) INTO v_cnt
        FROM public.custom_roles cr
       WHERE cr.tenant_id = rec.tenant_id AND cr.name = v_names[i] AND cr.is_system IS TRUE;

      IF v_cnt > 1 THEN
        RAISE EXCEPTION 'DATA_REJECTED / AMBIGUOUS_CUSTOM_ROLE: % صف مكرر لنفس اسم الدور داخل شركة واحدة',
          v_cnt USING ERRCODE = '23514';
      END IF;

      IF v_cnt = 1 THEN
        SELECT cr.id, cr.base_role INTO v_id, v_before
          FROM public.custom_roles cr
         WHERE cr.tenant_id = rec.tenant_id AND cr.name = v_names[i] AND cr.is_system IS TRUE;
        IF v_before IS NULL THEN
          INSERT INTO _cls VALUES (rec.tenant_id, v_id, v_names[i], NULL, v_bases[i]::public.app_role, true);
        ELSIF v_before <> v_bases[i]::public.app_role THEN
          v_wrong_n := v_wrong_n + 1;
        ELSE
          INSERT INTO _cls VALUES (rec.tenant_id, v_id, v_names[i], v_before, v_before, false);
        END IF;
      END IF;
    END LOOP;

    -- (v17) تغطية الأدوار لكل شركة: عدد الأدوار الخمسة الموجودة والأسماء الناقصة
    SELECT count(*) INTO v_cov FROM _cls c WHERE c.tenant_id = rec.tenant_id;
    SELECT string_agg(n, ',' ORDER BY n) INTO v_missing_roles
      FROM unnest(v_names) n
     WHERE NOT EXISTS (SELECT 1 FROM _cls c WHERE c.tenant_id = rec.tenant_id AND c.role_name = n);
    RAISE NOTICE 'SCOPE_COVERAGE tenant=% roles=%/5 missing=%',
      rec.tenant_id, v_cov, coalesce(v_missing_roles, '-');
  END LOOP;

  -- الصفوف العامة (tenant_id IS NULL): بتتقاس في وضع ALL بس، وما بتتكتبش في التشغيل الحقيقي
  IF v_all THEN
    FOR i IN 1..array_length(v_names,1) LOOP
      SELECT count(*) INTO v_cnt
        FROM public.custom_roles cr
       WHERE cr.tenant_id IS NULL AND cr.name = v_names[i] AND cr.is_system IS TRUE;
      IF v_cnt > 1 THEN
        RAISE EXCEPTION 'DATA_REJECTED / AMBIGUOUS_CUSTOM_ROLE: % صف مكرر لنفس اسم الدور في النطاق العام',
          v_cnt USING ERRCODE = '23514';
      END IF;
      IF v_cnt = 1 THEN
        SELECT cr.id, cr.base_role INTO v_id, v_before
          FROM public.custom_roles cr
         WHERE cr.tenant_id IS NULL AND cr.name = v_names[i] AND cr.is_system IS TRUE;
        IF v_before IS NULL THEN
          INSERT INTO _cls VALUES (NULL, v_id, v_names[i], NULL, v_bases[i]::public.app_role, true);
        ELSIF v_before <> v_bases[i]::public.app_role THEN
          v_wrong_n := v_wrong_n + 1;
        ELSE
          INSERT INTO _cls VALUES (NULL, v_id, v_names[i], v_before, v_before, false);
        END IF;
      END IF;
    END LOOP;
  END IF;

  -- (v17) عدّ النطاق بالشركات بس، والصفوف العامة في سطر منفصل
  SELECT count(*) FILTER (WHERE tenant_id IS NOT NULL),
         count(*) FILTER (WHERE will_change AND tenant_id IS NOT NULL)
    INTO v_rows, v_change FROM _cls;
  SELECT count(*) FILTER (WHERE tenant_id IS NULL),
         count(*) FILTER (WHERE will_change AND tenant_id IS NULL)
    INTO v_global, v_global_change FROM _cls;

  IF v_global > 0 THEN
    RAISE NOTICE 'GLOBAL_ROWS rows=% will_change=% — صفوف عامة (tenant_id IS NULL) منفصلة عن عدّ النطاق بالشركات، وبتتقاس بس',
      v_global, v_global_change;
  END IF;

  -- أثر القيم غير المتوقعة على كامل نطاق الشركات (مش على الصف بس)
  IF v_wrong_n > 0 THEN
    SELECT count(DISTINCT cr.tenant_id) INTO v_wrong_tenants
      FROM public.custom_roles cr
     WHERE cr.is_system IS TRUE
       AND cr.tenant_id = ANY (SELECT tenant_id FROM _scope_status WHERE status='checked')
       AND cr.name = ANY(v_names) AND cr.base_role IS NOT NULL
       AND cr.base_role <> CASE cr.name
             WHEN 'مدير النظام' THEN 'admin'::public.app_role
             WHEN 'موظف مبيعات' THEN 'sales'::public.app_role
             WHEN 'أمين مخزن' THEN 'warehouse'::public.app_role
             WHEN 'محاسب' THEN 'accountant'::public.app_role
             WHEN 'موارد بشرية' THEN 'hr'::public.app_role END;
    SELECT count(*) INTO v_wrong_assignments
      FROM public.user_roles ur
      JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
     WHERE cr.is_system IS TRUE AND cr.name = ANY(v_names)
       AND cr.base_role IS NOT NULL
       AND cr.base_role <> CASE cr.name
             WHEN 'مدير النظام' THEN 'admin'::public.app_role
             WHEN 'موظف مبيعات' THEN 'sales'::public.app_role
             WHEN 'أمين مخزن' THEN 'warehouse'::public.app_role
             WHEN 'محاسب' THEN 'accountant'::public.app_role
             WHEN 'موارد بشرية' THEN 'hr'::public.app_role END;
    RAISE NOTICE 'IMPACT misclassified_rows=% tenants=% assignments_affected=% scope_rows=%',
      v_wrong_n, v_wrong_tenants, v_wrong_assignments, v_rows;
    IF NOT v_dry THEN
      RAISE EXCEPTION 'DATA_REJECTED / MISCLASSIFIED: % صف بقيمة base_role غير متوقعة على % شركة — الملف مش بيصلّح تصنيفًا موجود',
        v_wrong_n, v_wrong_tenants USING ERRCODE = '23514';
    END IF;
  END IF;

  SELECT count(*) FILTER (WHERE status='checked'),
         count(*) FILTER (WHERE status='skipped'),
         count(*) FILTER (WHERE status='not_found')
    INTO v_checked, v_skipped, v_notfound FROM _scope_status;

  -- وضع القياس: بيطبع كل حاجة وبيرجع. مش دليل على مسار الكتابة.
  IF v_dry THEN
    IF v_rows = 0 THEN
      RAISE NOTICE 'DRY_RUN_WOULD_REJECT EMPTY_SCOPE: صفر صفوف في الشركات المعتمدة';
    END IF;
    IF v_wrong_n > 0 THEN
      RAISE NOTICE 'DRY_RUN_WOULD_REJECT MISCLASSIFIED: % صف على % شركة · إسنادات متأثرة=%',
        v_wrong_n, v_wrong_tenants, v_wrong_assignments;
    END IF;
    RAISE NOTICE 'DRY_RUN approved=% checked=% skipped=% not_found=% rows=% will_change=% global_rows=% — صفر كتابة دائمة · جداول مؤقتة بتسقط مع الـCOMMIT · القياس مش دليل على مسار الكتابة',
      v_checked + v_skipped + v_notfound, v_checked, v_skipped, v_notfound,
      v_rows, v_change, v_global;
    FOR rec IN SELECT role_name, tenant_id FROM _cls WHERE will_change ORDER BY role_name LOOP
      RAISE NOTICE 'DRY_RUN_CHANGE role=% tenant=%', rec.role_name, coalesce(rec.tenant_id::text,'GLOBAL');
    END LOOP;
    RAISE NOTICE 'RESULT=DRY_RUN';
    RETURN;
  END IF;

  IF v_rows = 0 THEN
    RAISE EXCEPTION 'DATA_REJECTED / EMPTY_SCOPE: صفر صفوف في الشركات المعتمدة — مفيش أي كتابة ولا كائنات'
      USING ERRCODE = '23514';
  END IF;

  IF v_change = 0 THEN
    RAISE NOTICE 'RESULT=NO_CHANGE_NEEDED approved=% checked=% skipped=% not_found=% rows=% — صفر كتابة',
      v_checked + v_skipped + v_notfound, v_checked, v_skipped, v_notfound, v_rows;
    RETURN;
  END IF;

  -- (v18) سياسة التخطي صريحة — مفيش شركة بتتخطى بصمت
  IF v_skipped > 0 THEN
    RAISE NOTICE 'SCOPE_SKIP_POLICY skipped=% rule=NO_WRITE_NO_ERROR reason=NO_SYSTEM_ROLES — الشركات دي ما بتتكتبش وبتتحسب في skipped، ومش خطأ',
      v_skipped;
  END IF;

  RAISE NOTICE 'SCOPE approved=% checked=% skipped=% not_found=% rows=% will_change=% already_correct=%',
    v_checked + v_skipped + v_notfound, v_checked, v_skipped, v_notfound, v_rows, v_change,
    (SELECT count(*) FROM _cls c WHERE NOT c.will_change);
END $$;

-- ---------------------------------------------------------------------
-- (ب) اللقطة، الملء، المطابقة
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_run uuid;   -- (v16) بيتولد بعد حارس dry-run بس
  v_expected int; v_actual int := 0; v_left int;
  v_approved int; v_rest int; v_checked int; v_skipped int; v_bad int; v_notfound int;
  v_ver text := coalesce(nullif(btrim(current_setting('nazra.pkg_version', true)), ''), 'v18');
  v_sha text := nullif(btrim(coalesce(current_setting('nazra.pkg_sha256', true), '')), '');
  v_actor text := session_user || '@' || coalesce(inet_client_addr()::text, 'local');
  v_dry boolean := lower(btrim(coalesce(current_setting('nazra.dry_run', true), '0'))) IN ('1','true','on','yes');
BEGIN
  -- (v15) وضع المراجعة لازم يوقف التنفيذ هنا كمان، مش في البلوك (أ) بس
  IF v_dry THEN
    RAISE NOTICE 'RESULT=DRY_RUN phase=apply_skipped — مفيش لقطة ولا كتابة';
    RETURN;
  END IF;

  SELECT count(*) INTO v_expected FROM _cls WHERE will_change;
  IF v_expected = 0 THEN
    RETURN;
  END IF;

  v_run := gen_random_uuid();   -- (v16) توليد هنا بس: مفيش معرّف تشغيل في مسار المراجعة

  INSERT INTO private.role_base_snapshot
    (run_id, role_id, tenant_id, role_name, base_role_before, base_role_after,
     pkg_version, pkg_sha256, actor)
  SELECT v_run, role_id, tenant_id, role_name, base_before, base_after, v_ver, v_sha, v_actor
    FROM _cls WHERE will_change
  ON CONFLICT (run_id, role_id) DO NOTHING;

  UPDATE public.custom_roles c
     SET base_role = s.base_after
    FROM _cls s
   WHERE s.will_change AND c.id = s.role_id AND c.base_role IS NULL;
  GET DIAGNOSTICS v_actual = ROW_COUNT;

  UPDATE private.role_base_snapshot sn
     SET row_xmin = c.xmin
    FROM public.custom_roles c
   WHERE sn.run_id = v_run AND c.id = sn.role_id;

  IF v_actual <> v_expected THEN
    RAISE EXCEPTION 'DATA_REJECTED / COUNT_MISMATCH: المتوقع % والفعلي % — توقف قبل أي تأكيد',
      v_expected, v_actual USING ERRCODE = '23514';
  END IF;

  SELECT count(*) INTO v_left
    FROM public.custom_roles c JOIN _cls s ON s.role_id = c.id
   WHERE c.base_role IS NULL;
  IF v_left > 0 THEN
    RAISE EXCEPTION 'DATA_REJECTED / UNCLASSIFIED: % صف في النطاق لسه بلا تصنيف بعد التشغيل', v_left
      USING ERRCODE = '23514';
  END IF;

  SELECT count(DISTINCT tenant_id) INTO v_approved FROM _cls WHERE tenant_id IS NOT NULL;
  SELECT count(*) INTO v_rest FROM _cls WHERE NOT will_change;
  SELECT count(*) INTO v_checked FROM _scope_status WHERE status='checked';
  SELECT count(*) INTO v_skipped FROM _scope_status WHERE status='skipped';
  SELECT count(*) INTO v_notfound FROM _scope_status WHERE status='not_found';
  v_bad := v_skipped + v_notfound;

  RAISE NOTICE 'SNAPSHOT run_id=% rows=% version=% sha=%', v_run, v_expected, v_ver, v_sha;

  IF v_bad > 0 THEN
    RAISE NOTICE 'RESULT=PARTIAL_SUCCESS run_id=% approved=% checked=% skipped=% not_found=% classified_now=% already_correct=% tenants_with_scope_rows=%',
      v_run, v_checked + v_skipped + v_notfound, v_checked, v_skipped, v_notfound, v_actual, v_rest, v_approved;
  ELSE
    RAISE NOTICE 'RESULT=FULL_SUCCESS run_id=% approved=% checked=% skipped=0 not_found=0 classified_now=% already_correct=% tenants_with_scope_rows=%',
      v_run, v_checked, v_checked, v_actual, v_rest, v_approved;
  END IF;
END $$;

COMMIT;
