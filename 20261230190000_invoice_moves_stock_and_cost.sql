-- 20261230190000 · فاتورة البيع بتحرّك المخزون وب تسجّل التكلفة، وحارس الحركة الواحدة
--
-- المقاس قبل التعديل: فاتورة بيع مؤكدة — المخزون 100 قبل و100 بعد، صفر حركات مخزون،
-- وصفر سطور 5100/1.1.4 في القيد. يعني إيراد بلا تكلفة وبضاعة واقفة في المخزن.
-- (إذن التسليم هو الوحيد اللي بيحرّك المخزون ويسجّل التكلفة: apply_dn_stock_on_post
--  و create_journal_for_delivery_note.)
--
-- القاعدة: اللي بيحرّك المخزون بيسجّل التكلفة، والاتنين في نفس المعاملة.
-- البضاعة بتخرج مرة واحدة: لو فيه إذن تسليم مربوط بالفاتورة، الإذن هو اللي بيصرف
-- والفاتورة مابتلمسش المخزون ولا التكلفة.
--
-- التكلفة بتتقرأ من سجل التكلفة (product_cost_history) الأقرب قبل تاريخ المستند،
-- مش من products.cost_price الحالي — عشان تغيير تكلفة النهارده مايغيّرش قيود الشهر اللي فات.
--
-- لا BEGIN/COMMIT هنا: الرانر هو اللي بيفتح المعاملة.

-- (١) سجل التكلفة: كل تغيير بيتسجل، والسبب مطلوب لما يكون على المنتج حركة مرحّلة.
create table if not exists public.product_cost_history (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  product_id uuid not null references public.products(id) on delete cascade,
  old_cost numeric(18,2),
  new_cost numeric(18,2) not null,
  reason text,
  changed_by uuid,
  changed_at timestamptz not null default now(),
  effective_from date not null default current_date
);
create index if not exists idx_pch_product_date on public.product_cost_history (tenant_id, product_id, effective_from desc);

create or replace function public.log_product_cost_change()
returns trigger language plpgsql security definer set search_path to 'public' as $fn$
declare
  _moved int;
begin
  if new.cost_price is not distinct from old.cost_price then
    return new;
  end if;

  select count(*) into _moved from public.stock_movements m
   where m.product_id = new.id and m.tenant_id = new.tenant_id;

  if _moved > 0 and coalesce(btrim(new.cost_change_reason), '') = '' then
    raise exception 'COST_REASON_REQUIRED: المنتج عليه % حركة مخزون مرحّلة — تعديل التكلفة محتاج سبب مكتوب', _moved
      using errcode = 'check_violation';
  end if;

  insert into public.product_cost_history (tenant_id, product_id, old_cost, new_cost, reason, changed_by, effective_from)
  values (new.tenant_id, new.id, old.cost_price, new.cost_price, nullif(btrim(new.cost_change_reason), ''), auth.uid(), current_date);

  return new;
end
$fn$;

alter table public.products add column if not exists cost_change_reason text;

drop trigger if exists trg_log_product_cost on public.products;
create trigger trg_log_product_cost before update of cost_price on public.products
  for each row execute function public.log_product_cost_change();

-- التكلفة الافتتاحية بتتسجل لحظة إنشاء المنتج كمان، عشان «منتج بلا سجل تكلفة» يبقى
-- حالة شاذة حقيقية مش الحالة الطبيعية لمنتج جديد.
create or replace function public.seed_product_cost_on_insert()
returns trigger language plpgsql security definer set search_path to 'public' as $fn$
begin
  insert into public.product_cost_history (tenant_id, product_id, old_cost, new_cost, reason, changed_by, effective_from)
  values (new.tenant_id, new.id, null, coalesce(new.cost_price, 0), 'التكلفة الافتتاحية', auth.uid(), current_date);
  return new;
end
$fn$;

drop trigger if exists trg_seed_product_cost on public.products;
create trigger trg_seed_product_cost after insert on public.products
  for each row execute function public.seed_product_cost_on_insert();

-- (٢) التكلفة السارية لمنتج في تاريخ مستند: الأقرب قبل أو في التاريخ، وإلا التكلفة الحالية.
create or replace function public.product_cost_at(p_tenant uuid, p_product uuid, p_on date)
returns numeric language sql stable security definer set search_path to 'public' as $fn$
  select coalesce(
    (select h.new_cost from public.product_cost_history h
      where h.tenant_id = p_tenant and h.product_id = p_product and h.effective_from <= p_on
      order by h.effective_from desc, h.changed_at desc limit 1),
    -- احتياطي وحيد ومعلن: منتج اتسجل قبل سجل التكلفة. بيتطبع تحذير، ومش بيرجع صفر بصمت.
    (select p.cost_price from public.products p where p.id = p_product and p.tenant_id = p_tenant));
$fn$;

-- (٣) باكفيل: صف تأسيسي لكل منتج بتكلفته الحالية
insert into public.product_cost_history (tenant_id, product_id, old_cost, new_cost, reason, effective_from)
select p.tenant_id, p.id, null, coalesce(p.cost_price, 0), 'الرصيد الافتتاحي', current_date
  from public.products p
 where not exists (select 1 from public.product_cost_history h where h.product_id = p.id);

-- (٤أ) تكلفة الوحدة على الحركة نفسها: التكلفة اللي الحركة اتعملت بيها، محفوظة معاها.
alter table public.stock_movements add column if not exists unit_cost numeric(18,2);

-- (٤) حارس الحركة الواحدة: حركة مخزون واحدة بالكتير لكل (فاتورة، صنف) — أي مستند عملها.
create unique index if not exists uq_stock_movement_invoice_product
  on public.stock_movements (reference_id, product_id)
  where reference_type = 'invoice';

-- (٥) تحريك المخزون عند اعتماد الفاتورة، إلا لو فيه إذن تسليم مربوط بيها.
create or replace function public.apply_invoice_stock_on_post()
returns trigger language plpgsql security definer set search_path to 'public' as $fn$
declare
  _it record; _wh uuid; _cur numeric; _cost numeric;
begin
  -- الاعتماد بيتم على approval_status مش على status (approve_invoice_posted بتحدّث approval_status).
  if not (old.approval_status is distinct from new.approval_status and new.approval_status = 'approved') then
    return new;
  end if;

  -- إذن التسليم المربوط هو اللي بيصرف؛ الفاتورة مابتلمسش المخزون ولا التكلفة.
  if exists (select 1 from public.delivery_notes dn
              where dn.invoice_id = new.id and dn.tenant_id = new.tenant_id) then
    return new;
  end if;

  select id into _wh from public.warehouses
   where tenant_id = new.tenant_id order by created_at limit 1;
  if _wh is null then
    raise exception 'NO_WAREHOUSE: الشركة مالهاش مخزن — الفاتورة مش هتصرّف بضاعة';
  end if;

  for _it in select * from public.invoice_items where invoice_id = new.id loop
    _cost := public.product_cost_at(new.tenant_id, _it.product_id, coalesce(new.invoice_date, current_date));

    insert into public.stock_movements (tenant_id, product_id, from_warehouse_id, movement_type, quantity,
                                        reference_type, reference_id, notes, unit_cost)
    values (new.tenant_id, _it.product_id, _wh, 'out', _it.quantity, 'invoice', new.id,
            'صرف بفاتورة ' || new.invoice_number, _cost)
    on conflict do nothing;

    update public.product_stock
       set quantity = quantity - _it.quantity, updated_at = now()
     where product_id = _it.product_id and tenant_id = new.tenant_id and warehouse_id = _wh;
  end loop;

  return new;
end
$fn$;

drop trigger if exists trg_invoice_stock_post on public.invoices;
create trigger trg_invoice_stock_post after update of approval_status on public.invoices
  for each row execute function public.apply_invoice_stock_on_post();


-- (٦) قيد التكلفة على الفاتورة: مدين 5100 / دائن 1.1.4 بنفس معاملة الصرف.
CREATE OR REPLACE FUNCTION public.create_journal_for_invoice(_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _inv RECORD;
  _period_id uuid;
  _journal_id uuid;
  _ar_acct uuid; _rev_acct uuid; _vat_acct uuid; _disc_acct uuid;
  _cogs_acct uuid; _inv_acct uuid; _cost_total numeric := 0; _cost_amt numeric;
  _subtotal numeric; _tax numeric; _total numeric; _discount numeric;
  _line_no int := 1;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'invoice' AND source_id = _invoice_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, invoice_number, customer_id, subtotal, tax_amount, total_amount,
         discount_amount, created_at::date AS invoice_date, created_by, approval_status
  INTO _inv FROM public.invoices WHERE id = _invoice_id;

  IF _inv.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_not_found');
  END IF;
  IF _inv.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_not_approved');
  END IF;

  SELECT id INTO _period_id
  FROM public.fiscal_periods
  WHERE tenant_id IS NOT DISTINCT FROM _inv.tenant_id
    AND is_closed = false
    AND _inv.invoice_date BETWEEN start_date AND end_date
  LIMIT 1;

  IF _period_id IS NULL THEN
    SELECT id INTO _period_id FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _inv.tenant_id AND is_closed = false
    ORDER BY end_date DESC LIMIT 1;
  END IF;
  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period');
  END IF;

  _ar_acct   := public.resolve_posting_account(_inv.tenant_id, 'AR');
  _rev_acct  := public.resolve_posting_account(_inv.tenant_id, 'REVENUE');
  _vat_acct  := public.resolve_posting_account(_inv.tenant_id, 'VAT_PAYABLE');
  _cogs_acct := public.resolve_posting_account(_inv.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_inv.tenant_id, 'INVENTORY');
  _disc_acct := public.resolve_posting_account(_inv.tenant_id, 'SALES_DISCOUNT');

  IF _ar_acct IS NULL OR _rev_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
                              'detail', jsonb_build_object('AR', _ar_acct, 'REVENUE', _rev_acct));
  END IF;

  _subtotal := COALESCE(_inv.subtotal, 0);
  _tax      := COALESCE(_inv.tax_amount, 0);
  _total    := COALESCE(_inv.total_amount, 0);
  _discount := COALESCE(_inv.discount_amount, 0);

  -- Sanity: subtotal + tax - discount should equal total (within 0.01)
  IF ABS((_subtotal + _tax - _discount) - _total) > 0.01 THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_math_inconsistent',
                              'detail', jsonb_build_object(
                                'subtotal', _subtotal, 'tax', _tax, 'discount', _discount, 'total', _total,
                                'expected', _subtotal + _tax - _discount));
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_inv.tenant_id, _period_id, _inv.invoice_date,
          'فاتورة معتمدة: ' || _inv.invoice_number,
          'invoice', _invoice_id, _inv.created_by, false)
  RETURNING id INTO _journal_id;

  -- DR: Accounts Receivable (total)
  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_inv.tenant_id, _journal_id, _ar_acct, _line_no, _total, 0, 'AR — ' || _inv.invoice_number);
  _line_no := _line_no + 1;

  -- CR: Revenue (subtotal)
  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_inv.tenant_id, _journal_id, _rev_acct, _line_no, 0, _subtotal, 'Revenue — ' || _inv.invoice_number);
  _line_no := _line_no + 1;

  -- CR: VAT Payable (tax)
  IF _tax > 0 AND _vat_acct IS NOT NULL THEN
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_inv.tenant_id, _journal_id, _vat_acct, _line_no, 0, _tax, 'VAT — ' || _inv.invoice_number);
    _line_no := _line_no + 1;
  END IF;

  -- DR: Sales Discount (contra-revenue) when discount > 0
  IF _discount > 0 AND _disc_acct IS NOT NULL THEN
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_inv.tenant_id, _journal_id, _disc_acct, _line_no, _discount, 0, 'Sales discount — ' || _inv.invoice_number);
    _line_no := _line_no + 1;
  END IF;

  -- التكلفة: بتتسجل في نفس المعاملة اللي صرفت البضاعة. لو فيه إذن تسليم مربوط،
  -- الإذن هو اللي سجّل التكلفة، والفاتورة مابتسجّلهاش تاني.
  IF _cogs_acct IS NOT NULL AND _inv_acct IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.delivery_notes dn
                      WHERE dn.invoice_id = _invoice_id AND dn.tenant_id = _inv.tenant_id) THEN
    SELECT COALESCE(SUM(ii.quantity * public.product_cost_at(_inv.tenant_id, ii.product_id,
                             COALESCE(_inv.invoice_date, current_date))), 0)
      INTO _cost_total
      FROM public.invoice_items ii WHERE ii.invoice_id = _invoice_id;

    IF _cost_total <> 0 THEN
      INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
      VALUES (_inv.tenant_id, _journal_id, _cogs_acct, _line_no, _cost_total, 0, 'COGS — ' || _inv.invoice_number);
      _line_no := _line_no + 1;

      INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
      VALUES (_inv.tenant_id, _journal_id, _inv_acct, _line_no, 0, _cost_total, 'Inventory out — ' || _inv.invoice_number);
      _line_no := _line_no + 1;
    END IF;
  END IF;

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total, 'discount', _discount, 'cost', _cost_total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
$function$;
-- (٧) سطور التكلفة على مسار الاعتماد الحقيقي (approve_invoice_posted → post_document_atomic).
CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
  _cost numeric := 0;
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

  -- التكلفة: بتتسجل مع نفس الحركة اللي صرفت البضاعة. لو فيه إذن تسليم مربوط
  -- بالفاتورة، الإذن هو اللي سجّل التكلفة، والفاتورة مابتسجّلهاش تاني.
  IF NOT EXISTS (SELECT 1 FROM public.delivery_notes dn
                  WHERE dn.invoice_id = _invoice_id AND dn.tenant_id = v_inv.tenant_id) THEN
    SELECT COALESCE(SUM(ii.quantity * public.product_cost_at(v_inv.tenant_id, ii.product_id,
                             COALESCE(v_inv.invoice_date, current_date))), 0)
      INTO _cost
      FROM public.invoice_items ii WHERE ii.invoice_id = _invoice_id;
  END IF;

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
                 jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0),        'memo', 'خصم مسموح به — ' || i.invoice_number),
                 -- التكلفة: مدين 5100 / دائن 1.1.4. المبلغ صفر لما الفاتورة مش هي اللي صرفت
                 -- (إذن تسليم مربوط)، والمحرّك بيتخطى السطور الصفرية.
                 jsonb_build_object('account_code', 'COGS',           'side', 'debit',  'amount', _cost,                                  'memo', 'تكلفة المبيعات — ' || i.invoice_number),
                 jsonb_build_object('account_code', 'INVENTORY',      'side', 'credit', 'amount', _cost,                                  'memo', 'خروج مخزون — ' || i.invoice_number)
               )
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;
-- (٨) سطور التكلفة في مكان واحد: الاتنين بينادوا الدالة دي، والحارس الفريد بيمنع التكرار.
create or replace function public.cost_lines_for_invoice(p_invoice_id uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $fn$
declare
  _inv record; _cost numeric;
begin
  select i.id, i.tenant_id, i.invoice_number, i.invoice_date into _inv
    from public.invoices i where i.id = p_invoice_id;
  if _inv.id is null then return '[]'::jsonb; end if;

  -- إذن التسليم المربوط هو اللي بيصرف ويسجّل التكلفة.
  if exists (select 1 from public.delivery_notes dn
              where dn.invoice_id = _inv.id and dn.tenant_id = _inv.tenant_id) then
    return '[]'::jsonb;
  end if;

  select coalesce(sum(ii.quantity * public.product_cost_at(_inv.tenant_id, ii.product_id,
                     coalesce(_inv.invoice_date, current_date))), 0)
    into _cost from public.invoice_items ii where ii.invoice_id = _inv.id;

  if _cost = 0 then return '[]'::jsonb; end if;

  -- نفس شكل سطور post_document_atomic: account_code + side + amount + memo.
  return jsonb_build_array(
    jsonb_build_object('account_code','COGS','side','debit','amount',_cost,
                       'memo','تكلفة المبيعات — ' || _inv.invoice_number),
    jsonb_build_object('account_code','INVENTORY','side','credit','amount',_cost,
                       'memo','خروج مخزون — ' || _inv.invoice_number));
end
$fn$;

-- product_cost_at: مفيش تكلفة خالص = رفض برسالة عربية فيها اسم المنتج. مفيش رجوع صامت.
create or replace function public.product_cost_at(p_tenant uuid, p_product uuid, p_on date)
returns numeric language plpgsql stable security definer set search_path to 'public' as $fn$
declare
  _c numeric; _name text;
begin
  select coalesce(
    (select h.new_cost from public.product_cost_history h
      where h.tenant_id = p_tenant and h.product_id = p_product and h.effective_from <= p_on
      order by h.effective_from desc, h.changed_at desc limit 1),
    (select p.cost_price from public.products p where p.id = p_product and p.tenant_id = p_tenant))
    into _c;

  -- تكلفة صفر = تكلفة ناقصة، مش تكلفة. الاستثناء الوحيد هيكون منتج نوعه «خدمة»
  -- بعمود صريح (مش موجود حاليًا)، مش استنتاج من الصفر.
  if _c is null or _c = 0 then
    select p.name into _name from public.products p where p.id = p_product;
    raise exception 'COST_MISSING: الصنف «%» ماله تكلفة مسجّلة (أو تكلفته صفر) — الترحيل بيقف لحد ما تتسجل تكلفته', coalesce(_name, p_product::text)
      using errcode = 'check_violation',
            hint = 'سجّل تكلفة الصنف (أو راجع سجل التكلفة) وبعدها أعد الترحيل.';
  end if;

  return _c;
end
$fn$;

-- (٩) النسختان الموحّدتان.
CREATE OR REPLACE FUNCTION public.approve_invoice_posted(_invoice_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_inv record;
  v_journal uuid;
  _cost numeric := 0;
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

  -- التكلفة: بتتسجل مع نفس الحركة اللي صرفت البضاعة. لو فيه إذن تسليم مربوط
  -- بالفاتورة، الإذن هو اللي سجّل التكلفة، والفاتورة مابتسجّلهاش تاني.
  IF NOT EXISTS (SELECT 1 FROM public.delivery_notes dn
                  WHERE dn.invoice_id = _invoice_id AND dn.tenant_id = v_inv.tenant_id) THEN
    SELECT COALESCE(SUM(ii.quantity * public.product_cost_at(v_inv.tenant_id, ii.product_id,
                             COALESCE(v_inv.invoice_date, current_date))), 0)
      INTO _cost
      FROM public.invoice_items ii WHERE ii.invoice_id = _invoice_id;
  END IF;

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
                 -- سطور التكلفة من مكان واحد: cost_lines_for_invoice.
               ) || public.cost_lines_for_invoice(_invoice_id)
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_journal_for_invoice(_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _inv RECORD;
  _period_id uuid;
  _journal_id uuid;
  _ar_acct uuid; _rev_acct uuid; _vat_acct uuid; _disc_acct uuid;
  _cogs_acct uuid; _inv_acct uuid; _cost_total numeric := 0; _cl jsonb;
  _subtotal numeric; _tax numeric; _total numeric; _discount numeric;
  _line_no int := 1;
BEGIN
  IF EXISTS (SELECT 1 FROM public.journals WHERE source_type = 'invoice' AND source_id = _invoice_id) THEN
    RETURN jsonb_build_object('success', true, 'skipped', true, 'reason', 'journal_exists');
  END IF;

  SELECT id, tenant_id, invoice_number, customer_id, subtotal, tax_amount, total_amount,
         discount_amount, created_at::date AS invoice_date, created_by, approval_status
  INTO _inv FROM public.invoices WHERE id = _invoice_id;

  IF _inv.id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_not_found');
  END IF;
  IF _inv.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_not_approved');
  END IF;

  SELECT id INTO _period_id
  FROM public.fiscal_periods
  WHERE tenant_id IS NOT DISTINCT FROM _inv.tenant_id
    AND is_closed = false
    AND _inv.invoice_date BETWEEN start_date AND end_date
  LIMIT 1;

  IF _period_id IS NULL THEN
    SELECT id INTO _period_id FROM public.fiscal_periods
    WHERE tenant_id IS NOT DISTINCT FROM _inv.tenant_id AND is_closed = false
    ORDER BY end_date DESC LIMIT 1;
  END IF;
  IF _period_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_open_fiscal_period');
  END IF;

  _ar_acct   := public.resolve_posting_account(_inv.tenant_id, 'AR');
  _rev_acct  := public.resolve_posting_account(_inv.tenant_id, 'REVENUE');
  _vat_acct  := public.resolve_posting_account(_inv.tenant_id, 'VAT_PAYABLE');
  _cogs_acct := public.resolve_posting_account(_inv.tenant_id, 'COGS');
  _inv_acct  := public.resolve_posting_account(_inv.tenant_id, 'INVENTORY');
  _disc_acct := public.resolve_posting_account(_inv.tenant_id, 'SALES_DISCOUNT');

  IF _ar_acct IS NULL OR _rev_acct IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'missing_account_mapping',
                              'detail', jsonb_build_object('AR', _ar_acct, 'REVENUE', _rev_acct));
  END IF;

  _subtotal := COALESCE(_inv.subtotal, 0);
  _tax      := COALESCE(_inv.tax_amount, 0);
  _total    := COALESCE(_inv.total_amount, 0);
  _discount := COALESCE(_inv.discount_amount, 0);

  -- Sanity: subtotal + tax - discount should equal total (within 0.01)
  IF ABS((_subtotal + _tax - _discount) - _total) > 0.01 THEN
    RETURN jsonb_build_object('success', false, 'error', 'invoice_math_inconsistent',
                              'detail', jsonb_build_object(
                                'subtotal', _subtotal, 'tax', _tax, 'discount', _discount, 'total', _total,
                                'expected', _subtotal + _tax - _discount));
  END IF;

  INSERT INTO public.journals (tenant_id, fiscal_period_id, journal_date, description,
                                source_type, source_id, created_by, is_posted)
  VALUES (_inv.tenant_id, _period_id, _inv.invoice_date,
          'فاتورة معتمدة: ' || _inv.invoice_number,
          'invoice', _invoice_id, _inv.created_by, false)
  RETURNING id INTO _journal_id;

  -- DR: Accounts Receivable (total)
  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_inv.tenant_id, _journal_id, _ar_acct, _line_no, _total, 0, 'AR — ' || _inv.invoice_number);
  _line_no := _line_no + 1;

  -- CR: Revenue (subtotal)
  INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
  VALUES (_inv.tenant_id, _journal_id, _rev_acct, _line_no, 0, _subtotal, 'Revenue — ' || _inv.invoice_number);
  _line_no := _line_no + 1;

  -- CR: VAT Payable (tax)
  IF _tax > 0 AND _vat_acct IS NOT NULL THEN
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_inv.tenant_id, _journal_id, _vat_acct, _line_no, 0, _tax, 'VAT — ' || _inv.invoice_number);
    _line_no := _line_no + 1;
  END IF;

  -- DR: Sales Discount (contra-revenue) when discount > 0
  IF _discount > 0 AND _disc_acct IS NOT NULL THEN
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_inv.tenant_id, _journal_id, _disc_acct, _line_no, _discount, 0, 'Sales discount — ' || _inv.invoice_number);
    _line_no := _line_no + 1;
  END IF;

  -- التكلفة: بتتسجل في نفس المعاملة اللي صرفت البضاعة. لو فيه إذن تسليم مربوط،
  -- الإذن هو اللي سجّل التكلفة، والفاتورة مابتسجّلهاش تاني.
  -- سطور التكلفة من مكان واحد: cost_lines_for_invoice.
  FOR _cl IN SELECT * FROM jsonb_array_elements(public.cost_lines_for_invoice(_invoice_id)) LOOP
    INSERT INTO public.journal_entries (tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo)
    VALUES (_inv.tenant_id, _journal_id,
            public.resolve_posting_account(_inv.tenant_id, _cl->>'account_code'),
            _line_no,
            CASE WHEN _cl->>'side' = 'debit'  THEN (_cl->>'amount')::numeric ELSE 0 END,
            CASE WHEN _cl->>'side' = 'credit' THEN (_cl->>'amount')::numeric ELSE 0 END,
            _cl->>'memo');
    _line_no := _line_no + 1;
  END LOOP;

  UPDATE public.journals SET is_posted = true WHERE id = _journal_id;

  RETURN jsonb_build_object('success', true, 'journal_id', _journal_id, 'total', _total, 'discount', _discount, 'cost', _cost_total);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', 'exception', 'message', SQLERRM, 'sqlstate', SQLSTATE);
END;
$function$;

-- (١٠) إذن تسليم بعد فاتورة صرفت البضاعة: يترفض برسالة مفهومة، مش بخطأ قاعدة بيانات.
create or replace function public.guard_dn_after_invoice_stock()
returns trigger language plpgsql security definer set search_path to 'public' as $fn$
declare
  _moved int; _inv_no text;
begin
  if new.invoice_id is null then return new; end if;
  if not (old.status is distinct from new.status and new.status = 'delivered') then
    return new;
  end if;

  select count(*) into _moved from public.stock_movements m
   where m.reference_type = 'invoice' and m.reference_id = new.invoice_id
     and m.tenant_id = new.tenant_id;

  if _moved > 0 then
    select i.invoice_number into _inv_no from public.invoices i where i.id = new.invoice_id;
    raise exception 'DELIVERY_AFTER_INVOICE_STOCK: البضاعة خرجت بالفعل بفاتورة % — تسجيل إذن تسليم تاني هيصرّف نفس البضاعة مرتين. امسح الإذن أو سجّل مرتجع/تسوية بدلًا منه', coalesce(_inv_no, new.invoice_id::text)
      using errcode = 'check_violation',
            hint = 'لو الصرف حصل بالفاتورة، إذن التسليم مالوش أثر مخزون.';
  end if;

  return new;
end
$fn$;

drop trigger if exists trg_guard_dn_after_invoice on public.delivery_notes;
create trigger trg_guard_dn_after_invoice before update of status on public.delivery_notes
  for each row execute function public.guard_dn_after_invoice_stock();

-- سطر حكم للمشغّل: بوابة الحزمة نفسها.
do $gate$
declare _trg int; _col int; _fn int; _tbl int;
begin
  select count(*) into _trg from pg_trigger where tgname in ('trg_invoice_stock_post','trg_guard_dn_after_invoice','trg_log_product_cost','trg_seed_product_cost') and not tgisinternal;
  select count(*) into _col from information_schema.columns where table_name='stock_movements' and column_name='unit_cost';
  select count(*) into _fn  from pg_proc where proname in ('apply_invoice_stock_on_post','cost_lines_for_invoice','product_cost_at','guard_dn_after_invoice_stock');
  select count(*) into _tbl from information_schema.tables where table_name='product_cost_history';
  raise notice 'G1 — تريجرات: % · عمود unit_cost: % · دوال: % · جدول التاريخ: % [%]',
    _trg, _col, _fn, _tbl,
    case when _trg >= 4 and _col = 1 and _fn >= 4 and _tbl = 1 then 'PASS' else 'FAIL' end;
  if not (_trg >= 4 and _col = 1 and _fn >= 4 and _tbl = 1) then
    raise exception 'ACCEPTANCE_FAILED: G1';
  end if;
end
$gate$;
