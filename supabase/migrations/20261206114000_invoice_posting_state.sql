-- حالة ترحيل الفاتورة للواجهة: هل لها قيد مرحّل، وهل تتعدل.
-- دالة قراءة بحتة، SECURITY INVOKER، ببوابتين: صلاحية invoices/view + المستأجر.
-- معتمدة من main (2026-12-06 11:02) كـDDL إضافي وحيد.

CREATE OR REPLACE FUNCTION public.invoice_posting_state(_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_inv record;
  v_tenant uuid;
  v_j record;
  v_rev record;
BEGIN
  IF auth.uid() IS NOT NULL
     AND NOT public.check_section_permission(auth.uid(), 'invoices', 'view') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: عرض حالة ترحيل الفاتورة يحتاج صلاحية عرض الفواتير'
      USING ERRCODE = '42501';
  END IF;

  v_tenant := public.get_current_tenant();

  SELECT i.id, i.invoice_number, i.tenant_id, i.status, i.approval_status, i.approval_source
    INTO v_inv
    FROM public.invoices i
   WHERE i.id = _invoice_id;

  IF v_inv.id IS NULL
     OR (v_tenant IS NOT NULL AND v_inv.tenant_id IS DISTINCT FROM v_tenant) THEN
    RAISE EXCEPTION 'NOT_FOUND';
  END IF;

  SELECT j.journal_number, j.journal_date, j.total_debit
    INTO v_j
    FROM public.journals j
   WHERE j.source_type = 'invoice' AND j.source_id = _invoice_id
   ORDER BY j.created_at
   LIMIT 1;

  SELECT j.journal_number, j.journal_date
    INTO v_rev
    FROM public.journals j
   WHERE j.source_type = 'invoice_void' AND j.source_id = _invoice_id
   ORDER BY j.created_at DESC
   LIMIT 1;

  RETURN jsonb_build_object(
    'invoice_id',              v_inv.id,
    'invoice_number',          v_inv.invoice_number,
    'status',                  v_inv.status,
    'approval_status',         v_inv.approval_status,
    'approval_source',         v_inv.approval_source,
    'is_posted',               v_j.journal_number IS NOT NULL,
    'journal_number',          v_j.journal_number,
    'journal_date',            v_j.journal_date,
    'journal_total',           v_j.total_debit,
    'reversal_journal_number', v_rev.journal_number,
    'is_cancelled',            v_inv.status = 'cancelled',
    'is_editable',             (v_j.journal_number IS NULL
                                AND v_inv.status NOT IN ('cancelled', 'completed'))
  );
END;
$function$;
