-- 20261210160000_guard_posted_journal_requires_lines.sql · sha256(lines 2..N) = 6987167f480f46a2ea4ed866513d75765036db9ee16f24efb151ecacb2436f3b
--
-- E05: قيد مرحّل لازم يكون عنده سطور.
--
-- الثغرة: المسار المباشر من التطبيق (journalRepository.postJournal) بيعمل
-- `update public.journals set is_posted = true` من غير أي كتابة في journal_entries.
-- الحارس الموجود `validate_journal_before_post` (validate_journal_balance) بيفحص توازن
-- المجاميع والمجاميع الصفرية بس، ومش بيفحص وجود سطور. و`validate_ledger_integrity`
-- فيها فحص `posted_journals_have_lines` بس مفيش أي حاجة بتنادي عليها.
--
-- الحل: constraint trigger مؤجّل (DEFERRABLE INITIALLY DEFERRED) بيشتغل وقت الـCOMMIT.
-- ليه مؤجّل: post_document_atomic بيكتب `is_posted = true` وهو لسه ما عملش السطور، فأي حارس
-- على الـINSERT أو غير مؤجّل هيكسره. والمؤجّل بيقرا حالة الصف النهائية وقت الـcommit،
-- فبيغطي كل الكتّاب: post_document_atomic · الـ8 دوال create_journal_for_* · مسار التطبيق.
--
-- الشرط: is_posted = true ⇒ عدد سطور journal_entries >= 2، وtotal_debit = total_credit > 0.
--
-- أثر التغيير على البيانات الحالية (مقيس 2026-12-10، قراءة بس):
--   journals على المنشورة = 1، مرحّل، وعنده 4 سطور → بيعدّي. صفر صفوف بتتأثر.

BEGIN;

create or replace function public.guard_posted_journal_has_lines()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
DECLARE
  v_posted boolean;
  v_debit  numeric;
  v_credit numeric;
  v_number text;
  v_lines  int;
BEGIN
  -- The row's final state at commit time, not the tuple captured when the event fired:
  -- post_document_atomic inserts with is_posted = true and sets the totals afterwards.
  SELECT j.is_posted, j.total_debit, j.total_credit, j.journal_number
    INTO v_posted, v_debit, v_credit, v_number
    FROM public.journals j
   WHERE j.id = NEW.id;

  IF NOT FOUND OR v_posted IS NOT TRUE THEN
    RETURN NULL;
  END IF;

  SELECT count(*) INTO v_lines
    FROM public.journal_entries je
   WHERE je.journal_id = NEW.id;

  IF v_lines < 2 THEN
    RAISE EXCEPTION 'POSTED_JOURNAL_WITHOUT_LINES: القيد % اتحاول يترحّل بـ% سطر — لازم سطرين على الأقل',
      COALESCE(v_number, NEW.id::text), v_lines
      USING ERRCODE = 'P0001',
            HINT = 'الترحيل مؤجّل لحد نهاية العملية، فالسطور لازم تكون متسجلة قبل الـCOMMIT.';
  END IF;

  IF v_debit IS NULL OR v_credit IS NULL OR v_debit <> v_credit OR v_debit <= 0 THEN
    RAISE EXCEPTION 'POSTED_JOURNAL_TOTALS_INVALID: القيد % — المدين % والدائن %',
      COALESCE(v_number, NEW.id::text), COALESCE(v_debit, 0), COALESCE(v_credit, 0)
      USING ERRCODE = 'P0001',
            HINT = 'القيد المرحّل لازم يكون متوازن ومجموعه أكبر من صفر.';
  END IF;

  RETURN NULL;
END;
$function$;

drop trigger if exists journals_posted_requires_lines on public.journals;

create constraint trigger journals_posted_requires_lines
  after insert or update on public.journals
  deferrable initially deferred
  for each row
  execute function public.guard_posted_journal_has_lines();

do $v$
declare v int;
begin
  select count(*) into v from pg_trigger t
   where t.tgrelid = 'public.journals'::regclass and t.tgname = 'journals_posted_requires_lines';
  if v <> 1 then
    raise exception 'VERIFY journals_posted_requires_lines: trigger count = %', v;
  end if;

  select count(*) into v from pg_trigger t
   where t.tgrelid = 'public.journals'::regclass and t.tgname = 'journals_posted_requires_lines'
     and t.tgdeferrable and t.tginitdeferred and t.tgconstraint <> 0;
  if v <> 1 then
    raise exception 'VERIFY journals_posted_requires_lines: not a deferred constraint trigger';
  end if;

  select count(*) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'guard_posted_journal_has_lines';
  if v <> 1 then
    raise exception 'VERIFY guard_posted_journal_has_lines: function count = %', v;
  end if;

  raise notice 'VERIFY ok: deferred constraint trigger journals_posted_requires_lines is in place';
end
$v$;

COMMIT;
