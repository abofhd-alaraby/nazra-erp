-- Rollback for 20261216120000_fiscal_periods_2027_2028.sql | sha256 of lines 2..N = e72d07088b051b4f0debaec009ee9566f445a6102cf932f48c1f63b12bfeeb4e
--
-- رجوع كامل للملف: بيشيل التريجر والدالتين وجدول السجل، وبيمسح الفترات اللي الملف ده أنشأها
-- بالظبط (من private.fiscal_period_seed_log) — مش بيمسح صف 2026 اللي كان موجود قبل كده، ولا صف
-- 2025 القديم اللي tenant_id بتاعه NULL، ولا أي فترة جزئية لمستأجر تاني.
-- بيرفض لو أي قيد محاسبي اتسجل على فترة من الفترات دي: مسح فترة عليها قيود بيكسر FK ويسيب قيود بلا فترة.
-- معاملة واحدة: إما يرجع كله أو مايرجعش حاجة.

BEGIN;

DO $$
DECLARE
  _ids uuid[];
  _journals int;
BEGIN
  IF to_regclass('private.fiscal_period_seed_log') IS NULL THEN
    RAISE NOTICE 'rollback: no seed log — this migration created nothing here';
  ELSE
    SELECT array_agg(period_id) INTO _ids
      FROM private.fiscal_period_seed_log
     WHERE migration = '20261216120000_fiscal_periods_2027_2028';

    IF _ids IS NULL THEN
      RAISE NOTICE 'rollback: no periods recorded for this migration';
    ELSE
      SELECT count(*) INTO _journals
        FROM public.journals
       WHERE fiscal_period_id = ANY(_ids);

      IF _journals > 0 THEN
        RAISE EXCEPTION 'rollback refused: % journal(s) reference periods created by this migration — remove those journals first', _journals;
      END IF;

      DELETE FROM public.fiscal_periods WHERE id = ANY(_ids);

      RAISE NOTICE 'rollback: deleted % period(s)', array_length(_ids, 1);
    END IF;
  END IF;
END $$;

DROP TRIGGER IF EXISTS trg_tenants_seed_fiscal_periods ON public.tenants;
DROP FUNCTION IF EXISTS private.tenants_seed_fiscal_periods();
DROP FUNCTION IF EXISTS private.ensure_fiscal_periods(uuid);
DROP TABLE IF EXISTS private.fiscal_period_seed_log;

COMMIT;
