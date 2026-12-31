-- 20261231020000_published_only_functions.sql
-- الحزمة التانية: دوال موجودة على المنشورة بس — نص المنشورة بالحرف.
-- العدد: 37 دالة · الترتيب طوبولوجي حسب الاعتماديات بينهم.
-- دورات اعتماديات: 0

-- ===== _assert_cash_register(uuid,uuid) =====
CREATE OR REPLACE FUNCTION public._assert_cash_register(p_tenant uuid, p_register uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_reg record;
BEGIN
  SELECT r.id, r.tenant_id, r.is_active INTO v_reg
    FROM public.cash_registers r WHERE r.id = p_register;

  IF v_reg.id IS NULL THEN
    RAISE EXCEPTION 'REGISTER_NOT_FOUND: الصندوق غير موجود' USING ERRCODE = 'check_violation';
  END IF;
  IF v_reg.tenant_id IS DISTINCT FROM p_tenant THEN
    RAISE EXCEPTION 'REGISTER_TENANT_MISMATCH: الصندوق بتاع شركة تانية' USING ERRCODE = '42501';
  END IF;
  IF NOT v_reg.is_active THEN
    RAISE EXCEPTION 'REGISTER_INACTIVE: الصندوق مقفول — افتحه أو اختار صندوق تاني'
      USING ERRCODE = 'check_violation';
  END IF;
END;
$function$;

-- ===== _has_posted_journal(text,uuid,uuid) =====
CREATE OR REPLACE FUNCTION public._has_posted_journal(_source_type text, _source_id uuid, _tenant_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.journals
    WHERE source_type = _source_type
      AND source_id = _source_id
      AND tenant_id = COALESCE(_tenant_id, public.get_current_tenant())
      AND COALESCE(is_posted, false) = true
  );
$function$;

-- ===== _payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid) =====
CREATE OR REPLACE FUNCTION public._payment_row_and_journal(p_tenant uuid, p_invoice_id uuid, p_amount numeric, p_method text, p_payment_date date, p_reference text, p_notes text, p_register uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_payment_id uuid;
  v_payment_number text;
  v_journal uuid;
  v_debit_key text;
  v_invoice_number text;
  v_total numeric(15,2);
  v_paid numeric(15,2);
  v_new_paid numeric(15,2);
  v_new_status public.payment_status;
BEGIN
  v_debit_key := CASE WHEN p_method = 'cash' THEN 'CASH' ELSE 'BANK' END;

  INSERT INTO public.payments (
    invoice_id, customer_id, amount, payment_method, payment_date,
    reference_number, notes, cash_register_id, tenant_id, created_by
  ) VALUES (
    p_invoice_id,
    (SELECT i.customer_id FROM public.invoices i WHERE i.id = p_invoice_id),
    p_amount,
    p_method::public.payment_method,
    p_payment_date,
    p_reference,
    p_notes,
    p_register,
    p_tenant,
    auth.uid()
  ) RETURNING id, payment_number INTO v_payment_id, v_payment_number;

  -- تحديث الفاتورة في نفس المعاملة (كان شغل الـEdge قبل v7، وشاله v7 بالغلط)
  SELECT i.invoice_number, COALESCE(i.total_amount,0), COALESCE(i.paid_amount,0)
    INTO v_invoice_number, v_total, v_paid
    FROM public.invoices i WHERE i.id = p_invoice_id;

  v_new_paid := v_paid + p_amount;
  v_new_status := CASE
    WHEN v_new_paid >= v_total THEN 'paid'::public.payment_status
    WHEN v_new_paid > 0        THEN 'partial'::public.payment_status
    ELSE 'pending'::public.payment_status
  END;

  UPDATE public.invoices i
     SET paid_amount = v_new_paid,
         payment_status = v_new_status
   WHERE i.id = p_invoice_id;

  v_journal := public.post_document_atomic(
    CASE WHEN p_method = 'cash' THEN 'payment.received.cash' ELSE 'payment.received' END,
    'payment',
    v_payment_id,
    jsonb_build_object(
      'tenant_id', p_tenant,
      'journal_date', p_payment_date,
      'description', 'سداد على فاتورة ' || COALESCE(v_invoice_number, p_invoice_id::text),
      'lines', jsonb_build_array(
        jsonb_build_object('account_code', v_debit_key, 'side', 'debit',  'amount', p_amount, 'memo', 'تحصيل — ' || COALESCE(v_invoice_number,'')),
        jsonb_build_object('account_code', 'AR',        'side', 'credit', 'amount', p_amount, 'memo', 'ذمم العملاء — ' || COALESCE(v_invoice_number,''))
      )
    )
  );

  RETURN jsonb_build_object(
    'payment_id', v_payment_id,
    'payment_number', v_payment_number,
    'invoice_id', p_invoice_id,
    'amount', p_amount,
    'journal_id', v_journal
  );
END;
$function$;

-- ===== activity_logs_identifying_keys() =====
CREATE OR REPLACE FUNCTION public.activity_logs_identifying_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

-- ===== activity_logs_secret_keys() =====
CREATE OR REPLACE FUNCTION public.activity_logs_secret_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['password','password_hash','encrypted_password','password_salt','salt',
                'secret_key','secret_encrypted','api_key','access_token','refresh_token',
                'two_factor_secret','totp_secret','mfa_secret','otp_secret','backup_codes','recovery_codes',
                'confirmation_token','token_hash','link_token_hash','refresh_token_hmac_key',
                'client_secret','client_secret_hash','hmac_key','jwt_secret','service_role_key','anon_key',
                'session_token','private_key']::text[];
$function$;

-- ===== activity_logs_sensitive_keys() =====
CREATE OR REPLACE FUNCTION public.activity_logs_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.activity_logs_identifying_keys() || public.activity_logs_secret_keys();
$function$;

-- ===== activity_logs_redact_row(jsonb) =====
CREATE OR REPLACE FUNCTION public.activity_logs_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.activity_logs_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.activity_logs_identifying_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  foreach v_key in array public.activity_logs_secret_keys() loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;

-- ===== activity_logs_redact() =====
CREATE OR REPLACE FUNCTION public.activity_logs_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
begin
  new.old_values := public.activity_logs_redact_row(new.old_values);
  new.new_values := public.activity_logs_redact_row(new.new_values);
  return new;
end;
$function$;

-- ===== audit_masked_keys() =====
CREATE OR REPLACE FUNCTION public.audit_masked_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- masked to the last four characters, not dropped: an auditor can still match the record
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

-- ===== audit_platform_admins_changes() =====
CREATE OR REPLACE FUNCTION public.audit_platform_admins_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actor       uuid := auth.uid();
  v_explicit    text := nullif(current_setting('app.actor', true), '');
  v_claims_role text := nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role';
  v_target      uuid;
  v_source      text;
  v_action      text;
begin
  if v_actor is not null and not exists (select 1 from auth.users where id = v_actor) then
    v_actor := null;
  end if;

  v_target := case when TG_OP = 'DELETE' then OLD.user_id else NEW.user_id end;
  v_action := case TG_OP
                when 'INSERT' then 'platform_admin_created'
                when 'UPDATE' then 'platform_admin_updated'
                else 'platform_admin_deleted'
              end;
  v_source := case
                when v_explicit is not null then 'explicit_marker'
                when v_actor is not null then 'app_user'
                else 'direct_sql'
              end;

  insert into public.platform_audit_logs (admin_id, action, target_type, target_id, details, ip_address)
  values (
    v_actor,
    v_action,
    'platform_admin',
    v_target::text,
    jsonb_build_object(
      'actor_source', v_source,
      'actor_uid', v_actor,
      'actor_marker', v_explicit,
      'actor_jwt_role', v_claims_role,
      'actor_session_user', session_user,
      'actor_current_user', current_user,
      'client_addr', inet_client_addr()::text,
      'application_name', current_setting('application_name', true),
      'operation', TG_OP,
      'old', case when TG_OP <> 'INSERT' then jsonb_build_object(
                    'user_id', OLD.user_id, 'role', OLD.role, 'is_active', OLD.is_active,
                    'created_by', OLD.created_by, 'created_at', OLD.created_at) end,
      'new', case when TG_OP <> 'DELETE' then jsonb_build_object(
                    'user_id', NEW.user_id, 'role', NEW.role, 'is_active', NEW.is_active,
                    'created_by', NEW.created_by, 'created_at', NEW.created_at) end
    ),
    inet_client_addr()::text
  );

  return case when TG_OP = 'DELETE' then OLD else NEW end;
end $function$;

-- ===== audit_sensitive_keys() =====
CREATE OR REPLACE FUNCTION public.audit_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- every key this package redacts: the five masked keys plus the credentials dropped to null
  select public.audit_masked_keys() || array[
    'secret_key','secret_encrypted','backup_codes','recovery_codes',
    'totp_secret','mfa_secret','otp_secret','two_factor_secret',
    'password','password_hash','encrypted_password','password_salt','salt',
    'api_key','anon_key','service_role_key','jwt_secret','hmac_key',
    'access_token','refresh_token','session_token','confirmation_token','token_hash',
    'link_token_hash','refresh_token_hmac_key','client_secret','client_secret_hash',
    'private_key']::text[];
$function$;

-- ===== audit_redact_row(jsonb) =====
CREATE OR REPLACE FUNCTION public.audit_redact_row(p_row jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
declare
  v_out jsonb := p_row;
  v_key text;
  v_val jsonb;
  v_txt text;
begin
  if p_row is null then
    return null;
  end if;

  -- Fast path: most rows carry none of these keys. One hash lookup, no jsonb rebuild.
  if not (p_row ?| public.audit_sensitive_keys()) then
    return p_row;
  end if;

  foreach v_key in array public.audit_masked_keys() loop
    if v_out ? v_key then
      v_val := v_out -> v_key;
      if v_val is null or jsonb_typeof(v_val) <> 'string' then
        v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
      else
        v_txt := v_val #>> '{}';
        if length(v_txt) < 8 then
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****'::text));
        else
          v_out := jsonb_set(v_out, array[v_key], to_jsonb('****' || right(v_txt, 4)));
        end if;
      end if;
    end if;
  end loop;

  -- everything the map redacts that is not one of the five masked keys: credentials, dropped whole
  foreach v_key in array array(select k
                                 from unnest(public.audit_sensitive_keys()) as k
                                where k <> all (public.audit_masked_keys())) loop
    if v_out ? v_key then
      v_out := jsonb_set(v_out, array[v_key], 'null'::jsonb);
    end if;
  end loop;

  return v_out;
end;
$function$;

-- ===== audit_trail_redact() =====
CREATE OR REPLACE FUNCTION public.audit_trail_redact()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
begin
  new.before_value := public.audit_redact_row(new.before_value);
  new.after_value  := public.audit_redact_row(new.after_value);
  return new;
end;
$function$;

-- ===== backfill_activity_logs_redaction() =====
CREATE OR REPLACE FUNCTION public.backfill_activity_logs_redaction()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_n integer;
  v_guarded boolean;
begin
  if session_user <> (select pg_get_userbyid(c.relowner)
                        from pg_class c where c.oid = 'public.activity_logs'::regclass) then
    raise exception 'PERMISSION_DENIED: the redaction backfill runs only as the table owner (session_user = %)', session_user
      using errcode = 'ZA002';
  end if;

  v_guarded := exists (select 1 from pg_trigger
                        where tgrelid = 'public.activity_logs'::regclass
                          and tgname = 'activity_logs_no_update' and not tgisinternal);
  if v_guarded then
    execute 'alter table public.activity_logs disable trigger activity_logs_no_update';
  end if;

  -- Same key list as the trigger, and the same function to decide whether a row would change.
  update public.activity_logs a
     set old_values = public.activity_logs_redact_row(a.old_values),
         new_values = public.activity_logs_redact_row(a.new_values)
   where (a.old_values ?| public.activity_logs_sensitive_keys()
       or a.new_values ?| public.activity_logs_sensitive_keys())
     and (public.activity_logs_redact_row(a.old_values) is distinct from a.old_values
       or public.activity_logs_redact_row(a.new_values) is distinct from a.new_values);
  get diagnostics v_n = row_count;

  if v_guarded then
    execute 'alter table public.activity_logs enable trigger activity_logs_no_update';
  end if;

  return v_n;
end
$function$;

-- ===== block_client_expense_status_change() =====
CREATE OR REPLACE FUNCTION public.block_client_expense_status_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NEW.status IS DISTINCT FROM OLD.status THEN
    RAISE EXCEPTION 'EXPENSE_STATUS_CLIENT_FORBIDDEN: تغيير حالة المصروف من العميل ممنوع — استخدم approve-expense'
      USING ERRCODE = '42501';
  END IF;
  IF current_user IN ('authenticated', 'anon')
     AND (NEW.approved_by IS DISTINCT FROM OLD.approved_by
          OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason) THEN
    RAISE EXCEPTION 'EXPENSE_APPROVAL_FIELDS_FORBIDDEN: حقول الاعتماد بتتكتب من الاعتماد فقط'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

-- ===== create_payment_posted(jsonb) =====
CREATE OR REPLACE FUNCTION public.create_payment_posted(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_invoice record;
  v_amount numeric(15,2);
  v_method text;
  v_payment_date date;
  v_due numeric(15,2);
  v_payload_customer uuid;
BEGIN
  PERFORM set_config('app.writer', 'create_payment_posted', true);

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: create_payment_posted تحتاج هوية مستخدم — مفيش تسجيل بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;

  -- نفس سياسة الـEdge بالحرف: صلاحية قسم المدفوعات (create)
  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسجيل الدفعة يحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  IF NULLIF(p_payload->>'invoice_id','') IS NULL THEN
    RAISE EXCEPTION 'INVOICE_REQUIRED: كل دفعة لازم تكون على فاتورة — invoice_id إلزامي'
      USING ERRCODE = 'check_violation';
  END IF;

  v_amount := round(COALESCE((p_payload->>'amount')::numeric, 0), 2);
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: مبلغ الدفعة لازم يكون أكبر من صفر' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');
  v_payment_date := COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE);
  v_payload_customer := NULLIF(p_payload->>'customer_id','')::uuid;

  SELECT i.id, i.tenant_id, i.status, i.approval_status, i.customer_id,
         COALESCE(i.total_amount,0) AS total_amount, COALESCE(i.paid_amount,0) AS paid_amount
    INTO v_invoice
    FROM public.invoices i
   WHERE i.id = (p_payload->>'invoice_id')::uuid
   FOR UPDATE;

  IF v_invoice.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;
  IF v_invoice.tenant_id IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'NOT_FOUND: الفاتورة غير موجودة في مستأجرك';
  END IF;
  IF NOT public.is_approved_invoice(v_invoice.status, v_invoice.approval_status) THEN
    RAISE EXCEPTION 'INVOICE_NOT_APPROVED: الفاتورة مش معتمدة (الحالة % / %) — اعتمدها الأول',
      COALESCE(v_invoice.status::text,'<NULL>'), COALESCE(v_invoice.approval_status,'<NULL>')
      USING ERRCODE = 'check_violation';
  END IF;
  IF v_payload_customer IS NOT NULL AND v_payload_customer IS DISTINCT FROM v_invoice.customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_MISMATCH: عميل الدفعة مختلف عن عميل الفاتورة'
      USING ERRCODE = 'check_violation';
  END IF;

  -- المتبقي بتعبير النظام: total_amount - paid_amount (بيشمل إشعارات الدائن والدفعات)
  v_due := v_invoice.total_amount - v_invoice.paid_amount;
  IF v_due <= 0 THEN
    RAISE EXCEPTION 'INVOICE_PAID: الفاتورة مسددة بالكامل' USING ERRCODE = 'check_violation';
  END IF;
  IF v_amount > v_due + 0.01 THEN
    RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: المبلغ أكبر من المتبقي على الفاتورة (المتبقي %)', v_due
      USING ERRCODE = 'check_violation';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.fiscal_periods fp
     WHERE fp.tenant_id = v_tenant
       AND fp.status = 'open' AND fp.is_closed IS NOT TRUE
       AND v_payment_date BETWEEN fp.start_date AND fp.end_date
  ) THEN
    RAISE EXCEPTION 'PERIOD_NOT_OPEN: تاريخ الدفعة % مفيش له فترة محاسبية مفتوحة', v_payment_date
      USING ERRCODE = 'check_violation';
  END IF;

  -- الخزنة: النقدي بس، ولازم تكون موجودة ونشطة ومن نفس الشركة
  IF v_method = 'cash' THEN
    IF NULLIF(p_payload->>'cash_register_id','') IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: الدفعة النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, (p_payload->>'cash_register_id')::uuid);
  END IF;

  RETURN public._payment_row_and_journal(
    v_tenant, v_invoice.id, v_amount, v_method, v_payment_date,
    NULLIF(p_payload->>'reference_number',''),
    NULLIF(p_payload->>'notes',''),
    NULLIF(p_payload->>'cash_register_id','')::uuid
  );
END;
$function$;

-- ===== force_client_expense_pending() =====
CREATE OR REPLACE FUNCTION public.force_client_expense_pending()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  -- الدوال SECURITY DEFINER بتشتغل بـpostgres، فالشرط ده مش بيلمسها
  IF current_user IN ('authenticated', 'anon') THEN
    NEW.status := 'pending';
    NEW.approved_by := NULL;
    NEW.rejection_reason := NULL;
  END IF;
  RETURN NEW;
END;
$function$;

-- ===== guard_payment_customer_matches_invoice() =====
CREATE OR REPLACE FUNCTION public.guard_payment_customer_matches_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _invoice_customer uuid;
BEGIN
  IF NEW.invoice_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT i.customer_id INTO _invoice_customer FROM public.invoices i WHERE i.id = NEW.invoice_id;
  IF _invoice_customer IS NULL THEN
    RETURN NEW;
  END IF;
  IF _invoice_customer IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'INVOICE_CUSTOMER_MISMATCH: %|%', _invoice_customer, NEW.customer_id
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$function$;

-- ===== has_role(uuid,app_role,uuid) =====
CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role, _tenant_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role = _role
      AND tenant_id = _tenant_id
  );
$function$;

-- ===== nz_actor_kind() =====
CREATE OR REPLACE FUNCTION public.nz_actor_kind()
 RETURNS text
 LANGUAGE sql
 STABLE
AS $function$
  SELECT CASE
    WHEN auth.uid() IS NOT NULL THEN 'session'
    WHEN current_user IN ('service_role','postgres','supabase_admin') THEN 'service'
    ELSE 'none'
  END;
$function$;

-- ===== nz_assert_invoice_totals(uuid) =====
CREATE OR REPLACE FUNCTION public.nz_assert_invoice_totals(p_invoice_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== nz_post_credit_note_inventory(uuid) =====
CREATE OR REPLACE FUNCTION public.nz_post_credit_note_inventory(_credit_note_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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

-- ===== nz_cn_inventory_trigger() =====
CREATE OR REPLACE FUNCTION public.nz_cn_inventory_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if NEW.status = 'confirmed' and coalesce(OLD.status, '') is distinct from 'confirmed' then
    perform nz_post_credit_note_inventory(NEW.id);
  end if;
  return NEW;
end $function$;

-- ===== nz_collect_cash_invoice_on_approval() =====
CREATE OR REPLACE FUNCTION public.nz_collect_cash_invoice_on_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== nz_cost_blocked_documents() =====
CREATE OR REPLACE FUNCTION public.nz_cost_blocked_documents()
 RETURNS TABLE(tenant_id uuid, document_type text, document_id uuid, blocked_at timestamp with time zone, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT l.tenant_id, l.document_type, l.document_id, l.created_at, l.reason
    FROM public.document_posting_log l
   WHERE l.status = 'failed'
     AND l.reason LIKE 'COST_BASIS_UNCONFIRMED%'
     AND (auth.uid() IS NULL OR l.tenant_id = public.get_current_tenant())
   ORDER BY l.created_at DESC;
$function$;

-- ===== nz_document_posting_state(text,uuid) =====
CREATE OR REPLACE FUNCTION public.nz_document_posting_state(p_doc_type text, p_doc_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== nz_dpl_guard_row() =====
CREATE OR REPLACE FUNCTION public.nz_dpl_guard_row()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if current_user in ('postgres', 'service_role') then
    return coalesce(new, old);
  end if;
  raise exception 'POSTING_LOG_ROW_WRITE_FORBIDDEN' using errcode = '42501',
    hint = 'سجل الترحيل للقراءة فقط.';
end
$function$;

-- ===== nz_dpl_no_truncate() =====
CREATE OR REPLACE FUNCTION public.nz_dpl_no_truncate()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if current_user in ('postgres', 'service_role') then
    return null;
  end if;
  raise exception 'TRUNCATE_FORBIDDEN' using errcode = '42501',
    hint = 'المسح الكامل ممنوع على هذا الجدول.';
end
$function$;

-- ===== nz_log_posting_failure(text,uuid,text,text,text,text,uuid,timestamp with time zone) =====
CREATE OR REPLACE FUNCTION public.nz_log_posting_failure(p_source_type text, p_source_id uuid, p_event text, p_reason text, p_status text DEFAULT 'failed'::text, p_sqlstate text DEFAULT NULL::text, p_tenant_id uuid DEFAULT NULL::uuid, p_deadline timestamp with time zone DEFAULT NULL::timestamp with time zone)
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

-- ===== nz_payment_requires_approved_invoice() =====
CREATE OR REPLACE FUNCTION public.nz_payment_requires_approved_invoice()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== nz_posting_account_snapshot(uuid,text) =====
CREATE OR REPLACE FUNCTION public.nz_posting_account_snapshot(_tenant_id uuid, _posting_key text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== nz_posting_state(uuid) =====
CREATE OR REPLACE FUNCTION public.nz_posting_state(p_journal_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== nz_recompute_journal_totals(uuid) =====
CREATE OR REPLACE FUNCTION public.nz_recompute_journal_totals(p_journal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== nz_require_operation(uuid,text,uuid) =====
CREATE OR REPLACE FUNCTION public.nz_require_operation(_user_id uuid, _item_key text, _tenant_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

-- ===== posting_map_health(uuid) =====
CREATE OR REPLACE FUNCTION public.posting_map_health(_tenant_id uuid)
 RETURNS TABLE(problem text, posting_key text, detail text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with expected(k, want) as (values
      ('AP','liability'),('AR','asset'),('BANK','asset'),('CASH','asset'),
      ('COGS','expense'),('EXPENSE_DEFAULT','expense'),('GR_IR','asset'),
      ('GR_IR_CLEARING','asset'),('INVENTORY','asset'),('REVENUE','revenue'),
      ('SALES_DISCOUNT','revenue'),('SALES_RETURNS','revenue'),
      ('VAT_PAYABLE','liability'),('VAT_RECEIVABLE','asset')),
  have as (
    select m.posting_key, m.account_id, a.id as acct, a.is_active, a.account_type::text as atype, a.tenant_id as acct_tenant
      from public.posting_account_map m
      left join public.chart_of_accounts a on a.id = m.account_id
     where m.tenant_id = _tenant_id),
  dups as (
    select account_id, string_agg(posting_key,'+' order by posting_key) keys
      from have where acct is not null group by account_id
     having count(*) > 1 and string_agg(posting_key,'+' order by posting_key) <> 'GR_IR+GR_IR_CLEARING')
  select 'MISSING_KEY', e.k, null::text from expected e
   where not exists (select 1 from have h where h.posting_key = e.k)
  union all select 'BROKEN_REF', h.posting_key, h.account_id::text from have h where h.acct is null
  union all select 'INACTIVE_ACCOUNT', h.posting_key, h.acct::text from have h where h.acct is not null and h.is_active is false
  union all select 'WRONG_TENANT_ACCOUNT', h.posting_key, h.acct_tenant::text from have h
   where h.acct is not null and h.acct_tenant <> _tenant_id
  union all select 'INELIGIBLE_ACCOUNT', h.posting_key, h.atype from have h join expected e on e.k = h.posting_key
   where h.acct is not null and h.atype <> e.want
     and h.posting_key not in ('GR_IR','GR_IR_CLEARING','SALES_DISCOUNT','SALES_RETURNS')
  union all select 'DUPLICATE_ACCOUNT', d.keys, d.account_id::text from dups d;
$function$;

-- ===== repair_metrics() =====
CREATE OR REPLACE FUNCTION public.repair_metrics()
 RETURNS TABLE(metric text, tenant_id uuid, value numeric)
 LANGUAGE sql
 STABLE
AS $function$
  with cash as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code in ('1110','1120') group by 1),
  ar as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code = '1130' group by 1),
  inv as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.code = '1140' group by 1),
  rev as (
    select a.tenant_id, sum(coalesce(e.credit_amount,0) - coalesce(e.debit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.account_type = 'revenue' group by 1),
  exp as (
    select a.tenant_id, sum(coalesce(e.debit_amount,0) - coalesce(e.credit_amount,0)) v
    from chart_of_accounts a left join journal_entries e on e.account_id = a.id
    where a.account_type = 'expense' group by 1),
  csh as (select tenant_id, sum(case when transaction_type::text = 'income' then amount else -amount end) v
          from cash_transactions group by 1),
  tb as (select j.tenant_id, sum(e.debit_amount) d, sum(e.credit_amount) c
         from journal_entries e join journals j on j.id = e.journal_id group by 1)
  select 'gl_cash', c.tenant_id, round(c.v,2) from cash c
  union all select 'gl_receivable', a.tenant_id, round(a.v,2) from ar a
  union all select 'gl_inventory', i.tenant_id, round(i.v,2) from inv i
  union all select 'revenue', r.tenant_id, round(r.v,2) from rev r
  union all select 'expense', x.tenant_id, round(x.v,2) from exp x
  union all select 'net_profit', r.tenant_id, round(coalesce(r.v,0) - coalesce(x.v,0),2) from rev r full join exp x using (tenant_id)
  union all select 'cash_book_net', s.tenant_id, round(s.v,2) from csh s
  union all select 'trial_debit', t.tenant_id, round(t.d,2) from tb t
  union all select 'trial_credit', t.tenant_id, round(t.c,2) from tb t;
$function$;

-- ===== settle_invoices_atomic(jsonb) =====
CREATE OR REPLACE FUNCTION public.settle_invoices_atomic(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_method text;
  v_customer uuid;
  v_payment_date date;
  v_register uuid;
  v_reference text;
  v_notes text;
  v_alloc jsonb;
  v_ids uuid[];
  v_inv record;
  v_amount numeric(15,2);
  v_due numeric(15,2);
  v_total numeric(15,2) := 0;
  v_payments jsonb := '[]'::jsonb;
  v_count int := 0;
BEGIN
  PERFORM set_config('app.writer', 'settle_invoices_atomic', true);

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: settle_invoices_atomic تحتاج هوية مستخدم — مفيش تسوية بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'NO_TENANT: الجلسة بلا مستأجر افتراضي — اختار شركة الأول'
      USING ERRCODE = 'check_violation';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'payments', 'create') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: تسوية الفواتير تحتاج صلاحية إضافة في قسم المدفوعات'
      USING ERRCODE = '42501';
  END IF;

  v_customer := NULLIF(p_payload->>'customer_id','')::uuid;
  IF v_customer IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_REQUIRED: لازم تحديد العميل' USING ERRCODE = 'check_violation';
  END IF;

  v_method := COALESCE(NULLIF(p_payload->>'payment_method',''), 'cash');
  v_payment_date := COALESCE(NULLIF(p_payload->>'payment_date','')::date, CURRENT_DATE);
  v_register := NULLIF(p_payload->>'cash_register_id','')::uuid;
  v_reference := NULLIF(p_payload->>'reference_number','');
  v_notes := NULLIF(p_payload->>'notes','');

  IF jsonb_typeof(p_payload->'allocations') IS DISTINCT FROM 'array'
     OR jsonb_array_length(p_payload->'allocations') = 0 THEN
    RAISE EXCEPTION 'NO_ALLOCATIONS: مفيش توزيعات في الطلب' USING ERRCODE = 'check_violation';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.fiscal_periods fp
     WHERE fp.tenant_id = v_tenant
       AND fp.status = 'open' AND fp.is_closed IS NOT TRUE
       AND v_payment_date BETWEEN fp.start_date AND fp.end_date
  ) THEN
    RAISE EXCEPTION 'PERIOD_NOT_OPEN: تاريخ الدفعة % مفيش له فترة محاسبية مفتوحة', v_payment_date
      USING ERRCODE = 'check_violation';
  END IF;

  -- الخزنة: النقدي بس، ولازم تكون موجودة ونشطة ومن نفس الشركة
  IF v_method = 'cash' THEN
    IF v_register IS NULL THEN
      RAISE EXCEPTION 'REGISTER_REQUIRED: التسوية النقدية لازم يكون لها صندوق'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public._assert_cash_register(v_tenant, v_register);
  END IF;

  -- ترتيب ثابت للقفل: نفس ترتيب id في كل الجلسات، فمفيش deadlock بين تسويتين متزامنتين.
  SELECT array_agg(DISTINCT (a->>'invoice_id')::uuid) INTO v_ids
    FROM jsonb_array_elements(p_payload->'allocations') a;
  IF v_ids IS NULL OR array_length(v_ids,1) <> jsonb_array_length(p_payload->'allocations') THEN
    RAISE EXCEPTION 'DUPLICATE_INVOICE: نفس الفاتورة متكررة في التوزيعات — اجمعها في توزيع واحد'
      USING ERRCODE = 'check_violation';
  END IF;

  PERFORM 1 FROM public.invoices i WHERE i.id = ANY(v_ids) ORDER BY i.id FOR UPDATE;

  FOR v_alloc IN SELECT a FROM jsonb_array_elements(p_payload->'allocations') a ORDER BY (a->>'invoice_id')::uuid LOOP
    v_amount := round(COALESCE((v_alloc->>'amount')::numeric, 0), 2);
    IF v_amount <= 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: توزيع بمبلغ غير موجب' USING ERRCODE = 'check_violation';
    END IF;

    SELECT i.id, i.tenant_id, i.status, i.approval_status, i.customer_id,
           COALESCE(i.total_amount,0) AS total_amount, COALESCE(i.paid_amount,0) AS paid_amount
      INTO v_inv
      FROM public.invoices i WHERE i.id = (v_alloc->>'invoice_id')::uuid;
    IF v_inv.id IS NULL THEN
      RAISE EXCEPTION 'INVOICE_NOT_FOUND: فاتورة في التوزيعات غير موجودة (%)', v_alloc->>'invoice_id'
        USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.tenant_id IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'TENANT_MISMATCH: الفاتورة % بتاعة شركة تانية', v_inv.id USING ERRCODE = '42501';
    END IF;
    IF NOT public.is_approved_invoice(v_inv.status, v_inv.approval_status) THEN
      RAISE EXCEPTION 'INVOICE_NOT_APPROVED: الفاتورة % مش معتمدة', v_inv.id USING ERRCODE = 'check_violation';
    END IF;
    IF v_inv.customer_id IS DISTINCT FROM v_customer THEN
      RAISE EXCEPTION 'CUSTOMER_MISMATCH: الفاتورة % لعميل تاني', v_inv.id USING ERRCODE = 'check_violation';
    END IF;

    v_due := v_inv.total_amount - v_inv.paid_amount;
    IF v_due <= 0 THEN
      RAISE EXCEPTION 'INVOICE_PAID: الفاتورة % مسددة بالكامل', v_inv.id USING ERRCODE = 'check_violation';
    END IF;
    IF v_amount > v_due + 0.01 THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_DUE: التوزيع على الفاتورة % أكبر من المتبقي (%)', v_inv.id, v_due
        USING ERRCODE = 'check_violation';
    END IF;

    v_payments := v_payments || jsonb_build_array(
      public._payment_row_and_journal(v_tenant, v_inv.id, v_amount, v_method,
        v_payment_date, v_reference, v_notes, v_register)
    );
    v_total := v_total + v_amount;
    v_count := v_count + 1;
  END LOOP;

  IF v_count = 0 THEN
    RAISE EXCEPTION 'NO_ALLOCATIONS: مفيش توزيع صالح' USING ERRCODE = 'check_violation';
  END IF;

  RETURN jsonb_build_object('total', v_total, 'count', v_count, 'payments', v_payments);
END;
$function$;
