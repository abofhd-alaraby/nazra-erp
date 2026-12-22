-- Rollback for 20261216120000_fiscal_periods_ensure_current_2027_2028.sql (v4) | sha256 of lines 2..N = 26c5a1230d16569c754fc64031562264b0960bf29d2e13f0b5d89b5c85ec91e1
--
-- رجوع **محاولة واحدة** (أحدث محاولة ليها صفوف، من private.fiscal_period_run):
--   • بيمسح بس صفوف المحاولة دي — المعرّفات المسجلة في private.fiscal_period_seed_log تحت run_id بتاعها.
--   • لو فيه صفوف لمحاولات أقدم أو فترات أنشأها التريجر لمستأجرين جدد: بيسيبها، بيبلّغ عنها، وبيحتفظ
--     بالكائنات والجداول عشان تقدر ترجّع المحاولة اللي بعدها. الأوامر بتتنفذ محاولة ورا محاولة.
--   • بيقف ويرمي خطأ (وما بيحذفش أي حاجة) في الحالات دي:
--       – جدول السجل أو جدول التشغيلات مش موجود.
--       – مفيش محاولة مسجلة.
--       – صف من صفوف المحاولة اتغيّر بعد التطبيق: ملكيته (tenant_id)، أو بصمة محتواه المسجلة وقت الزرع
--         (الاسم، التواريخ، is_closed، status، created_at). المقارنة بالبصمة المسجلة وقت الزرع، مش بالشكل.
--       – أي قيد محاسبي مسجل على فترة من فترات المحاولة.
--   • **ما بيحذفش قيود ولا بيقترح حذفها** — بيوقف ويبلّغ.
--   • بيمسح ويعدّ الصفوف الممسوحة فعلًا ويقارن بالمسجل؛ أي فرق = استثناء والمعاملة كلها بترجع.
--   • بيشيل فهرس ux_fiscal_periods_tenant_span بس لو الميجريشن هو اللي عمله (مسجل في جدول التشغيلات).
-- معاملة واحدة: إما يرجع كله أو مايرجعش حاجة.
--
-- ===== لو جدول السجل مش موجود: وقف آمن — مفيش استنتاج ومفيش إعادة بناء =====
-- الملف بيرفض ويرجع المعاملة قبل أي حذف أو إسقاط. الحالة بعد الرفض: الفترات موجودة زي ما هي،
-- والتريجر والدوال شغالين، ومفيش صف واحد اتمسح.
--
-- **ما تحاولش تعيد بناء السجل من شكل الصفوف ولا من أوقاتها.** الشكل والتوقيت ما بيثبتوش نسبة صف
-- لمحاولة معينة: صفوف الميجريشن وصفوف التريجر ليهم نفس الشكل بالظبط، وأي فترة سنوية قديمة بتشبههم.
-- أي إعادة بناء بالطريقة دي معناها قرار حذف مبني على استنتاج. عشان كده الملف ده ما بيقدّمش دليل
-- إعادة بناء، وما بيعتبرش تطابق العدد دليل على تطابق الصفوف.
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
--      drop index if exists public.ux_fiscal_periods_tenant_span;

BEGIN;

DO $$
DECLARE
  _label      text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _run        uuid;
  _attempt    int;
  _ids        uuid[];
  _logged     int;
  _deleted    int;
  _journals   int;
  _changed    text;
  _others     int;
  _other_runs text;
  _trigger_rows int;
  _idx        boolean;
BEGIN
  IF to_regclass('private.fiscal_period_seed_log') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_seed_log is missing — nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;
  IF to_regclass('private.fiscal_period_run') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_run is missing — no attempt recorded, so the rows cannot be attributed; nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;

  SELECT r.run_id, r.attempt_no INTO _run, _attempt
    FROM private.fiscal_period_run r
   WHERE r.migration = _label
     AND r.rolled_back_at IS NULL
     AND EXISTS (SELECT 1 FROM private.fiscal_period_seed_log l WHERE l.run_id = r.run_id)
   ORDER BY r.attempt_no DESC
   LIMIT 1;

  IF _run IS NULL THEN
    RAISE NOTICE 'rollback: no un-rolled-back attempt of this migration created any period';
  ELSE
    SELECT array_agg(period_id), count(*) INTO _ids, _logged
      FROM private.fiscal_period_seed_log
     WHERE migration = _label AND run_id = _run;

    SELECT string_agg(coalesce(t.slug, l.tenant_id::text) || ' / ' || l.year::text
                      || ' -> ' || coalesce(fp.name, '(الصف مش موجود)')
                      || ' (' || coalesce(fp.start_date::text, '?') || ' .. ' || coalesce(fp.end_date::text, '?') || ')'
                      || case when fp.id is null then ' [الصف مش موجود]'
                              when fp.tenant_id is distinct from l.tenant_id
                                then ' [نقل لمستأجر تاني: ' || coalesce(fp.tenant_id::text, 'NULL') || ']'
                              when fp.created_at is distinct from l.period_created_at
                                then ' [created_at اتغيّر]'
                              else ' [محتوى الصف اتغيّر]' end, ', ')
      INTO _changed
      FROM private.fiscal_period_seed_log l
      LEFT JOIN public.fiscal_periods fp ON fp.id = l.period_id
      LEFT JOIN public.tenants t ON t.id = l.tenant_id
     WHERE l.migration = _label AND l.run_id = _run
       AND (fp.id IS NULL
            OR fp.tenant_id   IS DISTINCT FROM l.tenant_id
            OR fp.created_at  IS DISTINCT FROM l.period_created_at
            OR l.row_fingerprint IS DISTINCT FROM
               md5(concat_ws('|', fp.tenant_id::text, fp.name, fp.start_date::text, fp.end_date::text,
                             coalesce(fp.is_closed, false)::text, fp.status, fp.created_at::text)));

    IF _changed IS NOT NULL THEN
      RAISE EXCEPTION 'rollback refused: period(s) from attempt % no longer match what was recorded at insert time (ownership / content fingerprint): % — human decision needed; nothing was deleted', _attempt, _changed;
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
    RAISE NOTICE 'rollback: attempt % rolled back — deleted % period(s) (logged %)', _attempt, _deleted, _logged;
  END IF;

  -- محاولات ميجريشن لسه ما اترجعتش (ليها صفوف) → الكائنات بتفضل
  SELECT count(*), string_agg(DISTINCT l.run_id::text, ', ')
    INTO _others, _other_runs
    FROM private.fiscal_period_seed_log l
   WHERE l.migration = _label
     AND l.run_id IS DISTINCT FROM _run
     AND EXISTS (SELECT 1 FROM private.fiscal_period_run r
                  WHERE r.run_id = l.run_id AND r.rolled_back_at IS NULL);

  -- صفوف أنشأها التريجر لمستأجرين جدد: مالهاش محاولة، وبتفضل زي ما هي
  SELECT count(*) INTO _trigger_rows
    FROM private.fiscal_period_seed_log l
   WHERE l.migration = _label
     AND l.run_id IS DISTINCT FROM _run
     AND NOT EXISTS (SELECT 1 FROM private.fiscal_period_run r WHERE r.run_id = l.run_id);

  IF _trigger_rows > 0 THEN
    RAISE NOTICE 'rollback: % period(s) created by the tenant trigger are left in place', _trigger_rows;
  END IF;

  IF _others > 0 THEN
    RAISE NOTICE 'rollback: % period(s) from other un-rolled-back attempts remain (%), so the objects and tables are kept — run this file again for the next attempt', _others, _other_runs;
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
    EXECUTE 'drop table if exists private.fiscal_period_seed_log';
    EXECUTE 'drop table if exists private.fiscal_period_run';
    RAISE NOTICE 'rollback: objects dropped';
  END IF;
END $$;

COMMIT;
