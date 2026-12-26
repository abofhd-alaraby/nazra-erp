-- ===================================================================================
-- HISTORICAL RECORD ONLY — DO NOT RUN.
-- سجل تاريخي فقط — لا يُشغَّل على أي قاعدة.
--
-- Executed on the published database before it was folded into the migrations.
-- مُنفَّذ على قاعدة الإنتاج في وقته. تاريخ إضافته للمستودع: 2026-12-04 (تاريخ التنفيذ على الإنتاج غير مسجَّل).
-- Measured on a clean build (280/280 migrations) on 2026-12-26: بلا أثر على البناء · جزء التنظيف غير قابل للقياس
-- no effect on a clean build; its duplicate-period cleanup has nothing to clean without business data
--
-- A production data repair never runs on a fresh database and never belongs in a migration.
-- الإصلاحات لا تُشغَّل على قاعدة نظيفة، ولا تدخل ملفات الترحيل. الترحيلات هي المصدر الوحيد للمخطط.
-- ===================================================================================
ALTER TABLE public.fiscal_periods ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'open';
UPDATE public.fiscal_periods SET status = CASE WHEN is_closed THEN 'closed' ELSE 'open' END;
CREATE OR REPLACE FUNCTION public.sync_fiscal_period_status() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.status := CASE WHEN NEW.is_closed THEN 'closed' ELSE 'open' END;
  ELSE
    IF NEW.status IS DISTINCT FROM OLD.status AND NEW.is_closed IS NOT DISTINCT FROM OLD.is_closed THEN
      NEW.is_closed := (NEW.status = 'closed');
    ELSE
      NEW.status := CASE WHEN NEW.is_closed THEN 'closed' ELSE 'open' END;
    END IF;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_sync_fiscal_period_status ON public.fiscal_periods;
CREATE TRIGGER trg_sync_fiscal_period_status BEFORE INSERT OR UPDATE ON public.fiscal_periods
FOR EACH ROW EXECUTE FUNCTION public.sync_fiscal_period_status();
DELETE FROM public.journal_entries WHERE journal_id = '9bbf775d-2bc1-431d-bb05-3ae4a13e77b7';
DELETE FROM public.journals WHERE id = '9bbf775d-2bc1-431d-bb05-3ae4a13e77b7';
UPDATE public.invoices SET approval_status='pending' WHERE id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
