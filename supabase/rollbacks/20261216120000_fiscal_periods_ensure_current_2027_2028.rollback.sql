-- 20261216120000_fiscal_periods_ensure_current_2027_2028.rollback.sql | v7 | sha256 of lines 2..N = 91351af48da4a92e6d0ba3721a819b87c12186bd44d4a0ef46800afcf0c9e69e | pair: 20261216120000_fiscal_periods_ensure_current_2027_2028.sql v7 | sha256 of lines 2..N = 33369e91d483e6f581f4e295dee96fa16f366a096e2bdd2ce99d9aa6397f8f88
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
--       – جدول السجل أو جدول التشغيلات أو جدول نتيجة المستأجرين أو جدول الهدف مش موجود.
--       – الهدف مش محدد أو فيه أكتر من سطر، أو معرّف التشغيل مش تابع للميجريشن ده أو اترجع قبل كده.
--       – صف من صفوف المحاولة اتغيّر بعد الزرع: ملكيته (tenant_id)، أو قيم محتواه (الاسم، التواريخ،
--         is_closed، status، created_at، closed_at، closed_by، updated_at)، أو الصف مش موجود.
--       – أي قيد محاسبي مسجل على فترة من فترات المحاولة، أو الـFK مش بيمنع الحذف.
--       – صف سجل ببصمة من الترميز القديم (v1) أو بلا بصمة: النسخة دي ما بتقدرش تتحقق منه.
--       – **نقص صفوف السجل:** عدد صفوف السجل للمحاولة أقل (أو أكتر) من المتوقع المسجل في
--         private.fiscal_period_run_tenant. الرسالة بتسمّي **كل** مستأجر فيه فرق، والعدد المسجل له،
--         وعدد صفوفه في السجل، وسنينه اللي في السجل، والسنين الغايبة عن السجل.
--   • **ما بيحذفش قيود ولا بيقترح حذفها** — بيوقف ويبلّغ.
--   • بيمسح ويعدّ الصفوف الممسوحة فعلًا ويقارن بالمسجل؛ أي فرق = استثناء والمعاملة كلها بترجع.
--   • بيشيل فهرس ux_fiscal_periods_tenant_span بس لو الميجريشن هو اللي عمله (مسجل في جدول التشغيلات).
--   • لو فيه صفوف لمحاولات تانية لسه ما اترجعتش، بيسيبها وبيحتفظ بالكائنات عشان ترجّعها بعدين.
--   • الصفوف اللي معرّف التشغيل بتاعها NULL (صفوف قديمة بلا معرّف) والصفوف اللي معرّفها مش محاولة مسجلة
--     (فترات التريجر) **ما بتتمسحش**، وبتتسجل في اللوج كل واحدة بتصنيفها.
-- معاملة واحدة: إما يرجع كله أو مايرجعش حاجة.
--
-- ===== معنى الرجوع، وأثره على الشركات الجديدة (مكتوب صريح، مش أثر جانبي مخفي) =====
-- الرجوع بيرجّع النظام لحالة **«مفيش فترات أوتوماتيك للشركات الجديدة»**: بيشيل التريجر
-- trg_tenants_seed_fiscal_periods والدوال المساعدة (وبيسيب أو بيسقط الفهرس حسب سجل التشغيل)، وبيحذف
-- فترات المحاولة المسمّاة بس. ده **جزء من معنى الرجوع** مش أثر عرَضي: بعد الرجوع أي شركة بتتعمل مش
-- هتاخد 2027/2028، وأول ترحيل قيد ليها في 2027 هيفشل بـ«لا توجد فترة محاسبية مفتوحة للتاريخ» لحد ما
-- حد يعمل خطوة تانية.
--
-- **بعد الرجوع لازم خطوة تانية، وهي مش اختيارية:**
--   (أ) إعادة تطبيق الميجريشن — المسار المفضّل: نفس الملف تاني. بيرجّع التريجر، وبيضمن 2027/2028 لكل
--       الشركات الموجودة وقتها بما فيها اللي اتعملت بعد الرجوع، وما بيعملش صف مكرر (الضمان بيتخطى
--       السنة المغطاة).
--   (ب) أو خطوة يدوية موثّقة، لو القرار إن التريجر مايرجعش: قبل إنشاء أي شركة جديدة، المشغّل بيدخل
--       فترات 2027 و2028 لنفس الشركة بنفس الاسم والتواريخ (1 يناير → 31 ديسمبر، is_closed = false)،
--       والخطوة بتتكتب في سجل التشغيل بوقتها وبمين عملها.
-- ما ينفعش تسيب النظام بعد الرجوع من غير واحدة من الاتنين.
--
-- ===== لو احتجت ترجّع تاني بعد ما الكائنات اتشالت (إعادة تهيئة، خطوة بخطوة) =====
-- الرجوع بيسقط private.fiscal_rollback_target و private.fiscal_period_seed_log و
-- private.fiscal_period_run و private.fiscal_period_run_tenant لما مفيش محاولات تانية. بعد كده مفيش سجل،
-- وأي محاولة رجوع تانية بترفض (وده الصح: مفيش حاجة تتأكد منها). المسار الموثّق:
--   ١) أعد تطبيق الميجريشن: هو اللي بيعيد إنشاء الجداول الأربعة (create table if not exists) وبيبدأ
--      محاولة جديدة برقم 1. تاريخ المحاولات القديم ضاع مع الجدول — ده معروف ومقصود، والسجل التاريخي
--      بيبقى في سجل التشغيل البشري مش في القاعدة.
--   ٢) خد نسخة نصية كاملة من public.fiscal_periods قبل التطبيق التاني (نفس خطوة ما قبل التطبيق).
--   ٣) لو حبيت ترجّع المحاولة الجديدة: سطر واحد في نفس القاعدة:
--        insert into private.fiscal_rollback_target (run_id) values ('<run_id>');
--      وبعدها شغّل الملف ده.
--   ٤) ما تحاولش تعيد بناء سجل قديم — مفيش مسار لإعادة البناء من شكل الصفوف (شوف تحت).
--
-- ===== لو جدول السجل مش موجود: وقف آمن — مفيش استنتاج ومفيش إعادة بناء =====
-- الملف بيرفض ويرجع المعاملة قبل أي حذف أو إسقاط. الحالة بعد الرفض: الفترات موجودة زي ما هي،
-- والتريجر والدوال شغالين، ومفيش صف واحد اتمسح.
--
-- **ما تحاولش تعيد بناء السجل من شكل الصفوف ولا من أوقاتها.** الشكل والتوقيت ما بيثبتوش نسبة صف
-- لمحاولة معينة: صفوف الميجريشن وصفوف التريجر ليهم نفس الشكل بالظبط، وأي فترة سنوية قديمة بتشبههم.
-- أي إعادة بناء بالطريقة دي معناها قرار حذف مبني على استنتاج. الملف ده ما بيقدّمش دليل إعادة بناء،
-- وما بيعتبرش تطابق العدد دليل على تطابق الصفوف. ونفس المبدأ في نقص الصفوف: «الناقص» بيتحدد من سجل
-- التشغيل (run_tenant) والصفوف الموجودة، **مش** من استنتاج ملكية صف من شكله.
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
--      drop function if exists private.fiscal_fp_field(text);
--      drop index if exists public.ux_fiscal_periods_tenant_span;
--
-- ===== ترتيب الأقفال (نفس القاعدة المكتوبة في الميجريشن) =====
--   L1 صف public.tenants، ثم L2 قفل استشاري لكل مستأجر (hashtext('fiscal_periods:'||tenant_id))،
--   ثم L3 صفوف public.fiscal_periods **تصاعدي على id، صف واحد في المرة**، ثم L4 صفوف journals.
--   الرجوع بياخد L2 لكل مستأجر في المحاولة بترتيب tenant_id تصاعدي، وبعدها L3 تصاعدي على id — مش
--   `where id = any(...) for update` اللي بيسيب الترتيب لخطة التنفيذ. صفوف journals ما بتتقفلش هنا
--   (عدّ قراءة بس). المراجعة ضد مسارات المحاسبة (post_document_atomic، create_journal_for_*،
--   request_period_reopen، resolve_period_reopen، وclosePeriod في التطبيق): كلها بتقفل صف فترة واحد
--   بـid على الأكثر، ومفيش مسار بياخد المفتاح الاستشاري — فمفيش دورة ممكنة مع القفل التصاعدي هنا.
--   التفصيل بالمصادر في هيدر الميجريشن (قسم ترتيب الأقفال).
--
-- ===== البصمة اللي بيتحقق منها =====
-- ترميز v2 (طول-بادئة، NULL ليه ترميزه، 'missing' للصف الغائب). صفوف المحاولة اللي بصمتها من الترميز
-- القديم أو فاضية → الملف بيرفض ويسمّيها، وما بيحاولش يتحقق منها بترميز مختلف.
-- updated_at جوه البصمة، فأي صف اتلمس بعد الزرع (حتى لو رجّع نفس القيم) بيتغيّر updated_at بتاعه →
-- الرجوع بيرفض. ده مقصود: اللمس بعد الزرع قرار بشري.
--
-- الوسم: النسخة v7 من الملفين (الميجريشن والرجوع)، وبصمة كل ملف في أول سطر فيه، وبصمة الملف التاني
-- معاها — الاتنين على نفس النسخة.

BEGIN;

DO $$
DECLARE
  _label      text := '20261216120000_fiscal_periods_ensure_current_2027_2028';
  _run        uuid;
  _attempt    int;
  _targets    int;
  _ids        uuid[];
  _logged     int;
  _locked     int := 0;
  _lk         int;
  _deleted    int;
  _journals   int;
  _fk_del     "char";
  _changed    text;
  _others     int;
  _other_runs text;
  _trigger_rows int;
  _orphans    int;
  _idx        boolean;
  _tenant_rows int;
  _expected   int;
  _short      text;
  _legacy_n   int;
  _legacy     text;
  _tid        uuid;
  _pid        uuid;
BEGIN
  IF to_regclass('private.fiscal_period_seed_log') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_seed_log is missing — nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;
  IF to_regclass('private.fiscal_period_run') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_run is missing — no attempt recorded; nothing was deleted and no object was dropped; see the safe-stop section in the header of this file (وقف آمن)';
  END IF;
  IF to_regclass('private.fiscal_period_run_tenant') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_run_tenant is missing — the expected number of periods per tenant cannot be verified, so a short log cannot be named; nothing was deleted. Re-apply the migration (v7) so this table exists before rolling back';
  END IF;
  IF to_regclass('private.fiscal_rollback_target') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_rollback_target is missing — the attempt to roll back is not named; nothing was deleted. Create it and name the attempt: insert into private.fiscal_rollback_target (run_id) values (''<run_id>'');';
  END IF;
  IF to_regprocedure('private.fiscal_period_fp(uuid)') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_period_fp(uuid) is missing — the content fingerprint cannot be verified; nothing was deleted';
  END IF;
  IF to_regprocedure('private.fiscal_fp_field(text)') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: private.fiscal_fp_field(text) is missing — the fingerprint encoding (v2) cannot be recomputed; nothing was deleted';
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

  -- L2: قفل استشاري لكل مستأجر في المحاولة، تصاعدي على tenant_id، وقبل أي قراءة يعتمد عليها القفل
  -- (قاعدة الأقفال في الهيدر). القفل ده بيمنع ميجريشن متوازي لنفس المستأجر من إنه يزوّد صف سجل في نص الفحص.
  FOR _tid IN SELECT DISTINCT rt.tenant_id
                FROM private.fiscal_period_run_tenant rt
               WHERE rt.run_id = _run
               ORDER BY 1
  LOOP
    PERFORM pg_advisory_xact_lock(hashtext('fiscal_periods:' || _tid::text));
  END LOOP;

  -- بصمات من ترميز قديم: ما بنتحققش منها بترميز تاني — بنسمّيها ونقف
  SELECT count(*), string_agg(z.s, ', ' ORDER BY z.s)
    INTO _legacy_n, _legacy
    FROM (SELECT coalesce(t.slug, l.tenant_id::text) || ' / ' || coalesce(l.year::text, '?')
                 || ' (period ' || l.period_id::text || ')' AS s
            FROM private.fiscal_period_seed_log l
            LEFT JOIN public.tenants t ON t.id = l.tenant_id
           WHERE l.migration = _label AND l.run_id = _run
             AND (l.row_fingerprint IS NULL OR l.row_fingerprint NOT LIKE 'v2:%')) z;
  IF _legacy_n > 0 THEN
    RAISE EXCEPTION 'rollback refused: % period(s) of attempt % were logged with an older fingerprint scheme (not v2) and this version cannot verify them: % — nothing was deleted; a human decides', _legacy_n, _attempt, _legacy;
  END IF;

  -- «المتوقع» من سجل التشغيل، مش من شكل الصفوف
  SELECT count(*), coalesce(sum(periods_created), 0)
    INTO _tenant_rows, _expected
    FROM private.fiscal_period_run_tenant WHERE run_id = _run;
  IF _tenant_rows = 0 THEN
    RAISE EXCEPTION 'rollback refused: attempt % of % has no per-tenant record in private.fiscal_period_run_tenant — the expected number of periods cannot be verified, so a short log cannot be named; nothing was deleted. A human decides', _attempt, _label;
  END IF;

  SELECT count(*) INTO _logged
    FROM private.fiscal_period_seed_log
   WHERE migration = _label AND run_id = _run;

  IF _logged <> _expected THEN
    WITH per AS (
      SELECT rt.tenant_id, coalesce(rt.slug, rt.tenant_id::text) AS slug,
             rt.periods_created AS rec,
             count(l.period_id) AS logged,
             array_remove(array_agg(l.year ORDER BY l.year), NULL) AS years
        FROM private.fiscal_period_run_tenant rt
        LEFT JOIN private.fiscal_period_seed_log l
               ON l.migration = _label AND l.run_id = rt.run_id AND l.tenant_id = rt.tenant_id
       WHERE rt.run_id = _run
       GROUP BY rt.tenant_id, rt.slug, rt.periods_created
      HAVING count(l.period_id) <> rt.periods_created
    ), named AS (
      SELECT per.*,
             coalesce((SELECT string_agg(u.y::text, ',' ORDER BY u.y)
                         FROM unnest(array[2027, 2028]) AS u(y)
                        WHERE NOT (u.y = ANY (per.years))), 'مفيش') AS absent
        FROM per
    )
    SELECT string_agg(named.slug || ': المسجل في التشغيل ' || named.rec::text
                      || '، صفوف السجل ' || named.logged::text
                      || '، سنين في السجل ' || coalesce(array_to_string(named.years, ','), 'مفيش')
                      || '، سنين غايبة عن السجل ' || named.absent, ' | ' ORDER BY named.slug)
      INTO _short
      FROM named;

    RAISE EXCEPTION 'rollback refused: seed-log rows for attempt % (%) do not match the per-tenant record (expected %): % — nothing was deleted; a human decides (this file does not infer which row belongs to which attempt from its shape or timing)', _attempt, _logged, _expected, coalesce(_short, '(no per-tenant detail)');
  END IF;

  SELECT array_agg(period_id ORDER BY period_id) INTO _ids
    FROM private.fiscal_period_seed_log
   WHERE migration = _label AND run_id = _run;

  IF _ids IS NULL THEN
    RAISE NOTICE 'rollback: attempt % created no period(s) — nothing to delete for it', _attempt;
  ELSE
    -- L3: قفل الصفوف المقصودة واحد واحد، تصاعدي على id، جوه نفس المعاملة قبل أي فحص
    FOR _pid IN SELECT unnest(_ids) ORDER BY 1
    LOOP
      PERFORM 1 FROM public.fiscal_periods WHERE id = _pid FOR UPDATE;
      GET DIAGNOSTICS _lk = ROW_COUNT;
      IF _lk <> 1 THEN
        RAISE EXCEPTION 'rollback refused: period % logged for attempt % is not in public.fiscal_periods any more — nothing was deleted; a human decides', _pid, _attempt;
      END IF;
      _locked := _locked + _lk;
    END LOOP;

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
    EXECUTE 'drop function if exists private.fiscal_fp_field(text)';
    EXECUTE 'drop table if exists private.fiscal_rollback_target';
    EXECUTE 'drop table if exists private.fiscal_period_run_tenant';
    EXECUTE 'drop table if exists private.fiscal_period_seed_log';
    EXECUTE 'drop table if exists private.fiscal_period_run';
    RAISE NOTICE 'rollback: objects dropped — the system is back to "no automatic periods for new companies"; re-apply the migration or run the documented manual step before creating a new company (see the header)';
  END IF;
END $$;

COMMIT;
