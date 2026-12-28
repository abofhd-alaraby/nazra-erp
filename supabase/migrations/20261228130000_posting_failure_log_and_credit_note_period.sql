-- =====================================================================
-- الملف ده نفس حزمة التنفيذ بعد شيل BEGIN;/COMMIT; فقط — عشان مشغّل الميجريشن
-- بيلفّ الملف في ترنزاكشن واحد. الحراس والفحوص البعدية زي ما هي بالحرف.
-- المصدر: nazra-fix-pkg-6cf76653.sql (sha256 6cf76653dae4480730cdb3d1bdf4df82892bb790ecab597ad83d6bd06110e4b9)
-- =====================================================================
-- =====================================================================
-- حزمة إصلاح: فترة العكس · سجل فشل الترحيل · توحيد حالة document_posting_log
-- =====================================================================

-- ------------------------- البلوك 1: عكس قيد إشعار دائن -------------------------
DO $guard$
DECLARE
  r record;
  baseline jsonb := '{"reverse_journal_for_credit_note(_credit_note_id uuid)":"14940a538d2a0c21eb97506af142e4b541cad19a6792715e55734a59969ff46e"}'::jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('nz:fix-01'));
  FOR r IN
    SELECT p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' AS key,
           encode(sha256(p.prosrc::bytea),'hex') AS raw
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname='public'
       AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' IN (SELECT jsonb_object_keys(baseline))
  LOOP
    IF (baseline->>r.key) IS DISTINCT FROM r.raw THEN
      RAISE EXCEPTION 'OLD_BODY_MISMATCH: % — raw % · المتوقع %', r.key, r.raw, baseline->>r.key USING ERRCODE='P0001';
    END IF;
  END LOOP;
  IF (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='public' AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' IN (SELECT jsonb_object_keys(baseline))) <> 1 THEN
    RAISE EXCEPTION 'REFERENCE_MISSING: reverse_journal_for_credit_note مش موجود في القاعدة' USING ERRCODE='P0001';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.reverse_journal_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _orig RECORD;
  _new_journal uuid;
  _entry RECORD;
  _line int := 1;
  _period_id uuid;
  _cn RECORD;
  _jdate date;
  _closed uuid;
BEGIN
  PERFORM set_config('app.writer', 'reverse_journal_for_credit_note', true);

  SELECT * INTO _orig FROM public.journals
  WHERE source_type = 'credit_note' AND source_id = _credit_note_id
  ORDER BY created_at DESC LIMIT 1;

  IF _orig.id IS NULL THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'no_journal_to_reverse');
  END IF;

  -- تاريخ القيد = تاريخ الإشعار (أو تاريخ اليوم لو الإشعار مالوش تاريخ صالح)،
  -- والفترة بتتحدد من التاريخ ده — مش «آخر فترة مفتوحة».
  SELECT * INTO _cn FROM public.credit_notes WHERE id = _credit_note_id;
  _jdate := COALESCE(_cn.created_at::date, CURRENT_DATE);

  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id IS NOT DISTINCT FROM _orig.tenant_id
     AND _jdate BETWEEN start_date AND end_date
     AND is_closed = false
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    SELECT id INTO _closed FROM public.fiscal_periods
     WHERE tenant_id IS NOT DISTINCT FROM _orig.tenant_id
       AND _jdate BETWEEN start_date AND end_date
     ORDER BY start_date DESC LIMIT 1;
    IF _closed IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'PERIOD_CLOSED',
        'message', 'الفترة المالية المغطية لتاريخ القيد ' || _jdate || ' مقفولة — لازم تُفتح قبل عكس القيد',
        'journal_date', _jdate, 'fiscal_period_id', _closed);
    END IF;
    RETURN jsonb_build_object('success', false, 'error', 'NO_FISCAL_PERIOD',
      'message', 'مفيش فترة مالية مغطية لتاريخ القيد ' || _jdate,
      'journal_date', _jdate);
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                               source_type, source_id, created_by, is_posted, posted_at)
  VALUES (_orig.tenant_id, _period_id, _jdate,
          'عكس قيد مرتجع ملغي: ' || COALESCE(_orig.description, ''),
          'credit_note_reversal', _credit_note_id, auth.uid(), true, now())
  RETURNING id INTO _new_journal;

  FOR _entry IN
    SELECT account_id, debit_amount, credit_amount, memo
    FROM public.journal_entries WHERE journal_id = _orig.id ORDER BY line_number
  LOOP
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_orig.tenant_id, _new_journal, _entry.account_id, _line,
            _entry.credit_amount, _entry.debit_amount,
            'عكس: ' || COALESCE(_entry.memo, ''));
    _line := _line + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'reversal_journal_id', _new_journal,
    'journal_date', _jdate, 'fiscal_period_id', _period_id);
END;
$function$;

DO $post$
BEGIN
  IF (SELECT encode(sha256(p.prosrc::bytea),'hex') FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='public' AND p.proname='reverse_journal_for_credit_note' AND p.pronargs=1)
     <> '64892ef0d3d6d3ae513ed8994b154ab6e3677fb00e0f4169fe99050d2e0bf8e2' THEN
    RAISE EXCEPTION 'POST_MISMATCH: بصمة reverse_journal_for_credit_note مش المقصودة' USING ERRCODE='P0001';
  END IF;
END
$post$;

-- ------------------------- البلوك 2: تسجيل فشل الترحيل بعد الرفع -------------------------
-- مفتاح ثابت لسطر الفشل: نفس المستند + نفس الحدث = سطر واحد
ALTER TABLE public.document_posting_log ADD COLUMN IF NOT EXISTS event_key text;
CREATE UNIQUE INDEX IF NOT EXISTS uq_dpl_failed_event
  ON public.document_posting_log (tenant_id, document_type, document_id, event_key)
  WHERE event_key IS NOT NULL AND status IN ('failed', 'unknown', 'saved_not_posted');

CREATE OR REPLACE FUNCTION public.nz_log_posting_failure(
  p_source_type text,
  p_source_id uuid,
  p_event text,
  p_reason text,
  p_status text DEFAULT 'failed',
  p_sqlstate text DEFAULT NULL,
  p_tenant_id uuid DEFAULT NULL,
  p_deadline timestamptz DEFAULT NULL)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- عقد الدالة:
--   p_status: 'failed' (فشل مؤكد) | 'unknown' (مفيش دليل — مهلة/انقطاع) | 'saved_not_posted' (المستند محفوظ والترحيل لم يتم)
--   p_deadline: الموعد اللي بعده المتصل بيسيب الانتظار. لو السطر اتكتب بعده، بيتسجّل [late].
--   نفس المستند + نفس الحدث = سطر واحد (مفتاح event_key)، مهما تكررت المحاولة أو وصلت متأخرة.
--   سياسة الاحتفاظ: السجل ده محاسبي، ما بيتحذفش. الحد الأدنى ٧ سنين. مفيش مهمة تنظيف،
--   وأي مهمة تنظيم مستقبلية لازم تحترم الحد ده.
DECLARE
  _tenant uuid;
  _caller uuid := auth.uid();
  _event text;
  _reason text;
  _state text;
  _late boolean := false;
  _id uuid;
BEGIN
  IF _caller IS NOT NULL THEN
    _tenant := public.get_current_tenant();
    IF p_tenant_id IS NOT NULL AND p_tenant_id IS DISTINCT FROM _tenant THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: تسجيل فشل لشركة تانية مرفوض' USING ERRCODE = '42501';
    END IF;
  ELSE
    _tenant := COALESCE(p_tenant_id, public.get_current_tenant());
    IF _tenant IS NULL THEN
      RAISE EXCEPTION 'TENANT_REQUIRED: لازم شركة لتسجيل فشل الترحيل' USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  IF p_source_type IS NULL OR p_source_type !~ '^[a-z_]{1,40}$' THEN
    RAISE EXCEPTION 'SOURCE_TYPE_INVALID: نوع المستند لازم يكون بنمط snake_case' USING ERRCODE = 'check_violation';
  END IF;
  IF p_source_id IS NULL THEN
    RAISE EXCEPTION 'SOURCE_ID_REQUIRED: معرّف المستند مطلوب' USING ERRCODE = 'check_violation';
  END IF;
  IF p_event IS NULL OR p_event !~ '^[A-Za-z0-9_.:-]{1,80}$' THEN
    RAISE EXCEPTION 'EVENT_INVALID: اسم الحدث لازم يكون بنمط محدود' USING ERRCODE = 'check_violation';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('failed', 'unknown', 'saved_not_posted') THEN
    RAISE EXCEPTION 'STATUS_INVALID: الحالة لازم تكون failed أو unknown أو saved_not_posted' USING ERRCODE = 'check_violation';
  END IF;
  _event := p_event;

  _late := (p_deadline IS NOT NULL AND now() > p_deadline);

  _reason := COALESCE(p_reason, '');
  _reason := regexp_replace(_reason, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}', '<id>', 'g');
  _reason := regexp_replace(_reason, '[[:space:]]+', ' ', 'g');
  _reason := btrim(left(_reason, 300));
  IF _reason = '' THEN _reason := 'posting failed'; END IF;

  _state := CASE WHEN p_sqlstate ~ '^[0-9A-Z]{5}$' THEN p_sqlstate ELSE NULL END;

  INSERT INTO public.document_posting_log (tenant_id, document_type, document_id, status, reason, created_by, event_key)
  VALUES (_tenant, p_source_type, p_source_id, p_status,
          _event || ': ' || _reason
            || CASE WHEN _state IS NULL THEN '' ELSE ' [sqlstate ' || _state || ']' END
            || CASE WHEN _late THEN ' [late: logged after the caller stopped waiting]' ELSE '' END,
          _caller, _event)
  ON CONFLICT (tenant_id, document_type, document_id, event_key)
    WHERE event_key IS NOT NULL AND status IN ('failed', 'unknown', 'saved_not_posted')
    DO NOTHING
  RETURNING id INTO _id;

  IF _id IS NULL THEN
    SELECT id INTO _id FROM public.document_posting_log
     WHERE tenant_id = _tenant AND document_type = p_source_type
       AND document_id = p_source_id AND event_key = _event
     LIMIT 1;
  END IF;

  RETURN _id;
END;
$function$;
REVOKE ALL ON FUNCTION public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamptz) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamptz) FROM anon;
GRANT EXECUTE ON FUNCTION public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.nz_log_posting_failure(text, uuid, text, text, text, text, uuid, timestamptz) TO service_role;

DO $post$
BEGIN
  IF (SELECT encode(sha256(p.prosrc::bytea),'hex') FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='public' AND p.proname='nz_log_posting_failure' AND p.pronargs=8)
     <> '9d5a4bbece5077ac1c4626bb7ecd26394f1eaccc364aa3e99e3987e21aaa565b' THEN
    RAISE EXCEPTION 'POST_MISMATCH: بصمة nz_log_posting_failure مش المقصودة' USING ERRCODE='P0001';
  END IF;
  IF NOT has_function_privilege('authenticated','public.nz_log_posting_failure(text,uuid,text,text,text,text,uuid,timestamptz)','EXECUTE') THEN
    RAISE EXCEPTION 'POST_MISMATCH: صلاحية التنفيذ للمستخدم المسجّل مش ممنوحة' USING ERRCODE='P0001';
  END IF;
  IF to_regclass('public.uq_dpl_failed_event') IS NULL THEN
    RAISE EXCEPTION 'POST_MISMATCH: فهرس منع تكرار سطر الفشل مش موجود' USING ERRCODE='P0001';
  END IF;
END
$post$;

-- ------------------------- البلوك 3: توحيد حالة document_posting_log -------------------------
DO $guard$
DECLARE
  r record;
  baseline jsonb := '{"post_delivery_note(p_id uuid)":"db281c517af88adf07d4ed6f754451ba0f445a62d196a5ace03bf372464d79a9","post_goods_receipt(p_id uuid)":"f81ca5a9decc30f4f9d00664b9db2dc60e7fc3cbe7ad393a897f5312b1bb6c8c"}'::jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('nz:fix-03'));
  FOR r IN
    SELECT p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' AS key,
           encode(sha256(p.prosrc::bytea),'hex') AS raw
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname='public'
       AND p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' IN (SELECT jsonb_object_keys(baseline))
  LOOP
    IF (baseline->>r.key) IS DISTINCT FROM r.raw THEN
      RAISE EXCEPTION 'OLD_BODY_MISMATCH: % — raw % · المتوقع %', r.key, r.raw, baseline->>r.key USING ERRCODE='P0001';
    END IF;
  END LOOP;
END
$guard$;

-- ترحيل الصفوف القديمة: success → posted (نفس المعنى، قيمة واحدة)
UPDATE public.document_posting_log SET status = 'posted' WHERE status = 'success';

CREATE OR REPLACE FUNCTION public.post_delivery_note(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _warnings int;
  _journal_res jsonb;
BEGIN
  PERFORM set_config('app.writer', 'post_delivery_note', true);
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'sales_orders', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.delivery_notes WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status NOT IN ('draft','in_transit') THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.delivery_note_items WHERE delivery_id = p_id;
  IF _items_count = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_items');
  END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.delivery_notes
    SET status = 'delivered', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_delivery_note(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  SELECT COUNT(*) INTO _warnings FROM public.sync_logs
  WHERE table_name = 'delivery_notes' AND operation = 'stock_warning' AND record_id = p_id
    AND created_at > now() - interval '5 seconds';

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'delivery_note', p_id, _row.delivery_number,
          (_journal_res->>'journal_id')::uuid,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'posted' END,
          _journal_res->>'reason',
          (_journal_res->>'total_cost')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'delivery_id', p_id, 'items_processed', _items_count,
                            'stock_warnings', _warnings, 'journal', _journal_res);
END $function$;

CREATE OR REPLACE FUNCTION public.post_goods_receipt(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _row record;
  _items_count int;
  _journal_res jsonb;
  _journal_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF NOT check_section_permission(auth.uid(), 'inventory', 'edit') THEN
    RAISE EXCEPTION 'Insufficient permission';
  END IF;

  SELECT * INTO _row FROM public.goods_receipts WHERE id = p_id AND tenant_id = _tenant FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;
  IF _row.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invalid_status', 'current_status', _row.status);
  END IF;

  SELECT COUNT(*) INTO _items_count FROM public.goods_receipt_items WHERE receipt_id = p_id;
  IF _items_count = 0 THEN RETURN jsonb_build_object('success', false, 'error', 'no_items'); END IF;

  -- The status flip and the journal live or die together.
  BEGIN
    UPDATE public.goods_receipts
    SET status = 'posted', posted_at = now(), posted_by = auth.uid(), updated_at = now()
    WHERE id = p_id;

    _journal_res := public.create_journal_for_goods_receipt(p_id);

    IF NOT COALESCE((_journal_res->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'journal_failed' USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = 'P0001' THEN
      INSERT INTO public.document_posting_log
        (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
      VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, NULL, 'failed',
              COALESCE(_journal_res->>'error', 'journal_failed'), NULL, auth.uid());
      RETURN jsonb_build_object('success', false,
        'error', COALESCE(_journal_res->>'error', 'journal_failed'),
        'journal', _journal_res);
    END IF;
    RAISE;
  END;

  _journal_id := (_journal_res->>'journal_id')::uuid;

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, document_number, journal_id, status, reason, total_amount, created_by)
  VALUES (_tenant, 'goods_receipt', p_id, _row.receipt_number, _journal_id,
          CASE WHEN (_journal_res->>'skipped')::boolean THEN 'skipped' ELSE 'posted' END,
          _journal_res->>'reason',
          (_journal_res->>'total')::numeric, auth.uid());

  RETURN jsonb_build_object('success', true, 'receipt_id', p_id,
    'items_processed', _items_count, 'journal', _journal_res);
END $function$;

-- قيد يمنع رجوع التشتت
ALTER TABLE public.document_posting_log
  ADD CONSTRAINT dpl_status_allowed
  CHECK (status IN ('posted','failed','unknown','saved_not_posted','corrected','skipped'));

DO $post$
BEGIN
  IF (SELECT encode(sha256(p.prosrc::bytea),'hex') FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='public' AND p.proname='post_delivery_note')
     <> '4d7c9601d450933e1d558a34d10bba348891aaa3fcaac46bdf9243775dec9f2f' THEN
    RAISE EXCEPTION 'POST_MISMATCH: بصمة post_delivery_note مش المقصودة' USING ERRCODE='P0001';
  END IF;
  IF (SELECT encode(sha256(p.prosrc::bytea),'hex') FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='public' AND p.proname='post_goods_receipt')
     <> '29a119e5290ad65722713108181edbd678e9ce9361e64a7c26ed5e0d659757e2' THEN
    RAISE EXCEPTION 'POST_MISMATCH: بصمة post_goods_receipt مش المقصودة' USING ERRCODE='P0001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.document_posting_log WHERE status NOT IN ('posted','failed','unknown','saved_not_posted','corrected','skipped')) THEN
    RAISE EXCEPTION 'POST_MISMATCH: فيه صفوف بحالة غير مسموحة' USING ERRCODE='P0001';
  END IF;
END
$post$;
