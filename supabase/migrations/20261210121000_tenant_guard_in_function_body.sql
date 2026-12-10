-- 20261210121000_tenant_guard_in_function_body.sql — نقل فحص المستأجر لجسم الدوال التلاتة وإسقاط النسخ _unguarded — sha256(lines 2..N) = bc368e162fa3a2dcb092c6d8cdfdbaa4e0b69c9ec613199a75160409c0d3c85a
-- ============================================================================
--  فحص المستأجر داخل جسم الدوال — بدل طبقة الـwrapper
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  الخلفية: حزمة 20261210-function-grants على المنشورة نقلت الدوال التلاتة
--  لنسخة داخلية *_unguarded ووضعت wrapper بالاسم الأصلي فيه فحص المستأجر.
--  الميجريشن دي بتنقل الفحص **لجسم الدالة** بالاسم الأصلي، وبتسقط النسخ
--  الداخلية التلاتة. النتيجة: صفر دوال إضافية، والفحص بيفضل مع الدالة مهما
--  حصلها CREATE OR REPLACE بعد كده.
--
--  الأجسام: منسوخة بالحرف من النسخ الداخلية الحية (pg_get_functiondef على
--  المنشورة). الفرق الوحيد عن الحي هو بلوك الفحص + سطرين تعريف المتغيرات
--  اللي بيحتاجهم الفحص (v_caller, v_doc_tenant) وسطر تعليق واحد فوق البلوك.
--  الإثبات: بعد التشغيل، شيل بلوك الفحص من prosrc وهتلاقيه مطابق بالبايت
--  للنسخة القديمة (السكربت في التقرير).
--
--  السلوك: مش بيتغيّر. الفحص في doc_state بيحتفظ باستثناء platform admin
--  زي الحالة الحية بالحرف. الدالتين التانيتين فحصهم من غير استثناء، زي
--  الـwrapper الحي بالحرف.
--
--  idempotent: يتشغل أكتر من مرة. الـdrop بـif exists.
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
--  ١) create_journal_for_goods_receipt — الفحص في الجسم
-- ---------------------------------------------------------------------------
create or replace function public.create_journal_for_goods_receipt(_receipt_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$

DECLARE
  _gr RECORD;
  _period_id uuid;
  _journal_id uuid;
  _inv_acct uuid; _gri_acct uuid;
  _total numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT gr.tenant_id INTO v_doc_tenant
      FROM public.goods_receipts gr
     WHERE gr.id = _receipt_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: goods_receipt % مش تابع لشركة المنادي', _receipt_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'goods_receipt' AND source_id = _receipt_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, receipt_number, received_date, posted_by
  INTO _gr FROM public.goods_receipts WHERE id = _receipt_id AND status = 'posted';
  IF _gr.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'receipt_not_posted');
  END IF;

  SELECT COALESCE(SUM(received_qty * unit_cost), 0)::numeric(18,2)
  INTO _total FROM public.goods_receipt_items WHERE receipt_id = _receipt_id;

  IF _total <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_value_receipt');
  END IF;

  _inv_acct := public.resolve_posting_account(_gr.tenant_id, 'INVENTORY');
  _gri_acct := public.resolve_posting_account(_gr.tenant_id, 'GR_IR');

  IF _inv_acct IS NULL OR _gri_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('INVENTORY', _inv_acct, 'GR_IR', _gri_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _gr.tenant_id
     AND _gr.received_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_gr.tenant_id, _period_id, _gr.received_date,
          'استلام بضاعة: ' || _gr.receipt_number,
          'goods_receipt', _receipt_id, _gr.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _inv_acct, 1, _total, 0, 'Inventory in — ' || _gr.receipt_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _gri_acct, 2, 0, _total, 'GR/IR clearing — ' || _gr.receipt_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;

-- ---------------------------------------------------------------------------
--  ٢) create_journal_for_delivery_note — الفحص في الجسم
-- ---------------------------------------------------------------------------
create or replace function public.create_journal_for_delivery_note(_delivery_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$

DECLARE
  _dn RECORD;
  _period_id uuid;
  _journal_id uuid;
  _cogs_acct uuid; _inv_acct uuid;
  _total_cost numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة. بره بلوك الـEXCEPTION
  -- عشان الاستثناء يوصل للمنادي زي البوابة الحية بالحرف.
  IF v_caller IS NOT NULL THEN
    SELECT gr.tenant_id INTO v_doc_tenant
      FROM public.delivery_notes dn
     WHERE dn.id = _delivery_id;

    IF v_doc_tenant IS NOT NULL
       AND v_doc_tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: delivery_note % مش تابع لشركة المنادي', _delivery_id
        USING ERRCODE = '42501';
    END IF;
  END IF;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'delivery_note' AND source_id = _delivery_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, delivery_number, delivery_date, posted_by, status
  INTO _dn FROM public.delivery_notes WHERE id = _delivery_id;
  IF _dn.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_found');
  END IF;
  IF _dn.status <> 'delivered' THEN
    RETURN jsonb_build_object('success', false, 'error', 'delivery_not_posted');
  END IF;

  SELECT COALESCE(SUM(dni.delivered_qty * COALESCE(p.cost_price, 0)), 0)::numeric(18,2)
  INTO _total_cost
  FROM public.delivery_note_items dni
  LEFT JOIN public.products p ON p.id = dni.product_id
  WHERE dni.delivery_id = _delivery_id;

  IF _total_cost <= 0 THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'zero_cost_delivery');
  END IF;

  _cogs_acct := public.resolve_posting_account(_dn.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_dn.tenant_id, 'INVENTORY');
  IF _cogs_acct IS NULL OR _inv_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('COGS', _cogs_acct, 'INVENTORY', _inv_acct));
  END IF;

  -- Same lookup as post_document_atomic, verbatim.
  SELECT id INTO _period_id FROM public.fiscal_periods
   WHERE tenant_id = _dn.tenant_id
     AND _dn.delivery_date BETWEEN start_date AND end_date
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;

  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'period_closed');
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_dn.tenant_id, _period_id, _dn.delivery_date,
          'تسليم بضاعة: ' || _dn.delivery_number,
          'delivery_note', _delivery_id, _dn.posted_by, false)
  RETURNING id INTO _journal_id;

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _cogs_acct, 1, _total_cost, 0, 'COGS — ' || _dn.delivery_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _inv_acct, 2, 0, _total_cost, 'Inventory out — ' || _dn.delivery_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total_cost', _total_cost);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END 
$function$;

-- ---------------------------------------------------------------------------
--  ٣) private.doc_state — الفحص في الجسم (باستثناء platform admin زي الحي)
-- ---------------------------------------------------------------------------
create or replace function private.doc_state(_parent text, _id uuid,
                                             out _status text, out _tenant uuid)
 returns record
 language plpgsql
 stable
 security definer
 set search_path to 'pg_catalog', 'public', 'pg_temp'
as $function$

DECLARE
  v_caller uuid := auth.uid();
BEGIN
  IF _parent NOT IN ('invoices','purchase_invoices','goods_receipts','delivery_notes',
                     'sales_orders','purchase_orders','quotations','quotes') THEN
    RAISE EXCEPTION 'DOC_STATE_UNKNOWN_PARENT_TABLE: %', _parent USING ERRCODE = '22023';
  END IF;
  EXECUTE format('SELECT status::text, tenant_id FROM public.%I WHERE id = $1', _parent)
    INTO _status, _tenant USING _id;
  IF _status IS NULL THEN
    RAISE EXCEPTION 'DOC_STATE_PARENT_NOT_FOUND: % %', _parent, _id USING ERRCODE = '23503';
  END IF;
  -- فحص المستأجر: نفس فحص البوابة، منقول لجسم الدالة
  IF v_caller IS NOT NULL
     AND _tenant IS NOT NULL
     AND _tenant IS DISTINCT FROM public.get_current_tenant()
     AND NOT public.is_platform_admin(v_caller) THEN
    RAISE EXCEPTION 'DOC_STATE_TENANT_FORBIDDEN: المستند % مش تابع لشركة المنادي', _id
      USING ERRCODE = '42501';
  END IF;
END 
$function$;

-- ---------------------------------------------------------------------------
--  ٤) إسقاط النسخ الداخلية — مبقى ليها لازمة بعد نقل الفحص للجسم
--     (مفيش أي كائن تاني بيناديها: مقيس على المنشورة)
-- ---------------------------------------------------------------------------
drop function if exists public.create_journal_for_goods_receipt_unguarded(uuid);
drop function if exists public.create_journal_for_delivery_note_unguarded(uuid);
drop function if exists private.doc_state_unguarded(text,uuid);

-- ---------------------------------------------------------------------------
--  ٥) الأذونات — تثبيت الحالة اللي اتفق عليها (idempotent)
-- ---------------------------------------------------------------------------
revoke all on function public.create_journal_for_goods_receipt(uuid) from public, anon, authenticated;
grant execute on function public.create_journal_for_goods_receipt(uuid) to service_role;

revoke all on function public.create_journal_for_delivery_note(uuid) from public, anon, authenticated;
grant execute on function public.create_journal_for_delivery_note(uuid) to service_role;

revoke all on function private.doc_state(text,uuid) from public, anon;
grant execute on function private.doc_state(text,uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
--  ٦) تحقق نهائي — بيوقف الـcommit لو أي حاجة مش زي المتوقع
-- ---------------------------------------------------------------------------
do $verify$
declare
  v_left int;
begin
  select count(*) into v_left
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.proname like '%\_unguarded' and n.nspname in ('public','private');
  if v_left > 0 then
    raise exception 'VERIFY_FAILED: % دالة *_unguarded لسه موجودة', v_left;
  end if;

  if to_regprocedure('public.create_journal_for_goods_receipt(uuid)') is null
     or to_regprocedure('public.create_journal_for_delivery_note(uuid)') is null
     or to_regprocedure('private.doc_state(text,uuid)') is null then
    raise exception 'VERIFY_FAILED: دالة من التلاتة مش موجودة';
  end if;

  if position('TENANT_MISMATCH' in (select prosrc from pg_proc p join pg_namespace n on n.oid=p.pronamespace
       where n.nspname='public' and p.proname='create_journal_for_goods_receipt')) = 0 then
    raise exception 'VERIFY_FAILED: فحص المستأجر مش في جسم create_journal_for_goods_receipt';
  end if;

  if not has_function_privilege('service_role',
        to_regprocedure('public.create_journal_for_goods_receipt(uuid)'), 'EXECUTE') then
    raise exception 'VERIFY_FAILED: service_role مش عنده EXECUTE على بوابة الترحيل';
  end if;

  if has_function_privilege('authenticated',
        to_regprocedure('public.create_journal_for_goods_receipt(uuid)'), 'EXECUTE') then
    raise exception 'VERIFY_FAILED: authenticated لسه عنده EXECUTE على بوابة الترحيل';
  end if;

  if not has_function_privilege('authenticated',
        to_regprocedure('private.doc_state(text,uuid)'), 'EXECUTE') then
    raise exception 'VERIFY_FAILED: authenticated مش عنده EXECUTE على private.doc_state';
  end if;

  raise notice 'كل التحققات PASS';
end
$verify$;

commit;
