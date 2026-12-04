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
