-- 20270102190000_credit_note_confirm_chain.sql
-- confirm_credit_note: مصالحة نص المنشورة + إكمال سلسلة الإشعار.
-- الأصل (مقيس): التريجر trg_nz_cn_inventory بيضرب AFTER UPDATE OF status، وconfirm_credit_note
-- بيعمل الـUPDATE قبل ما reverse_stock_for_credit_note تولّد الحركة — فالتريجر بيلاقي صفر حركات
-- وبيرجع null بصمت، والقيد مبيتعملش. الإصلاح: نداء صريح لـnz_post_credit_note_inventory بعد الحركة.
-- وتغييرين اتنين اتنقلوا من حزمة مهندس الاختبار بعد ما قفلنا التعارض:
--   • إشعار بلا بنود: خطوة المخزون تتخطى صريح (skipped / no_items) بدل ما تفشل بـno_warehouse_for_tenant.
--   • فشل المخزون أو القيد بيرجع success=false مع CONFIRM_FAILED، والمعاملة الفرعية بترجع لورا
--     فالإشعار بيفضل draft. (ملاحظة مقاسة: رفع الاستثناء بدل الـreturn هيمسح سطر log_posting_failure
--     مع تراجع المعاملة الخارجية — وده العيب اللي اتقاس النهاردة في log_posting_failure.)
-- النص الأساسي منسوخ من pg_get_functiondef على المنشورة كما هو، والتعديلات الثلاثة معلّمة فوق.

-- اعتماد إضافي: confirm_credit_note بتنادي nz_post_credit_note_inventory، واللي كان على المنشورة
-- وفي صفر ميجريشن على main. من غيرها الحزمة بتخلّي الوضع أسوأ من main (الدالة القديمة ناقصة،
-- والجديدة بتنادي على غايب). النص من pg_get_functiondef على المنشورة حرفيًا.

CREATE OR REPLACE FUNCTION public.nz_post_credit_note_inventory(_credit_note_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  cn record;
  v_value numeric;
  v_inv uuid; v_cogs uuid; v_period uuid; v_j uuid; v_date date;
  v_user uuid; v_tenant uuid;
begin
  select c.id, c.tenant_id, c.credit_note_number, c.created_at::date d into cn
  from credit_notes c where c.id = _credit_note_id;
  if cn.id is null then return null; end if;

  -- H02 batch 3: tenant isolation + section guard (applies only to user sessions;
  -- trigger/service contexts have no auth.uid() and keep working as before)
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  if v_user is not null then
    if v_tenant is null or cn.tenant_id is distinct from v_tenant then
      raise exception 'CROSS_TENANT_DENIED: credit note % not in caller tenant', _credit_note_id using errcode='42501';
    end if;
    if not coalesce(public.check_section_permission(v_user, 'credit_notes', 'edit'), false) then
      raise exception 'PERMISSION_DENIED: credit_notes.edit required' using errcode='42501';
    end if;
  end if;

  if exists (select 1 from journals where source_type = 'credit_note_inventory' and source_id = _credit_note_id and is_posted) then
    return null;
  end if;

  select coalesce(sum(s.quantity * coalesce((select cost_price from products p where p.id = s.product_id), 0)), 0)
    into v_value
  from stock_movements s
  where s.reference_type = 'credit_note' and s.reference_id = _credit_note_id;

  if coalesce(v_value, 0) = 0 then
    return null;          -- إشعار بلا حركة مخزون: لا قيد مخزون
  end if;

  v_inv  := public.resolve_posting_account(cn.tenant_id, 'INVENTORY');
  v_cogs := public.resolve_posting_account(cn.tenant_id, 'COGS');
  if v_inv is null or v_cogs is null then
    raise exception 'POSTING_KEY_MISSING tenant=% INVENTORY/COGS', cn.tenant_id;
  end if;

  select id into v_period from fiscal_periods
   where tenant_id = cn.tenant_id and cn.d between start_date and end_date and is_closed = false
   order by start_date desc limit 1;
  if v_period is null then
    select id into v_period from fiscal_periods
     where tenant_id = cn.tenant_id and is_closed = false order by end_date desc limit 1;
  end if;
  if v_period is null then
    raise exception 'NO_OPEN_PERIOD tenant=%', cn.tenant_id;
  end if;

  perform set_config('app.writer', 'credit_note:inventory', true);
  insert into journals(id, tenant_id, fiscal_period_id, journal_date, description, is_posted,
                       source_type, source_id)
  values (gen_random_uuid(), cn.tenant_id, v_period, cn.d,
          'مخزون إشعار دائن ' || cn.credit_note_number, false, 'credit_note_inventory', _credit_note_id)
  returning id into v_j;

  insert into journal_entries(journal_id, account_id, line_number, debit_amount, credit_amount, memo, tenant_id)
  values (v_j, v_inv, 1, round(v_value,2), null, 'إرجاع مخزون', cn.tenant_id),
         (v_j, v_cogs, 2, null, round(v_value,2), 'عكس تكلفة مبيعات', cn.tenant_id);

  update journals set is_posted = true, posted_at = now() where id = v_j;
  return v_j;
end $function$;

CREATE OR REPLACE FUNCTION public.confirm_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_items_total numeric;
  v_validation jsonb;
  v_journal_result jsonb;
  v_stock_result jsonb;
  v_remaining numeric;
  v_has_items boolean;
BEGIN
  PERFORM set_config('app.writer', 'confirm_credit_note', true);
  v_user := auth.uid();
  v_tenant := public.get_current_tenant();
  IF v_user IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;

  SELECT role::text INTO v_role FROM public.user_roles
  WHERE user_id = v_user AND (tenant_id = v_tenant OR tenant_id IS NULL)
  ORDER BY (tenant_id = v_tenant) DESC NULLS LAST LIMIT 1;

  IF v_role NOT IN ('admin', 'accountant') THEN
    RAISE EXCEPTION 'Insufficient privileges';
  END IF;

  SELECT * INTO v_cn FROM public.credit_notes
    WHERE id = p_credit_note_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Credit note not found'; END IF;
  IF v_cn.status = 'confirmed' THEN RAISE EXCEPTION 'Already confirmed'; END IF;
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Cannot confirm cancelled note'; END IF;

  v_validation := public.validate_credit_note_before_confirm(p_credit_note_id);
  IF NOT (v_validation->>'ok')::boolean THEN
    RAISE EXCEPTION 'Validation failed: %', v_validation->'errors';
  END IF;

  SELECT COALESCE(SUM(total_price), 0) INTO v_items_total
    FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id;

  v_has_items := EXISTS (SELECT 1 FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id);

  IF v_items_total > 0 AND ABS(v_items_total - COALESCE(v_cn.amount, 0)) > 0.01 THEN
    UPDATE public.credit_notes
       SET amount = ROUND(v_items_total::numeric, 2), updated_at = now()
     WHERE id = p_credit_note_id;
    v_cn.amount := ROUND(v_items_total::numeric, 2);
  END IF;

  SELECT COALESCE(total_amount, 0) - COALESCE(paid_amount, 0) INTO v_remaining
    FROM public.invoices
   WHERE id = v_cn.invoice_id AND tenant_id = v_tenant;
  IF FOUND AND v_cn.amount > v_remaining THEN
    RAISE EXCEPTION 'CREDIT_NOTE_EXCEEDS_REMAINING' USING ERRCODE = 'P0001',
      HINT = format('مبلغ الإشعار الدائن %s أكبر من المتبقي على الفاتورة %s.',
                    ROUND(v_cn.amount::numeric, 2), ROUND(v_remaining::numeric, 2));
  END IF;

  -- تغيير الحزمة (أ): الحالة والمخزون والقيد معاملة فرعية واحدة.
  BEGIN
    UPDATE public.credit_notes SET status = 'confirmed', updated_at = now()
     WHERE id = p_credit_note_id;

    IF v_has_items THEN
      v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
      IF NOT COALESCE((v_stock_result->>'success')::boolean, false) THEN
        RAISE EXCEPTION 'STOCK_REVERSAL_FAILED: %', v_stock_result::text USING ERRCODE = 'P0001';
      END IF;

      -- قيد المخزون بعد ما الحركة اتولدت: التريجر على status بيضرب قبلها فبيلاقي صفر حركات.
      PERFORM public.nz_post_credit_note_inventory(p_credit_note_id);
    ELSE
      -- إشعار بلا بنود: تسوية مالية بحتة، مالهاش خطوة مخزون ومحتاجة مخزن.
      v_stock_result := jsonb_build_object('success', true, 'skipped', true, 'reason', 'no_items');
    END IF;

    v_journal_result := public.create_journal_for_credit_note(p_credit_note_id);
    IF NOT COALESCE((v_journal_result->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'JOURNAL_FAILED: %', v_journal_result::text USING ERRCODE = 'P0001';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- سطر الفشل بره المعاملة الفرعية (اللي اترجعت)، وبلا EXCEPTION حوالين الكتابة نفسها
    PERFORM public.log_posting_failure(v_tenant, 'credit_note', p_credit_note_id, 'confirm_credit_note', SQLERRM);
    RETURN jsonb_build_object('success', false, 'error', 'CONFIRM_FAILED',
      'message', SQLERRM, 'sqlstate', SQLSTATE,
      'stock', v_stock_result, 'journal', v_journal_result);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'amount', v_cn.amount,
    'validation', v_validation,
    'stock', v_stock_result,
    'journal', v_journal_result
  );
END;
$function$

;

-- الصلاحيات: nz_post_credit_note_inventory كانت هتتولد على أي بناء جديد بـEXECUTE لـPUBLIC
-- (افتراضي Postgres)، وحارسها بيتخطى فحص الشركة والصلاحية لما auth.uid() تكون NULL — يعني
-- anon يكتب قيد مخزون لأي إشعار بأي معرّف. المنشورة عندها {postgres, service_role} بس،
-- وده اللي بيتثبّت هنا صريح بدل الاعتماد على حالة قاعدة موجودة.
revoke all on function public.nz_post_credit_note_inventory(uuid) from public, anon, authenticated;
grant execute on function public.nz_post_credit_note_inventory(uuid) to service_role;
