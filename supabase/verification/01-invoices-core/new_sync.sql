CREATE OR REPLACE FUNCTION public.sync_credit_note_amount()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_cn_id uuid;
  v_status text;
  v_total numeric;
BEGIN
  v_cn_id := COALESCE(NEW.credit_note_id, OLD.credit_note_id);

  -- 9.5: قفل صف الإشعار قبل قراءة الحالة وحساب المجموع.
  SELECT status INTO v_status FROM public.credit_notes WHERE id = v_cn_id FOR UPDATE;
  -- Only auto-sync while still draft; confirmed notes are immutable
  IF v_status IS DISTINCT FROM 'draft' THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT COALESCE(SUM(total_price), 0) INTO v_total
    FROM public.credit_note_items WHERE credit_note_id = v_cn_id;

  UPDATE public.credit_notes
     SET amount = ROUND(v_total::numeric, 2),
         updated_at = now()
   WHERE id = v_cn_id;

  RETURN COALESCE(NEW, OLD);
END;
$function$;
