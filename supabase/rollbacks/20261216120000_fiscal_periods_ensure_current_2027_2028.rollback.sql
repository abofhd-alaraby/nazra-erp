-- Rollback for 20261216120000_fiscal_periods_ensure_current_2027_2028.sql (v5) | sha256 of lines 2..N = 1b3abfa48cc5447f754a4f4aa9677d199ac24074345ab1ca426f13f9506b46cf
--
-- رجوع **محاولة مسمّاة**: المشغّل بيسمّي معرّف التشغيل قبل تشغيل الملف، والملف بيرجّع صفوف المحاولة دي بس.
--   • قبل التشغيل، سطر واحد (في نفس القاعدة):
--       insert into private.fiscal_rollback_target (run_id) values ('<run_id>');
--     ولو الهدف مش محدد أو فيه أكتر من سطر، الملف بيرفض وما بيعملش أي حاجة.
--   • بيمسح بس الصفوف المسجلة في private.fiscal_period_seed_log تحت معرّف التشغيل ده.
--   • **الفحص والحذف على نفس الصفوف المقفولة:** الملف بيقفل صفوف المحاولة بـ`select … for update` جوه
--     نفس المعاملة قبل أي فحص، والفحص (البصمة، الملكية، القيود) والحذف على نفس الصفوف المقفولة. مفيش
--     فجوة بين القراءة والمسح.
--   • بيقف ويرمي خطأ (وما بيحذفش أي حاجة) في الحالات دي:
--       – جدول السجل أو جدول التشغيلات أو جدول الهدف مش موجود.
--       – الهدف مش محدد أو فيه أكتر من سطر، أو معرّف التشغيل مش تابع للميجريشن ده أو اترجع قبل كده.
--       – صف من صفوف المحاولة اتغيّر بعد الزرع: ملكيته (tenant_id)، أو قيم محتواه (الاسم، التواريخ،
--         is_closed، status، created_at، closed_at، closed_by، updated_at)، أو الصف مش موجود.
--       – أي قيد محاسبي مسجل على فترة من فترات المحاولة، أو الـFK مش بيمنع الحذف.
--   • **ما بيحذفش قيود ولا بيقترح حذفها** — بيوقف ويبلّغ.
--   • بيمسح ويعدّ الصفوف الممسوحة فعلًا ويقارن بالمسجل؛ أي فرق = استثناء والمعاملة كلها بترجع.
--   • بيشيل فهرس ux_fiscal_periods_tenant_span بس لو الميجريشن هو اللي عمله (مسجل في جدول التشغيلات).
--   • لو فيه صفوف لمحاولات تانية لسه ما اترجعتش، بيسيبها وبيحتفظ بالكائنات عشان ترجّعها بعدين.
--   • الصفوف اللي معرّف التشغيل بتاعها NULL (صفوف قديمة بلا معرّف) والصفوف اللي معرّفها مش محاولة مسجلة
--     (فترات التريجر) **ما بتتمسحش**، وبتتسجل في اللوج كل واحدة بتصنيفها.
-- معاملة واحدة: إما يرجع كله أو مايرجعش حاجة.
--
-- ===== لو جدول السجل مش موجود: وقف آمن — مفيش استنتاج ومفيش إعادة بناء =====
-- الملف بيرفض ويرجع المعاملة قبل أي حذف أو إسقاط. الحالة بعد الرفض: الفترات موجودة زي ما هي،
-- والتريجر والدوال شغالين، ومفيش صف واحد اتمسح.
--
-- **ما تحاولش تعيد بناء السجل من شكل الصفوف ولا من أوقاتها.** الشكل والتوقيت ما بيثبتوش نسبة صف
-- لمحاولة معينة: صفوف الميجريشن وصفوف التريجر ليهم نفس الشكل بالظبط، وأي فترة سنوية قديمة بتشبههم.
-- أي إعادة بناء بالطريقة دي معناها قرار حذف مبني على استنتاج. الملف ده ما بيقدّمش دليل إعادة بناء،
-- وما بيعتبرش تطابق العدد دليل على تطابق الصفوف.
--
-- المسارين المقبولين، والاتنين بيحتاجوا مرجع مستقل:
--   (أ) استعادة من مرجع موثوق: نسخة `public.fiscal_periods` الكاملة اللي اتاخدت **قبل** التطبيق (النص
--       المحفوظ وقت التنفيذ) أو نسخة القاعدة. رجّع الحالة من المرجع، وبعدها قرر من جديد.
--   (ب) مطابقة صفوف مستقلة: لو فيه سجل نشر موثوق فيه الصفوف نفسها (dump/backup)، طابق صف بصف مع
--       الصفوف اللي اتسجلت وقت التنفيذ، وبموافقة بشرية مكتوبة. من غير مطابقة مستقلة: مفيش حذف.
--   ولو مفيش مرجع موثوق: **قف وبلّغ**. الحالة الحالية آمنة، وما فيش داعي لأي حذف يدوي.
--
-- ولإزالة الكائنات بس (من غير حذف أي فترة) لما القرار يكون إن الفترات تفضل:
--      drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants;
--      drop function if exists private.tenants_seed_fiscal_periods();
--      drop function if exists private.ensure_fiscal_periods(uuid, uuid);
--      drop function if exists private.fiscal_periods_gap(uuid, date, date);
--      drop function if exists private.fiscal_period_fp(uuid);
--      drop index if exists public.ux_fiscal_periods_tenant_span;

BEGIN;

DO $$
DECLARE
  _label      text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _run        uuid;
  _attempt    int;
  _targets    int;
  _ids        uuid[];
  _logged     int;
  _locked     int;
  _deleted    int;
  _journals   int;
  _fk_del     "char";
  _changed    text;
  _others     int;
  _other_runs text;
  _trigger_rows int;
  _orphans    int;
  _idx        boolean;
BEGIN
  IF to_regclass('private.fiscal_period_seed_log') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_seed_log is missing — nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;
  IF to_regclass('private.fiscal_period_run') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_run is missing — no attempt recorded; nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;
  IF to_regclass('private.fiscal_rollback_target') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_rollback_target is missing — the attempt to roll back is not named; nothing was deleted. Create it and name the attempt: insert into private.fiscal_rollback_target (run_id) values (''<run_id>'');';
  END IF;
  IF to_regprocedure('private.fiscal_period_fp(uuid)') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_fp(uuid) is missing — the content fingerprint cannot be verified; nothing was deleted';
  END IF;

  SELECT count(*) INTO _targets FROM private.fiscal_rollback_target;
  IF _targets <> 1 THEN
    RAISE EXCEPTION 'rollback refused: name exactly one attempt first — insert into private.fiscal_rollback_target (run_id) values (''<run_id>''); (rows now: %)', _targets;
  END IF;

  SELECT run_id INTO _run FROM private.fiscal_rollback_target LIMIT 1;

  SELECT attempt_no INTO _attempt
    FROM private.fiscal_period_run
   WHERE migration = _label AND run_id = _run AND rolled_back_at IS NULL;
  IF _attempt IS NULL THEN
    RAISE EXCEPTION 'rollback refused: run_id % is not an un-rolled-back attempt of % — nothing was deleted', _run, _label;
  END IF;

  SELECT array_agg(period_id), count(*) INTO _ids, _logged
    FROM private.fiscal_period_seed_log
   WHERE migration = _label AND run_id = _run;

  IF _ids IS NULL THEN
    RAISE NOTICE 'rollback: attempt % created no period(s) — nothing to delete for it', _attempt;
  ELSE
    -- قفل الصفوف المقصودة جوه نفس المعاملة قبل أي فحص
    PERFORM 1 FROM public.fiscal_periods WHERE id = ANY(_ids) FOR UPDATE;
    GET DIAGNOSTICS _locked = ROW_COUNT;

    SELECT string_agg(coalesce(t.slug, l.tenant_id::text) || ' / ' || l.year::text
                      || ' -> ' || coalesce(fp.name, '(الصف مش موجود)')
                      || ' (' || coalesce(fp.start_date::text, '?') || ' .. ' || coalesce(fp.end_date::text, '?') || ')'
                      || case when fp.id is null then ' [الصف مش موجود]'
                              when fp.tenant_id is distinct from l.tenant_id
                                then ' [نقل لمستأجر تاني: ' || coalesce(fp.tenant_id::text, 'NULL') || ']'
                              when fp.created_at is distinct from l.period_created_at
                                then ' [created_at اتغيّر]'
                              else ' [قيم الصف اتغيّرت]' end, ', ')
      INTO _changed
      FROM private.fiscal_period_seed_log l
      LEFT JOIN public.fiscal_periods fp ON fp.id = l.period_id
      LEFT JOIN public.tenants t ON t.id = l.tenant_id
     WHERE l.migration = _label AND l.run_id = _run
       AND (fp.id IS NULL
            OR fp.tenant_id   IS DISTINCT FROM l.tenant_id
            OR fp.created_at  IS DISTINCT FROM l.period_created_at
            OR l.row_fingerprint IS DISTINCT FROM private.fiscal_period_fp(fp.id));

    IF _changed IS NOT NULL THEN
      RAISE EXCEPTION 'rollback refused: period(s) from attempt % no longer match the values recorded at insert time (ownership / content fingerprint): % — human decision needed; nothing was deleted', _attempt, _changed;
    END IF;

    SELECT c.confdeltype INTO _fk_del
      FROM pg_constraint c
      JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = any(c.conkey)
     WHERE c.contype = 'f'
       AND c.conrelid  = 'public.journals'::regclass
       AND c.confrelid = 'public.fiscal_periods'::regclass
       AND a.attname   = 'fiscal_period_id';
    IF _fk_del IS NULL THEN
      RAISE EXCEPTION 'rollback refused: the journals -> fiscal_periods foreign key was not found — deleting a period could leave journals unattached; nothing was deleted';
    END IF;
    IF _fk_del NOT IN ('a', 'r') THEN
      RAISE EXCEPTION 'rollback refused: the journals -> fiscal_periods foreign key has on-delete = % (expected NO ACTION/RESTRICT) — nothing was deleted', _fk_del;
    END IF;

    SELECT count(*) INTO _journals FROM public.journals WHERE fiscal_period_id = ANY(_ids);
    IF _journals > 0 THEN
      RAISE EXCEPTION 'rollback refused: % journal(s) reference period(s) created by attempt % — stopping and reporting; this file does not delete journals and nothing was deleted', _journals, _attempt;
    END IF;

    DELETE FROM public.fiscal_periods WHERE id = ANY(_ids);
    GET DIAGNOSTICS _deleted = ROW_COUNT;
    IF _deleted <> _logged THEN
      RAISE EXCEPTION 'rollback: % period(s) logged for attempt % but % deleted — mismatch, whole transaction rolled back', _logged, _attempt, _deleted;
    END IF;

    UPDATE private.fiscal_period_run SET rolled_back_at = now() WHERE run_id = _run;
    RAISE NOTICE 'rollback: attempt % rolled back — deleted % period(s) (logged %, locked %)', _attempt, _deleted, _logged, _locked;
  END IF;

  -- تصنيف اللي فاضل: محاولات تانية / صفوف التريجر / صفوف قديمة بلا معرّف
  SELECT count(*), string_agg(DISTINCT l.run_id::text, ', ')
    INTO _others, _other_runs
    FROM private.fiscal_period_seed_log l
   WHERE l.migration = _label
     AND l.run_id IS DISTINCT FROM _run
     AND EXISTS (SELECT 1 FROM private.fiscal_period_run r
                  WHERE r.run_id = l.run_id AND r.rolled_back_at IS NULL);

  SELECT count(*) INTO _trigger_rows
    FROM private.fiscal_period_seed_log l
   WHERE l.migration = _label
     AND l.run_id IS DISTINCT FROM _run
     AND l.run_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM private.fiscal_period_run r WHERE r.run_id = l.run_id);

  SELECT count(*) INTO _orphans
    FROM private.fiscal_period_seed_log l
   WHERE l.migration = _label
     AND l.run_id IS DISTINCT FROM _run
     AND l.run_id IS NULL;

  IF _trigger_rows > 0 THEN
    RAISE NOTICE 'rollback: % period(s) created by the tenant trigger are left in place', _trigger_rows;
  END IF;
  IF _orphans > 0 THEN
    RAISE NOTICE 'rollback: % row(s) under this label have no run id (old rows without an attempt identifier) — left in place, not attributed to any attempt', _orphans;
  END IF;

  IF _others > 0 THEN
    RAISE NOTICE 'rollback: % period(s) from other un-rolled-back attempts remain (%), so the objects and tables are kept — name the next attempt and run this file again', _others, _other_runs;
  ELSE
    SELECT bool_or(created_unique_index) INTO _idx FROM private.fiscal_period_run WHERE migration = _label;
    IF coalesce(_idx, false) THEN
      EXECUTE 'drop index if exists public.ux_fiscal_periods_tenant_span';
    END IF;
    EXECUTE 'drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants';
    EXECUTE 'drop function if exists private.tenants_seed_fiscal_periods()';
    EXECUTE 'drop function if exists private.ensure_fiscal_periods(uuid, uuid)';
    EXECUTE 'drop function if exists private.ensure_fiscal_periods(uuid)';
    EXECUTE 'drop function if exists private.fiscal_periods_gap(uuid, date, date)';
    EXECUTE 'drop function if exists private.fiscal_period_fp(uuid)';
    EXECUTE 'drop table if exists private.fiscal_rollback_target';
    EXECUTE 'drop table if exists private.fiscal_period_seed_log';
    EXECUTE 'drop table if exists private.fiscal_period_run';
    RAISE NOTICE 'rollback: objects dropped';
  END IF;
END $$;

COMMIT;
