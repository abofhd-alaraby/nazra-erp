-- 20261209130000_repo_sync_02_functions_missing_13.sql · sha256(lines 2..N) = 1e27654a337810b76e4390213ae0d7d996205698f7caee2c37c8c4c47d3b1e3c
-- Repo/DB sync, part 1 of 5: the thirteen functions that exist on the published database and
-- have no definition anywhere in supabase/migrations.
--
-- Source of truth: pg_get_functiondef() read from the published database on 2026-12-09, copied
-- verbatim. Nothing here is rewritten, reformatted or renamed; the only addition is the
-- terminating semicolon, which pg_get_functiondef does not emit. After the build every body is
-- checked by comparing md5(prosrc) and length(prosrc) with the published side:
--
--   is_approved_invoice(document_status,text)        99  38d05f5de4a022a662fa13f3df9c34e2
--   invoice_posting_state(uuid)                    1827  de7772ac736d09fae8575492406b8388
--   approve_invoice_posted(uuid)                   4300  23a95ac04a724d0267e567b4c756b1c4
--   get_customer_balance_at(uuid,timestamptz)      1159  ad7ff2f98e210db73c078ce6ff494472
--   sync_invoice_status()                           836  6cb3e8de604c74b948e39810ece73874
--   guard_invoice_self_approval()                  1932  7364e88f1c2f1d99ed834b239cf7fe9f
--   require_invoice_journal()                       647  dcaef1e52fc2ad8e0864f9232b6029e9
--   reset_approval_on_invoice_edit()                983  11278b2b77ca045265eb7dc4e2e110f8
--   reset_approval_on_invoice_item_change()         674  4fc5aab8ca7fe940801ee0e83a67fddb
--   guard_user_roles_custom_role()                  624  8dbeb1bec2b4102ab9fcdeb57a1756df
--   touch_user_limit_overrides()                     52  2087ee763cae5a840d5f9851ac4e1eb8
--   get_user_limits(uuid)                          2023  a3dfa6b281f64aa7504ce840c02a0395
--   save_user_limits(uuid,jsonb)                   4380  f071fef5f0ad989916210009e03ee22b
--
-- Order is dependency-first, not alphabetical: 1 is a pure function of its arguments; 2 reads the
-- journal tables; 3 calls 1 and 2; 5..9 are the invoice approval triggers; 13 calls 12.
--
-- Prerequisite, deliberately not in this file: get_user_limits, save_user_limits and
-- touch_user_limit_overrides read public.user_limit_overrides, one of the two tables the
-- repository is missing. plpgsql bodies are not validated at creation, so the three are created
-- and verified here and start working once the table migration lands. No table is created,
-- altered or dropped in this file.
--
-- No DROP. No GRANT or REVOKE: privileges are a separate pass and are not touched here.

BEGIN;

-- 01  is_approved_invoice(document_status,text)
CREATE OR REPLACE FUNCTION public.is_approved_invoice(_status document_status, _approval text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select coalesce(_approval, '') = 'approved' and _status <> 'cancelled'::public.document_status;
$function$;

-- 02  invoice_posting_state(uuid)
CREATE OR REPLACE FUNCTION public.invoice_posting_state(_invoice_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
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

-- 03  approve_invoice_posted(uuid)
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

  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status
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

  v_journal := public.post_document_atomic(
    'invoice.approved',
    'invoice',
    _invoice_id,
    jsonb_build_object(
      'tenant_id', v_inv.tenant_id,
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
          FROM public.invoices i WHERE i.id = _invoice_id
      )
    )
  );

  RETURN v_journal;
END;
$function$;

-- 04  get_customer_balance_at(uuid,timestamptz)
CREATE OR REPLACE FUNCTION public.get_customer_balance_at(_customer_id uuid, _at timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v numeric;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.customers c
                  WHERE c.id = _customer_id AND c.tenant_id = public.get_current_tenant()) THEN
    RAISE EXCEPTION 'NOT_FOUND';
  END IF;

  SELECT c.opening_balance
    + COALESCE((SELECT SUM(i.total_amount) FROM public.invoices i
                 WHERE i.customer_id = c.id
                   AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)
                   AND i.created_at <= _at), 0)
    - COALESCE((SELECT SUM(p.amount) FROM public.payments p
                  JOIN public.invoices i ON i.id = p.invoice_id
                 WHERE p.customer_id = c.id
                   AND i.status <> 'cancelled'
                   AND public.is_approved_invoice(i.status, i.approval_status)
                   AND p.payment_date::timestamptz <= _at), 0)
    - COALESCE((SELECT SUM(n.amount) FROM public.credit_notes n
                 WHERE n.customer_id = c.id AND n.status = 'confirmed'
                   AND n.created_at <= _at), 0)
  INTO v
  FROM public.customers c WHERE c.id = _customer_id;

  RETURN COALESCE(v, 0);
END $function$;

-- 05  sync_invoice_status()
CREATE OR REPLACE FUNCTION public.sync_invoice_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if tg_op = 'INSERT' then
    if new.approval_status = 'approved'
       and coalesce(new.status, 'pending'::public.document_status)
           not in ('cancelled'::public.document_status, 'completed'::public.document_status) then
      new.status := 'approved'::public.document_status;
    end if;
    return new;
  end if;

  if new.approval_status is not distinct from old.approval_status then
    return new;
  end if;
  -- never overwrite a document that is already closed
  if new.status in ('cancelled'::public.document_status, 'completed'::public.document_status) then
    return new;
  end if;
  if new.approval_status = 'approved' then
    new.status := 'approved'::public.document_status;
  elsif old.approval_status = 'approved' then
    new.status := 'pending'::public.document_status;
  end if;
  return new;
end;
$function$;

-- 06  guard_invoice_self_approval()
CREATE OR REPLACE FUNCTION public.guard_invoice_self_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_status_changed boolean;
  v_meta_changed boolean;
BEGIN
  IF TG_OP <> 'UPDATE' THEN
    RETURN NEW;
  END IF;

  v_status_changed := NEW.approval_status IS DISTINCT FROM OLD.approval_status;
  v_meta_changed := (NEW.approved_by IS DISTINCT FROM OLD.approved_by)
                 OR (NEW.approved_at IS DISTINCT FROM OLD.approved_at)
                 OR (NEW.approval_source IS DISTINCT FROM OLD.approval_source);

  IF NOT v_status_changed AND v_meta_changed THEN
    RAISE EXCEPTION 'APPROVAL_META_LOCKED: لا يمكن تغيير بيانات الاعتماد بدون تغيير حالة الاعتماد'
      USING ERRCODE = '42501';
  END IF;

  IF NOT v_status_changed THEN
    RETURN NEW;
  END IF;

  IF NEW.approval_status = 'approved' THEN
    IF auth.uid() IS NULL THEN
      NEW.approved_at := COALESCE(NEW.approved_at, now());
      NEW.approval_source := COALESCE(NEW.approval_source, 'manual');
      RETURN NEW;
    END IF;

    NEW.approved_by := auth.uid();
    NEW.approved_at := COALESCE(NEW.approved_at, now());
    NEW.approval_source := 'manual';

    -- اعتماد ذاتي مسموح، لكن لازم يتسجل: مين، إمتى، أنهي فاتورة
    IF NEW.created_by IS NOT NULL AND NEW.created_by = auth.uid() THEN
      INSERT INTO public.activity_logs (user_id, action, entity_type, entity_id, entity_name, old_values, new_values, tenant_id)
      VALUES (
        auth.uid(), 'self_approval', 'invoices', NEW.id, NEW.invoice_number,
        jsonb_build_object('approval_status', OLD.approval_status),
        jsonb_build_object('self_approval', true, 'approval_status', 'approved',
                           'invoice_number', NEW.invoice_number, 'total_amount', NEW.total_amount,
                           'approved_by', auth.uid(), 'approved_at', NEW.approved_at),
        NEW.tenant_id
      );
    END IF;
    RETURN NEW;
  END IF;

  IF OLD.approval_status = 'approved' THEN
    NEW.approved_by := NULL;
    NEW.approved_at := NULL;
  END IF;
  RETURN NEW;
END;
$function$;

-- 07  require_invoice_journal()
CREATE OR REPLACE FUNCTION public.require_invoice_journal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_old_status text;
BEGIN
  IF NEW.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN NULL;
  END IF;
  IF NEW.status = 'cancelled' THEN
    RETURN NULL;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    v_old_status := OLD.approval_status;
    IF v_old_status IS NOT DISTINCT FROM 'approved' THEN
      RETURN NULL;
    END IF;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.journals j
     WHERE j.source_type = 'invoice' AND j.source_id = NEW.id
  ) THEN
    RAISE EXCEPTION 'APPROVED_WITHOUT_JOURNAL: الفاتورة % معتمدة بدون قيد محاسبي', NEW.invoice_number
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NULL;
END;
$function$;

-- 08  reset_approval_on_invoice_edit()
CREATE OR REPLACE FUNCTION public.reset_approval_on_invoice_edit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF OLD.approval_status IS DISTINCT FROM 'approved' THEN
    RETURN NEW;
  END IF;
  IF OLD.status IN ('cancelled','completed') OR NEW.status IN ('cancelled','completed') THEN
    RETURN NEW;
  END IF;
  IF private.has_posted_journal('invoice', OLD.id) THEN
    RETURN NEW;
  END IF;
  IF NEW.approval_status IS DISTINCT FROM OLD.approval_status THEN
    RETURN NEW;
  END IF;
  IF NEW.subtotal        IS NOT DISTINCT FROM OLD.subtotal
     AND NEW.total_amount    IS NOT DISTINCT FROM OLD.total_amount
     AND NEW.tax_amount      IS NOT DISTINCT FROM OLD.tax_amount
     AND NEW.discount_amount IS NOT DISTINCT FROM OLD.discount_amount
     AND NEW.customer_id     IS NOT DISTINCT FROM OLD.customer_id
     AND NEW.due_date        IS NOT DISTINCT FROM OLD.due_date
     AND NEW.invoice_number  IS NOT DISTINCT FROM OLD.invoice_number THEN
    RETURN NEW;
  END IF;
  NEW.approval_status := 'pending';
  NEW.approved_at := NULL;
  NEW.approved_by := NULL;
  RETURN NEW;
END $function$;

-- 09  reset_approval_on_invoice_item_change()
CREATE OR REPLACE FUNCTION public.reset_approval_on_invoice_item_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  _pid      uuid := COALESCE(NEW.invoice_id, OLD.invoice_id);
  _status   public.document_status;
  _approval text;
BEGIN
  SELECT i.status, i.approval_status INTO _status, _approval
    FROM public.invoices i WHERE i.id = _pid;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;
  IF _approval IS DISTINCT FROM 'approved' THEN
    RETURN NULL;
  END IF;
  IF _status IN ('cancelled','completed') THEN
    RETURN NULL;
  END IF;
  IF private.has_posted_journal('invoice', _pid) THEN
    RETURN NULL;
  END IF;
  UPDATE public.invoices
     SET approval_status = 'pending',
         approved_at = NULL,
         approved_by = NULL
   WHERE id = _pid;
  RETURN NULL;
END $function$;

-- 10  guard_user_roles_custom_role()
CREATE OR REPLACE FUNCTION public.guard_user_roles_custom_role()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_base public.app_role;
begin
  if new.custom_role_id is null then
    if new.role = 'admin'::public.app_role then
      return new;   -- tenant owner / admin without a custom role, as handle_new_user creates them
    end if;
    raise exception 'CUSTOM_ROLE_REQUIRED' using errcode = '23514';
  end if;

  select base_role into v_base from public.custom_roles where id = new.custom_role_id;
  if v_base is not null and v_base <> new.role then
    raise exception 'CUSTOM_ROLE_BASE_ROLE_MISMATCH (custom role base_role=%, row role=%)',
      v_base, new.role using errcode = '23514';
  end if;
  return new;
end;
$function$;

-- 11  touch_user_limit_overrides()
CREATE OR REPLACE FUNCTION public.touch_user_limit_overrides()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  new.updated_at := now();
  return new;
end $function$;

-- 12  get_user_limits(uuid)
CREATE OR REPLACE FUNCTION public.get_user_limits(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_role_id uuid;
  v_role_inv numeric;
  v_role_cred numeric;
  v_role_disc numeric;
  v_o_inv numeric;
  v_o_cred numeric;
  v_o_disc numeric;
  v_has boolean := false;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  if v_actor is not null and _user_id is distinct from v_actor
     and not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  order by created_at desc limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and (v_tenant is null or tenant_id = v_tenant)
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage
    into v_o_inv, v_o_cred, v_o_disc
  from public.user_limit_overrides
  where user_id = _user_id and (v_tenant is null or tenant_id = v_tenant)
  limit 1;
  v_has := found;

  v_eff_inv  := coalesce(v_o_inv,  v_role_inv);
  v_eff_cred := coalesce(v_o_cred, v_role_cred);
  v_eff_disc := coalesce(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,  'blocked', coalesce(v_eff_inv,  -1) = 0),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred, 'blocked', coalesce(v_eff_cred, -1) = 0),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc, 'blocked', coalesce(v_eff_disc, -1) = 0)
  );
end;
$function$;

-- 13  save_user_limits(uuid,jsonb)
CREATE OR REPLACE FUNCTION public.save_user_limits(_user_id uuid, _limits jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor uuid := auth.uid();
  v_tenant uuid;
  v_old public.user_limit_overrides%rowtype;
  v_new public.user_limit_overrides%rowtype;
  v_existed boolean := false;
  v_after_inv numeric;
  v_after_cred numeric;
  v_after_disc numeric;
  v_key text;
  v_val jsonb;
begin
  if v_actor is null or not public.has_role(v_actor, 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if _user_id is null then
    raise exception 'USER_REQUIRED' using errcode = '22023';
  end if;
  if not exists (select 1 from public.user_tenants ut where ut.user_id = _user_id and ut.tenant_id = v_tenant)
     and not exists (select 1 from public.user_roles ur where ur.user_id = _user_id and ur.tenant_id = v_tenant) then
    raise exception 'USER_NOT_IN_TENANT' using errcode = 'P0002';
  end if;
  if _limits is null or jsonb_typeof(_limits) <> 'object' then
    raise exception 'INVALID_LIMITS' using errcode = '22023';
  end if;

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;

  foreach v_key in array array['invoice','credit','discount'] loop
    if _limits ? v_key then
      v_val := _limits -> v_key;
      if v_val is not null and jsonb_typeof(v_val) = 'null' then v_val := null; end if;
      if v_val is not null then
        if jsonb_typeof(v_val) <> 'number' then
          raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
        end if;
        if (v_val::text)::numeric < 0 then
          raise exception 'NEGATIVE_LIMIT' using errcode = '22023';
        end if;
        if v_key = 'discount' and (v_val::text)::numeric > 100 then
          raise exception 'DISCOUNT_ABOVE_100' using errcode = '22023';
        end if;
      end if;
      if v_key = 'invoice'  then v_after_inv  := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'credit'   then v_after_cred := case when v_val is null then null else (v_val::text)::numeric end; end if;
      if v_key = 'discount' then v_after_disc := case when v_val is null then null else (v_val::text)::numeric end; end if;
    end if;
  end loop;

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    if v_existed then
      delete from public.user_limit_overrides where id = v_old.id;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_old.id, 'DELETE', to_jsonb(v_old), null, '{}');
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor)
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;

COMMIT;
