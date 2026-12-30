-- 20261229151000_nz_functions_from_live.sql
-- ============================================================================
-- سبب الملف: ١٥ دالة باسم nz_* موجودة على المنشورة ومش موجودة في أي ميجريشن
-- (مقاس 2026-12-29 على pg_proc: المنشورة ٢٢ دالة nz_* · الريبو ٤ · الفرق ١٨،
-- منهم ٣ بأسماء موجودة بالفعل ⇒ ١٥ ناقصة فعلًا).
--
-- كل جسم مسحوب من `pg_get_functiondef` على المنشورة، والأجسام متطابقة بالبايت
-- (md5(prosrc) في الجدول تحت، والفحص في آخر الملف بيرفض لو واحد اختلف).
--
-- ⚠️ الدوال دي أجسام فقط. التريجرات اللي بتنادي بعضها (nz_cn_inventory_trigger ·
-- nz_collect_cash_invoice_on_approval · nz_dpl_guard_row · nz_dpl_no_truncate ·
-- nz_payment_requires_approved_invoice) لسه محتاجة `create trigger` من كتالوج
-- المنشورة — بند مستقل في جرد الانحراف.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================


-- nz_actor_kind  ·  170 حرف
create or replace function public.nz_actor_kind()
returns text
language sql
stable
as $function$
  SELECT CASE
    WHEN auth.uid() IS NOT NULL THEN 'session'
    WHEN current_user IN ('service_role','postgres','supabase_admin') THEN 'service'
    ELSE 'none'
  END;
$function$;

revoke execute on function public.nz_actor_kind() from public, anon;
grant execute on function public.nz_actor_kind() to authenticated;

grant execute on function public.nz_actor_kind() to service_role;


-- nz_assert_invoice_totals  ·  1334 حرف
create or replace function public.nz_assert_invoice_totals(p_invoice_id uuid)
returns void
language plpgsql
security definer
stable
set search_path to 'public'
as $function$
declare i record; _lines numeric; _expected numeric; _ver text;
begin
  select policy_version into _ver from public.posting_policy_activation
   where policy_key = 'invoice_totals' order by activated_at desc limit 1;
  if _ver is null then
    raise exception 'INVOICE_TOTALS_POLICY_NOT_ACTIVE: no activated policy for invoice totals' using errcode='P0001';
  end if;
  select * into i from public.invoices where id = p_invoice_id;
  if not found then raise exception 'INVOICE_NOT_FOUND: %', p_invoice_id using errcode='P0001'; end if;
  select coalesce(sum(round(total_price,2)),0) into _lines from public.invoice_items where invoice_id = p_invoice_id;
  if coalesce(i.subtotal,0) <> _lines then
    raise exception 'INVOICE_TOTALS_MISMATCH: subtotal % <> sum(lines) % [policy %; ROUND_HALF_UP per line then sum; allowed differences need a declared rule: tax basis / FX / discount allocation]',
      i.subtotal, _lines, _ver using errcode='P0001';
  end if;
  _expected := coalesce(i.subtotal,0) - coalesce(i.discount_amount,0) + coalesce(i.tax_amount,0);
  if coalesce(i.total_amount,0) <> _expected then
    raise exception 'INVOICE_TOTALS_MISMATCH: total % <> subtotal-discount+tax % [policy %; payment rounding never propagates to the invoice total]',
      i.total_amount, _expected, _ver using errcode='P0001';
  end if;
end $function$;

revoke execute on function public.nz_assert_invoice_totals(p_invoice_id uuid) from public, anon;
grant execute on function public.nz_assert_invoice_totals(p_invoice_id uuid) to authenticated;

grant execute on function public.nz_assert_invoice_totals(p_invoice_id uuid) to service_role;


-- nz_cn_inventory_trigger  ·  179 حرف
create or replace function public.nz_cn_inventory_trigger()
returns trigger
language plpgsql
security definer
volatile
set search_path to 'public'
as $function$
begin
  if NEW.status = 'confirmed' and coalesce(OLD.status, '') is distinct from 'confirmed' then
    perform nz_post_credit_note_inventory(NEW.id);
  end if;
  return NEW;
end $function$;

revoke execute on function public.nz_cn_inventory_trigger() from public, anon, authenticated;

grant execute on function public.nz_cn_inventory_trigger() to service_role;


-- nz_collect_cash_invoice_on_approval  ·  1519 حرف
create or replace function public.nz_collect_cash_invoice_on_approval()
returns trigger
language plpgsql
security definer
volatile
set search_path to 'public'
as $function$
declare
  v_register uuid;
  v_count int;
  v_amount numeric(15,2);
begin
  if not (public.is_approved_invoice(NEW.status, NEW.approval_status)
          and not public.is_approved_invoice(OLD.status, OLD.approval_status)) then
    return NEW;
  end if;

  if coalesce(NEW.payment_method::text, '') <> 'cash' then
    return NEW;
  end if;

  -- عمود status على payments بيتضاف في حزمة الإصلاح، مش في المخطط الأساسي:
  -- الشرط هنا وجود أي دفعة على الفاتورة، مش حالتها.
  if exists (select 1 from public.payments p where p.invoice_id = NEW.id) then
    return NEW;
  end if;

  v_amount := round(coalesce(NEW.total_amount,0) - coalesce(NEW.paid_amount,0), 2);
  if v_amount <= 0 then
    return NEW;
  end if;

  -- الفاتورة مالهاش عمود خزنة، فالخزنة بتتحدد بقاعدة واحدة: خزنة نشطة واحدة.
  -- لو فيه أكتر من واحدة، التحصيل ميتخمّنش: الفاتورة تتاعتمد وتفضل مستحقة،
  -- والتحصيل يتم من شاشة الدفعات بعد اختيار الصندوق.
  select count(*) into v_count from public.cash_registers r
   where r.tenant_id = NEW.tenant_id and r.is_active;
  if v_count = 1 then
    select id into v_register from public.cash_registers r
     where r.tenant_id = NEW.tenant_id and r.is_active limit 1;
  else
    raise warning 'CASH_COLLECTION_DEFERRED: % خزنة نشطة — الفاتورة % اتاعتمدت وبلا تحصيل تلقائي', v_count, NEW.invoice_number;
    return NEW;
  end if;

  perform public._payment_row_and_journal(
    NEW.tenant_id, NEW.id, v_amount, 'cash', current_date, NULL,
    'دفعة تلقائية — فاتورة نقدية', v_register
  );

  return NEW;
end $function$;

revoke execute on function public.nz_collect_cash_invoice_on_approval() from public, anon, authenticated;

grant execute on function public.nz_collect_cash_invoice_on_approval() to service_role;


-- nz_cost_blocked_documents  ·  301 حرف
create or replace function public.nz_cost_blocked_documents()
returns TABLE(tenant_id uuid, document_type text, document_id uuid, blocked_at timestamp with time zone, reason text)
language sql
security definer
stable
set search_path to 'public'
as $function$
  SELECT l.tenant_id, l.document_type, l.document_id, l.created_at, l.reason
    FROM public.document_posting_log l
   WHERE l.status = 'failed'
     AND l.reason LIKE 'COST_BASIS_UNCONFIRMED%'
     AND (auth.uid() IS NULL OR l.tenant_id = public.get_current_tenant())
   ORDER BY l.created_at DESC;
$function$;

revoke execute on function public.nz_cost_blocked_documents() from public, anon;
grant execute on function public.nz_cost_blocked_documents() to authenticated;

grant execute on function public.nz_cost_blocked_documents() to service_role;


-- nz_document_posting_state  ·  781 حرف
create or replace function public.nz_document_posting_state(p_doc_type text, p_doc_id uuid)
returns text
language plpgsql
security definer
stable
set search_path to 'public'
as $function$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.journals j
     WHERE j.source_type = p_doc_type AND j.source_id = p_doc_id AND COALESCE(j.is_posted,false)
       AND (SELECT count(*) FROM public.journal_entries e WHERE e.journal_id = j.id) >= 2
       AND (SELECT COALESCE(SUM(e.debit_amount),0) FROM public.journal_entries e WHERE e.journal_id = j.id) > 0
  ) THEN
    RETURN 'posted';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.document_posting_log l
     WHERE l.document_type = p_doc_type AND l.document_id = p_doc_id AND l.status = 'failed'
  ) THEN
    RETURN 'posting_failed';
  END IF;

  IF EXISTS (SELECT 1 FROM public.journals j WHERE j.source_type = p_doc_type AND j.source_id = p_doc_id) THEN
    RETURN 'posting_unknown';
  END IF;

  RETURN 'saved_only';
END;
$function$;

revoke execute on function public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) from public, anon, authenticated;

grant execute on function public.nz_document_posting_state(p_doc_type text, p_doc_id uuid) to service_role;


-- nz_dpl_guard_row  ·  223 حرف
create or replace function public.nz_dpl_guard_row()
returns trigger
language plpgsql
volatile
set search_path to 'public'
as $function$
begin
  if current_user in ('postgres', 'service_role') then
    return coalesce(new, old);
  end if;
  raise exception 'POSTING_LOG_ROW_WRITE_FORBIDDEN' using errcode = '42501',
    hint = 'سجل الترحيل للقراءة فقط.';
end
$function$;

revoke execute on function public.nz_dpl_guard_row() from public, anon, authenticated;

grant execute on function public.nz_dpl_guard_row() to service_role;


-- nz_dpl_no_truncate  ·  206 حرف
create or replace function public.nz_dpl_no_truncate()
returns trigger
language plpgsql
volatile
set search_path to 'public'
as $function$
begin
  if current_user in ('postgres', 'service_role') then
    return null;
  end if;
  raise exception 'TRUNCATE_FORBIDDEN' using errcode = '42501',
    hint = 'المسح الكامل ممنوع على هذا الجدول.';
end
$function$;

revoke execute on function public.nz_dpl_no_truncate() from public, anon, authenticated;

grant execute on function public.nz_dpl_no_truncate() to service_role;


-- nz_log_posting_failure  ·  3203 حرف
create or replace function public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone)
returns uuid
language plpgsql
security definer
volatile
set search_path to 'public'
as $function$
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

revoke execute on function public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) from public, anon, authenticated;

grant execute on function public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text, p_sqlstate text, p_tenant_id uuid, p_deadline timestamp with time zone) to service_role;


-- nz_payment_requires_approved_invoice  ·  642 حرف
create or replace function public.nz_payment_requires_approved_invoice()
returns trigger
language plpgsql
security definer
volatile
set search_path to 'public'
as $function$
declare
  v_status public.document_status;
  v_approval text;
begin
  select i.status, i.approval_status into v_status, v_approval
  from public.invoices i where i.id = NEW.invoice_id;

  if v_status is null then
    raise exception 'INVOICE_NOT_FOUND: الدفعة على فاتورة مش موجودة' using errcode = 'check_violation';
  end if;

  if not public.is_approved_invoice(v_status, v_approval) then
    raise exception 'INVOICE_NOT_APPROVED: مفيش تحصيل على فاتورة غير معتمدة (الحالة % / %) — اعتمدها الأول',
      coalesce(v_status::text,'<NULL>'), coalesce(v_approval,'<NULL>')
      using errcode = 'check_violation';
  end if;

  return NEW;
end $function$;

revoke execute on function public.nz_payment_requires_approved_invoice() from public, anon, authenticated;

grant execute on function public.nz_payment_requires_approved_invoice() to service_role;


-- nz_post_credit_note_inventory  ·  2991 حرف
create or replace function public.nz_post_credit_note_inventory(_credit_note_id uuid)
returns uuid
language plpgsql
security definer
volatile
set search_path to 'public'
as $function$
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

revoke execute on function public.nz_post_credit_note_inventory(_credit_note_id uuid) from public, anon, authenticated;

grant execute on function public.nz_post_credit_note_inventory(_credit_note_id uuid) to service_role;


-- nz_posting_account_snapshot  ·  323 حرف
create or replace function public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text)
returns jsonb
language sql
security definer
stable
set search_path to 'public'
as $function$
  select jsonb_build_object(
    'account_id', m.account_id,
    'map_row_id', m.id,
    'map_version', m.updated_at,
    'source', 'posting_account_map',
    'posting_key', m.posting_key,
    'tenant_id', m.tenant_id)
  from public.posting_account_map m
  where m.tenant_id = _tenant_id and m.posting_key = _posting_key;
$function$;

revoke execute on function public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) from public, anon;
grant execute on function public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) to authenticated;

grant execute on function public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text) to service_role;


-- nz_posting_state  ·  676 حرف
create or replace function public.nz_posting_state(p_journal_id uuid)
returns text
language plpgsql
security definer
stable
set search_path to 'public'
as $function$
DECLARE
  _j record;
  _n int;
  _sum numeric;
BEGIN
  SELECT * INTO _j FROM public.journals WHERE id = p_journal_id;
  IF NOT FOUND THEN RETURN 'not_found'; END IF;

  SELECT count(*), COALESCE(SUM(debit_amount),0) + COALESCE(SUM(credit_amount),0)
    INTO _n, _sum
    FROM public.journal_entries WHERE journal_id = p_journal_id;

  IF COALESCE(_j.is_posted,false) AND _n >= 2 AND _sum > 0 THEN RETURN 'posted'; END IF;
  IF COALESCE(_j.is_posted,false) THEN RETURN 'posted_without_effect'; END IF;
  IF EXISTS (SELECT 1 FROM public.document_posting_log WHERE journal_id = p_journal_id AND status = 'failed') THEN
    RETURN 'failed';
  END IF;
  RETURN 'not_posted';
END;
$function$;

revoke execute on function public.nz_posting_state(p_journal_id uuid) from public, anon, authenticated;

grant execute on function public.nz_posting_state(p_journal_id uuid) to service_role;


-- nz_recompute_journal_totals  ·  1588 حرف
create or replace function public.nz_recompute_journal_totals(p_journal_id uuid)
returns jsonb
language plpgsql
security definer
volatile
set search_path to 'public'
as $function$
DECLARE
  _j record;
  _d numeric;
  _c numeric;
  _before text;
BEGIN
  PERFORM set_config('app.writer', 'nz_recompute_journal_totals', true);

  SELECT * INTO _j FROM public.journals WHERE id = p_journal_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;

  IF auth.uid() IS NOT NULL AND _j.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: journal % مش تابع لشركة المنادي', p_journal_id USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(SUM(debit_amount),0), COALESCE(SUM(credit_amount),0)
    INTO _d, _c FROM public.journal_entries WHERE journal_id = p_journal_id;

  IF _d <> _c THEN
    RETURN jsonb_build_object('success', false, 'error', 'UNBALANCED',
      'debit', _d, 'credit', _c,
      'hint', 'قيد غير متوازن — التصحيح مش هيموّه الفرق.');
  END IF;

  _before := COALESCE(_j.total_debit,0)::text || '/' || COALESCE(_j.total_credit,0)::text;

  UPDATE public.journals SET total_debit = _d, total_credit = _c WHERE id = p_journal_id;

  INSERT INTO public.document_posting_log
    (tenant_id, document_type, document_id, journal_id, status, reason, total_amount, created_by)
  VALUES (_j.tenant_id, COALESCE(_j.source_type,'journal'), COALESCE(_j.source_id, p_journal_id),
          p_journal_id, 'corrected',
          'totals_recomputed: ' || _before || ' -> ' || _d::text || '/' || _c::text,
          _d, auth.uid());

  RETURN jsonb_build_object('success', true, 'journal_id', p_journal_id,
    'before', _before, 'after', _d::text || '/' || _c::text);
END;
$function$;

revoke execute on function public.nz_recompute_journal_totals(p_journal_id uuid) from public, anon, authenticated;

grant execute on function public.nz_recompute_journal_totals(p_journal_id uuid) to service_role;


-- nz_require_operation  ·  320 حرف
create or replace function public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid)
returns text
language plpgsql
security definer
stable
set search_path to 'public'
as $function$
DECLARE
  _kind text := public.nz_actor_kind();
BEGIN
  IF _kind = 'service' THEN
    RETURN 'service_undelegated';
  END IF;
  IF _kind <> 'session' OR _user_id IS NULL THEN
    RETURN 'no_identity';
  END IF;
  IF public.check_permission_item(_item_key) THEN
    RETURN 'ok';
  END IF;
  RETURN 'no_permission';
END;
$function$;

revoke execute on function public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) from public, anon;
grant execute on function public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) to authenticated;

grant execute on function public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid) to service_role;


-- الفحص: كل دالة موجودة وبصمة جسمها مطابقة للمنشورة.
do $probe$
declare
  _expect jsonb := '{"nz_actor_kind": "addf31fa02762341924b6b218b1e6ac8", "nz_assert_invoice_totals": "b780006dcdeb5600dc2dfb530695f085", "nz_cn_inventory_trigger": "8f8943df000af828b930d719054d1227", "nz_collect_cash_invoice_on_approval": "c367c2869621d9a8fc87e47fdb07ae24", "nz_cost_blocked_documents": "9c5c7fe057485bb6f1a913a4de3481f8", "nz_document_posting_state": "af9d3c4539b286e7c68be98d3b52d7d4", "nz_dpl_guard_row": "0975ba33a4ceabffc7fa41cbe3a4e7df", "nz_dpl_no_truncate": "ebaa47eba743384e3f5b6e8ca6340d9d", "nz_log_posting_failure": "82be87c521cd9b78dc2487eb74a11377", "nz_payment_requires_approved_invoice": "5d7876cc95a903e1f036ae751d4d9823", "nz_post_credit_note_inventory": "d3f0387a587bb57c438a6a28fe44797e", "nz_posting_account_snapshot": "24779174d4487871346948306005558d", "nz_posting_state": "130f3ffbf9bd36af9b564ba0694044d9", "nz_recompute_journal_totals": "9402b50ad6901ba7d0992d88cdb43a5c", "nz_require_operation": "fd1b2d40fb8c061c319aefd21bf2e2d1"}'::jsonb;
  _k text; _v text; _got text;
begin
  for _k, _v in select * from jsonb_each_text(_expect) loop
    select md5(p.prosrc) into _got
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = _k
     limit 1;
    if _got is null then
      raise exception 'NZ_FN_PROBE: % مش موجودة', _k;
    end if;
    if _got <> _v then
      raise exception 'NZ_FN_PROBE: % بصمتها % والمتوقع %', _k, _got, _v;
    end if;
  end loop;
  raise notice 'nz_*: ١٥ دالة موجودة وبصماتها مطابقة للمنشورة';
end $probe$;
