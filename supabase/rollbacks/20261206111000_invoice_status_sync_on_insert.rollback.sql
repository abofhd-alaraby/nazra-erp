-- رجوع: الدالة والتريجر زي ما كانوا في الكتالوج قبل 20261206111000 (UPDATE بس، وOLD مقروء)
CREATE OR REPLACE FUNCTION public.sync_invoice_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if new.approval_status is not distinct from old.approval_status then
    return new;
  end if;
  -- never overwrite a document that is already closed
  if new.status in ('cancelled'::public.document_status, 'completed'::public.document_status) then
    return new;
  end if;
  if new.approval_status = 'approved' then
    new.status := 'approved'::public.document_status;
  elsif old.approval_status = 'approved' then
    new.status := 'pending'::public.document_status;
  end if;
  return new;
end;
$function$;

DROP TRIGGER IF EXISTS trg_sync_invoice_status ON public.invoices;
CREATE TRIGGER trg_sync_invoice_status
  BEFORE UPDATE OF approval_status ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION sync_invoice_status();
