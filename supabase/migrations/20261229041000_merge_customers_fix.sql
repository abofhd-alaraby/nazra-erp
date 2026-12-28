-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: 2901c6aaf05637a5a4df29eda2a2820dc79583bb83617434c876da01ba3f07fe

-- =====================================================================
-- Nazra ERP - pkg-merge-customers-fix
-- نوع + ترتيب قفل + تحقق بعد الانتظار + تحصين search_path
-- =====================================================================
-- The runner owns the transaction: this file has no BEGIN/COMMIT.
--
-- Defect 1 (every call fails): public.attachments.entity_id is uuid while the body
-- compared it to text => ERROR: operator does not exist: uuid = text on EVERY call.
-- Nine UPDATEs ran before it; nothing ever succeeded. Live path:
-- customerSearchRepo.ts:128 -> supabase.rpc('merge_customers_atomic', ...),
-- granted to `authenticated`, called by nothing inside the database.
--
-- Defect 2 (false success under concurrency): with only the type fixed, two
-- concurrent merges A->B and B->A BOTH returned success:true and BOTH customers
-- disappeared. Measured on function raw 565d263d5a3f548b (type fix, no lock).
--
-- Defect 3 (search_path hijack): the body uses unqualified table references
-- (FROM customers c, DELETE FROM customers). With SET search_path TO 'public',
-- PostgreSQL searches pg_temp FIRST when it is not named in the path, so a
-- session-local pg_temp.customers would be picked up. Fixed by naming pg_temp
-- LAST: SET search_path TO 'public', 'pg_temp'.
--
-- What this package changes in the body, in order:
--   1. search_path hardened with pg_temp last
--   2. every table reference qualified with public. (12 unqualified references removed)
--      and the casts removed: entity_id = p_duplicate_id / SET entity_id = p_primary_id
--   3. tenant check BEFORE any lock (a cross-tenant call touches no rows)
--   4. deterministic lock on both customer rows, smallest id first, FOR NO KEY UPDATE
--   5. re-read + re-validate after the wait: the loser fails atomically
--
-- Evidence (pkg-merge-customers-fix-verify.sh, kept as an asset, exits non-zero on FAIL):
--   V1 single merge with relations : PASS
--   V2 concurrent A->B and B->A    : one success, one 'Customer not found',
--                                    exactly one survivor (before the lock: two
--                                    successes, zero survivors)
--
-- Baseline raw b3479814... / sig 2762291a...   Intended raw c50cf57c... / sig 22ae8208...
-- Measurement class: REPRODUCED BEFORE, FIXED AFTER.
-- =====================================================================
\set ON_ERROR_STOP on
SELECT pg_advisory_xact_lock(hashtext('nazra-pkg-merge-customers-fix'));

DO $F_GUARD$
DECLARE v_raw text; v_sig text; v_snap text;
BEGIN
  SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex'),
         encode(sha256(convert_to(p.proname||'('||pg_get_function_identity_arguments(p.oid)||')|'
              ||pg_get_function_result(p.oid)||'|'||p.proowner::regrole::text||'|'
              ||p.prosecdef::text||'|'||coalesce(array_to_string(p.proconfig,';'),'')||'|'||p.prosrc,'UTF8')),'hex')
    INTO v_raw, v_sig
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')'='merge_customers_atomic(p_primary_id uuid, p_duplicate_id uuid)';
  IF v_raw IS NULL THEN RAISE EXCEPTION 'PREREQUISITE_MISSING: public.merge_customers_atomic(uuid,uuid)'; END IF;
  IF v_raw <> 'b34798144ddf4068bf2c62ac2a019aaaacb9b221a228ec5023d8f5bf766bf406'
     OR v_sig <> '2762291a3bf87f2e5cb0eef34dd9a5b5e2a8b80dfa9d18ec6f483d221c310a3f' THEN
    RAISE EXCEPTION 'BASELINE_MISMATCH: merge_customers_atomic raw=% sig=%', v_raw, v_sig;
  END IF;
  -- snapshot in a session GUC: survives the runner's COMMIT without creating schema
  SELECT json_agg(json_build_object('f', p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',
                                    'r', encode(sha256(convert_to(p.prosrc,'UTF8')),'hex')))::text
    INTO v_snap
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public';
  PERFORM set_config('nz.f_snap', v_snap, false);
  RAISE NOTICE 'F_GUARD_OK: baseline matches';
END
$F_GUARD$;

CREATE OR REPLACE FUNCTION public.merge_customers_atomic(p_primary_id uuid, p_duplicate_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _primary RECORD;
  _duplicate RECORD;
  _current_tenant uuid;
BEGIN
  PERFORM set_config('app.writer', 'merge_customers_atomic', true);
  IF p_primary_id = p_duplicate_id THEN
    RAISE EXCEPTION 'Cannot merge a customer with itself';
  END IF;

  _current_tenant := public.get_current_tenant();
  IF _current_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context' USING ERRCODE = '42501';
  END IF;

  -- ١) قراءة بلا قفل لفحص المستأجر أولًا: نداء بمعرّفين من شركة تانية
  --    يترفض قبل ما يلمس أي صف.
  SELECT id, name, tenant_id INTO _primary FROM public.customers WHERE id = p_primary_id;
  SELECT id, name, tenant_id INTO _duplicate FROM public.customers WHERE id = p_duplicate_id;

  IF _primary.id IS NULL OR _duplicate.id IS NULL THEN
    RAISE EXCEPTION 'Customer not found';
  END IF;

  IF _primary.tenant_id <> _current_tenant OR _duplicate.tenant_id <> _current_tenant THEN
    RAISE EXCEPTION 'Cannot merge customers across tenants' USING ERRCODE = '42501';
  END IF;

  -- ٢) قفل حتمي على صفّي العميلين، الأصغر id أولًا، قبل أي تحديث.
  --    دمجان متزامنان (A→B وB→A) بياخدوا نفس الصفين بنفس الترتيب ⇒ مفيش دورة.
  PERFORM 1 FROM public.customers c
   WHERE c.id IN (p_primary_id, p_duplicate_id)
   ORDER BY c.id
   FOR NO KEY UPDATE;

  -- ٣) إعادة القراءة بعد الانتظار: خاسر الزوج بيلاقي الطرف التاني اتشال،
  --    فبيفشل ذريًا بدل ما يمسح الاتنين ويرجّع نجاح.
  SELECT id, name, tenant_id INTO _primary FROM public.customers WHERE id = p_primary_id;
  SELECT id, name, tenant_id INTO _duplicate FROM public.customers WHERE id = p_duplicate_id;

  IF _primary.id IS NULL OR _duplicate.id IS NULL THEN
    RAISE EXCEPTION 'Customer not found';
  END IF;

  IF _primary.tenant_id <> _current_tenant OR _duplicate.tenant_id <> _current_tenant THEN
    RAISE EXCEPTION 'Cannot merge customers across tenants' USING ERRCODE = '42501';
  END IF;

  -- Transfer all related records (including customer_notes now)
  UPDATE public.invoices SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.payments SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.sales_orders SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.quotations SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.customer_addresses SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.customer_communications SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.customer_reminders SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.credit_notes SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.customer_notes SET customer_id = p_primary_id WHERE customer_id = p_duplicate_id;
  UPDATE public.attachments SET entity_id = p_primary_id WHERE entity_type = 'customer' AND entity_id = p_duplicate_id;

  UPDATE public.customers SET
    total_purchases_cached = (SELECT COALESCE(SUM(total_amount), 0) FROM public.invoices WHERE customer_id = p_primary_id),
    invoice_count_cached = (SELECT COUNT(*) FROM public.invoices WHERE customer_id = p_primary_id)
  WHERE id = p_primary_id;
  -- the balance is recomputed by the document triggers; the duplicate's opening balance moves to the primary
  UPDATE public.customers SET opening_balance = opening_balance + COALESCE((SELECT opening_balance FROM public.customers WHERE id = p_duplicate_id),0)
  WHERE id = p_primary_id;

  -- Delete the duplicate
  DELETE FROM public.customers WHERE id = p_duplicate_id AND tenant_id = _current_tenant;

  RETURN jsonb_build_object(
    'success', true,
    'message', 'تم دمج "' || _duplicate.name || '" في "' || _primary.name || '" بنجاح',
    'primary_id', p_primary_id,
    'deleted_id', p_duplicate_id,
    'credit_notes_transferred', (SELECT COALESCE(SUM(amount),0) FROM public.credit_notes WHERE customer_id = p_primary_id AND status <> 'cancelled')
  );
END;
$function$;

DO $F_POST$
DECLARE v_raw text; v_sig text; v_changed int;
BEGIN
  SELECT encode(sha256(convert_to(p.prosrc,'UTF8')),'hex'),
         encode(sha256(convert_to(p.proname||'('||pg_get_function_identity_arguments(p.oid)||')|'
              ||pg_get_function_result(p.oid)||'|'||p.proowner::regrole::text||'|'
              ||p.prosecdef::text||'|'||coalesce(array_to_string(p.proconfig,';'),'')||'|'||p.prosrc,'UTF8')),'hex')
    INTO v_raw, v_sig
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='public' AND p.proname='merge_customers_atomic';
  IF v_raw <> 'c50cf57c87e3e5aeaff2bddf3ff3a452ff2f978350033407888f082575acb112'
     OR v_sig <> '22ae8208d1e3b312f576984543e802c20359bcb5828b07e358922f66607cffee' THEN
    RAISE EXCEPTION 'INTENDED_MISMATCH: raw=% sig=%', v_raw, v_sig;
  END IF;
  SELECT count(*) INTO v_changed
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    JOIN jsonb_array_elements(current_setting('nz.f_snap')::jsonb) s
      ON s->>'f' = p.proname||'('||pg_get_function_identity_arguments(p.oid)||')'
   WHERE n.nspname='public'
     AND encode(sha256(convert_to(p.prosrc,'UTF8')),'hex') <> s->>'r';
  IF v_changed <> 1 THEN RAISE EXCEPTION 'COLLATERAL_CHANGE: % changed, expected 1', v_changed; END IF;
  RAISE NOTICE 'F_POST_OK: 1 intended, 0 collateral';
END
$F_POST$;
