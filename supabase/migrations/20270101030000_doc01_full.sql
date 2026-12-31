-- =====================================================================
-- الاعتمادية (إلزامي — تُقرأ قبل التنفيذ)
-- =====================================================================
-- DOC-01 لا تعمل قبل حزمة إصلاح إذن التسليم.
--
-- السبب المقاس: apply_dn_stock_on_post على المنشورة بتعمل
--   INSERT INTO product_stock ... VALUES (-delivered_qty)
-- والحارس nz_stock_guard بيرفض الصف السالب قبل ما ON CONFLICT DO UPDATE يشتغل،
-- فـ post_delivery_note بترجع:
--   ERROR: STOCK_NEGATIVE: المطلوب صرف N والمتاح 0
-- أي أن إذن التسليم ما بيرحّلش أصلًا على المنشورة.
--
-- يعني: الحالة «فاتورة عليها إذن» في هذه الحزمة متحققة فقط بعد ما إصلاح
-- apply_dn_stock_on_post (INSERT صفر ثم UPDATE quantity - qty) يكون منزل.
-- قبل كده الحالة دي غير قابلة للتنفيذ، والفاتورة بلا إذن (الحالة ١) شغالة عادي.
--
-- حالة قيد مفاتيح الترحيل (١٤ مقابل ١٥):
--   NOT_MEASURED — السبب: القيد ١٥ يُبنى فقط بعد تنفيذ المرحلة ١أ (توسيع
--   posting_account_map_key_chk ليشمل PURCHASE_DISCOUNT). هذه الحزمة قِيست
--   على قيد ١٤ فقط (14 مفتاحًا، مطابق للمنشورة). المفاتيح التي تستخدمها
--   الحزمة (COGS · INVENTORY · VAT_PAYABLE · SALES_RETURNS · AR · REVENUE)
--   كلها داخل الـ١٤، لكن السلوك على قيد ١٥ لم يُقَس ومكتوب هنا NOT_MEASURED.
-- =====================================================================

-- DOC-01 — «الإذن لو موجود، والفاتورة لو مش موجود».
--
-- المشكلة المقاسة: صفر كود بيربط الفاتورة بحركة المخزون. 159 من 175 فاتورة معتمدة بلا إذن تسليم،
-- فبضاعة اتقالت وما خرجتش من الدفتر، والهوية (sum(كمية × تكلفة) = رصيد 1140) بتتكسر مع أول فاتورة.
--
-- النموذج:
--   الفاتورة عليها إذن تسليم  ⇒ الإذن بيحرّك المخزون والتكلفة. الفاتورة ما تعملش سطر 5100/1140.
--   الفاتورة بلا إذن          ⇒ الفاتورة هي اللي بتحرّك المخزون وبتسجّل التكلفة.
--   إذن اتفتح بعد ما الفاتورة حرّكت ⇒ الإذن بيتخطى الحركة (حارس منع الصرف المزدوج).
--
-- الهوية بتفضل قائمة في الحالتين: كل وحدة بتخرج مرة واحدة، وبتتحاسب مرة واحدة.

begin;

-- DOC-01 — «الإذن لو موجود، والفاتورة لو مش موجود».
--
-- المشكلة المقاسة: صفر كود بيربط الفاتورة بحركة المخزون. 159 من 175 فاتورة معتمدة بلا إذن تسليم،
-- فبضاعة اتقالت وما خرجتش من الدفتر، والهوية (sum(كمية × تكلفة) = رصيد 1140) بتتكسر مع أول فاتورة.
--
-- النموذج:
--   الفاتورة عليها إذن تسليم  ⇒ الإذن بيحرّك المخزون والتكلفة. الفاتورة **ما تعملش** سطر 5100/1140.
--   الفاتورة بلا إذن          ⇒ الفاتورة هي اللي بتحرّك المخزون وبتسجّل التكلفة.
--   إذن اتفتح بعد ما الفاتورة حرّكت ⇒ الإذن بيتخطى الحركة (حارس منع الصرف المزدوج).
--
-- الهوية بتفضل قائمة في الحالتين: كل وحدة بتخرج مرة واحدة، وبتتحاسب مرة واحدة.

create or replace function public.nz_invoice_owns_stock(_invoice_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
  -- الفاتورة «بتملك» حركة المخزون إلا لو فيه إذن تسليم **اتسلّم فعلًا** (status='delivered').
  --
  -- تصحيح ٢٠٢٦-١٢-٣١: الشرط كان «فيه إذن تسليم» بغض النظر عن حالته، فإذن مسودة كان
  -- بيأجّل الخصم والتكلفة للأبد حتى لو عمره ما اترحّل. الشرط بقى حالة الإذن، وهو نفس
  -- الشرط اللي apply_dn_stock_on_post بتتحرك عليه (draft/in_transit → delivered).
  select not exists (
    select 1 from public.delivery_notes d
     where d.invoice_id = _invoice_id
       and d.status = 'delivered'
  );
$function$;

comment on function public.nz_invoice_owns_stock(uuid) is
  'DOC-01: الفاتورة بتملك حركة المخزون لو مفيش إذن تسليم عليها.';

create or replace function public.nz_invoice_move_stock(_invoice_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_inv   record;
  _it     record;
  _wh     uuid;
  _moved  int := 0;
  _uid    uuid := auth.uid();
begin
  select i.id, i.tenant_id, i.invoice_number, i.created_by, i.warehouse_id into v_inv
    from public.invoices i where i.id = _invoice_id;
  if v_inv.id is null then
    return jsonb_build_object('moved', 0, 'reason', 'invoice_not_found');
  end if;

  -- مفيش حركة تانية لنفس الفاتورة
  if exists (select 1 from public.stock_movements s
              where s.reference_type = 'invoice' and s.reference_id = _invoice_id) then
    return jsonb_build_object('moved', 0, 'reason', 'already_moved');
  end if;

  -- مفيش إذن تسليم: الفاتورة هي المالك
  if not public.nz_invoice_owns_stock(_invoice_id) then
    return jsonb_build_object('moved', 0, 'reason', 'delivery_note_owns');
  end if;

  -- مخزن الفاتورة المحدد — ممنوع تغييره بصمت.
  --
  -- تصحيح ٢٠٢٦-١٢-٣١: الكود كان بياخد أول مخزن نشط بالتاريخ، وده ممكن يخالف مخزن
  -- الفاتورة نفسها فيخصم من مخزن تاني. دلوقتي: المخزن اللي على الفاتورة، ولو ناقص
  -- بنرفض برسالة واضحة بدل ما نختار واحد تاني من عندنا.
  _wh := v_inv.warehouse_id;
  if _wh is null then
    raise exception 'DOC01_NO_INVOICE_WAREHOUSE: الفاتورة % مالها مخزن محدد — الحركة محتاجة مخزن صريح على الفاتورة.',
      coalesce(v_inv.invoice_number, _invoice_id::text)
      using errcode = 'check_violation';
  end if;

  for _it in
    select ii.product_id, ii.variant_id, ii.quantity
      from public.invoice_items ii
     where ii.invoice_id = _invoice_id and ii.product_id is not null
  loop
    -- الصف لازم يكون موجود قبل الخصم — الحارس بيرفض السالب على UPDATE
    insert into public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    values (v_inv.tenant_id, _it.product_id, _it.variant_id, _wh, 0, now())
    on conflict (product_id, coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    do nothing;

    update public.product_stock
       set quantity = quantity - _it.quantity,
           updated_at = now()
     where product_id = _it.product_id
       and coalesce(variant_id,'00000000-0000-0000-0000-000000000000'::uuid) = coalesce(_it.variant_id,'00000000-0000-0000-0000-000000000000'::uuid)
       and warehouse_id = _wh;

    insert into public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity,
       reference_type, reference_id, notes, created_by)
    values
      (v_inv.tenant_id, _it.product_id, _it.variant_id, _wh, 'out', _it.quantity,
       'invoice', _invoice_id, 'INV ' || coalesce(v_inv.invoice_number, _invoice_id::text), _uid);

    _moved := _moved + 1;
  end loop;

  return jsonb_build_object('moved', _moved, 'warehouse_id', _wh);
end;
$function$;

-- دالة التكلفة: بترجع مصفوفة فاضية لو الإذن هو المالك
create or replace function public.nz_invoice_cost_lines(_invoice_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_cost numeric(15,2); v_tenant uuid; v_number text; v_stock_ln int; v_service_ln int;
begin
  select i.tenant_id, i.invoice_number into v_tenant, v_number
    from public.invoices i where i.id = _invoice_id;
  if v_tenant is null then
    return jsonb_build_object('cost', 0, 'lines', '[]'::jsonb, 'stock_lines', 0, 'service_lines', 0);
  end if;

  -- DOC-01: لو فيه إذن تسليم، التكلفة ملك الإذن — الفاتورة ما تسجّلش سطر 5100/1140.
  if not public.nz_invoice_owns_stock(_invoice_id) then
    return jsonb_build_object('cost', 0, 'lines', '[]'::jsonb, 'stock_lines', 0, 'service_lines', 0,
                              'owner', 'delivery_note');
  end if;

  -- التكلفة بتتحسب من **الكميات المتحركة فعلًا**، مش من بنود الفاتورة.
  --
  -- تصحيح ٢٠٢٦-١٢-٣١: منع الصرف مرتين حاجة، ومنع قيد التكلفة مرتين حاجة تانية.
  -- ربط التكلفة ببنود الفاتورة كان بيسمح بسطر 5100 بلا حركة مخزون أصلًا.
  -- دلوقتي: مفيش حركة ⇒ مفيش تكلفة، والكمية والتكلفة من صفوف stock_movements نفسها.
  if not exists (select 1 from public.stock_movements s
                  where s.reference_type = 'invoice' and s.reference_id = _invoice_id) then
    return jsonb_build_object('cost', 0, 'lines', '[]'::jsonb, 'stock_lines', 0, 'service_lines', 0,
                              'owner', 'invoice', 'reason', 'no_stock_movement');
  end if;

  -- قيد تكلفة واحد لكل فاتورة: لو 5100 اتسجّل قبل كده، مفيش سطر تاني.
  if exists (
       select 1 from public.journals j
         join public.journal_entries je on je.journal_id = j.id
         join public.chart_of_accounts ca on ca.id = je.account_id
        where j.source_type = 'invoice' and j.source_id = _invoice_id and ca.code = '5100') then
    return jsonb_build_object('cost', 0, 'lines', '[]'::jsonb, 'stock_lines', 0, 'service_lines', 0,
                              'owner', 'invoice', 'reason', 'already_costed');
  end if;

  select coalesce(sum(s.quantity * coalesce(p.cost_price,0)),0)::numeric(15,2), count(*)
    into v_cost, v_stock_ln
    from public.stock_movements s join public.products p on p.id = s.product_id
   where s.reference_type = 'invoice' and s.reference_id = _invoice_id
     and s.movement_type = 'out';

  select count(*) into v_service_ln
    from public.invoice_items ii
   where ii.invoice_id = _invoice_id and ii.product_id is null;

  if coalesce(v_cost,0) <= 0 then
    return jsonb_build_object('cost', 0, 'lines', '[]'::jsonb, 'stock_lines', v_stock_ln, 'service_lines', v_service_ln, 'owner', 'invoice');
  end if;

  return jsonb_build_object('cost', v_cost, 'stock_lines', v_stock_ln, 'service_lines', v_service_ln, 'owner', 'invoice',
    'lines', jsonb_build_array(
      jsonb_build_object('account_code','COGS','side','debit','amount',v_cost,'memo','تكلفة مبيعة — ' || coalesce(v_number,_invoice_id::text)),
      jsonb_build_object('account_code','INVENTORY','side','credit','amount',v_cost,'memo','مخزون خارج — ' || coalesce(v_number,_invoice_id::text))
    ));
end;
$function$;

CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
BEGIN
  PERFORM set_config('app.writer', 'approve_invoice_posted', true);

  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status, i.invoice_date
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id
    FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  -- مفيش اعتماد بلا فاعل: أي نداء بلا هوية مستخدم مرفوض، ومفيش فرع service_role بيعدّي.
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_invoice_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  -- فرق صريح بين «الجلسة بلا مستأجر افتراضي» و«الفاتورة مش في مستأجرك»: من غير الحارس ده
  -- الحالتين بيطلعوا NOT_FOUND، والمستخدم بيدوّر على فاتورة موجودة.
  IF public.get_current_tenant() IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.check_permission_item('invoices.approve') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: اعتماد الفاتورة يحتاج صلاحية «اعتماد الفواتير»'
      USING ERRCODE = '42501';
  END IF;

  IF v_inv.approval_status = 'approved' THEN
    RAISE EXCEPTION 'ALREADY_APPROVED: الفاتورة معتمدة بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.status IN ('cancelled','completed') THEN
    RAISE EXCEPTION 'DOCUMENT_CLOSED: الفاتورة ملغية أو مكتملة ولا يمكن اعتمادها' USING ERRCODE = 'check_violation';
  END IF;
  IF v_inv.approval_status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS: لا يمكن اعتماد فاتورة في حالة % — المسموح pending فقط', coalesce(v_inv.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF private.has_posted_journal('invoice', _invoice_id) THEN
    RAISE EXCEPTION 'ALREADY_POSTED: للفاتورة قيد مرحّل بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  UPDATE public.invoices
     SET approval_status = 'approved',
         approved_at = now(),
         approved_by = auth.uid(),
         approval_source = 'manual',
         submitted_at = COALESCE(submitted_at, now()),
         rejection_reason = NULL
   WHERE id = _invoice_id;

  -- DOC-01: لو مفيش إذن تسليم، الفاتورة هي اللي بتحرّك المخزون.
  -- لو فيه إذن، الدالة بترجع moved=0 والإذن هو اللي بيحرّك — مفيش صرف مزدوج.
  -- الحارس nz_stock_guard بيرفض لو الرصيد مش كافي، فالاعتماد بيفشل والفاتورة تفضل غير معتمدة.
  PERFORM public.nz_invoice_move_stock(_invoice_id);

  v_journal := public.post_document_atomic(
    'invoice.approved',
    'invoice',
    _invoice_id,
    jsonb_build_object(
      'tenant_id', v_inv.tenant_id,
      -- تاريخ المستند مش تاريخ الاعتماد: post_document_atomic بتاخد CURRENT_DATE
      -- لما journal_date متتبعتش، وده اللي كوّم إيراد ست شهور في 2026-12-26.
      'journal_date', v_inv.invoice_date,
      -- posting.ts مبيبعتش journal_date أصلًا، فـpost_document_atomic بياخد CURRENT_DATE.
      'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv.invoice_number, _invoice_id::text)
                     || ' - ' || COALESCE((SELECT c.name FROM public.customers c
                                              JOIN public.invoices i ON i.customer_id = c.id
                                             WHERE i.id = _invoice_id), 'عميل'),
      -- الحسابات بتتحل من posting_account_map بمفاتيح، زي save_invoice_with_items:
      -- AR → 1130 · REVENUE → 4100 · VAT_PAYABLE → 2120 · SALES_DISCOUNT → 4110 (القسم 6 من الملف ده بينقل المفتاح من 4100 إلى 4110).
      -- السطر الرابع شرط توازن مش تغيير سياسة: الخصم بيتخصم من total ومش من subtotal، فمن غيره
      -- القيد بيطلع غير متوازن (مدين 1050 / دائن 1150) وpost_document_atomic بترفضه.
      'lines', (
        SELECT jsonb_build_array(
                 jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),           'memo', 'ذمم العملاء — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal, 0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),             'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0),        'memo', 'خصم مسموح به — ' || i.invoice_number)
               )
               -- COGS-01: سطور تكلفة المبيعة (5100 مدين / 1140 دائن) بتتضاف للقيد نفسه.
               -- الدالة بترجع مصفوفة فاضية للخدمات وللأصناف بلا تكلفة، فالقيد بيفضل 3 سطور.
               || (public.nz_invoice_cost_lines(_invoice_id)->'lines')
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;

CREATE OR REPLACE FUNCTION public.apply_dn_stock_on_post()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _it record;
  _current numeric;
  _uid uuid;
BEGIN
  IF NOT ((OLD.status IN ('draft','in_transit')) AND NEW.status = 'delivered') THEN
    RETURN NEW;
  END IF;

  -- DOC-01: لو الفاتورة المرتبطة حرّكت المخزون قبل كده، الإذن مايحركش تاني — منع الصرف المزدوج.
  IF NEW.invoice_id IS NOT NULL AND EXISTS (
       SELECT 1 FROM public.stock_movements s
        WHERE s.reference_type = 'invoice' AND s.reference_id = NEW.invoice_id) THEN
    RAISE WARNING 'DOC-01: الإذن % اتخطى حركة المخزون — الفاتورة % حرّكتها بالفعل',
      NEW.delivery_number, NEW.invoice_id;
    RETURN NEW;
  END IF;

  FOR _it IN SELECT * FROM public.delivery_note_items WHERE delivery_id = NEW.id LOOP
    -- Check current stock
    SELECT COALESCE(quantity, 0) INTO _current
    FROM public.product_stock
    WHERE product_id = _it.product_id
      AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
      AND warehouse_id = NEW.warehouse_id;

    -- Warn if would go negative
    IF COALESCE(_current, 0) < _it.delivered_qty THEN
      _uid := COALESCE(NEW.posted_by, NEW.created_by, auth.uid());
      IF _uid IS NOT NULL THEN
        INSERT INTO public.sync_logs (user_id, table_name, operation, record_id, status, error_message)
        VALUES (
          _uid, 'delivery_notes', 'stock_warning', NEW.id, 'warning',
          'Stock would go negative for product ' || _it.product_id::text
            || ' (DN ' || NEW.delivery_number || ', warehouse ' || NEW.warehouse_id::text
            || ', requested ' || _it.delivered_qty::text || ', available ' || COALESCE(_current, 0)::text
            || ', deficit ' || (_it.delivered_qty - COALESCE(_current, 0))::text || ')'
        );
      ELSE
        -- sync_logs.user_id is NOT NULL and has a foreign key to auth.users, so a placeholder id (for example the
        -- delivery note id) would fail the FK and abort the post. With no user known the warning goes to the
        -- server log instead; the post itself must never fail because of a warning.
        RAISE WARNING 'Stock would go negative for product % (DN %, requested %, available %)',
          _it.product_id, NEW.delivery_number, _it.delivered_qty, COALESCE(_current, 0);
      END IF;
    END IF;

    -- Insert stock movement (out)
    INSERT INTO public.stock_movements
      (tenant_id, product_id, variant_id, from_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES
      (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 'out', _it.delivered_qty,
       'delivery_note', NEW.id,
       'DN ' || NEW.delivery_number, NEW.posted_by);

    -- Decrement product_stock.
    -- تصحيح ٢٠٢٦-١٢-٣١: الإدخال بالسالب كان بيرمي STOCK_NEGATIVE من nz_stock_guard
    -- قبل ما ON CONFLICT DO UPDATE يشتغل، فـ post_delivery_note كانت بتفشل على أي صنف
    -- ليه صف موجود. الصف بيتعمل بصفر لو مش موجود، وبعدها UPDATE هو اللي بيخصم.
    INSERT INTO public.product_stock (tenant_id, product_id, variant_id, warehouse_id, quantity, updated_at)
    VALUES (NEW.tenant_id, _it.product_id, _it.variant_id, NEW.warehouse_id, 0, now())
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO NOTHING;

    UPDATE public.product_stock
       SET quantity = quantity - _it.delivered_qty, updated_at = now()
     WHERE product_id = _it.product_id
       AND COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid) = COALESCE(_it.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
       AND warehouse_id = NEW.warehouse_id;
  END LOOP;

  RETURN NEW;
END $function$;

commit;
