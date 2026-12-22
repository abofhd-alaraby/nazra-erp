-- Rollback for 20261216120000_fiscal_periods_ensure_current_2027_2028.sql (v3) | sha256 of lines 2..N = 99af3711a6265827a7bdf96e6cb6f33282d84bc20af66ab04105359a78ad4df6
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
-- ===== الاسترجاع: لو جدول السجل ضاع — دليل تنفيذ خطوة بخطوة =====
-- الحالة اللي انت فيها: ملف الرجوع رفض وطبع «fiscal_period_seed_log is missing». مفيش أي حذف ومفيش أي
-- كائن اتشال: الفترات اللي الميجريشن عملها موجودة، والتريجر والدوال شغالين.
-- اشتغل جوه معاملة (begin; … rollback;) لحد ما تتأكد من الأرقام في خطوة ٦، وبعدها كرّر بـcommit.
--
-- ١) حالة الكائنات — متوقع ٣ دوال + تريجر + جدول تشغيلات (وجدول السجل هو الناقص):
--      select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' order by 1;
--      select tgname from pg_trigger where tgname = 'trg_tenants_seed_fiscal_periods';
--      select to_regclass('private.fiscal_period_run') as run_table,
--             to_regclass('private.fiscal_period_seed_log') as seed_log;
--
-- ٢) وقت التطبيق — لازم، لأنه اللي بيفرّق صفوف الميجريشن عن صفوف التريجر:
--      select applied_at from private.fiscal_period_run
--       where migration = '20261216120000_fiscal_periods_ensure_current_2027_2028'
--       order by applied_at limit 1;
--    لو جدول التشغيلات نفسه ضايع: خد الوقت من سجل النشر (وقت تنفيذ الميجريشن).
--    **لو مش عارف الوقت بالظبط، ما تكملش** — الاسترجاع ساعتها من نسخة القاعدة.
--
-- ٣) اعرض الصفوف المرشحة للمراجعة **قبل** أي كتابة. المعيار: فترة سنوية (١ يناير → ٣١ ديسمبر)، الاسم
--    «السنة المالية <سنة>»، مفتوحة، لسنة >= السنة الحالية، **ولمستأجر موجود قبل وقت التطبيق** (ده اللي
--    بيستبعد فترات المستأجرين الجدد اللي التريجر عملها)، **ووقت إنشائها هو وقت التطبيق** (ده اللي
--    بيستبعد أي فترة قديمة كانت موجودة قبله، زي صف ٢٠٢٦ اللي جاي من الـseed):
--      select t.slug, extract(year from fp.start_date)::int as year, fp.id, fp.name,
--             fp.start_date, fp.end_date, fp.is_closed, fp.status, fp.created_at,
--             t.created_at as tenant_created_at
--        from public.fiscal_periods fp
--        join public.tenants t on t.id = fp.tenant_id
--       where fp.name = 'السنة المالية ' || extract(year from fp.start_date)::int::text
--         and fp.start_date = make_date(extract(year from fp.start_date)::int, 1, 1)
--         and fp.end_date   = make_date(extract(year from fp.start_date)::int, 12, 31)
--         and fp.is_closed = false
--         and fp.status    = 'open'
--         and extract(year from fp.start_date)::int >= extract(year from current_date)::int
--         and t.created_at <  '<migration_time>'::timestamptz
--         and fp.created_at >= '<migration_time>'::timestamptz
--       order by t.slug, fp.start_date;
--    راجع بعينك: عدد المستأجرين، والسنين لكل واحد، وإن مفيش مستأجر اتعمل بعد التطبيق داخل في القائمة.
--
-- ٤) لو الجدولين مش موجودين، أنشئهم بنفس شكل الميجريشن:
--      create table if not exists private.fiscal_period_run (
--        run_id uuid primary key, migration text not null, attempt_no int not null,
--        created_unique_index boolean not null default false,
--        applied_at timestamptz not null default now(), rolled_back_at timestamptz);
--      create table if not exists private.fiscal_period_seed_log (
--        id bigserial primary key, migration text not null, run_id uuid, tenant_id uuid not null,
--        period_id uuid not null, year int, start_date date, end_date date,
--        created_at timestamptz not null default now());
--      revoke all on private.fiscal_period_run from public, anon, authenticated, service_role;
--      revoke all on private.fiscal_period_seed_log from public, anon, authenticated, service_role;
--      revoke all on sequence private.fiscal_period_seed_log_id_seq from public, anon, authenticated, service_role;
--
-- ٥) سجّل محاولة جديدة وصفوفها:
--      insert into private.fiscal_period_run (run_id, migration, attempt_no)
--      select gen_random_uuid(), '20261216120000_fiscal_periods_ensure_current_2027_2028',
--             coalesce(max(attempt_no), 0) + 1
--        from private.fiscal_period_run
--       where migration = '20261216120000_fiscal_periods_ensure_current_2027_2028';
--
--      insert into private.fiscal_period_seed_log (migration, run_id, tenant_id, period_id, year, start_date, end_date)
--      select '20261216120000_fiscal_periods_ensure_current_2027_2028', r.run_id,
--             fp.tenant_id, fp.id, extract(year from fp.start_date)::int, fp.start_date, fp.end_date
--        from public.fiscal_periods fp
--        join public.tenants t on t.id = fp.tenant_id
--        cross join (select run_id from private.fiscal_period_run
--                     where migration = '20261216120000_fiscal_periods_ensure_current_2027_2028'
--                     order by applied_at desc, attempt_no desc limit 1) r
--       where fp.name = 'السنة المالية ' || extract(year from fp.start_date)::int::text
--         and fp.start_date = make_date(extract(year from fp.start_date)::int, 1, 1)
--         and fp.end_date   = make_date(extract(year from fp.start_date)::int, 12, 31)
--         and fp.is_closed = false
--         and fp.status    = 'open'
--         and extract(year from fp.start_date)::int >= extract(year from current_date)::int
--         and t.created_at <  '<migration_time>'::timestamptz
--         and fp.created_at >= '<migration_time>'::timestamptz;
--
-- ٦) راجع العدد قبل ما تكمّل — لازم يساوي عدد الصفوف اللي شفتها في خطوة ٣:
--      select count(*) from private.fiscal_period_seed_log
--       where run_id = (select run_id from private.fiscal_period_run
--                        where migration = '20261216120000_fiscal_periods_ensure_current_2027_2028'
--                        order by applied_at desc, attempt_no desc limit 1);
--
-- ٧) شغّل ملف الرجوع تاني — هيرجّع المحاولة دي ويمسح صفوفها بالظبط.
--
-- ٨) لو غلطت في السجل: امسح صفوف المحاولة وكرر، مفيش أثر تاني على القاعدة:
--      delete from private.fiscal_period_seed_log where run_id = '<run_id>';
--      delete from private.fiscal_period_run  where run_id = '<run_id>';
--
-- ٩) لو القرار إن الفترات تفضل وتشيل الكائنات بس:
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
