-- Rollback for 20261216120000_fiscal_periods_ensure_current_2027_2028.sql (v3) | sha256 of lines 2..N = 065f8c2ea6740bd190226dcfcb93677871b48f15c91107520c6bf628ed2b5857
--
-- رجوع **محاولة واحدة** (أحدث محاولة ليها صفوف، من private.fiscal_period_run):
--   • بيمسح بس صفوف المحاولة دي — المعرّفات المسجلة في private.fiscal_period_seed_log تحت run_id بتاعها.
--   • لو فيه صفوف لمحاولات أقدم أو فترات أنشأها التريجر لمستأجرين جدد: بيسيبها، بيبلّغ عنها، وبيحتفظ
--     بالكائنات والجداول عشان تقدر ترجّع المحاولة اللي بعدها. الأوامر بتتنفذ محاولة ورا محاولة.
--   • بيقف ويرمي خطأ (وما بيحذفش أي حاجة) في الحالات دي:
--       – جدول السجل أو جدول التشغيلات مش موجود.
--       – مفيش محاولة مسجلة.
--       – صف من صفوف المحاولة اتغيّر بعد التطبيق: الاسم، أو التواريخ، أو is_closed، أو status.
--       – أي قيد محاسبي مسجل على فترة من فترات المحاولة.
--   • **ما بيحذفش قيود ولا بيقترح حذفها** — بيوقف ويبلّغ.
--   • بيمسح ويعدّ الصفوف الممسوحة فعلًا ويقارن بالمسجل؛ أي فرق = استثناء والمعاملة كلها بترجع.
--   • بيشيل فهرس ux_fiscal_periods_tenant_span بس لو الميجريشن هو اللي عمله (مسجل في جدول التشغيلات).
-- معاملة واحدة: إما يرجع كله أو مايرجعش حاجة.
--
-- ===== الاسترجاع: لو جدول السجل ضاع (الملف بيقف وما بيحذفش أي حاجة) =====
--  ١) الملف بيسيب التريجر والدوال زي ما هي — مفيش تدمير ومفيش حذف.
--  ٢) اعرف الصفوف اللي المفروض الميجريشن يكون عملها (فترات سنوية لكل مستأجر للسنة الحالية و2027 و2028):
--       select fp.id, fp.tenant_id, extract(year from fp.start_date)::int as year,
--              fp.start_date, fp.end_date, fp.name, fp.is_closed, fp.status, fp.created_at
--         from public.fiscal_periods fp
--        where fp.tenant_id is not null
--          and fp.start_date = make_date(extract(year from fp.start_date)::int, 1, 1)
--          and fp.end_date   = make_date(extract(year from fp.start_date)::int, 12, 31)
--          and extract(year from fp.start_date)::int >= extract(year from current_date)::int
--        order by fp.tenant_id, fp.start_date;
--  ٣) راجعها بعينك: الاسم لازم يكون "السنة المالية <السنة>" والحالة open و is_closed = false.
--     أي صف ما يطابقش التعريف ده ما يتسجلش في السجل (ما يتحذفش بالرجوع).
--  ٤) أعد بناء السجل بمعرّف تشغيل جديد (بنفس الوسم)، وبعدها شغّل الملف ده تاني:
--       insert into private.fiscal_period_run (run_id, migration, attempt_no)
--       values (gen_random_uuid(), '20261216120000_fiscal_periods_ensure_current_2027_2028', 99);
--       insert into private.fiscal_period_seed_log (migration, run_id, tenant_id, period_id, year, start_date, end_date)
--       select '20261216120000_fiscal_periods_ensure_current_2027_2028',
--              (select run_id from private.fiscal_period_run
--                where migration = '20261216120000_fiscal_periods_ensure_current_2027_2028'
--                order by applied_at desc limit 1),
--              fp.tenant_id, fp.id, extract(year from fp.start_date)::int, fp.start_date, fp.end_date
--         from public.fiscal_periods fp
--        where fp.tenant_id is not null
--          and fp.name = 'السنة المالية ' || extract(year from fp.start_date)::int::text
--          and fp.start_date = make_date(extract(year from fp.start_date)::int, 1, 1)
--          and fp.end_date   = make_date(extract(year from fp.start_date)::int, 12, 31)
--          and fp.is_closed = false and fp.status = 'open'
--          and extract(year from fp.start_date)::int >= extract(year from current_date)::int;
--  ٥) لو الجداول نفسها (private) مش موجودة، الملف بيقف برضه — الاسترجاع ساعتها من نسخة القاعدة.
--  ٦) لو القرار إن الصفوف تفضل: شيل الكائنات يدويًا بالأوامر الموثقة دي:
--       drop trigger if exists trg_tenants_seed_fiscal_periods on public.tenants;
--       drop function if exists private.tenants_seed_fiscal_periods();
--       drop function if exists private.ensure_fiscal_periods(uuid, uuid);
--       drop function if exists private.fiscal_periods_gap(uuid, date, date);
--       drop index if exists public.ux_fiscal_periods_tenant_span;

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
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_seed_log is missing — nothing was deleted and no object was dropped; recovery steps are documented in the header of this file (section: الاسترجاع)';
  END IF;
  IF to_regclass('private.fiscal_period_run') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_run is missing — no attempt recorded, so the rows cannot be attributed; nothing was deleted and no object was dropped; recovery steps are documented in the header of this file (section: الاسترجاع)';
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

    SELECT string_agg(coalesce(t.slug, l.tenant_id::text) || ' / ' || l.year::text || ' -> ' || coalesce(fp.name, '(محذوف)')
                      || ' (' || coalesce(fp.start_date::text, '?') || ' .. ' || coalesce(fp.end_date::text, '?')
                      || ') [' || coalesce(fp.status, '?') || case when coalesce(fp.is_closed,false) then ', is_closed' else '' end || ']', ', ')
      INTO _changed
      FROM private.fiscal_period_seed_log l
      LEFT JOIN public.fiscal_periods fp ON fp.id = l.period_id
      LEFT JOIN public.tenants t ON t.id = l.tenant_id
     WHERE l.migration = _label AND l.run_id = _run
       AND (fp.id IS NULL
            OR l.start_date IS DISTINCT FROM fp.start_date
            OR l.end_date   IS DISTINCT FROM fp.end_date
            OR fp.name      IS DISTINCT FROM ('السنة المالية ' || l.year::text)
            OR coalesce(fp.is_closed, false)
            OR fp.status    IS DISTINCT FROM 'open');

    IF _changed IS NOT NULL THEN
      RAISE EXCEPTION 'rollback refused: period(s) from attempt % were changed (or removed) after the migration: % — human decision needed; nothing was deleted', _attempt, _changed;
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
