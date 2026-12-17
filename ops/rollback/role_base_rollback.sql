-- =====================================================================
-- role_base_rollback.sql   (v5)
--
-- ملف رجوع تنفيذي مستقل لتصنيف الأدوار (ops/classify/role_base_classify.sql).
--
-- ============ التغييرات في v5 (على v4) ============
--  ١) **معرّف القفل واحد:** المفتاح بيتحسب من الصيغة القانونية للـuuid بعد التحويل
--     (`v_run::text`)، مش من النص الخام — فالحروف الكبيرة/الصغيرة والمسافات بتوصل
--     لنفس القفل. قبل كده كان ممكن نفس التشغيل ياخد قفلين مختلفين حسب طريقة الكتابة.
--  ٢) **عدّادات واحدة:** `restored · not_restored · deleted · modified · total`
--     بنفس الأسماء ونفس النطاق في كل سطر وكل `rollback_note` — مفيش نطاقين.
--  ٣) **`COMPLETE` مسجّلة ≠ صفوف راجعة:** على مسار `NO_CHANGE` الملف بيتحقق من
--     حالة الصفوف الفعلية في public.custom_roles ويطبع `verified_rows`/`unverified_rows`،
--     و`ROLLBACK_STATE_DRIFT` لو فيه انحراف. صفر كتابة في الحالتين.
--  ٤) **`PARTIAL → COMPLETE` مش مثبت باختبار:** المسار موجود (إعادة تشغيل بعد تصحيح
--     يدوي بتحسب `pending=0` فتقفل بسبب مسجّل)، لكنه **غير مغطّى باختبار** على نسخة
--     مسترجعة، وبيتطبع كـ`completion=UNVERIFIED_PATH` عشان ما يتقريش كضمان.
--
-- ============ موقع الملف ============
--  ده **مش ترحيل**، ومكانه **بره مجلد الترحيلات تمامًا**: ops/rollback/.
--  مفيش رقم وقت في الاسم، ومفيش أي ترتيب ضمني، ومينفعش يتنفّذ تلقائيًا مع
--  `db push` أو أي أداة بتنفّذ الملفات المعلّقة بالترتيب.
--
-- ============ التفويض ============
--      SET nazra.rollback_run_id     = '<run_id>';
--      SET nazra.rollback_authorized = 'YES';
--      SET nazra.rollback_actor      = '<who>';
--      \i ops/rollback/role_base_rollback.sql
--
--  **`nazra.rollback_authorized` شرط جوه السكربت، مش إثبات إذن بشري.** أي حد
--  يقدر يشغّل الملف يقدر يضبطه. الإذن قرار خارج القاعدة، ومسؤوليته على المشغّل.
--  و`nazra.rollback_actor` **بيان** بمن نفّذ، مش تحقق هوية.
--
-- ============ الحالة ============
--  الحالة في العمود `state` في private.role_base_snapshot بنفس قاموس الجدول:
--  OPEN · PARTIAL · COMPLETE. و`state` بيدوّر **دورة الرجوع** مش دورة التصنيف:
--  `OPEN` بعد تصنيف ناجح معناها «مفيش رجوع اتعمل»، مش «التصنيف ناقص».
--  وكل محاولة بتزوّد `rollback_attempts` وبتسجّل `rollback_actor`.
--
-- ============ السلوك — مسار واحد، بلا ازدواج ============
--  ١) `state='COMPLETE'` → **`ROLLBACK_NO_CHANGE` بصفر كتابة**. مفيش UPDATE خالص.
--  ٢) `state` تانية وفيه صفوف محتاجة رجوع → الرجوع بيتنفّذ، والنتيجة
--     `COMPLETE` أو `PARTIAL` حسب المتبقّي، والسبب بيتسجل في `rollback_note`
--     (`reason=RESTORED`).
--  ٣) `state` تانية ومفيش صف محتاج رجوع → بيتكتب إقفال بسبب مسجّل
--     (`reason=NOTHING_PENDING`) والنتيجة `COMPLETE`. الكتابة هنا مقصودة:
--     بتسجل إن المحاولة حصلت وإن مفيش حاجة اترجعت.
--  ٤) **سطر `RESULT=` واحد بس لكل تشغيل**، بيتطبع بعد الـCOMMIT من الحالة
--     المسجلة. مفيش طباعة `COMPLETE` بعد `NO_CHANGE` لنفس التشغيل.
--
--  الصف اللي اتغيّر بعد التشغيل (xmin مختلف) بيتخطى ويُحسب في not_restored.
--  الصفوف المحذوفة بتُحسب في deleted. والقيمة بعد الرجوع ممكن ترجع NULL:
--  الدور يرجع «غير مصنّف» والبوابة بتعامله كغير مدير — ده نجاح مش فشل.
--
-- ============ v4: التزامن · ربط المحاولة · مصير الصفوف غير القابلة للرجوع ============
--  • **قفل لكل تشغيل:** `pg_try_advisory_xact_lock` على (rollback, run_id). محاولة
--    متوازية لنفس التشغيل بترجع `ROLLBACK_IN_PROGRESS` قبل أي قراءة أو كتابة.
--  • **ربط المحاولة:** النص بيسجّل `version` و`sha` و`captured_at` بتاعة التشغيل
--    الأصلي + وقت المحاولة + `actor`. **`actor` بيان، مش تحقق هوية.**
--  • **مصير الصفوف غير القابلة للرجوع:** بتتحسب بالسبب — `deleted` (الصف اتحذف)
--    و`modified` (اتغيّر بعد التعبئة فـxmin اختلف) — وبتتطبع في سطر `ROLLBACK_MANUAL`
--    مع الاستعلام اللي بيسردها. `PARTIAL` **حالة نهائية تحتاج تدخّل بشري**، مش
--    حالة معلّقة للأبد: الأداة ما بتعيدش المحاولة تلقائيًا، ومحدش بيعتبر الصف رجع.
--
-- ============ النتيجة وأكواد الخطأ ============
--  RESULT=ROLLBACK_COMPLETE   رجوع كامل أو إقفال مسجّل                    exit 0
--  RESULT=ROLLBACK_NO_CHANGE  مكتمل قبل كده · صفر كتابة                  exit 0
--  RESULT=ROLLBACK_PARTIAL    رجوع ناقص **اتثبت**                        exit ≠ 0
--  ROLLBACK_PRECONDITION_FAILED (SQLSTATE 23514) = فشل قبل التثبيت، صفر تغيير
--  ROLLBACK_IN_PROGRESS          (SQLSTATE 55P03) = محاولة متوازية لنفس التشغيل
--  ROLLBACK_PARTIAL_COMMITTED   (SQLSTATE P0001) = نتيجة جزئية اتثبتت،
--                                                  متعيدش تلقائيًا
--  حالة الخروج مسؤولية المشغّل: لازم `psql -v ON_ERROR_STOP=1` (أو ops/preflight.sh).
--
-- الحد المعروف: VACUUM FREEZE أو استرجاع غيّر xmin → الصف بيتخطى (اتجاه آمن).
-- =====================================================================
BEGIN;

DO $$
DECLARE
  v_run_text text := nullif(btrim(coalesce(current_setting('nazra.rollback_run_id', true), '')), '');
  v_auth text := upper(nullif(btrim(coalesce(current_setting('nazra.rollback_authorized', true), '')), ''));
  v_actor text := nullif(btrim(coalesce(current_setting('nazra.rollback_actor', true), '')), '');
  v_req text[] := ARRAY['state','rollback_attempts','rollback_actor'];
  v_missing_cols text := '';
  c text;
  v_run uuid;
  v_total int; v_restored int := 0; v_pending int := 0; v_deleted int := 0; v_modified int := 0;
  v_unverified int := 0;
  v_state text; v_prev_note text;
  v_pkg_ver text; v_pkg_sha text; v_captured timestamptz;
BEGIN
  -- (٠) الشروط — قبل أي كتابة
  IF v_auth IS DISTINCT FROM 'YES' THEN
    RAISE EXCEPTION 'ROLLBACK_PRECONDITION_FAILED / NOT_AUTHORIZED: مفيش تفويض صريح — اضبط nazra.rollback_authorized = ''YES'' (شرط سكربت، مش إثبات إذن بشري)'
      USING ERRCODE = '23514';
  END IF;

  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'ROLLBACK_PRECONDITION_FAILED / ACTOR_MISSING: اضبط nazra.rollback_actor = ''<who>'' (بيان بالمنفّذ، مش تحقق هوية)'
      USING ERRCODE = '23514';
  END IF;

  IF v_run_text IS NULL THEN
    RAISE EXCEPTION 'ROLLBACK_PRECONDITION_FAILED / TARGET_MISSING: اضبط nazra.rollback_run_id = ''<run_id>'''
      USING ERRCODE = '23514';
  END IF;
  BEGIN
    v_run := v_run_text::uuid;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'ROLLBACK_PRECONDITION_FAILED / TARGET_INVALID: المعرّف مش uuid صالح'
      USING ERRCODE = '23514';
  END;

  IF to_regclass('private.role_base_snapshot') IS NULL THEN
    RAISE EXCEPTION 'ROLLBACK_PRECONDITION_FAILED / DEPENDENCY_MISMATCH: جدول الرجوع مش موجود'
      USING ERRCODE = '23514';
  END IF;

  -- (v4) قفل لكل تشغيل: محاولة متوازية لنفس الـrun_id بترجع فورًا
  -- (v5) المفتاح من الصيغة القانونية بعد التحويل، مش من النص الخام
  IF NOT pg_try_advisory_xact_lock(hashtext('nazra.role_base_rollback'), hashtext(v_run::text)) THEN
    RAISE EXCEPTION 'ROLLBACK_IN_PROGRESS: فيه محاولة رجوع شغالة لنفس التشغيل (% ) — مفيش قراءة ولا كتابة', v_run_text
      USING ERRCODE = '55P03';
  END IF;

  -- (v4) بيانات التشغيل الأصلي — بتتربط بكل محاولة
  SELECT max(pkg_version), left(coalesce(max(pkg_sha256),'-'), 12), min(captured_at)
    INTO v_pkg_ver, v_pkg_sha, v_captured
    FROM private.role_base_snapshot WHERE run_id = v_run;

  -- (v3) اكتمال الأعمدة: عدّ المطلوب ومقارنته، والأعمدة الناقصة بالاسم
  FOREACH c IN ARRAY v_req LOOP
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema='private' AND table_name='role_base_snapshot'
                      AND column_name = c) THEN
      v_missing_cols := v_missing_cols || CASE WHEN v_missing_cols = '' THEN '' ELSE ',' END || c;
    END IF;
  END LOOP;
  IF v_missing_cols <> '' THEN
    RAISE EXCEPTION 'ROLLBACK_PRECONDITION_FAILED / DEPENDENCY_MISMATCH: أعمدة ناقصة في سجل اللقطة: % (المطلوب: %)',
      v_missing_cols, array_to_string(v_req, ',')
      USING ERRCODE = '23514';
  END IF;

  SELECT count(*) INTO v_total FROM private.role_base_snapshot WHERE run_id = v_run;
  IF v_total = 0 THEN
    RAISE EXCEPTION 'ROLLBACK_PRECONDITION_FAILED / TARGET_NOT_FOUND: مفيش سجل بالمعرّف ده'
      USING ERRCODE = '23514';
  END IF;

  SELECT max(state) INTO v_state FROM private.role_base_snapshot WHERE run_id = v_run;

  -- (١) مكتمل قبل كده: صفر كتابة — بس مع تحقق فعلي من الصفوف (v5)
  IF v_state = 'COMPLETE' THEN
    SELECT count(*) INTO v_unverified
      FROM private.role_base_snapshot s
      LEFT JOIN public.custom_roles c2 ON c2.id = s.role_id
     WHERE s.run_id = v_run
       AND (c2.id IS NULL OR c2.base_role IS DISTINCT FROM s.base_role_before);

    PERFORM set_config('nazra.rollback_outcome', 'NO_CHANGE', false);
    PERFORM set_config('nazra.rollback_verify',
                       CASE WHEN v_unverified = 0 THEN 'verified' ELSE 'unverified' END, false);
    RAISE NOTICE 'ROLLBACK_SKIP state=COMPLETE total=% restored=% not_restored=% deleted=% modified=% verified_rows=% unverified_rows=% — مفيش أي كتابة',
      v_total, v_total - v_unverified, v_unverified, 0, v_unverified, v_total - v_unverified, v_unverified;
    IF v_unverified > 0 THEN
      RAISE NOTICE 'ROLLBACK_STATE_DRIFT run_id=% unverified_rows=% — العمود بيقول COMPLETE بس الصفوف مش مطابقة لقيمة ما قبل التصنيف. السجل ما اتمسحش؛ محتاج مراجعة بشرية', v_run, v_unverified;
    END IF;
    RETURN;
  END IF;

  SELECT coalesce(max(rollback_note), '-') INTO v_prev_note
    FROM private.role_base_snapshot WHERE run_id = v_run;

  -- (٢) مفيش صف محتاج رجوع: إقفال بسبب مسجّل
  SELECT count(*) INTO v_pending
    FROM private.role_base_snapshot s
    LEFT JOIN public.custom_roles c2 ON c2.id = s.role_id
   WHERE s.run_id = v_run
     AND (c2.id IS NULL OR c2.base_role IS DISTINCT FROM s.base_role_before);

  IF v_pending = 0 THEN
    UPDATE private.role_base_snapshot
       SET state = 'COMPLETE',
           rolled_back_at = coalesce(rolled_back_at, now()),
           rollback_attempts = coalesce(rollback_attempts, 0) + 1,
           rollback_actor = v_actor,
           rollback_note = format('reason=NOTHING_PENDING restored=0 not_restored=0 deleted=0 total=%s previous_state=%s version=%s sha=%s captured_at=%s attempt_at=%s actor=%s | prev: %s',
                                  v_total, coalesce(v_state,'OPEN'), coalesce(v_pkg_ver,'-'), coalesce(v_pkg_sha,'-'),
                                  coalesce(v_captured::text,'-'), now(), v_actor, left(v_prev_note, 240))
     WHERE run_id = v_run;
    PERFORM set_config('nazra.rollback_outcome', 'COMPLETE', false);
    IF v_state = 'PARTIAL' THEN
      PERFORM set_config('nazra.rollback_verify', 'UNVERIFIED_PATH', false);
      RAISE NOTICE 'ROLLBACK_COMPLETE_AFTER_PARTIAL run_id=% previous_state=PARTIAL completion=UNVERIFIED_PATH — المسار مقروء من الكود ومش مغطّى باختبار على نسخة مسترجعة', v_run;
    END IF;
    RAISE NOTICE 'ROLLBACK_WRITE reason=NOTHING_PENDING state=COMPLETE total=% restored=0 not_restored=0 deleted=0 modified=0 previous_state=%', v_total, coalesce(v_state,'OPEN');
    RETURN;
  END IF;

  -- (٣) الرجوع: الصفوف اللي لسه بقيمتها اللي التصنيف كتبها
  UPDATE public.custom_roles cr
     SET base_role = s.base_role_before
    FROM private.role_base_snapshot s
   WHERE s.run_id = v_run
     AND cr.id = s.role_id
     AND cr.xmin = s.row_xmin;
  GET DIAGNOSTICS v_restored = ROW_COUNT;

  SELECT count(*) FILTER (WHERE c2.id IS NOT NULL),
         count(*) FILTER (WHERE c2.id IS NULL)
    INTO v_pending, v_deleted
    FROM private.role_base_snapshot s
    LEFT JOIN public.custom_roles c2 ON c2.id = s.role_id
   WHERE s.run_id = v_run
     AND (c2.id IS NULL OR c2.base_role IS DISTINCT FROM s.base_role_before);

  -- (v4) تفصيل اللي مش قابل للرجوع: محذوف مقابل متغيّر بعد التعبئة
  SELECT count(*) FILTER (WHERE c2.id IS NOT NULL)
    INTO v_modified
    FROM private.role_base_snapshot s
    LEFT JOIN public.custom_roles c2 ON c2.id = s.role_id
   WHERE s.run_id = v_run
     AND c2.id IS NOT NULL
     AND c2.base_role IS DISTINCT FROM s.base_role_before;

  IF v_pending > 0 THEN
    RAISE NOTICE 'ROLLBACK_MANUAL run_id=% restored=% not_restored=% deleted=% modified=% total=% — محتاجة تدخّل بشري: الصفوف دي مش هترجع بالأداة (شوف الاستعلام في ops/rollback/README.md)',
      v_run, v_restored, v_pending, v_deleted, v_modified, v_total;
  END IF;

  UPDATE private.role_base_snapshot
     SET state = CASE WHEN v_pending = 0 THEN 'COMPLETE' ELSE 'PARTIAL' END,
         rolled_back_at = CASE WHEN v_pending = 0 THEN now() ELSE rolled_back_at END,
         rollback_attempts = coalesce(rollback_attempts, 0) + 1,
         rollback_actor = v_actor,
         rollback_note = format('reason=RESTORED restored=%s not_restored=%s deleted=%s modified=%s total=%s previous_state=%s version=%s sha=%s captured_at=%s attempt_at=%s actor=%s | prev: %s',
                                v_restored, v_pending, v_deleted, v_modified, v_total,
                                coalesce(v_state,'OPEN'), coalesce(v_pkg_ver,'-'), coalesce(v_pkg_sha,'-'),
                                coalesce(v_captured::text,'-'), now(), v_actor, left(v_prev_note, 200))
   WHERE run_id = v_run;

  PERFORM set_config('nazra.rollback_outcome',
                     CASE WHEN v_pending = 0 THEN 'COMPLETE' ELSE 'PARTIAL' END, false);
  RAISE NOTICE 'ROLLBACK_WRITE reason=RESTORED restored=% not_restored=% deleted=% modified=% total=%',
    v_restored, v_pending, v_deleted, v_modified, v_total;
END $$;

COMMIT;

-- بعد الـCOMMIT: سطر RESULT واحد من الحالة المسجلة.
-- P0001 = نتيجة جزئية اتثبتت (مش صفر تغيير) · لا استثناء = كامل أو لا شيء.
DO $$
DECLARE
  v_out text := coalesce(current_setting('nazra.rollback_outcome', true), '');
  v_run uuid := btrim(coalesce(current_setting('nazra.rollback_run_id', true), ''))::uuid;
  v_state text; v_note text; v_attempts int;
  v_verify text := coalesce(current_setting('nazra.rollback_verify', true), '');
BEGIN
  SELECT max(state), coalesce(max(rollback_note),'-'), coalesce(max(rollback_attempts),0)
    INTO v_state, v_note, v_attempts
    FROM private.role_base_snapshot WHERE run_id = v_run;

  IF v_out = 'PARTIAL' THEN
    RAISE EXCEPTION 'ROLLBACK_PARTIAL_COMMITTED / RESULT=ROLLBACK_PARTIAL: رجوع ناقص اتثبت (state=PARTIAL attempt=%) — متعيدش تلقائيًا، راجع المتبقي (% )', v_attempts, v_note
      USING ERRCODE = 'P0001';
  ELSIF v_out = 'COMPLETE' THEN
    RAISE NOTICE 'RESULT=ROLLBACK_COMPLETE run_id=% state=% attempt=% %', v_run, v_state, v_attempts, v_note;
  ELSIF v_out = 'NO_CHANGE' THEN
    RAISE NOTICE 'RESULT=ROLLBACK_NO_CHANGE run_id=% state=% attempt=% verify=% — صفر كتابة', v_run, v_state, v_attempts, coalesce(nullif(v_verify,''),'-');
  ELSE
    RAISE NOTICE 'RESULT=ROLLBACK_UNKNOWN run_id=% outcome=% state=%', v_run, nullif(v_out,''), v_state;
  END IF;
END $$;
