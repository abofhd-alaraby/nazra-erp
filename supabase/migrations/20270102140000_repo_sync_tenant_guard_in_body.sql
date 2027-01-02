-- 20270102140000_repo_sync_tenant_guard_in_body.sql
--
-- الفجوة: حزمتين اتنفذوا على المنشورة 2026-12-10 08:28:09Z ومالهمش أي ملف في المستودع:
--   20261210121000_tenant_guard_in_function_body.sql      sha 71232da7c1a1fd79a902af862d23d3bfa7391d7c9f0bbe199730f6e7dc70a0cd (313 سطر)
--   fix-20261210-function-grants-exec-only.sql            sha bc4dc225e6af35ae2948d3ba7aa7a0870c4d4dce265967fbd8e51affb030c51d (536 سطر)
-- النتيجة على بناء من main @ 7ae8403: تلات دوال بلا فحص مستأجر جوه الجسم،
-- وis_tenant_member بنسخة SQL قديمة (306 حرف) بدل نسخة plpgsql اللي على المنشورة.
--
-- المصدر: pg_get_functiondef من المنشورة (project duturldzxmligtqhnzwx)، مقروء 2027-01-02.
-- البصمات اللي لازم تطابق بعد التطبيق (md5 على prosrc كما هو):
--   public.create_journal_for_goods_receipt(uuid)  secdef=t  search_path=public                    0d1320601c35d6da1b6ed144ac53f370  3757  acl: postgres, service_role
--   public.create_journal_for_delivery_note(uuid)  secdef=t  search_path=public                    17e794637a1ac12867a784a6f4c027d8  4147  acl: postgres, service_role
--   private.doc_state(text,uuid)                   secdef=t  search_path=pg_catalog, public, pg_temp 128320149b991056d5becc2a388a284b   928  acl: postgres, authenticated, service_role
--   public.is_tenant_member(uuid,uuid)             secdef=t  search_path=public                    7cc97edf303a7c471e0fbe244a74b7af   559  acl: postgres, authenticated
--
-- تنبيه مقيس: جسم دالتَي المخزون على المنشورة بيحمل كمان تغيير سلوك من حزمة تانية
-- (حالة «أساس التكلفة غير مؤكد» بترجع error بدل skipped). التعريف هنا منقول بالحرف،
-- فبناء المستودع هيطابق المنشورة في السلوك ده كمان. لو المطلوب فحص المستأجر بس،
-- ده قرار مراجعة، مش استخراج.
--
-- الـ_unguarded التلاتة (goods_receipt_unguarded, delivery_note_unguarded, doc_state_unguarded)
-- مش موجودين على المنشورة: اتشالوا وقت التنفيذ. المستودع ماكانش فيهم أصلًا.
--
-- مفيش كتابة على المنشورة. التراجع في الملف المرافق .rollback.sql.

-- 0) النسخ غير المحروسة: مش موجودة على المنشورة، والحزمة الأصلية شالتها.
drop function if exists public.create_journal_for_goods_receipt_unguarded(uuid);
drop function if exists public.create_journal_for_delivery_note_unguarded(uuid);
drop function if exists private.doc_state_unguarded(text, uuid);

-- 1) التعريفات بالحرف من المنشورة
CREATE OR REPLACE FUNCTION public.create_journal_for_goods_receipt(_receipt_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _gr RECORD;
  _period_id uuid;
  _journal_id uuid;
  _inv_acct uuid; _gri_acct uuid;
  _total numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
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

  -- تغيير الحزمة (أ): قيمة صفر مش نجاح
  IF _total <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'COST_BASIS_UNCONFIRMED',
      'detail', jsonb_build_object(
        'receipt_id', _receipt_id,
        'total', _total,
        'state', 'posting_suspended',
        'reason', 'أساس التكلفة غير مؤكد، مش إن الصفر غلط',
        'gap', 'نفس فجوة التسليم: goods_receipt_items.unit_cost مالوش حقل توثيق بيفرّق «مش محدد» عن «صفر موثق».',
        'forbidden', 'استخدام تكلفة بديلة لتجاوز التعليق',
        'review_trigger', 'سياسة معتمدة ومصدر تكلفة موثوق · أو أول مستند حقيقي يتعطل بالحالة دي · أو قبل الإقفال النهائي، أيهم أول',
        'hint', 'حدّد unit_cost في بنود الاستلام قبل الترحيل.'));
  END IF;

  _inv_acct := public.resolve_posting_account(_gr.tenant_id, 'INVENTORY');
  _gri_acct := public.resolve_posting_account(_gr.tenant_id, 'GR_IR');

  IF _inv_acct IS NULL OR _gri_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('INVENTORY', _inv_acct, 'GR_IR', _gri_acct));
  END IF;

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
  VALUES (_gr.tenant_id, _journal_id, _inv_acct, 1, _total, 0, 'Inventory in، ' || _gr.receipt_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_gr.tenant_id, _journal_id, _gri_acct, 2, 0, _total, 'GR/IR clearing، ' || _gr.receipt_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END
$function$;

CREATE OR REPLACE FUNCTION public.create_journal_for_delivery_note(_delivery_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE
  _dn RECORD;
  _period_id uuid;
  _journal_id uuid;
  _cogs_acct uuid; _inv_acct uuid;
  _total_cost numeric;
  v_caller uuid := auth.uid();
  v_doc_tenant uuid;
BEGIN
  IF v_caller IS NOT NULL THEN
    SELECT dn.tenant_id INTO v_doc_tenant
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

  -- تغيير الحزمة (أ): تكلفة صفر مش «نجاح متخطّى»، هي مستند بضاعة خرج بلا تكلفة مبيعات.
  IF _total_cost <= 0 THEN
    -- تعليق بسبب «أساس التكلفة غير مؤكد»، وصف للحالة، مش حكم على البيانات.
    RETURN jsonb_build_object('success', false, 'error', 'COST_BASIS_UNCONFIRMED',
      'detail', jsonb_build_object(
        'delivery_id', _delivery_id,
        'total_cost', _total_cost,
        'state', 'posting_suspended',
        'reason', 'أساس التكلفة غير مؤكد، مش إن الصفر غلط',
        'gap', 'المخطط مبيعرفش يفرّق بين «تكلفة مش محددة» و«صفر صحيح موثق»: products.cost_price افتراضي 0 ومفيش حقل توثيق.',
        'forbidden', 'استخدام تكلفة بديلة لتجاوز التعليق',
        'review_trigger', 'سياسة معتمدة ومصدر تكلفة موثوق · أو أول مستند حقيقي يتعطل بالحالة دي · أو قبل الإقفال النهائي، أيهم أول',
        'hint', 'حدّد products.cost_price لكل صنف قبل الترحيل.'));
  END IF;

  _cogs_acct := public.resolve_posting_account(_dn.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_dn.tenant_id, 'INVENTORY');
  IF _cogs_acct IS NULL OR _inv_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
      'detail', jsonb_build_object('COGS', _cogs_acct, 'INVENTORY', _inv_acct));
  END IF;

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
  VALUES (_dn.tenant_id, _journal_id, _cogs_acct, 1, _total_cost, 0, 'COGS، ' || _dn.delivery_number);

  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_dn.tenant_id, _journal_id, _inv_acct, 2, 0, _total_cost, 'Inventory out، ' || _dn.delivery_number);

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total_cost', _total_cost);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
END
$function$;

CREATE OR REPLACE FUNCTION private.doc_state(_parent text, _id uuid, OUT _status text, OUT _tenant uuid)
 RETURNS record
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$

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

CREATE OR REPLACE FUNCTION public.is_tenant_member(_user_id uuid, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    declare
      v_caller uuid := auth.uid();
    begin
      if v_caller is not null
         and _user_id is distinct from v_caller
         and _tenant_id is distinct from public.get_current_tenant()
         and not public.is_platform_admin(v_caller) then
        raise exception 'TENANT_MEMBERSHIP_QUERY_FORBIDDEN: الاستعلام عن عضوية مستخدم في شركة تانية'
          using errcode = '42501';
      end if;

      return exists (
        select 1 from public.user_tenants
        where user_id = _user_id and tenant_id = _tenant_id
      );
    end;
    $function$;

-- 2) الصلاحيات كما على المنشورة (تنفيذ فقط، بلا منح للعميل على دالتَي المخزون)
revoke all on function public.create_journal_for_goods_receipt(uuid) from public, anon, authenticated;
grant execute on function public.create_journal_for_goods_receipt(uuid) to service_role;
revoke all on function public.create_journal_for_delivery_note(uuid) from public, anon, authenticated;
grant execute on function public.create_journal_for_delivery_note(uuid) to service_role;
revoke all on function private.doc_state(text, uuid) from public, anon;
grant execute on function private.doc_state(text, uuid) to authenticated, service_role;
revoke all on function public.is_tenant_member(uuid, uuid) from public, anon;
grant execute on function public.is_tenant_member(uuid, uuid) to authenticated;
