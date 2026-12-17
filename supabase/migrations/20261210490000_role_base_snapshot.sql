-- =====================================================================
-- 20261210490000_role_base_snapshot.sql   (v8)
--
-- ملف مستقل: سجل رجوع التصنيف. مش جزء من «ملء التصنيف»، ومش جزء من الرجوع.
--
-- ============ التغييرات في v8 (على v7) ============
--  ١) **مدة الاحتفاظ من الأحدث:** القَطع بيتحسب من `GREATEST(captured_at, rolled_back_at)`
--     مش من وقت اللقطة بس. تشغيل اتزرع في يناير واترجّع في مارس بيتحفظ من مارس.
--  ٢) **COMPLETE مسجّلة ≠ صفوف راجعة:** التنظيف بيتحقق من **حالة الصفوف الفعلية**
--     في public.custom_roles (كل صف رجع لقيمة base_role_before) قبل الحذف.
--     صف مش مطابق أو محذوف → `PURGE_SKIP reason=NOT_VERIFIED` والسجل بيفضل.
--  ٣) **فحص قيد الحالة بالتعريف:** `pg_get_constraintdef` مش الاسم. قيد بنفس الاسم
--     بتعريف مختلف → `DATA_REJECTED / STATE_CONSTRAINT_MISMATCH`، والتعريف المطبّق
--     بيتطبع في `SNAPSHOT_STATE_CONSTRAINT def=…`.
--
-- ============ التغييرات في v7 (على v6) ============
--  ١) **ذرّية دالة التنظيف:** v6 كان بيعمل CREATE FUNCTION وREVOKE في autocommit
--     (مفيش BEGIN بعد COMMIT المرحلة ١)، فالدالة كانت موجودة بلاحقها الافتراضي
--     (EXECUTE لـPUBLIC) لفترة بين الأمرين. v7 بيلفّ الاتنين في معاملة واحدة.
--  ٢) **التحقق وقت الحذف نفسه:** شرط الاكتمال بقى جوّه DELETE نفسه + قفل صفوف
--     التشغيل (FOR UPDATE) وإعادة فحص بعد القفل — مش اعتماد على العمود في استعلام
--     الاختيار بس.
--  ٣) **خطة ترقية صريحة:** ALTER TABLE … ADD COLUMN IF NOT EXISTS للأعمدة التلاتة
--     اللي v6 بيضيفها، + ضمان القيد CHECK، + فحص اكتمال الأعمدة بعد الترقية.
--     الجدول الموجود بنسخة أقدم بيتحدّث بدل ما التصنيف يتوقف على فحص الأعمدة.
--
-- ============ الوصول (بند إفصاح) ============
--   المالك: مالك الكائن الفعلي (relowner)، والوصول له هو ومسؤول التشغيل فقط.
--   **صفر وصول لـ anon · authenticated · service_role · PUBLIC.**
--   service_role كان بيقرا سجل كل الشركات (المنفّذ والتغييرات) — اتشال، لأن ده
--   إفصاح محتاج قرار ومش لازم لتنفيذ أي حاجة.
--
-- ============ التحقق ============
--   **أثر جزئي مقصود:** الملف على مرحلتين، والسحب بيتكوميت في الأولى. لو الفحص في
--   المرحلة ٢ فشل، السحب بيفضل — وده مقصود ومقيس، مش ترحيل ذري.
--   على مرحلتين: (١) إنشاء الكائنات + سحب كل المنح، و**COMMIT**؛
--   (٢) فحص مستقل بعد الـCOMMIT، فيه سحب تصحيحي لأي منحة لسه مفتوحة، وبيرمي لو
--   فضل حاجة. لأن السحب اتحفظ في المرحلة ١، فشل الفحص **مش بيرجّعه**.
--   فحص الوراثة مربوط بـ**مالك الكائن الفعلي** (pg_get_userbyid(relowner))،
--   مش باسم دور مفترض.
--
-- ============ الاحتفاظ ============
--   المسؤول: مشغّل الميجريشن، عبر private.role_base_snapshot_purge(_days).
--   القواعد المفروضة:
--     • الحذف مربوط بعمود الحالة الصريح `state = 'COMPLETE'` + المدة، **ومتحقق
--       من الصفوف نفسها** (v8). `PARTIAL`
--       (محتاج استكمال) و`OPEN` **مش بيتحذفوا** مهما كان عمرهم — لأن الرجوع
--       الجزئي بيكتب نفس الطابع الزمني. مفيش مطابقة نص حر.
--     • كل حذف بيتسجل في private.role_base_snapshot_purge_log: المنفّذ · عدد
--       الصفوف · run_id · عدد الأيام.
--     • **بصمة فاضية مرفوضة:** لازم nazra.purge_actor يكون مظبوط، وإلا توقف.
-- =====================================================================
BEGIN;

CREATE SCHEMA IF NOT EXISTS private;

CREATE TABLE IF NOT EXISTS private.role_base_snapshot (
  id bigserial PRIMARY KEY,
  run_id uuid NOT NULL,
  role_id uuid NOT NULL,
  tenant_id uuid,
  role_name text NOT NULL,
  base_role_before public.app_role,
  base_role_after  public.app_role,
  row_xmin xid,
  pkg_version text NOT NULL,
  pkg_sha256  text,
  actor       text NOT NULL,
  captured_at timestamptz NOT NULL DEFAULT now(),
  rolled_back_at timestamptz,
  rollback_note  text,
  rollback_actor text,
  state text NOT NULL DEFAULT 'OPEN' CHECK (state IN ('OPEN','PARTIAL','COMPLETE')),
  rollback_attempts integer NOT NULL DEFAULT 0
);

CREATE UNIQUE INDEX IF NOT EXISTS role_base_snapshot_run_role
  ON private.role_base_snapshot (run_id, role_id);
CREATE INDEX IF NOT EXISTS role_base_snapshot_captured_idx
  ON private.role_base_snapshot (captured_at);

-- ---------------------------------------------------------------------
-- (v7) خطة الترقية: جدول موجود بنسخة أقدم (v6 وأقدم) بيتحدّث بدل ما يتوقف.
-- كل الأوامر idempotent. الترتيب: أعمدة ← قيد ← فحص اكتمال.
-- ---------------------------------------------------------------------
ALTER TABLE private.role_base_snapshot ADD COLUMN IF NOT EXISTS rollback_actor text;
ALTER TABLE private.role_base_snapshot ADD COLUMN IF NOT EXISTS rollback_attempts integer NOT NULL DEFAULT 0;
ALTER TABLE private.role_base_snapshot ADD COLUMN IF NOT EXISTS state text NOT NULL DEFAULT 'OPEN';
ALTER TABLE private.role_base_snapshot ADD COLUMN IF NOT EXISTS rolled_back_at timestamptz;
ALTER TABLE private.role_base_snapshot ADD COLUMN IF NOT EXISTS rollback_note text;

DO $$
DECLARE
  v_req text[] := ARRAY['id','run_id','role_id','tenant_id','role_name','base_role_before',
                        'base_role_after','row_xmin','pkg_version','pkg_sha256','actor','captured_at',
                        'rolled_back_at','rollback_note','rollback_actor','state','rollback_attempts'];
  v_missing text := '';
  v_ok int := 0;
  v_ok_def text;
  v_bad_def text;
  c text;
BEGIN
  -- (v8) ضمان قيد الحالة: الفحص على **تعريف القيد** (pg_get_constraintdef) مش على اسمه.
  -- قيد بنفس الاسم بتعريف مختلف = توقف صريح، مش «موجود خلاص».
  SELECT count(*) INTO v_ok
    FROM pg_constraint
   WHERE conrelid = 'private.role_base_snapshot'::regclass
     AND contype = 'c'
     AND pg_get_constraintdef(oid) LIKE '%state%'
     AND pg_get_constraintdef(oid) LIKE '%''OPEN''%'
     AND pg_get_constraintdef(oid) LIKE '%''PARTIAL''%'
     AND pg_get_constraintdef(oid) LIKE '%''COMPLETE''%';

  IF v_ok = 0 THEN
    SELECT pg_get_constraintdef(oid) INTO v_bad_def
      FROM pg_constraint
     WHERE conrelid = 'private.role_base_snapshot'::regclass
       AND conname = 'role_base_snapshot_state_chk';
    IF v_bad_def IS NOT NULL THEN
      RAISE EXCEPTION 'DATA_REJECTED / STATE_CONSTRAINT_MISMATCH: القيد role_base_snapshot_state_chk موجود بتعريف مختلف: %', v_bad_def
        USING ERRCODE = '23514';
    END IF;
    BEGIN
      ALTER TABLE private.role_base_snapshot
        ADD CONSTRAINT role_base_snapshot_state_chk
        CHECK (state IN ('OPEN','PARTIAL','COMPLETE'));
    EXCEPTION WHEN duplicate_object THEN NULL;
    END;
  END IF;

  SELECT pg_get_constraintdef(oid) INTO v_ok_def
    FROM pg_constraint
   WHERE conrelid = 'private.role_base_snapshot'::regclass
     AND contype = 'c'
     AND pg_get_constraintdef(oid) LIKE '%state%'
     AND pg_get_constraintdef(oid) LIKE '%''COMPLETE''%'
   LIMIT 1;
  RAISE NOTICE 'SNAPSHOT_STATE_CONSTRAINT def=%', coalesce(v_ok_def,'-');

  FOREACH c IN ARRAY v_req LOOP
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema='private' AND table_name='role_base_snapshot' AND column_name=c) THEN
      v_missing := v_missing || CASE WHEN v_missing = '' THEN '' ELSE ',' END || c;
    END IF;
  END LOOP;
  IF v_missing <> '' THEN
    RAISE EXCEPTION 'DATA_REJECTED / UPGRADE_INCOMPLETE: أعمدة ناقصة بعد الترقية: %', v_missing
      USING ERRCODE = '23514';
  END IF;
  RAISE NOTICE 'SNAPSHOT_UPGRADE columns=complete';
END $$;

CREATE TABLE IF NOT EXISTS private.role_base_snapshot_purge_log (
  id bigserial PRIMARY KEY,
  purged_at timestamptz NOT NULL DEFAULT now(),
  actor text NOT NULL CHECK (length(btrim(actor)) > 0),
  run_id uuid,
  rows_deleted integer NOT NULL,
  cutoff_days integer NOT NULL
);

REVOKE ALL ON private.role_base_snapshot FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.role_base_snapshot_purge_log FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE private.role_base_snapshot_id_seq FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON SEQUENCE private.role_base_snapshot_purge_log_id_seq FROM PUBLIC, anon, authenticated, service_role;

COMMIT;

-- ---------------------------------------------------------------------
-- مرحلة ٢: الفحص بعد ما السحب اتكوميت.
-- السحب في المرحلة ١ اتحفظ بـCOMMIT، فلو الفحص هنا رمى، السحب **بيفضل**.
-- ده اللي بيخلي «فشل الفحص» ما يسيبش منح مفتوحة.
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_open text := '';
  v_owner text;
  r record;
  pass int;
BEGIN
  FOR pass IN 1..2 LOOP
    v_open := '';

    FOR r IN
      SELECT rol, priv FROM (VALUES
        ('anon','SELECT'),('anon','INSERT'),('anon','UPDATE'),('anon','DELETE'),
        ('authenticated','SELECT'),('authenticated','INSERT'),('authenticated','UPDATE'),('authenticated','DELETE'),
        ('service_role','SELECT'),('service_role','INSERT'),('service_role','UPDATE'),('service_role','DELETE')
      ) AS v(rol, priv)
    LOOP
      IF has_table_privilege(r.rol, 'private.role_base_snapshot', r.priv) THEN
        EXECUTE format('REVOKE %s ON private.role_base_snapshot FROM %I', r.priv, r.rol);
        v_open := v_open || CASE WHEN v_open = '' THEN '' ELSE ',' END || r.rol || ':' || r.priv;
      END IF;
      IF has_table_privilege(r.rol, 'private.role_base_snapshot_purge_log', r.priv) THEN
        EXECUTE format('REVOKE %s ON private.role_base_snapshot_purge_log FROM %I', r.priv, r.rol);
        v_open := v_open || CASE WHEN v_open = '' THEN '' ELSE ',' END || r.rol || ':purge_log:' || r.priv;
      END IF;
    END LOOP;

    -- منح PUBLIC على مستوى الجدول أو الأعمدة
    FOR r IN
      SELECT c.relname AS rel, a.grantee::regrole::text AS grantee, a.privilege_type AS priv
        FROM pg_class c, aclexplode(c.relacl) a
       WHERE c.oid IN ('private.role_base_snapshot'::regclass, 'private.role_base_snapshot_purge_log'::regclass)
         AND a.grantee = 0
    LOOP
      EXECUTE format('REVOKE %s ON private.%I FROM PUBLIC', r.priv, r.rel);
      v_open := v_open || CASE WHEN v_open = '' THEN '' ELSE ',' END || 'PUBLIC:' || r.rel || ':' || r.priv;
    END LOOP;

    FOR r IN
      SELECT c.relname AS rel, a.attname AS col, x.privilege_type AS priv
        FROM pg_class c
        JOIN pg_attribute a ON a.attrelid = c.oid AND a.attacl IS NOT NULL
        CROSS JOIN LATERAL aclexplode(a.attacl) x
       WHERE c.oid IN ('private.role_base_snapshot'::regclass, 'private.role_base_snapshot_purge_log'::regclass)
    LOOP
      EXECUTE format('REVOKE %s (%I) ON private.%I FROM PUBLIC, anon, authenticated, service_role', r.priv, r.col, r.rel);
      v_open := v_open || CASE WHEN v_open = '' THEN '' ELSE ',' END || 'COLUMN:' || r.rel || '.' || r.col || ':' || r.priv;
    END LOOP;

    EXIT WHEN v_open = '';
    RAISE NOTICE 'SNAPSHOT_ACL pass=% revoked=%', pass, v_open;
  END LOOP;

  -- فحص الوراثة مربوط بالمالك الفعلي
  SELECT pg_get_userbyid(c.relowner) INTO v_owner
    FROM pg_class c WHERE c.oid = 'private.role_base_snapshot'::regclass;
  IF EXISTS (
    SELECT 1 FROM pg_roles pr
     WHERE pr.rolname IN ('anon','authenticated','service_role')
       AND pg_has_role(pr.rolname, v_owner, 'MEMBER')
  ) THEN
    v_open := v_open || CASE WHEN v_open = '' THEN '' ELSE ',' END || 'INHERITED:' || v_owner;
  END IF;

  RAISE NOTICE 'SNAPSHOT_ACL final open=% owner=%', coalesce(nullif(v_open,''),'none'), v_owner;

  IF v_open <> '' THEN
    RAISE EXCEPTION 'PERMISSION_DENIED / SNAPSHOT_ACL_OPEN: %', v_open USING ERRCODE = '42501';
  END IF;
END $$;

-- ---------------------------------------------------------------------
-- (v7/v8) التقليم — إنشاء الدالة وتقييد صلاحياتها في **معاملة واحدة**.
-- في v6 كانوا في autocommit، فالدالة كانت بتوجد بلاحقها الافتراضي (EXECUTE لـPUBLIC)
-- بين الأمرين. دلوقتي مفيش لحظة تكون فيها الدالة موجودة وقابلة للتنفيذ من PUBLIC.
-- ---------------------------------------------------------------------
BEGIN;

CREATE OR REPLACE FUNCTION private.role_base_snapshot_purge(_days integer DEFAULT 30)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $$
DECLARE
  v_actor text := nullif(btrim(coalesce(current_setting('nazra.purge_actor', true), '')), '');
  v_n integer := 0;
  r record;
  v_del integer;
  v_unverified integer;
BEGIN
  IF _days IS NULL OR _days < 1 THEN
    RAISE EXCEPTION 'PURGE_INPUT_INVALID: الأيام لازم تكون >= 1' USING ERRCODE = '22023';
  END IF;
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'PURGE_ACTOR_MISSING: اضبط nazra.purge_actor — التقليم بيتسجل بمنفّذ، ومفيش بصمة فاضية'
      USING ERRCODE = '22023';
  END IF;

  FOR r IN
    SELECT DISTINCT s.run_id
      FROM private.role_base_snapshot s
     WHERE s.state = 'COMPLETE'
       -- (v8) العمر من **الأحدث** بين وقت اللقطة ووقت اكتمال الرجوع.
       AND GREATEST(s.captured_at, coalesce(s.rolled_back_at, s.captured_at))
           < now() - make_interval(days => _days)
  LOOP
    -- قفل كل صفوف التشغيل قبل القرار، وبعدين نتحقق تاني **وقت الحذف**.
    PERFORM 1 FROM private.role_base_snapshot s WHERE s.run_id = r.run_id FOR UPDATE;

    IF EXISTS (
      SELECT 1 FROM private.role_base_snapshot s
       WHERE s.run_id = r.run_id
         AND (s.state IS DISTINCT FROM 'COMPLETE'
              OR GREATEST(s.captured_at, coalesce(s.rolled_back_at, s.captured_at))
                 >= now() - make_interval(days => _days))
    ) THEN
      RAISE NOTICE 'PURGE_SKIP run_id=% reason=STATE_OR_AGE_CHANGED', r.run_id;
      CONTINUE;
    END IF;

    -- (v8) COMPLETE مسجّلة مش دليل. لازم الصفوف نفسها تكون رجعت لقيمتها قبل التصنيف.
    -- صف محذوف أو قيمته مختلفة → السجل بيفضل (اتجاه آمن)، والسبب بيتطبع بالعدد.
    SELECT count(*) INTO v_unverified
      FROM private.role_base_snapshot s
      LEFT JOIN public.custom_roles c ON c.id = s.role_id
     WHERE s.run_id = r.run_id
       AND (c.id IS NULL OR c.base_role IS DISTINCT FROM s.base_role_before);

    IF v_unverified > 0 THEN
      RAISE NOTICE 'PURGE_SKIP run_id=% reason=NOT_VERIFIED unverified_rows=% — state=COMPLETE مسجّلة، بس الصفوف مش مطابقة لقيمة ما قبل التصنيف', r.run_id, v_unverified;
      CONTINUE;
    END IF;

    DELETE FROM private.role_base_snapshot s
     WHERE s.run_id = r.run_id
       AND s.state = 'COMPLETE'
       AND GREATEST(s.captured_at, coalesce(s.rolled_back_at, s.captured_at))
           < now() - make_interval(days => _days);
    GET DIAGNOSTICS v_del = ROW_COUNT;
    INSERT INTO private.role_base_snapshot_purge_log (actor, run_id, rows_deleted, cutoff_days)
    VALUES (v_actor, r.run_id, v_del, _days);
    v_n := v_n + v_del;
  END LOOP;

  RETURN v_n;
END $$;

REVOKE ALL ON FUNCTION private.role_base_snapshot_purge(integer) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
