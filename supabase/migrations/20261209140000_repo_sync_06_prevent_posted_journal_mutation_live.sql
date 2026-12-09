-- 20261209140000_repo_sync_06_prevent_posted_journal_mutation_live.sql · sha256(lines 2..N) = 1fae3e54b05f9b70d7ca78d265d2bb8f7f9e0fe01ad72c1c68f807d97389a515
-- الاتجاه: حيّ → ريبو (repo_sync 06/06). الجسم من pg_get_functiondef على المنشورة، حرفي بلا إعادة كتابة. CREATE OR REPLACE بس. صفر DROP · صفر GRANT/REVOKE.
-- نسخة الريبو كانت بتمنع `update_journal_totals` جوه `post_document_atomic` فبتفشّل كل ترحيل — مقيس؛ المرجع المنشورة.
-- القياس: نسخة الريبو (len=930 · md5=4b1d842ba130f4fda954472919dc64f8) كانت ترفض «لا يمكن تعديل قيد مرحّل» عند أول سطر في post_document_atomic؛ المنشورة (len=829 · md5=be81bce075bb59f0f61ec582a86b7a5f) بتعدّي.
-- ملاحظة: المنشورة بتسمح بتغيير total_debit/total_credit على قيد مرحّل — الفرق مسجّل في تقرير منفصل، ومش بيتغيّر هنا.

BEGIN;

CREATE OR REPLACE FUNCTION public.prevent_posted_journal_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF COALESCE(OLD.is_posted, false) THEN
      RAISE EXCEPTION 'لا يمكن حذف قيد مرحّل. استخدم قيد عكسي بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  -- UPDATE: once posted, only the description and the derived totals may change
  IF COALESCE(OLD.is_posted, false) THEN
    IF (NEW.journal_date IS DISTINCT FROM OLD.journal_date)
       OR (NEW.fiscal_period_id IS DISTINCT FROM OLD.fiscal_period_id)
       OR (NEW.source_type IS DISTINCT FROM OLD.source_type)
       OR (NEW.source_id IS DISTINCT FROM OLD.source_id)
       OR (NEW.is_posted IS DISTINCT FROM OLD.is_posted)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل قيد مرحّل. الحقول الحساسة محمية.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

COMMIT;
