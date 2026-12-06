-- د-6 (تكملة ٢): تزامن حالة الفاتورة مع الاعتماد يشتغل من لحظة الإنشاء كمان.
-- محمد عبر main (2026-12-06 10:36): أي فاتورة بتتعمل بـapproval_status='approved'
-- تطلع status='approved' من أول لحظة، والملغاة والمنتهية زي ما هما، ومفيش تحديث رجعي للصفوف القديمة.
--
-- الدالة: مسار INSERT جديد بيلمس status بس لما approval_status='approved'.
-- باقي المسار (UPDATE) زي ما هو حرفيًا.
-- التريجر: BEFORE INSERT OR UPDATE OF approval_status (قائمة الأعمدة بتتحسب على UPDATE بس،
-- فالـINSERT بيفير لكل صف، وده المقصود).

CREATE OR REPLACE FUNCTION public.sync_invoice_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if tg_op = 'INSERT' then
    if new.approval_status = 'approved'
       and coalesce(new.status, 'pending'::public.document_status)
           not in ('cancelled'::public.document_status, 'completed'::public.document_status) then
      new.status := 'approved'::public.document_status;
    end if;
    return new;
  end if;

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
  BEFORE INSERT OR UPDATE OF approval_status ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION sync_invoice_status();
