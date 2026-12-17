-- =====================================================================
-- 20261210490000_role_base_snapshot.sql   (v7)
--
-- ملف مستقل: سجل رجوع التصنيف. مش جزء من «ملء التصنيف»، ومش جزء من الرجوع.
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
--     • الحذف مربوط بعمود الحالة الصريح `state = 'COMPLETE'` + المدة. `PARTIAL`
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
  c text;
BEGIN
  -- ضمان قيد الحالة (ADD CONSTRAINT مش بيدعم IF NOT EXISTS)
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid = 'private.role_base_snapshot'::regclass
                    AND contype = 'c' AND conname = 'role_base_snapshot_state_chk') THEN
    BEGIN
      ALTER TABLE private.role_base_snapshot
        ADD CONSTRAINT role_base_snapshot_state_chk
        CHECK (state IN ('OPEN','PARTIAL','COMPLETE'));
    EXCEPTION WHEN duplicate_object THEN NULL;
    END;
  END IF;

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
-- (v7) التقليم — إنشاء الدالة وتقييد صلاحياتها في **معاملة واحدة**.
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
     WHERE s.captured_at < now() - make_interval(days => _days)
       -- عمود الحالة الصريح بس. PARTIAL و OPEN ما بيتحذفوش مهما كان التاريخ.
       AND s.state = 'COMPLETE'
  LOOP
    -- (v7) قفل كل صفوف التشغيل قبل القرار، وبعدين نتحقق تاني **وقت الحذف**:
    -- شرط الاكتمال بيتأكد دلوقتي، مش بالاعتماد على العمود في استعلام الاختيار.
    PERFORM 1 FROM private.role_base_snapshot s WHERE s.run_id = r.run_id FOR UPDATE;

    IF EXISTS (
      SELECT 1 FROM private.role_base_snapshot s
       WHERE s.run_id = r.run_id
         AND (s.state IS DISTINCT FROM 'COMPLETE'
              OR s.captured_at >= now() - make_interval(days => _days))
    ) THEN
      RAISE NOTICE 'PURGE_SKIP run_id=% reason=STATE_OR_AGE_CHANGED', r.run_id;
      CONTINUE;
    END IF;

    DELETE FROM private.role_base_snapshot s
     WHERE s.run_id = r.run_id
       AND s.state = 'COMPLETE'
       AND s.captured_at < now() - make_interval(days => _days);
    GET DIAGNOSTICS v_del = ROW_COUNT;
    INSERT INTO private.role_base_snapshot_purge_log (actor, run_id, rows_deleted, cutoff_days)
    VALUES (v_actor, r.run_id, v_del, _days);
    v_n := v_n + v_del;
  END LOOP;

  RETURN v_n;
END $$;

REVOKE ALL ON FUNCTION private.role_base_snapshot_purge(integer) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
