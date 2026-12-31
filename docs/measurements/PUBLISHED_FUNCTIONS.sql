-- =====================================================================
-- PUBLISHED FUNCTION SOURCE — exported verbatim from the live database
-- Exported 2026-12-30 · database: (published) · exported by: security/ops agent
--
-- Two groups:
--   B. 39 functions whose published body differs from origin/main (77829e2)
--   C. 43 functions that exist only on the published database
--
-- prosrc is verbatim: pg_get_functiondef output, unmodified. Nothing was
-- reformatted, retyped or trimmed. The header comment above each function
-- records what the body alone does not: owner, SECURITY DEFINER, SET config,
-- ACL, volatility and strictness.
-- =====================================================================


-- ########################  GROUP B_published_differs_from_main  (39 keys)  ########################


-- ===== private.can_view_money(text) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=boolean =====
CREATE OR REPLACE FUNCTION private.can_view_money(_section text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid         uuid := auth.uid();
  v_rows        int;
  v_allow_rows  int;
  v_deny_rows   int;
  v_is_acct     boolean;
  v_claim_role  text;
  v_tenant      uuid;
  v_perm_section text;
BEGIN
  -- مسار الخدمة: لازم الطلب نفسه يكون service_role، مش مجرد غياب هوية.
  IF v_uid IS NULL THEN
    v_claim_role := nullif(current_setting('request.jwt.claims', true), '');
    IF v_claim_role IS NULL THEN
      RETURN false;
    END IF;
    RETURN coalesce(v_claim_role::json ->> 'role', '') = 'service_role';
  END IF;

  -- المدير مش محتاج منح — هو اللي بيمنح (قرار main 2026-12-28 14:54).
  -- admin و super_admin بيتجاوزوا البوابة بلا قراءة صفوف وبلا custom_role، وإلا كل أدمن
  -- جديد يتعمل بلا ربط يبقى محجوب عن المبالغ من غير ما حد يقصد.
  IF EXISTS (SELECT 1 FROM public.user_roles ur
              WHERE ur.user_id = v_uid
                AND ur.role::text IN ('admin','super_admin')) THEN
    RETURN true;
  END IF;

  -- الشركة الحالية: get_current_tenant() — نفس مصدر بيانات ٧ من الدوال الثمانية
  -- اللي البوابة بتغطيها (كلهم ما عدا get_dashboard_overview). الدالة بترمي
  -- ACCOUNT_INACTIVE للحساب الموقوف، فمفيش فحص مكرر هنا.
  v_tenant := public.get_current_tenant();

  -- v18: كل مسار بيقعد على قسمه بالحرف، والداشبورد على 'dashboard' — نفس القسم
  -- اللي شاشة /dashboard محروسة بيه في التطبيق (navSectionMap.ts:7 prefix '/dashboard'
  -- → section 'dashboard' · SectionGuard.tsx:31 بيمنع لو !can(section,'view') ·
  -- مركّب على كل الصفحات في AdaptiveShell.tsx:103). استخدام 'invoices' كان هيفتح
  -- RPC اللوحة لناس الشاشة مقفولة عليهم في التطبيق.
  v_perm_section := _section;

  -- ١) مدير النظام: نفس تعريف RLS بالحرف — has_role(auth.uid(), 'admin')،
  -- يعني صف user_roles بـrole='admin' في الشركة الحالية بغض النظر عن custom_role_id.
  IF public.has_role(v_uid, 'admin'::public.app_role) THEN
    RETURN true;
  END IF;

  SELECT count(*) INTO v_rows
  FROM public.user_roles ur
  WHERE ur.user_id = v_uid
    AND ur.tenant_id = v_tenant;
  v_allow_rows := v_rows;

  IF v_rows = 0 THEN
    RAISE EXCEPTION 'M-01: مفيش دور للمستخدم في الشركة الحالية، فمش مسموح تحديد صلاحية المال'
      USING ERRCODE = '42501',
            HINT = 'اربط المستخدم بدور في الشركة من شاشة الصلاحيات.';
  END IF;

  -- دور مخصص مش موجود أو بلا base_role: رفض مفهوم بدل false ساكت.
  IF EXISTS (
    SELECT 1
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
    WHERE ur.user_id = v_uid
      AND ur.tenant_id = v_tenant
      AND ur.custom_role_id IS NOT NULL
      AND cr.id IS NULL
  ) THEN
    RAISE EXCEPTION 'M-02: مرجع الدور المخصص مفقود (صف user_roles بيشاور على دور مش موجود)، فمش مسموح تحديد صلاحية المال'
      USING ERRCODE = '42501',
            HINT = 'راجع الدور المخصص للمستخدم من شاشة الصلاحيات.';
  END IF;

  -- ٢) منع صريح على حقول القسم المطلوب بس (مش على القسم التاني). بيغلب استثناء المحاسب.
  IF EXISTS (
    SELECT 1
    FROM public.role_field_permissions rfp
    JOIN public.user_roles ur
      ON ur.user_id = v_uid
     AND ur.tenant_id = v_tenant
     AND rfp.role_id = coalesce(
           ur.custom_role_id,
           -- صف بدور نظامي: الدور الفعلي = الدور المزروع المطابق بالاسم (tenant_id NULL).
           -- لو مفيش مطابق، coalesce بيرجع NULL فمفيش صف سماح = رفض (فشل مغلق).
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.name = CASE ur.role
                     WHEN 'admin'      THEN 'مدير النظام'
                     WHEN 'sales'      THEN 'موظف مبيعات'
                     WHEN 'warehouse'  THEN 'أمين مخزن'
                     WHEN 'accountant' THEN 'محاسب'
                     WHEN 'hr'         THEN 'موارد بشرية'
                   END
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1),
           -- سقوط آمن: الشركة غيّرت اسم الدور المخصص، فالاسم مش لاقي شيء.
           -- نطابق بالـbase_role، وفقط لو فيه مطابق واحد — لو أكتر من واحد
           -- الاختيار هيبقى تخمين، والتخمين في صلاحيات مال أسوأ من الرفض.
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.base_role = ur.role
               AND 1 = (SELECT count(*) FROM public.custom_roles cr3
                         WHERE (cr3.tenant_id = v_tenant OR cr3.tenant_id IS NULL)
                           AND cr3.base_role = ur.role)
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1))
    WHERE (rfp.tenant_id IS NULL OR rfp.tenant_id = v_tenant)
      AND rfp.can_view IS FALSE
      AND rfp.section = _section
      AND rfp.field_name = ANY(
            private.money_field_real(_section) || private.money_field_legacy(_section))
  ) THEN
    RETURN false;
  END IF;

  -- ٣) فحص القسم: **نفس دالة التطبيق** — مصدر واحد للحقيقة.
  --    public.effective_section_permission هي اللي check_section_permission بتناديها،
  --    وهي اللي my_section_access() والواجهة بيقروا منها. البوابة ما بقاش عندها
  --    منطق قسم خاص بيها: بتسأل نفس الدالة.
  --    تعريف البناء: true للمدير بـhas_role · بعدها user_permission_overrides ·
  --    بعدها role_section_permissions بـ(role_id, section) بلا فلتر شركة ·
  --    وfalse لو مفيش custom_role_id · وبتتجاهل role_section_baseline.
  --    فصف بدور نظامي بيرجع false — ده سلوك التطبيق نفسه، والبوابة بتطابقه بالبناء.
  --    حارس تعارض الأدوار باقي قبل النداء: الدالة بتحل صف دور واحد، وتعدد الأدوار
  --    بنتائج متضاربة بيفضل توقف صريح هنا (انحراف مقصود عن التطبيق، مكتوب في الهيدر).
  IF v_allow_rows > 1 THEN
    RAISE EXCEPTION 'مش قادر أحدد صلاحيتك: عندك أكتر من دور في الشركة، راجع الأدوار من شاشة الصلاحيات'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.effective_section_permission(v_uid, v_perm_section, 'view') THEN
    RETURN false;
  END IF;

  -- ٤) فحص القسم عدّى. المحاسب مستثنى من صفوف الحقول بس.
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles ur
    LEFT JOIN public.custom_roles cr ON cr.id = ur.custom_role_id
    WHERE ur.user_id = v_uid
      AND ur.tenant_id = v_tenant
      AND CASE WHEN ur.custom_role_id IS NOT NULL THEN cr.base_role ELSE ur.role END = 'accountant'::public.app_role
  ) INTO v_is_acct;

  IF v_is_acct THEN
    RETURN true;
  END IF;

  -- ٥) أي دور تاني: لازم صف سماح صريح على مجموعة المبالغ.
  RETURN EXISTS (
    SELECT 1
    FROM public.role_field_permissions rfp
    JOIN public.user_roles ur
      ON ur.user_id = v_uid
     AND ur.tenant_id = v_tenant
     AND rfp.role_id = coalesce(
           ur.custom_role_id,
           -- صف بدور نظامي: الدور الفعلي = الدور المزروع المطابق بالاسم (tenant_id NULL).
           -- لو مفيش مطابق، coalesce بيرجع NULL فمفيش صف سماح = رفض (فشل مغلق).
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.name = CASE ur.role
                     WHEN 'admin'      THEN 'مدير النظام'
                     WHEN 'sales'      THEN 'موظف مبيعات'
                     WHEN 'warehouse'  THEN 'أمين مخزن'
                     WHEN 'accountant' THEN 'محاسب'
                     WHEN 'hr'         THEN 'موارد بشرية'
                   END
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1),
           -- سقوط آمن: الشركة غيّرت اسم الدور المخصص، فالاسم مش لاقي شيء.
           -- نطابق بالـbase_role، وفقط لو فيه مطابق واحد — لو أكتر من واحد
           -- الاختيار هيبقى تخمين، والتخمين في صلاحيات مال أسوأ من الرفض.
           (SELECT cr.id FROM public.custom_roles cr
             WHERE (cr.tenant_id = v_tenant OR cr.tenant_id IS NULL)
               AND cr.base_role = ur.role
               AND 1 = (SELECT count(*) FROM public.custom_roles cr3
                         WHERE (cr3.tenant_id = v_tenant OR cr3.tenant_id IS NULL)
                           AND cr3.base_role = ur.role)
             ORDER BY (cr.tenant_id IS NOT NULL) DESC
             LIMIT 1))
    WHERE (rfp.tenant_id IS NULL OR rfp.tenant_id = v_tenant)
      AND rfp.can_view IS TRUE
      AND rfp.section = _section
      AND rfp.field_name = ANY(private.money_field_real(_section))
  );
END;
$function$;

-- ===== private.doc_state(text,uuid) | prosecdef=True | proconfig=search_path=pg_catalog, public, pg_temp | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=record =====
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

-- ===== private.money_field_real(text) | prosecdef=False | proconfig=(none) | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=text[] =====
CREATE OR REPLACE FUNCTION private.money_field_real(_section text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE _section
    WHEN 'invoices' THEN ARRAY['subtotal','discount_amount','tax_amount','total_amount','paid_amount']
    WHEN 'customers' THEN ARRAY[
      'total_purchases','total_payments','total_outstanding','avg_invoice_value',
      'total_credit_notes','clv','overdue_90','debit','credit','running_balance',
      'balance_before','balance_after',
      'bucket_0_30.amount','bucket_31_60.amount','bucket_61_90.amount','bucket_90_plus.amount',
      'monthly_data.invoice_total','monthly_data.payment_total',
      'top_products.total_revenue','top_products.total_quantity',
      'credit_limit','current_balance','opening_balance','total_purchases_cached']
    WHEN 'dashboard' THEN ARRAY[
      'today_revenue','mtd_revenue','outstanding_ar','overdue_ar','cash_balance',
      'gross_margin_value','gross_margin_pct','dso_days','monthly_sales.sales']
    WHEN 'suppliers' THEN ARRAY['money']
    ELSE ARRAY[]::text[]
  END $function$;

-- ===== private.state_log_trg() | prosecdef=True | proconfig=(none) | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
CREATE OR REPLACE FUNCTION private.state_log_trg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  _prot text[] := ARRAY['status','payment_status','paid_amount','created_by','tenant_id','subtotal','total_amount',
    'approval_status','approved_at','approved_by','approval_required','matching_status','posted_at','posted_by','converted_order_id'];
  _state text[] := ARRAY['status','payment_status','paid_amount','created_by','tenant_id',
    'approval_status','approved_at','approved_by','approval_required','matching_status','posted_at','posted_by','converted_order_id'];
  _o jsonb := CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) END;
  _n jsonb := CASE WHEN TG_OP IN ('UPDATE','INSERT') THEN to_jsonb(NEW) END;
  _ref jsonb := COALESCE(_o, _n);
  _id uuid := (COALESCE(_o, _n)->>'id')::uuid;
  _st text := COALESCE(_o, _n)->>'status';
  _changed text[] := '{}';
  _c text; _locked boolean := false; _writer text; _verdict text; _ov jsonb := '{}'; _nv jsonb := '{}';
BEGIN
  BEGIN
    _writer := NULLIF(current_setting('app.writer', true), '');
    IF TG_OP = 'UPDATE' THEN
      FOREACH _c IN ARRAY _prot LOOP
        IF _o ? _c AND (_o->_c) IS DISTINCT FROM (_n->_c) THEN
          _changed := _changed || _c; _ov := _ov || jsonb_build_object(_c, _o->_c); _nv := _nv || jsonb_build_object(_c, _n->_c);
        END IF;
      END LOOP;
      IF cardinality(_changed) = 0 THEN RETURN NULL; END IF;
    END IF;

    _locked := CASE TG_TABLE_NAME
      WHEN 'invoices'          THEN _st = 'completed' OR private.has_posted_journal('invoice', _id)
      WHEN 'purchase_invoices' THEN _st IN ('posted','paid')
      WHEN 'goods_receipts'    THEN _st = 'posted'
      WHEN 'delivery_notes'    THEN _st IN ('in_transit','delivered')
      WHEN 'sales_orders'      THEN _st = 'completed'
      WHEN 'purchase_orders'   THEN _st = 'completed'
      WHEN 'quotations'        THEN _st = 'completed'
      WHEN 'quotes'            THEN _st = 'converted'
      ELSE false END;

    IF TG_OP = 'INSERT' THEN
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF COALESCE(_n->>'status','draft') NOT IN ('draft','pending')
         OR COALESCE((_n->>'paid_amount')::numeric,0) <> 0
         OR COALESCE(_n->>'payment_status','pending') <> 'pending' THEN _verdict := 'would_reject_insert';
      ELSE RETURN NULL; END IF;
      _nv := jsonb_build_object('status',_n->'status','payment_status',_n->'payment_status','paid_amount',_n->'paid_amount','created_by',_n->'created_by');
    ELSIF TG_OP = 'DELETE' THEN
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF _locked THEN _verdict := 'would_reject_locked';
      ELSE RETURN NULL; END IF;
      _ov := jsonb_build_object('status', _o->'status');
    ELSE
      IF EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = _writer) THEN _verdict := 'allow_flag';
      ELSIF _locked THEN _verdict := 'would_reject_locked';
      ELSIF _changed && _state THEN _verdict := 'would_reject_unflagged';
      ELSE _verdict := 'allow'; END IF;
    END IF;

    PERFORM private.state_log_write(TG_TABLE_NAME, TG_OP, _id, NULLIF(_ref->>'tenant_id','')::uuid, _changed, _ov, _nv,
      auth.uid(), coalesce(nullif(current_setting('role', true), 'none'), current_user)::text, COALESCE(NULLIF(current_setting('request.jwt.claim.role', true),''), NULLIF(current_setting('request.jwt.claims', true),'')::jsonb->>'role'), _writer, _locked, _verdict);
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'state_log_trg failed (ignored, log-only): %', SQLERRM;
  END;
  RETURN NULL;
END $function$;

-- ===== _has_posted_journal(text,uuid,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=boolean =====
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

-- ===== approve_invoice_posted(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=uuid =====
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

  SELECT i.id, i.tenant_id, i.invoice_number, i.created_by, i.status, i.approval_status, i.total_amount
    INTO v_inv
    FROM public.invoices i WHERE i.id = _invoice_id
    FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVOICE_NOT_FOUND: الفاتورة غير موجودة' USING ERRCODE = 'check_violation';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'SERVICE_ROLE_ONLY: approve_invoice_posted تحتاج هوية مستخدم — مفيش اعتماد بلا فاعل'
      USING ERRCODE = '42501';
  END IF;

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

  -- H08/2.5: سلسلة الموافقات — تُفعّل فقط لو فيه سلسلة مضبوطة للفاتورة بالمبلغ ده
  IF public.needs_approval('invoice', COALESCE(v_inv.total_amount, 0)) THEN
    IF NOT public.nz_approval_chain_satisfied('invoice', _invoice_id) THEN
      RAISE EXCEPTION 'APPROVAL_CHAIN_PENDING: سلسلة الموافقات لم تكتمل لهذه الفاتورة'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- H08/4.19: فصل المهام — تُفعّل فقط لو فيه قاعدة فعّالة في sod_rules
  IF (public.check_sod_violation(auth.uid(), 'invoices', 'approve', _invoice_id) ->> 'violated')::boolean THEN
    RAISE EXCEPTION 'SOD_VIOLATION: %',
      (public.check_sod_violation(auth.uid(), 'invoices', 'approve', _invoice_id) ->> 'message')
      USING ERRCODE = 'check_violation';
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
      'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv.invoice_number, _invoice_id::text)
                     || ' - ' || COALESCE((SELECT c.name FROM public.customers c
                                              JOIN public.invoices i ON i.customer_id = c.id
                                             WHERE i.id = _invoice_id), 'عميل'),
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

-- ===== auto_assign_default_tenant() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
CREATE OR REPLACE FUNCTION public.auto_assign_default_tenant()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM public.user_tenants WHERE user_id = NEW.id) THEN
    RETURN NEW;   -- عنده شركة بالفعل (مالك أو منضم): مسار handle_new_user محفوظ
  END IF;

  -- الشركة بتيجي من بيانات الدعوة، مش من UUID مدفون في الدالة.
  -- (النسخة الأولى كانت بتحط كل منضم في شركة ثابتة بالـUUID — يعني كل عميل
  --  جديد على المنصة بيدخل على بيانات شركة تانية. اتشال ٢٨ ديسمبر.)
  v_tenant := nullif(NEW.raw_user_meta_data ->> 'tenant_id', '')::uuid;

  IF v_tenant IS NULL THEN
    -- مفيش دعوة: المستخدم بيتعمل من غير صف شركة، ومسار التسجيل هو اللي بيعمل
    -- شركته ويربطها. التريجر مش بيخمّن شركة.
    RETURN NEW;
  END IF;

  INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default)
  VALUES (NEW.id, v_tenant, 'member', true)
  ON CONFLICT DO NOTHING;
  RETURN NEW;
END;
$function$;

-- ===== backup_health(integer) | prosecdef=True | proconfig=search_path=public, pg_temp | acl=postgres=X/postgres , service_role=X/postgres , authenticated=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.backup_health(_max_age_hours integer DEFAULT 26)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare _out jsonb;
begin
  if auth.uid() is not null and not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED' using errcode = '42501';
  end if;
  _out := (
  with last_ok as (
    select r.* from public.backup_runs r where r.status = 'ok' order by r.finished_at desc limit 1
  ), last_any as (
    select r.* from public.backup_runs r order by r.started_at desc limit 1
  ), fails as (
    select count(*) n from public.backup_runs r
     where r.status = 'failed' and r.started_at > now() - interval '48 hours'
  ), ranked as (
    select r.status, row_number() over (order by r.started_at desc) rn
      from public.backup_runs r
  ), consec as (
    select count(*) n from ranked where rn <= 2 and status = 'failed'
  )
  select jsonb_build_object(
    'last_ok_at',        (select finished_at from last_ok),
    'last_ok_sha256',    (select sha256 from last_ok),
    'hours_since_ok',    (select round(extract(epoch from (now() - finished_at))/3600.0, 1) from last_ok),
    'last_status',       (select status from last_any),
    'last_started_at',   (select started_at from last_any),
    'failed_48h',        (select n from fails),
    'consecutive_failed',(select n from consec),
    'stale',             coalesce((select now() - finished_at > make_interval(hours => _max_age_hours) from last_ok), true),
    'failing',           (select n from consec) >= 2,
    'alert',             (coalesce((select now() - finished_at > make_interval(hours => _max_age_hours) from last_ok), true)
                          or (select n from consec) >= 2)
  ));
  return _out;
end;
$function$;

-- ===== cancel_credit_note(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.cancel_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_user uuid;
  v_role text;
  v_cn record;
  v_item record;
  v_wh uuid;
  v_journal_result jsonb;
BEGIN
  PERFORM set_config('app.writer', 'cancel_credit_note', true);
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
  IF v_cn.status = 'cancelled' THEN RAISE EXCEPTION 'Already cancelled'; END IF;

  BEGIN
    IF v_cn.status = 'confirmed' THEN
      SELECT id INTO v_wh FROM public.warehouses
      WHERE tenant_id = v_tenant AND is_active = true ORDER BY created_at ASC LIMIT 1;

      IF v_wh IS NOT NULL THEN
        FOR v_item IN SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = p_credit_note_id LOOP
          UPDATE public.product_stock
          SET quantity = GREATEST(0, quantity - v_item.quantity::int), updated_at = now()
          WHERE product_id = v_item.product_id
            AND warehouse_id = v_wh
            AND tenant_id = v_tenant
            AND COALESCE(variant_id::text, '') = COALESCE(v_item.variant_id::text, '');

          INSERT INTO public.stock_movements (
            product_id, variant_id, from_warehouse_id, movement_type, quantity,
            reference_type, reference_id, tenant_id, created_by, notes
          ) VALUES (
            v_item.product_id, v_item.variant_id, v_wh, 'out', v_item.quantity::int,
            'credit_note_cancel', p_credit_note_id, v_tenant, v_user,
            'Reverse of cancelled credit note'
          );
        END LOOP;
      END IF;

      v_journal_result := public.reverse_journal_for_credit_note(p_credit_note_id);
      IF NOT COALESCE((v_journal_result->>'success')::boolean, false) THEN
        RAISE EXCEPTION 'REVERSAL_FAILED: %', v_journal_result::text USING ERRCODE = 'P0001';
      END IF;
    END IF;

    UPDATE public.credit_notes SET status = 'cancelled', updated_at = now()
    WHERE id = p_credit_note_id;
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, 'credit_note', p_credit_note_id, 'cancel_credit_note', SQLERRM);
    RETURN jsonb_build_object('success', false, 'error', 'CANCEL_FAILED',
      'message', SQLERRM, 'sqlstate', SQLSTATE, 'journal', v_journal_result);
  END;

  RETURN jsonb_build_object(
    'success', true,
    'credit_note_id', p_credit_note_id,
    'journal', v_journal_result
  );
END;
$function$;

-- ===== confirm_credit_note(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.confirm_credit_note(p_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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

    v_stock_result := public.reverse_stock_for_credit_note(p_credit_note_id);
    IF NOT COALESCE((v_stock_result->>'success')::boolean, false) THEN
      RAISE EXCEPTION 'STOCK_REVERSAL_FAILED: %', v_stock_result::text USING ERRCODE = 'P0001';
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
$function$;

-- ===== create_journal_for_delivery_note(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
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

  -- تغيير الحزمة (أ): تكلفة صفر مش «نجاح متخطّى» — هي مستند بضاعة خرج بلا تكلفة مبيعات.
  IF _total_cost <= 0 THEN
    -- تعليق بسبب «أساس التكلفة غير مؤكد» — وصف للحالة، مش حكم على البيانات.
    RETURN jsonb_build_object('success', false, 'error', 'COST_BASIS_UNCONFIRMED',
      'detail', jsonb_build_object(
        'delivery_id', _delivery_id,
        'total_cost', _total_cost,
        'state', 'posting_suspended',
        'reason', 'أساس التكلفة غير مؤكد — مش إن الصفر غلط',
        'gap', 'المخطط مبيعرفش يفرّق بين «تكلفة مش محددة» و«صفر صحيح موثق»: products.cost_price افتراضي 0 ومفيش حقل توثيق.',
        'forbidden', 'استخدام تكلفة بديلة لتجاوز التعليق',
        'review_trigger', 'سياسة معتمدة ومصدر تكلفة موثوق · أو أول مستند حقيقي يتعطل بالحالة دي · أو قبل الإقفال النهائي — أيهم أول',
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

-- ===== create_journal_for_goods_receipt(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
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
        'reason', 'أساس التكلفة غير مؤكد — مش إن الصفر غلط',
        'gap', 'نفس فجوة التسليم: goods_receipt_items.unit_cost مالوش حقل توثيق بيفرّق «مش محدد» عن «صفر موثق».',
        'forbidden', 'استخدام تكلفة بديلة لتجاوز التعليق',
        'review_trigger', 'سياسة معتمدة ومصدر تكلفة موثوق · أو أول مستند حقيقي يتعطل بالحالة دي · أو قبل الإقفال النهائي — أيهم أول',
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

-- ===== ensure_credit_note_posting_accounts() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.ensure_credit_note_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_acct_id uuid;
BEGIN
  v_tenant := public.get_current_tenant();
  IF v_tenant IS NULL THEN RAISE EXCEPTION 'No tenant'; END IF;

  -- Sales Returns account (contra-revenue)
  SELECT id INTO v_acct_id FROM public.chart_of_accounts
  WHERE tenant_id = v_tenant AND code = '4100' LIMIT 1;

  IF v_acct_id IS NULL THEN
    INSERT INTO public.chart_of_accounts (code, name, name_en, account_type, normal_balance, tenant_id, description)
    VALUES ('4100', 'مرتجعات المبيعات', 'Sales Returns', 'revenue', 'debit', v_tenant, 'حساب عكسي للإيرادات يخصم من المبيعات')
    RETURNING id INTO v_acct_id;
  END IF;

  INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
  VALUES (v_tenant, 'SALES_RETURNS', v_acct_id, 'مرتجعات المبيعات')
  ON CONFLICT (tenant_id, posting_key) DO UPDATE SET account_id = EXCLUDED.account_id, updated_at = now();

  RETURN jsonb_build_object('success', true, 'sales_returns_account_id', v_acct_id);
END;
$function$;

-- ===== ensure_logistics_posting_accounts() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  -- Definitions: (posting_key, code, arabic_name, account_type, normal_balance)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR',             '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    -- Skip if already mapped
    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    -- Try find existing account by code
    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    -- Create if missing
    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    -- Map it
    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END
$function$;

-- ===== get_ar_aging_mv() | prosecdef=True | proconfig=search_path=public, extensions | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=SETOF mv_ar_aging =====
CREATE OR REPLACE FUNCTION public.get_ar_aging_mv()
 RETURNS SETOF mv_ar_aging
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return query select * from public._money_impl_get_ar_aging_mv();
end; $function$;

-- ===== get_current_tenant() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=uuid =====
CREATE OR REPLACE FUNCTION public.get_current_tenant()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_tenant uuid;
begin
  if auth.uid() is not null and not public.is_active_member(auth.uid()) then
    raise exception 'ACCOUNT_INACTIVE' using errcode = '42501',
      hint = 'الحساب موقوف. راجع مدير النظام.';
  end if;

  -- anonymous requests keep the previous behaviour: no context, no rows, no error
  if auth.uid() is null then
    return null;
  end if;

  select ut.tenant_id into v_tenant
  from public.user_tenants ut
  where ut.user_id = auth.uid() and ut.is_default = true
  limit 1;

  if v_tenant is null then
    raise exception 'NO_TENANT_CONTEXT' using errcode = '42501',
      hint = 'لا توجد عضوية شركة لهذا الحساب.';
  end if;

  return v_tenant;
end
$function$;

-- ===== get_customer_balance_at(uuid,timestamp with time zone) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=numeric =====
CREATE OR REPLACE FUNCTION public.get_customer_balance_at(_customer_id uuid, _at timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return public._money_impl_get_customer_balance_at(_customer_id, _at);
end; $function$;

-- ===== get_customer_stats() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.get_customer_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('customers') then
    raise exception 'مش من حقك تشوف مبالغ العملاء' using errcode = '42501';
  end if;
  return public._money_impl_get_customer_stats();
end; $function$;

-- ===== get_dashboard_overview() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.get_dashboard_overview()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_can boolean;
  v_payload jsonb;
BEGIN
  -- NAZRA-MONEY-GATE:v1
  -- اللوحة مش بترفض: مين مالوش سماح على مبالغ اللوحة بياخد الأعداد بس.
  -- الرفض الصريح (M-01 / M-02 / تعارض الأدوار) لسه بيرمي من can_view_money قبل أي قراءة.
  v_can := private.can_view_money('dashboard');
  v_payload := public._money_impl_get_dashboard_overview();
  IF v_can THEN
    RETURN v_payload;
  END IF;
  -- بلا سماح: الرد بيتبني من قايمة سماح صريحة (allowlist) للحقول الآمنة.
  -- أي مفتاح جديد يدخل رد الدالة الداخلية في المستقبل بيتحجب تلقائيًا لحد ما
  -- يتضاف للقايمة دي — مش العكس.
  -- مفتاح في الرد مش في القايمة ومش معروف كمفتاح مبلغ: بيتحجب (فشل مغلق) وبيبان
  -- في اللوج بدل ما يختفي ساكت.
  IF EXISTS (
    SELECT 1 FROM jsonb_object_keys(v_payload) AS k
    WHERE k NOT IN ('customers_count','products_count','invoices_count','quotations_count',
                    'current_period_invoices','previous_period_invoices','pending_approvals','error')
      AND NOT EXISTS (
        SELECT 1 FROM unnest(private.money_field_real('dashboard')) AS r
        WHERE r = k OR r LIKE k || '.%')
  ) THEN
    RAISE NOTICE 'GATE_DASHBOARD_UNKNOWN_KEY: مفتاح/مفاتيح في رد اللوحة مش في القايمة الصريحة ومش معروفة كمفتاح مبلغ — اتحجبت، راجعها قبل ما تتضاف';
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'customers_count',          v_payload->'customers_count',
    'products_count',           v_payload->'products_count',
    'invoices_count',           v_payload->'invoices_count',
    'quotations_count',         v_payload->'quotations_count',
    'current_period_invoices',  v_payload->'current_period_invoices',
    'previous_period_invoices', v_payload->'previous_period_invoices',
    'pending_approvals',        v_payload->'pending_approvals',
    'error',                    v_payload->'error'
  )) || jsonb_build_object('money_restricted', true);
END; $function$;

-- ===== get_supplier_aging(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.get_supplier_aging(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_aging(_supplier_id);
end; $function$;

-- ===== get_supplier_chart_data(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.get_supplier_chart_data(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_chart_data(_supplier_id);
end; $function$;

-- ===== get_supplier_financial_summary(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.get_supplier_financial_summary(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_financial_summary(_supplier_id);
end; $function$;

-- ===== get_supplier_health_score(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.get_supplier_health_score(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return public._money_impl_get_supplier_health_score(_supplier_id);
end; $function$;

-- ===== get_supplier_statement(uuid,date,date) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text) =====
CREATE OR REPLACE FUNCTION public.get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  -- NAZRA-MONEY-GATE:v1
  if not private.can_view_money('suppliers') then
    raise exception 'مش من حقك تشوف مبالغ الموردين' using errcode = '42501';
  end if;
  return query
    select s.entry_date, s.entry_type, s.reference, s.debit, s.credit, s.running_balance, s.status
      from public._money_impl_get_supplier_statement(_supplier_id, _date_from, _date_to) s;
end; $function$;

-- ===== get_user_limits(uuid) | prosecdef=True | proconfig=search_path=public, pg_temp | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.get_user_limits(_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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
  v_suspended timestamptz;
  v_eff_inv numeric;
  v_eff_cred numeric;
  v_eff_disc numeric;
begin
  -- Guard, explicit and in this order:
  --   (a) server path: the request carries the service role -> the caller picks the target user;
  --   (b) no session at all -> AUTH_REQUIRED, refused outright (not "anonymous, so allow");
  --   (c) signed-in caller -> admin only, and the tenant must be known.
  -- A ceiling read takes a user id, so it is an admin read: a normal account cannot ask for
  -- anyone's ceilings, its own included. A user's own row stays reachable through the table's
  -- RLS policy (ulo_select_self_or_admin) if a "my ceilings" view is ever built.
  -- current_user is NOT usable for (a): inside a security definer function it is the function
  -- owner, not the caller, so the check would always answer "owner".
  if public.ulim_is_service_call() then
    v_tenant := public.get_current_tenant();
  else
    if v_actor is null then
      raise exception 'AUTH_REQUIRED' using errcode = '42501';
    end if;
    if not public.has_role(v_actor, 'admin'::public.app_role) then
      raise exception 'PERMISSION_DENIED' using errcode = '42501';
    end if;
    v_tenant := public.get_current_tenant();
    if v_tenant is null then
      raise exception 'NO_TENANT' using errcode = '42501';
    end if;
  end if;

  -- No tenant, no answer. A call with no user identity (a service-key call with no subject) has no
  -- tenant to read against, and the filter on the three reads below used to be dropped for it, so it
  -- returned whichever row for this user came back first -- possibly another tenant's (measured: a
  -- service call read 100, the other tenant's row, while the row that applied was 2000). Refused.
  if v_tenant is null then
    raise exception 'AMBIGUOUS_TENANT: this call carries no tenant, so no limit row can be chosen for user %; a server call has to carry the user identity it reads for',
      _user_id using errcode = '22023';
  end if;

  select custom_role_id into v_role_id
  from public.user_roles
  where user_id = _user_id and tenant_id = v_tenant
  order by created_at desc limit 1;

  if v_role_id is not null then
    select max_invoice_amount, max_credit_limit, max_discount_percentage
      into v_role_inv, v_role_cred, v_role_disc
    from public.role_limits
    where role_id = v_role_id and tenant_id = v_tenant
    limit 1;
  end if;

  select max_invoice_amount, max_credit_limit, max_discount_percentage, suspended_at
    into v_o_inv, v_o_cred, v_o_disc, v_suspended
  from public.user_limit_overrides
  where user_id = _user_id and tenant_id = v_tenant
  limit 1;
  -- a kept-but-cleared row (all three NULL) is not an override
  v_has := found and (v_o_inv is not null or v_o_cred is not null or v_o_disc is not null);

  -- the same function the checker uses, so what is shown is what is enforced
  v_eff_inv  := public.ulim_effective(v_o_inv,  v_role_inv);
  v_eff_cred := public.ulim_effective(v_o_cred, v_role_cred);
  v_eff_disc := public.ulim_effective(v_o_disc, v_role_disc);

  return jsonb_build_object(
    'user_id', _user_id,
    'has_override', v_has,
    'suspended', v_suspended is not null,
    -- blocked is the effective ceiling being 0, from either side: an override of 0 and a role
    -- ceiling of 0 both block every value above zero
    -- to check_financial_limit, and a kept-but-cleared row inherits (state 'limited'/'unlimited',
    -- never 'blocked').
    'invoice', jsonb_build_object('override', v_o_inv,  'role', v_role_inv,
                                  'effective', v_eff_inv,
                                  'state', public.ulim_state(v_o_inv,  v_role_inv),
                                  'blocked', public.ulim_state(v_o_inv,  v_role_inv) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_inv,  v_role_inv) = 'unlimited'),
    'credit',  jsonb_build_object('override', v_o_cred, 'role', v_role_cred,
                                  'effective', v_eff_cred,
                                  'state', public.ulim_state(v_o_cred, v_role_cred),
                                  'blocked', public.ulim_state(v_o_cred, v_role_cred) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_cred, v_role_cred) = 'unlimited'),
    'discount',jsonb_build_object('override', v_o_disc, 'role', v_role_disc,
                                  'effective', v_eff_disc,
                                  'state', public.ulim_state(v_o_disc, v_role_disc),
                                  'blocked', public.ulim_state(v_o_disc, v_role_disc) = 'blocked',
                                  'unlimited', public.ulim_state(v_o_disc, v_role_disc) = 'unlimited')
  );
end;
$function$;

-- ===== handle_new_user() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  tid uuid;
  tname text;
  tslug text;
  created_tenant boolean := false;
  v_owner boolean;
BEGIN
  tname := COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1));
  tslug := lower(regexp_replace(tname, '[^a-zA-Z0-9]+', '-', 'g')) || '-' || substr(NEW.id::text, 1, 8);
  INSERT INTO public.profiles (id, full_name) VALUES (NEW.id, tname) ON CONFLICT (id) DO NOTHING;

  SELECT ut.tenant_id INTO tid FROM public.user_tenants ut WHERE ut.user_id = NEW.id AND ut.is_default LIMIT 1;
  IF tid IS NULL THEN
    INSERT INTO public.tenants (name, slug) VALUES (tname, tslug) RETURNING id INTO tid;
    INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default) VALUES (NEW.id, tid, 'owner', true);
    created_tenant := true;
  END IF;

  v_owner := created_tenant OR EXISTS (
    SELECT 1 FROM public.user_tenants ut
     WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
  );

  PERFORM public.assign_new_user_role(NEW.id, tid, v_owner);
  RETURN NEW;
END;
$function$;

-- ===== has_role(uuid,app_role) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=boolean =====
CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role app_role)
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
      AND tenant_id = public.get_current_tenant()
  );
$function$;

-- ===== has_role(uuid,app_role,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=boolean =====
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

-- ===== is_tenant_member(uuid,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=boolean =====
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

-- ===== nz_app_record_denial(text,text,text,text,uuid,text,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=uuid =====
CREATE OR REPLACE FUNCTION public.nz_app_record_denial(p_sqlstate text, p_table text DEFAULT NULL::text, p_operation text DEFAULT NULL::text, p_message text DEFAULT NULL::text, p_actor uuid DEFAULT NULL::uuid, p_correlation_id text DEFAULT NULL::text, p_tenant_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 v_id uuid;
 v_tenant uuid;
begin
 if p_sqlstate is null or char_length(p_sqlstate) = 0 then
 raise exception 'DENIAL_SQLSTATE_REQUIRED' using errcode = '22023';
 end if;

 -- The company the caller named explicitly (edge functions read it from the verified
 -- token), else the company of the session. When neither resolves, the row says so.
 v_tenant := coalesce(p_tenant_id, public.get_current_tenant());

 insert into public.app_denial_log (
 tenant_id, tenant_unresolved, actor, sqlstate, table_name, operation, message, correlation_id
 ) values (
 v_tenant,
 v_tenant is null,
 coalesce(auth.uid(), p_actor),
 left(p_sqlstate, 12),
 left(p_table, 63),
 left(p_operation, 16),
 left(p_message, 500),
 left(p_correlation_id, 128)
 ) returning id into v_id;

 return v_id;
end;
$function$;

-- ===== nz_dispatch_events(integer) | prosecdef=True | proconfig=search_path=public, pg_temp | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.nz_dispatch_events(_batch integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  _ev record;
  _ok int := 0;
  _fail int := 0;
  _res jsonb;
  _admin record;
begin
  for _ev in select * from public.claim_pending_events(_batch) loop
    begin
      if _ev.event_type = 'invoice.approved' then
        _res := public.create_journal_for_invoice(_ev.aggregate_id);
        -- notify only when this event actually posted something: a replayed backlog event returns
        -- skipped/journal_exists, and a two-day-old "invoice approved" notification is noise.
        if coalesce((_res->>'skipped')::boolean, false) = false
           and _ev.created_at > now() - interval '1 hour' then
          insert into public.notifications (tenant_id, user_id, title, message, type, link)
          select _ev.tenant_id, (_ev.payload->>'created_by')::uuid, 'فاتورة معتمدة',
                 'الفاتورة ' || coalesce(_ev.payload->>'invoice_number','') || ' اعتُمدت',
                 'success', '/invoices/' || _ev.aggregate_id::text
           where (_ev.payload->>'created_by') is not null;
        end if;

      elsif _ev.event_type = 'payment.received' then
        _res := public.create_journal_for_payment(_ev.aggregate_id);

      elsif _ev.event_type = 'expense.approved' then
        _res := public.create_journal_for_expense(_ev.aggregate_id);
        if coalesce((_res->>'skipped')::boolean, false) = false
           and _ev.created_at > now() - interval '1 hour' then
          insert into public.notifications (tenant_id, user_id, title, message, type)
          select _ev.tenant_id, (_ev.payload->>'created_by')::uuid, 'مصروف معتمد',
                 'المصروف ' || coalesce(_ev.payload->>'expense_number','') || ' اعتُمد',
                 'info'
           where (_ev.payload->>'created_by') is not null;
        end if;

      elsif _ev.event_type = 'customer.credit_exceeded' then
        if _ev.created_at > now() - interval '1 hour' then
          for _admin in
            select ur.user_id from public.user_roles ur
             where ur.role = 'admin' and ur.tenant_id = _ev.tenant_id
          loop
            insert into public.notifications (tenant_id, user_id, title, message, type, link)
            values (_ev.tenant_id, _admin.user_id, 'تجاوز حد الائتمان',
                    'العميل تجاوز حد الائتمان المسموح', 'warning', '/customers');
          end loop;
        end if;
        _res := jsonb_build_object('success', true);

      elsif _ev.event_type = 'stock.depleted' then
        if _ev.created_at > now() - interval '1 hour' then
        for _admin in
          select ur.user_id from public.user_roles ur
           where ur.role = 'admin' and ur.tenant_id = _ev.tenant_id
        loop
          insert into public.notifications (tenant_id, user_id, title, message, type, link)
          values (_ev.tenant_id, _admin.user_id, 'نفاد مخزون',
                  'صنف وصل للحد الأدنى', 'warning', '/products');
        end loop;
        end if;
        _res := jsonb_build_object('success', true);

      else
        _res := jsonb_build_object('success', true, 'skipped', true, 'reason', 'unknown_type');
      end if;

      if _res is not null and (_res->>'success') = 'false' then
        perform public.mark_event_processed(_ev.id, 'failed', coalesce(_res->>'error','unknown'));
        _fail := _fail + 1;
      else
        perform public.mark_event_processed(_ev.id, 'processed');
        _ok := _ok + 1;
      end if;

    exception when others then
      -- one bad event must not kill the batch
      perform public.mark_event_processed(_ev.id, 'failed', sqlerrm);
      _fail := _fail + 1;
    end;
  end loop;

  return jsonb_build_object('processed', _ok, 'failed', _fail, 'at', now());
end;
$function$;

-- ===== prevent_posted_journal_mutation() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
CREATE OR REPLACE FUNCTION public.prevent_posted_journal_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _d numeric;
  _c numeric;
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF COALESCE(OLD.is_posted, false) THEN
      RAISE EXCEPTION 'لا يمكن حذف قيد مرحّل. استخدم قيد عكسي بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF COALESCE(OLD.is_posted, false) THEN
    IF (NEW.journal_date IS DISTINCT FROM OLD.journal_date)
       OR (NEW.fiscal_period_id IS DISTINCT FROM OLD.fiscal_period_id)
       OR (NEW.source_type IS DISTINCT FROM OLD.source_type)
       OR (NEW.source_id IS DISTINCT FROM OLD.source_id)
       OR (NEW.is_posted IS DISTINCT FROM OLD.is_posted)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل قيد مرحّل. الحقول الحساسة محمية.'
        USING ERRCODE = 'check_violation';
    END IF;

    -- المجاميع مش حقل حر: التغيير مسموح فقط لما يكون إعادة حساب مطابقة لمجموع السطور.
    -- المسار الموثّق للتصحيح هو public.nz_recompute_journal_totals (بيلوج).
    IF (NEW.total_debit IS DISTINCT FROM OLD.total_debit)
       OR (NEW.total_credit IS DISTINCT FROM OLD.total_credit)
    THEN
      SELECT COALESCE(SUM(debit_amount), 0), COALESCE(SUM(credit_amount), 0)
        INTO _d, _c
        FROM public.journal_entries
       WHERE journal_id = NEW.id;

      IF COALESCE(NEW.total_debit, 0) IS DISTINCT FROM _d
         OR COALESCE(NEW.total_credit, 0) IS DISTINCT FROM _c THEN
        RAISE EXCEPTION 'JOURNAL_TOTALS_MISMATCH: مجاميع القيد المرحّل لازم تساوي مجموع سطوره — مدين % / % · دائن % / %',
          COALESCE(NEW.total_debit,0), _d, COALESCE(NEW.total_credit,0), _c
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== prevent_posted_payment_mutation() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
CREATE OR REPLACE FUNCTION public.prevent_posted_payment_mutation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public._has_posted_journal('payment', OLD.id, OLD.tenant_id) THEN
      RAISE EXCEPTION 'لا يمكن حذف دفعة مرحّلة محاسبياً. أنشئ دفعة استرداد عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF public._has_posted_journal('payment', NEW.id, NEW.tenant_id) THEN
    IF (NEW.amount IS DISTINCT FROM OLD.amount)
       OR (NEW.customer_id IS DISTINCT FROM OLD.customer_id)
       OR (NEW.invoice_id IS DISTINCT FROM OLD.invoice_id)
       OR (NEW.payment_method IS DISTINCT FROM OLD.payment_method)
       OR (NEW.payment_date IS DISTINCT FROM OLD.payment_date)
       OR (NEW.cash_register_id IS DISTINCT FROM OLD.cash_register_id)
    THEN
      RAISE EXCEPTION 'لا يمكن تعديل البيانات المالية لدفعة مرحّلة (المبلغ/الطريقة/الخزنة/التاريخ). أنشئ دفعة عكسية بدلاً من ذلك.'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- ===== refresh_mv_dashboard_counts() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=void =====
CREATE OR REPLACE FUNCTION public.refresh_mv_dashboard_counts()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_dirty boolean;
  v_stale boolean;
begin
  -- الأعداد المخزّنة في الـMV تُقارن بالأعداد الحقيقية؛ التحديث يحدث فقط عند اختلاف.
  select exists (
    select 1 from public.tenants t
    where (select count(*) from public.customers  c where c.tenant_id = t.id) <> coalesce((select m.customers_count  from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.products   p where p.tenant_id = t.id) <> coalesce((select m.products_count   from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.invoices   i where i.tenant_id = t.id) <> coalesce((select m.invoices_count   from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
       or (select count(*) from public.quotations q where q.tenant_id = t.id) <> coalesce((select m.quotations_count from public.mv_dashboard_counts m where m.tenant_id = t.id), -1)
  ) into v_dirty;

  -- شبكة الأمان: آخر تحديث ناجح أقدم من ساعة، أو لا توجد صفوف أصلًا.
  select coalesce(max(m.refreshed_at), 'epoch'::timestamptz) < now() - interval '1 hour'
  into v_stale
  from public.mv_dashboard_counts m;

  if not v_dirty and not v_stale then
    return;
  end if;

  begin
    refresh materialized view concurrently public.mv_dashboard_counts;
  exception when others then
    refresh materialized view public.mv_dashboard_counts;
  end;
end;
$function$;

-- ===== resolve_posting_account(uuid,text) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=uuid =====
CREATE OR REPLACE FUNCTION public.resolve_posting_account(_tenant_id uuid, _posting_key text)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  _acct uuid;
begin
  select account_id into _acct
    from public.posting_account_map
   where tenant_id = _tenant_id
     and posting_key = _posting_key
   limit 1;

  if _acct is null then
    raise exception 'POSTING_ACCOUNT_MISSING: key % is not mapped for tenant %', _posting_key, _tenant_id
      using errcode = 'P0001',
            hint = 'add the row to posting_account_map for this tenant; never post to a null account';
  end if;

  return _acct;
end;
$function$;

-- ===== reverse_journal_for_credit_note(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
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

-- ===== reverse_stock_for_credit_note(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.reverse_stock_for_credit_note(_credit_note_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _cn RECORD;
  _item RECORD;
  _wh uuid;
  _count int := 0;
  _qty int;
  _mv uuid;
BEGIN
  PERFORM set_config('app.writer', 'reverse_stock_for_credit_note', true);

  SELECT * INTO _cn FROM public.credit_notes WHERE id = _credit_note_id;
  IF _cn.id IS NULL THEN RETURN jsonb_build_object('success', false, 'error', 'not_found'); END IF;

  -- تغيير الحزمة (أ): حد الشركة. لو فيه هوية مستخدم لازم تطابق شركة الإشعار.
  IF auth.uid() IS NOT NULL AND _cn.tenant_id IS DISTINCT FROM public.get_current_tenant() THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: credit_note % مش تابع لشركة المنادي', _credit_note_id
      USING ERRCODE = '42501';
  END IF;

  SELECT id INTO _wh FROM public.warehouses
  WHERE tenant_id = _cn.tenant_id AND is_active = true
  ORDER BY created_at ASC LIMIT 1;

  IF _wh IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'no_warehouse_for_tenant');
  END IF;

  FOR _item IN
    SELECT product_id, variant_id, quantity FROM public.credit_note_items WHERE credit_note_id = _credit_note_id
  LOOP
    _qty := _item.quantity::int;
    -- تغيير الحزمة (أ): كمية غير صالحة مش بتتخطّى بصمت
    IF _qty IS NULL OR _qty <= 0 THEN
      RETURN jsonb_build_object('success', false, 'error', 'INVALID_QUANTITY',
        'product_id', _item.product_id, 'quantity', _item.quantity);
    END IF;

    INSERT INTO public.product_stock (product_id, variant_id, warehouse_id, quantity, tenant_id)
    VALUES (_item.product_id, _item.variant_id, _wh, _qty, _cn.tenant_id)
    ON CONFLICT (product_id, COALESCE(variant_id, '00000000-0000-0000-0000-000000000000'::uuid), warehouse_id)
    DO UPDATE SET quantity = public.product_stock.quantity + EXCLUDED.quantity, updated_at = now();

    -- تغيير الحزمة (أ): مفيش EXCEPTION WHEN OTHERS حوالين الحركة. الكمية والحركة مع بعض أو ولا حاجة.
    INSERT INTO public.stock_movements (tenant_id, product_id, variant_id, to_warehouse_id, movement_type, quantity, reference_type, reference_id, notes, created_by)
    VALUES (_cn.tenant_id, _item.product_id, _item.variant_id, _wh, 'in', _qty, 'credit_note', _credit_note_id,
            'مرتجع رقم: ' || _cn.credit_note_number, auth.uid())
    RETURNING id INTO _mv;

    IF _mv IS NULL THEN
      RAISE EXCEPTION 'MOVEMENT_NOT_RECORDED: حركة المخزون مااتسجلتش للمنتج %', _item.product_id
        USING ERRCODE = 'P0001';
    END IF;

    _count := _count + 1;
  END LOOP;

  RETURN jsonb_build_object('success', true, 'items_returned', _count, 'warehouse_id', _wh);
END;
$function$;

-- ===== save_invoice_with_items(uuid,jsonb,jsonb) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=uuid =====
CREATE OR REPLACE FUNCTION public.save_invoice_with_items(p_id uuid, p_header jsonb, p_items jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_id     uuid;
  v_tenant uuid := public.get_current_tenant();
  v_action text := CASE WHEN p_id IS NULL THEN 'create' ELSE 'edit' END;
  v_stored_status text;
  v_stored_method payment_method;
  v_status document_status;
  v_method       payment_method;
  v_total        numeric;
  v_customer     uuid;
  v_paid         numeric := 0;
  -- v_pay_status is no longer used: payment_status is not written by this function any more.
  v_has_payments boolean := false;
  v_register     uuid;
  v_reg_count    int;
  v_existing_reg uuid;
  v_payment_id   uuid;
  v_inv_number   text;
BEGIN
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'No tenant context';
  END IF;

  IF NOT public.check_section_permission(auth.uid(), 'invoices', v_action) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT status::text, payment_method INTO v_stored_status, v_stored_method
      FROM public.invoices WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Invoice not found or access denied'; END IF;
    IF v_stored_status IN ('completed','cancelled') OR private.has_posted_journal('invoice', p_id) THEN
      RAISE EXCEPTION 'POSTED_DOCUMENT_FROZEN: invoices % is %', p_id, v_stored_status USING ERRCODE = 'check_violation';
    END IF;
  END IF;

  -- a payment locks the method: a cash invoice with a receipt cannot become a deferred one
  IF p_id IS NOT NULL THEN
    SELECT EXISTS (SELECT 1 FROM public.payments WHERE invoice_id = p_id AND tenant_id = v_tenant)
      INTO v_has_payments;
    IF v_has_payments
       AND p_header ? 'payment_method'
       AND NULLIF(p_header->>'payment_method','') IS NOT NULL
       AND (p_header->>'payment_method')::payment_method IS DISTINCT FROM v_stored_method THEN
      RAISE EXCEPTION 'PAYMENT_METHOD_LOCKED: invoice % has payments, the payment method cannot change', p_id
        USING ERRCODE = 'check_violation';
    END IF;
    -- the drawer of a receipt is fixed once it exists
    IF v_has_payments AND p_header ? 'cash_register_id'
       AND NULLIF(p_header->>'cash_register_id','') IS NOT NULL THEN
      SELECT p.cash_register_id INTO v_existing_reg
        FROM public.payments p
       WHERE p.invoice_id = p_id AND p.tenant_id = v_tenant AND p.cash_register_id IS NOT NULL
       LIMIT 1;
      IF v_existing_reg IS NOT NULL
         AND (p_header->>'cash_register_id')::uuid IS DISTINCT FROM v_existing_reg THEN
        RAISE EXCEPTION 'PAYMENT_REGISTER_LOCKED: invoice % already has a receipt in another register', p_id
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
  END IF;

  -- header field policy (equal-or-reject; observe phase ignores and logs)
  v_status := CASE WHEN p_header->>'status' IN ('draft','pending') THEN (p_header->>'status')::document_status ELSE NULL END;
  PERFORM private.enforce_field('save_invoice_with_items','status', p_header->>'status',
            CASE WHEN p_header->>'status' IN ('draft','pending') THEN p_header->>'status' ELSE COALESCE(v_stored_status,'draft') END, v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','payment_status', p_header->>'payment_status', COALESCE((SELECT payment_status::text FROM public.invoices WHERE id=p_id),'pending'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','paid_amount', p_header->>'paid_amount', COALESCE((SELECT paid_amount::text FROM public.invoices WHERE id=p_id),'0'), v_tenant, p_id);
  PERFORM private.enforce_field('save_invoice_with_items','created_by', NULLIF(p_header->>'created_by',''), COALESCE((SELECT created_by::text FROM public.invoices WHERE id=p_id), auth.uid()::text), v_tenant, p_id);
  PERFORM private.log_totals_mismatch('save_invoice_with_items', p_header, p_items, v_tenant, p_id);

  IF p_id IS NULL THEN
    v_method   := COALESCE((p_header->>'payment_method')::payment_method, 'cash'::payment_method);
    v_total    := COALESCE((p_header->>'total_amount')::numeric, 0);
    v_customer := (p_header->>'customer_id')::uuid;
    -- cash is collected at the counter: the invoice is created already paid and the
    -- receipt row is written in the same transaction. Full amount only; a partial
    -- cash payment is recorded later from the payments screen.
    IF v_method = 'cash' AND v_total > 0 THEN
      v_paid := v_total;
    END IF;

    INSERT INTO public.invoices (
      invoice_number, order_id, customer_id, status, payment_method,
      subtotal, discount_amount, tax_amount, total_amount, due_date,
      notes, created_by, tenant_id, approval_status
    ) VALUES (
      COALESCE(p_header->>'invoice_number',
               'INV-' || to_char(now(),'YYYYMMDD') || '-' || substr(gen_random_uuid()::text,1,6)),
      NULLIF(p_header->>'order_id','')::uuid,
      (p_header->>'customer_id')::uuid,
      COALESCE(v_status, 'draft'::document_status),
      -- payment_status is not written here any more: the column keeps its own default ('pending')
      -- and part 7 of the package recomputes the row right after this INSERT.
      v_method,
      COALESCE((p_header->>'subtotal')::numeric, 0),
      COALESCE((p_header->>'discount_amount')::numeric, 0),
      COALESCE((p_header->>'tax_amount')::numeric, 0),
      v_total,
      NULLIF(p_header->>'due_date','')::date,
      NULLIF(p_header->>'notes',''),
      auth.uid(),
      v_tenant,
      'draft'
    )
    RETURNING id, invoice_number INTO v_id, v_inv_number;

    IF v_paid > 0 THEN
      -- which drawer took the money: the header may name one, otherwise a company with a
      -- single active register gets it automatically, and more than one is refused
      v_register := NULLIF(p_header->>'cash_register_id','')::uuid;
      IF v_register IS NULL THEN
        SELECT count(*) INTO v_reg_count
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active;
        IF v_reg_count = 0 THEN
          RAISE EXCEPTION 'NO_CASH_REGISTER: مفيش خزنة نشطة لتسجيل التحصيل النقدي'
            USING ERRCODE = 'check_violation';
        ELSIF v_reg_count > 1 THEN
          RAISE EXCEPTION 'CASH_REGISTER_REQUIRED: اختر الخزنة'
            USING ERRCODE = 'check_violation';
        END IF;
        SELECT id INTO v_register
          FROM public.cash_registers WHERE tenant_id = v_tenant AND is_active LIMIT 1;
      ELSE
        IF NOT EXISTS (SELECT 1 FROM public.cash_registers r
                        WHERE r.id = v_register AND r.tenant_id = v_tenant AND r.is_active) THEN
          RAISE EXCEPTION 'CASH_REGISTER_INVALID: الخزنة غير موجودة أو موقوفة'
            USING ERRCODE = 'check_violation';
        END IF;
      END IF;

      -- التحصيل النقدي يمر على نفس مسار الدفعات: الدفعة وقيدها وحركة النقد في نفس
      -- المعاملة (_payment_row_and_journal)، وبس على فاتورة معتمدة. الفاتورة المسودة
      -- مالهاش تحصيل تلقائي: الدفعة على مسودة عيب، مش حالة حدّية.
      IF public.is_approved_invoice(
           (SELECT i.status FROM public.invoices i WHERE i.id = v_id),
           (SELECT i.approval_status FROM public.invoices i WHERE i.id = v_id)) THEN
        v_payment_id := (public._payment_row_and_journal(
          v_tenant, v_id, v_paid, 'cash', CURRENT_DATE, NULL,
          'دفعة تلقائية — فاتورة نقدية', v_register
        )->>'payment_id')::uuid;
      END IF;

          END IF;
  ELSE
    UPDATE public.invoices SET
      invoice_number  = COALESCE(p_header->>'invoice_number', invoice_number),
      order_id        = COALESCE(NULLIF(p_header->>'order_id','')::uuid, order_id),
      customer_id     = COALESCE((p_header->>'customer_id')::uuid, customer_id),
      status          = COALESCE(v_status, status),
      payment_method  = COALESCE((p_header->>'payment_method')::payment_method, payment_method),
      subtotal        = COALESCE((p_header->>'subtotal')::numeric, subtotal),
      discount_amount = COALESCE((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount      = COALESCE((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount    = COALESCE((p_header->>'total_amount')::numeric, total_amount),
      -- paid_amount and payment_status are not written here any more: the cash path inserts the
      -- payment row below and trg_sync_invoice_paid_amount recomputes both columns from it.
      due_date        = COALESCE(NULLIF(p_header->>'due_date','')::date, due_date),
      notes           = COALESCE(NULLIF(p_header->>'notes',''), notes),
      updated_at      = now()
    WHERE id = p_id AND tenant_id = v_tenant
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
      RAISE EXCEPTION 'Invoice not found or access denied';
    END IF;

    DELETE FROM public.invoice_items WHERE invoice_id = v_id;
  END IF;

  IF jsonb_typeof(p_items) = 'array' AND jsonb_array_length(p_items) > 0 THEN
    INSERT INTO public.invoice_items (
      invoice_id, product_id, variant_id, quantity, unit_price,
      discount_percentage, total_price, notes, tenant_id
    )
    SELECT
      v_id,
      (it->>'product_id')::uuid,
      NULLIF(it->>'variant_id','')::uuid,
      COALESCE((it->>'quantity')::int, 1),
      COALESCE((it->>'unit_price')::numeric, 0),
      COALESCE((it->>'discount_percentage')::numeric, 0),
      COALESCE((it->>'total_price')::numeric, 0),
      NULLIF(it->>'notes',''),
      v_tenant
    FROM jsonb_array_elements(p_items) it;
  END IF;

  -- الترحيل المحاسبي في نفس الترانساكشن: فاتورة بدون قيد مرفوضة.
  -- الحسابات بتتحل من posting_account_map بمفاتيح، مش بأرقام مكتوبة هنا.
  -- التكرار ممنوع: post_document_atomic بيرجع القيد الموجود لنفس (المستأجر، المستند، الحدث).
  IF EXISTS (
    SELECT 1 FROM public.invoices i
     WHERE i.id = v_id
       AND public.is_approved_invoice(i.status, i.approval_status)
  ) THEN
    BEGIN
      PERFORM public.post_document_atomic(
        'invoice.approved',
        'invoice',
        v_id,
        jsonb_build_object(
          'tenant_id', v_tenant,
          'journal_date', (SELECT i.created_at::date FROM public.invoices i WHERE i.id = v_id),
          'description', 'فاتورة مبيعات رقم ' || COALESCE(v_inv_number, v_id::text),
          'lines', (
            SELECT jsonb_build_array(
                     jsonb_build_object('account_code', 'AR',             'side', 'debit',  'amount', COALESCE(i.total_amount,0),    'memo', 'ذمم العملاء — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'REVENUE',        'side', 'credit', 'amount', COALESCE(i.subtotal,0),        'memo', 'إيراد مبيعات — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'VAT_PAYABLE',    'side', 'credit', 'amount', COALESCE(i.tax_amount,0),      'memo', 'ضريبة القيمة المضافة — ' || i.invoice_number),
                     jsonb_build_object('account_code', 'SALES_DISCOUNT', 'side', 'debit',  'amount', COALESCE(i.discount_amount,0), 'memo', 'خصم مسموح به — ' || i.invoice_number)
                   )
              FROM public.invoices i WHERE i.id = v_id
          )
        )
      );
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'INVOICE_NOT_POSTED: الفاتورة لم تُحفظ — تعذّر ترحيل القيد المحاسبي. % (%)', SQLERRM, SQLSTATE
        USING ERRCODE = 'check_violation';
    END;
  END IF;

  RETURN v_id;
END $function$;

-- ===== save_role_section_permissions(uuid,jsonb) | prosecdef=True | proconfig=search_path=public, pg_temp | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.save_role_section_permissions(_role_id uuid, _changes jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_tenant uuid;
  v_role_tenant uuid;
  v_section text;
  v_flags jsonb;
  v_before jsonb;
  v_after jsonb;
  v_changed int := 0;
begin
  if not public.has_role(auth.uid(), 'admin'::public.app_role) then
    raise exception 'PERMISSION_DENIED';
  end if;

  v_tenant := public.get_current_tenant();
  if v_tenant is null then
    raise exception 'NO_TENANT';
  end if;

  select tenant_id into v_role_tenant from public.custom_roles where id = _role_id;
  if v_role_tenant is null or v_role_tenant <> v_tenant then
    raise exception 'ROLE_NOT_IN_TENANT';
  end if;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_before
    from public.role_section_permissions
   where role_id = _role_id;

  for v_section, v_flags in select * from jsonb_each(_changes) loop
    insert into public.role_section_permissions
      (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
    values (
      _role_id, v_section, v_tenant,
      coalesce((v_flags->>'view')::boolean, false),
      coalesce((v_flags->>'create')::boolean, false),
      coalesce((v_flags->>'edit')::boolean, false),
      coalesce((v_flags->>'delete')::boolean, false))
    on conflict (role_id, section) do update set
      tenant_id  = v_tenant,
      can_view   = excluded.can_view,
      can_create = excluded.can_create,
      can_edit   = excluded.can_edit,
      can_delete = excluded.can_delete;

    v_changed := v_changed + 1;
  end loop;

  select coalesce(jsonb_object_agg(section, jsonb_build_object(
           'view', can_view, 'create', can_create, 'edit', can_edit, 'delete', can_delete)), '{}'::jsonb)
    into v_after
    from public.role_section_permissions
   where role_id = _role_id;

  insert into public.activity_logs (tenant_id, user_id, action, entity_type, entity_id, entity_name, old_values, new_values)
  values (v_tenant, auth.uid(), 'role_permissions.update', 'custom_role', _role_id::text,
          (select name from public.custom_roles where id = _role_id), v_before, v_after);

  return jsonb_build_object('ok', true, 'changed', v_changed);
end;
$function$;

-- ===== save_user_limits(uuid,jsonb) | prosecdef=True | proconfig=search_path=public, pg_temp | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public.save_user_limits(_user_id uuid, _limits jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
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
  v_suspended timestamptz;
begin
  -- Guard: a write must be attributable to a real signed-in admin, because v_actor is what the
  -- audit_trail rows name. No session -> AUTH_REQUIRED. There is deliberately no service-role
  -- write path here: a server job would leave the audit trail with no human actor. If the server
  -- ever needs to write limits, that is a decision to take first, not a silent branch.
  if v_actor is null then
    raise exception 'AUTH_REQUIRED' using errcode = '42501';
  end if;
  if not public.has_role(v_actor, 'admin'::public.app_role) then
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

  -- Serialise two admins saving the same user. Without this, SELECT ... FOR UPDATE locks nothing
  -- when the row does not exist yet: both transactions insert, and the audit row of the one that
  -- loses says INSERT with before = null over a row that was already there. The audit trail is the
  -- deliverable here, so the row has to be true.
  -- The key is the pair, not a constant: the table name as a namespace, then tenant and user, so two
  -- different users never wait on each other and this cannot collide with another feature's lock.
  -- One lock per save, released at commit.
  perform pg_advisory_xact_lock(
    hashtextextended('user_limit_overrides:' || v_tenant::text || ':' || _user_id::text, 0)
  );

  select * into v_old from public.user_limit_overrides
  where tenant_id = v_tenant and user_id = _user_id for update;
  v_existed := found;

  v_after_inv  := case when v_existed then v_old.max_invoice_amount end;
  v_after_cred := case when v_existed then v_old.max_credit_limit end;
  v_after_disc := case when v_existed then v_old.max_discount_percentage end;
  v_suspended  := case when v_existed then v_old.suspended_at end;

  -- Any key outside the four keys this file's contract documents is refused, not skipped. Until
  -- 2026-12-08 the loop below ignored it silently, so a caller that sent 'invoices' or 'creditLimit'
  -- got a success with nothing written for that key. Refusing is the right behaviour: the caller
  -- learns which key it sent instead of getting a silent no-op.
  -- 'suspended' was left out of this list when the rejection was added on 2026-12-08. That was a bug
  -- of ours, not a design: the contract above documents "suspended", the panel sends it, and the
  -- check refused it, so every save carrying the stop switch raised UNKNOWN_LIMIT_KEY before any
  -- write and the suspended branch below could never run. All four documented keys are allowed here
  -- now; every other key is still refused, and the message still names the key that was sent.
  for v_key in select jsonb_object_keys(_limits) loop
    if v_key not in ('invoice', 'credit', 'discount', 'suspended') then
      raise exception 'UNKNOWN_LIMIT_KEY: % (known: invoice, credit, discount, suspended)', v_key using errcode = '22023';
    end if;
  end loop;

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

  -- the stop switch: one boolean, one write, and the ceilings are never touched by it
  if _limits ? 'suspended' then
    v_val := _limits -> 'suspended';
    if jsonb_typeof(v_val) = 'null' then
      v_suspended := null;
    elsif jsonb_typeof(v_val) = 'boolean' then
      v_suspended := case when (v_val)::text::boolean then coalesce(v_suspended, now()) else null end;
    else
      raise exception 'INVALID_LIMIT_VALUE' using errcode = '22023';
    end if;
  end if;

  if v_after_inv is null and v_after_cred is null and v_after_disc is null then
    -- No DELETE. All three NULL already means "inherit every ceiling", so clearing is a value
    -- change on the existing row: the three columns go NULL, cleared_at marks when, and the
    -- change is audited as UPDATE with the columns listed. The unique (tenant_id, user_id) key
    -- keeps this at one row per user, so clearing cannot accumulate rows.
    if not v_existed and v_suspended is not null then
      insert into public.user_limit_overrides (tenant_id, user_id, created_by, suspended_at)
      values (v_tenant, _user_id, v_actor, v_suspended)
      on conflict (tenant_id, user_id) do update
         set suspended_at = excluded.suspended_at,
             updated_at = now()
      returning * into v_new;
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
    end if;
    if v_existed then
      update public.user_limit_overrides
         set max_invoice_amount = null,
             max_credit_limit = null,
             max_discount_percentage = null,
             cleared_at = now(),
             suspended_at = v_suspended
       where id = v_old.id
       returning * into v_new;
      if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
        insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
        values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
                (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                  where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
      end if;
    end if;
    return public.get_user_limits(_user_id);
  end if;

  if v_existed then
    update public.user_limit_overrides
       set max_invoice_amount = v_after_inv,
           max_credit_limit = v_after_cred,
           max_discount_percentage = v_after_disc,
           cleared_at = null,
           suspended_at = v_suspended
     where id = v_old.id
     returning * into v_new;
    if to_jsonb(v_new) - 'updated_at' is distinct from to_jsonb(v_old) - 'updated_at' then
      insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
      values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'UPDATE', to_jsonb(v_old), to_jsonb(v_new),
              (select array_agg(k) from jsonb_object_keys(to_jsonb(v_new)) k
                where k <> 'updated_at' and to_jsonb(v_new)->k is distinct from to_jsonb(v_old)->k));
    end if;
  else
    -- Second belt: the advisory lock above already serialises two admins saving the same user, so
    -- this clause should never fire. It stays so that a write arriving from any other path turns
    -- into an update instead of a 23505.
    insert into public.user_limit_overrides
      (tenant_id, user_id, max_invoice_amount, max_credit_limit, max_discount_percentage, created_by, cleared_at, suspended_at)
    values (v_tenant, _user_id, v_after_inv, v_after_cred, v_after_disc, v_actor, null, v_suspended)
    on conflict (tenant_id, user_id) do update
       set max_invoice_amount = excluded.max_invoice_amount,
           max_credit_limit = excluded.max_credit_limit,
           max_discount_percentage = excluded.max_discount_percentage,
           cleared_at = null,
           suspended_at = excluded.suspended_at,
           updated_at = now()
    returning * into v_new;
    insert into public.audit_trail (tenant_id, user_id, table_name, record_id, operation, before_value, after_value, changed_fields)
    values (v_tenant, v_actor, 'user_limit_overrides', v_new.id, 'INSERT', null, to_jsonb(v_new), '{}');
  end if;

  return public.get_user_limits(_user_id);
end;
$function$;

-- ########################  GROUP C_published_only  (43 keys)  ########################


-- ===== _assert_cash_register(uuid,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=void =====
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

-- ===== _money_impl_get_ar_aging_mv() | prosecdef=True | proconfig=search_path=public, extensions | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=SETOF mv_ar_aging =====
CREATE OR REPLACE FUNCTION public._money_impl_get_ar_aging_mv()
 RETURNS SETOF mv_ar_aging
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_ar_aging WHERE tenant_id = get_current_tenant() ORDER BY total_outstanding DESC;
$function$;

-- ===== _money_impl_get_customer_balance_at(uuid,timestamp with time zone) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=numeric =====
CREATE OR REPLACE FUNCTION public._money_impl_get_customer_balance_at(_customer_id uuid, _at timestamp with time zone DEFAULT now())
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

-- ===== _money_impl_get_customer_stats() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public._money_impl_get_customer_stats()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'total', count(*),
    'individuals', count(*) FILTER (WHERE customer_type = 'individual'),
    'companies', count(*) FILTER (WHERE customer_type = 'company'),
    'farms', count(*) FILTER (WHERE customer_type = 'farm'),
    'vip', count(*) FILTER (WHERE vip_level <> 'regular'),
    'active', count(*) FILTER (WHERE is_active),
    'inactive', count(*) FILTER (WHERE NOT is_active),
    'total_balance', COALESCE(sum(current_balance), 0),
    'debtors', count(*) FILTER (WHERE current_balance > 0)
  )
  FROM public.customers
  WHERE tenant_id = get_current_tenant();
$function$;

-- ===== _money_impl_get_supplier_aging(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_aging(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  SELECT jsonb_build_object(
    'bucket_0_30', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days <= 30 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days <= 30 AND outstanding > 0)
    ),
    'bucket_31_60', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 30 AND days <= 60 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 30 AND days <= 60 AND outstanding > 0)
    ),
    'bucket_61_90', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 60 AND days <= 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 60 AND days <= 90 AND outstanding > 0)
    ),
    'bucket_90_plus', jsonb_build_object(
      'amount', COALESCE(SUM(CASE WHEN days > 90 THEN outstanding ELSE 0 END), 0),
      'count', COUNT(*) FILTER (WHERE days > 90 AND outstanding > 0)
    ),
    'total_outstanding', COALESCE(SUM(outstanding), 0),
    'total_count', COUNT(*) FILTER (WHERE outstanding > 0)
  ) INTO _result
  FROM (
    SELECT
      EXTRACT(DAY FROM (now() - po.created_at::timestamp))::integer AS days,
      GREATEST(0, po.total_amount - COALESCE((
        SELECT SUM(sp.amount) FROM supplier_payments sp 
        WHERE sp.supplier_id = po.supplier_id
      ) * (po.total_amount / NULLIF((
        SELECT SUM(po2.total_amount) FROM purchase_orders po2 WHERE po2.supplier_id = po.supplier_id
      ), 0)), 0)) AS outstanding
    FROM purchase_orders po
    WHERE po.supplier_id = _supplier_id
      AND po.status NOT IN ('cancelled')
  ) sub;

  RETURN COALESCE(_result, '{}'::jsonb);
END;
$function$;

-- ===== _money_impl_get_supplier_chart_data(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_chart_data(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _monthly_data jsonb;
  _top_products jsonb;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Monthly totals (purchase orders & payments)
  SELECT COALESCE(jsonb_agg(row_to_json(m) ORDER BY m.month), '[]'::jsonb)
  INTO _monthly_data
  FROM (
    SELECT
      TO_CHAR(d.month, 'YYYY-MM') AS month,
      COALESCE(po.total, 0) AS purchase_total,
      COALESCE(po.cnt, 0) AS purchase_count,
      COALESCE(pay.total, 0) AS payment_total,
      COALESCE(pay.cnt, 0) AS payment_count
    FROM (
      SELECT DISTINCT DATE_TRUNC('month', created_at) AS month
      FROM purchase_orders WHERE supplier_id = _supplier_id
      UNION
      SELECT DISTINCT DATE_TRUNC('month', payment_date::timestamp) AS month
      FROM supplier_payments WHERE supplier_id = _supplier_id
    ) d
    LEFT JOIN (
      SELECT DATE_TRUNC('month', created_at) AS month, SUM(total_amount) AS total, COUNT(*) AS cnt
      FROM purchase_orders WHERE supplier_id = _supplier_id
      GROUP BY 1
    ) po ON po.month = d.month
    LEFT JOIN (
      SELECT DATE_TRUNC('month', payment_date::timestamp) AS month, SUM(amount) AS total, COUNT(*) AS cnt
      FROM supplier_payments WHERE supplier_id = _supplier_id
      GROUP BY 1
    ) pay ON pay.month = d.month
    ORDER BY d.month DESC
    LIMIT 24
  ) m;

  -- Top products purchased from this supplier
  SELECT COALESCE(jsonb_agg(row_to_json(tp) ORDER BY tp.total_cost DESC), '[]'::jsonb)
  INTO _top_products
  FROM (
    SELECT
      p.name AS product_name,
      SUM(poi.quantity) AS total_quantity,
      SUM(poi.total_price) AS total_cost
    FROM purchase_order_items poi
    JOIN purchase_orders po ON po.id = poi.purchase_order_id
    JOIN products p ON p.id = poi.product_id
    WHERE po.supplier_id = _supplier_id
    GROUP BY p.id, p.name
    ORDER BY total_cost DESC
    LIMIT 10
  ) tp;

  RETURN jsonb_build_object(
    'monthly_data', _monthly_data,
    'top_products', _top_products
  );
END;
$function$;

-- ===== _money_impl_get_supplier_financial_summary(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_financial_summary(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _result jsonb;
  _total_purchases numeric;
  _total_payments numeric;
  _order_count integer;
  _pending_order_count integer;
  _last_order_date timestamptz;
  _dso numeric;
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Total purchases from purchase orders
  SELECT COALESCE(SUM(total_amount), 0), COUNT(*)
  INTO _total_purchases, _order_count
  FROM purchase_orders WHERE supplier_id = _supplier_id;

  -- Pending order count
  SELECT COUNT(*)
  INTO _pending_order_count
  FROM purchase_orders WHERE supplier_id = _supplier_id AND status IN ('pending', 'draft');

  -- Last order date
  SELECT MAX(created_at)
  INTO _last_order_date
  FROM purchase_orders WHERE supplier_id = _supplier_id;

  -- Total payments
  SELECT COALESCE(SUM(amount), 0)
  INTO _total_payments
  FROM supplier_payments WHERE supplier_id = _supplier_id;

  -- DSO: Average days between order date and payment date
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (
      sp.payment_date::timestamp - po.created_at::timestamp
    )) / 86400)
  ))
  INTO _dso
  FROM supplier_payments sp
  JOIN purchase_orders po ON po.supplier_id = sp.supplier_id
  WHERE sp.supplier_id = _supplier_id
  LIMIT 100;

  SELECT jsonb_build_object(
    'total_purchases', _total_purchases,
    'total_payments', _total_payments,
    'total_outstanding', ROUND((_total_purchases - _total_payments)::numeric, 2),
    'order_count', _order_count,
    'pending_order_count', _pending_order_count,
    'last_order_date', _last_order_date,
    'avg_order_value', CASE WHEN _order_count > 0 THEN ROUND((_total_purchases / _order_count)::numeric, 2) ELSE 0 END,
    'payment_ratio', CASE WHEN _total_purchases > 0 THEN ROUND((_total_payments / _total_purchases * 100)::numeric, 2) ELSE 0 END,
    'dso', _dso
  ) INTO _result;

  RETURN _result;
END;
$function$;

-- ===== _money_impl_get_supplier_health_score(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_health_score(_supplier_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  _credit_limit numeric;
  _current_balance numeric;
  _rating integer;
  _total_purchases numeric;
  _total_payments numeric;
  _total_outstanding numeric;
  _dso numeric;
  _overdue_90_amount numeric;
  _credit_score numeric := 100;
  _dso_score numeric := 100;
  _aging_score numeric := 100;
  _rating_score numeric := 100;
  _final_score numeric;
  _grade text;
  _recommendations text[] := '{}';
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- Get supplier basics
  SELECT s.credit_limit, s.current_balance, COALESCE(s.rating, 0)
  INTO _credit_limit, _current_balance, _rating
  FROM suppliers s WHERE s.id = _supplier_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Supplier not found');
  END IF;

  -- Totals
  SELECT COALESCE(SUM(total_amount), 0) INTO _total_purchases FROM purchase_orders WHERE supplier_id = _supplier_id AND status != 'cancelled';
  SELECT COALESCE(SUM(amount), 0) INTO _total_payments FROM supplier_payments WHERE supplier_id = _supplier_id;
  _total_outstanding := GREATEST(0, _total_purchases - _total_payments);

  -- Credit usage score (30%)
  IF _credit_limit > 0 THEN
    IF _current_balance >= _credit_limit THEN
      _credit_score := 0;
      _recommendations := array_append(_recommendations, 'تجاوز حد الائتمان — يُنصح بالسداد قبل طلبات جديدة');
    ELSIF _current_balance >= _credit_limit * 0.8 THEN
      _credit_score := 30;
      _recommendations := array_append(_recommendations, 'اقتراب من حد الائتمان (80%+)');
    ELSIF _current_balance >= _credit_limit * 0.5 THEN
      _credit_score := 70;
    END IF;
  ELSE
    IF _current_balance > 0 THEN
      _credit_score := 60;
      _recommendations := array_append(_recommendations, 'لا يوجد حد ائتمان محدد — يُنصح بتحديد سقف');
    END IF;
  END IF;

  -- DSO score (30%)
  SELECT ROUND(AVG(
    GREATEST(0, EXTRACT(EPOCH FROM (sp.payment_date::timestamp - po.created_at::timestamp)) / 86400)
  ))
  INTO _dso
  FROM supplier_payments sp
  JOIN purchase_orders po ON po.supplier_id = sp.supplier_id
  WHERE sp.supplier_id = _supplier_id
  LIMIT 100;

  IF _dso IS NOT NULL THEN
    IF _dso > 90 THEN
      _dso_score := 10;
      _recommendations := array_append(_recommendations, 'متوسط أيام السداد مرتفع جداً (+90 يوم)');
    ELSIF _dso > 60 THEN
      _dso_score := 40;
      _recommendations := array_append(_recommendations, 'متوسط أيام السداد مرتفع (+60 يوم)');
    ELSIF _dso > 30 THEN
      _dso_score := 75;
    END IF;
  END IF;

  -- Aging score (20%)
  SELECT COALESCE(SUM(
    GREATEST(0, po.total_amount - COALESCE(
      (SELECT SUM(sp2.amount) FROM supplier_payments sp2 WHERE sp2.supplier_id = po.supplier_id)
      * (po.total_amount / NULLIF((SELECT SUM(po2.total_amount) FROM purchase_orders po2 WHERE po2.supplier_id = po.supplier_id AND po2.status != 'cancelled'), 0))
    , 0))
  ), 0)
  INTO _overdue_90_amount
  FROM purchase_orders po
  WHERE po.supplier_id = _supplier_id
    AND po.status != 'cancelled'
    AND EXTRACT(DAY FROM (now() - po.created_at::timestamp)) > 90;

  IF _total_outstanding > 0 AND _overdue_90_amount > 0 THEN
    IF _overdue_90_amount / _total_outstanding > 0.5 THEN
      _aging_score := 10;
      _recommendations := array_append(_recommendations, 'أكثر من 50% من المستحقات متأخرة +90 يوم');
    ELSIF _overdue_90_amount / _total_outstanding > 0.25 THEN
      _aging_score := 40;
      _recommendations := array_append(_recommendations, 'مستحقات متأخرة +90 يوم تتجاوز 25%');
    ELSE
      _aging_score := 70;
    END IF;
  END IF;

  -- Rating score (20%) — unique to suppliers
  IF _rating >= 4 THEN
    _rating_score := 100;
  ELSIF _rating = 3 THEN
    _rating_score := 70;
  ELSIF _rating = 2 THEN
    _rating_score := 40;
    _recommendations := array_append(_recommendations, 'تقييم المورد منخفض — يُنصح بمراجعة الأداء');
  ELSIF _rating = 1 THEN
    _rating_score := 15;
    _recommendations := array_append(_recommendations, 'تقييم المورد سيء — يُنصح بالبحث عن بدائل');
  ELSE
    _rating_score := 50; -- No rating set
  END IF;

  -- Weighted final score: credit 30%, dso 30%, aging 20%, rating 20%
  _final_score := ROUND((_credit_score * 0.3) + (_dso_score * 0.3) + (_aging_score * 0.2) + (_rating_score * 0.2));

  _grade := CASE
    WHEN _final_score >= 80 THEN 'excellent'
    WHEN _final_score >= 60 THEN 'good'
    WHEN _final_score >= 40 THEN 'warning'
    ELSE 'critical'
  END;

  RETURN jsonb_build_object(
    'score', _final_score,
    'grade', _grade,
    'credit_score', _credit_score,
    'dso_score', _dso_score,
    'aging_score', _aging_score,
    'rating_score', _rating_score,
    'dso', _dso,
    'rating', _rating,
    'total_outstanding', _total_outstanding,
    'overdue_90', _overdue_90_amount,
    'recommendations', to_jsonb(_recommendations)
  );
END;
$function$;

-- ===== _money_impl_get_supplier_statement(uuid,date,date) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text) =====
CREATE OR REPLACE FUNCTION public._money_impl_get_supplier_statement(_supplier_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- tenant guard: the record must belong to the caller's company
  if not exists (
    select 1 from public.suppliers t
     where t.id = _supplier_id and t.tenant_id = public.get_current_tenant()
  ) then
    raise exception 'NOT_FOUND';
  end if;

  RETURN QUERY
  WITH all_entries AS (
    -- Purchase Orders (debit - we owe the supplier)
    SELECT
      po.created_at AS entry_date,
      'أمر شراء'::text AS entry_type,
      po.order_number AS reference,
      po.total_amount AS debit,
      0::numeric AS credit,
      CASE po.status
        WHEN 'completed' THEN 'مكتمل'
        WHEN 'approved' THEN 'معتمد'
        WHEN 'pending' THEN 'معلق'
        ELSE po.status
      END AS status
    FROM purchase_orders po
    WHERE po.supplier_id = _supplier_id

    UNION ALL

    -- Supplier Payments (credit - we paid the supplier)
    SELECT
      sp.payment_date::timestamptz AS entry_date,
      'دفعة'::text AS entry_type,
      sp.payment_number AS reference,
      0::numeric AS debit,
      sp.amount AS credit,
      'مسدد'::text AS status
    FROM supplier_payments sp
    WHERE sp.supplier_id = _supplier_id
  ),
  filtered AS (
    SELECT * FROM all_entries ae
    WHERE (_date_from IS NULL OR ae.entry_date >= _date_from::timestamptz)
      AND (_date_to IS NULL OR ae.entry_date <= (_date_to::timestamptz + interval '1 day' - interval '1 second'))
    ORDER BY ae.entry_date ASC, ae.entry_type ASC
  )
  SELECT
    f.entry_date,
    f.entry_type,
    f.reference,
    f.debit,
    f.credit,
    SUM(f.debit - f.credit) OVER (ORDER BY f.entry_date ASC, f.entry_type ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_balance,
    f.status
  FROM filtered f;
END;
$function$;

-- ===== _payment_row_and_journal(uuid,uuid,numeric,text,date,text,text,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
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
    p_method::payment_method,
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

-- ===== activity_logs_identifying_keys() | prosecdef=False | proconfig=search_path=pg_catalog, public | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=text[] =====
CREATE OR REPLACE FUNCTION public.activity_logs_identifying_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

-- ===== activity_logs_redact() | prosecdef=True | proconfig=search_path=pg_catalog, public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== activity_logs_redact_row(jsonb) | prosecdef=False | proconfig=search_path=pg_catalog, public | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=jsonb =====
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

-- ===== activity_logs_secret_keys() | prosecdef=False | proconfig=search_path=pg_catalog, public | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=text[] =====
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

-- ===== activity_logs_sensitive_keys() | prosecdef=False | proconfig=search_path=pg_catalog, public | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=text[] =====
CREATE OR REPLACE FUNCTION public.activity_logs_sensitive_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.activity_logs_identifying_keys() || public.activity_logs_secret_keys();
$function$;

-- ===== audit_masked_keys() | prosecdef=False | proconfig=search_path=pg_catalog | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=text[] =====
CREATE OR REPLACE FUNCTION public.audit_masked_keys()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  -- masked to the last four characters, not dropped: an auditor can still match the record
  select array['national_id','bank_account','iban','account_number','card_number']::text[];
$function$;

-- ===== audit_platform_admins_changes() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== audit_redact_row(jsonb) | prosecdef=False | proconfig=search_path=pg_catalog | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=jsonb =====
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

-- ===== audit_sensitive_keys() | prosecdef=False | proconfig=search_path=pg_catalog | acl=postgres=X/postgres | provolatile=i | proisstrict=False | owner=postgres | returns=text[] =====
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

-- ===== audit_trail_redact() | prosecdef=True | proconfig=search_path=pg_catalog | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== backfill_activity_logs_redaction() | prosecdef=True | proconfig=search_path=pg_catalog, public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=integer =====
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

-- ===== block_client_expense_status_change() | prosecdef=False | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== create_payment_posted(jsonb) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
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

-- ===== force_client_expense_pending() | prosecdef=False | proconfig=search_path=public | acl=postgres=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== guard_payment_customer_matches_invoice() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== nz_actor_kind() | prosecdef=False | proconfig=(none) | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=text =====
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

-- ===== nz_assert_invoice_totals(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=void =====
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

-- ===== nz_cn_inventory_trigger() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== nz_collect_cash_invoice_on_approval() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== nz_cost_blocked_documents() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=TABLE(tenant_id uuid, document_type text, document_id uuid, blocked_at timestamp with time zone, reason text) =====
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

-- ===== nz_document_posting_state(text,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=text =====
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

-- ===== nz_dpl_guard_row() | prosecdef=False | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== nz_dpl_no_truncate() | prosecdef=False | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== nz_log_posting_failure(text,uuid,text,text,text,text,uuid,timestamp with time zone) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=uuid =====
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

-- ===== nz_payment_requires_approved_invoice() | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=trigger =====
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

-- ===== nz_post_credit_note_inventory(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=uuid =====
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

-- ===== nz_posting_account_snapshot(uuid,text) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=jsonb =====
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

-- ===== nz_posting_state(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=text =====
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

-- ===== nz_recompute_journal_totals(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , service_role=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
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

-- ===== nz_require_operation(uuid,text,uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=text =====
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

-- ===== posting_map_health(uuid) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=TABLE(problem text, posting_key text, detail text) =====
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

-- ===== repair_metrics() | prosecdef=False | proconfig=(none) | acl=postgres=X/postgres , authenticated=X/postgres , service_role=X/postgres | provolatile=s | proisstrict=False | owner=postgres | returns=TABLE(metric text, tenant_id uuid, value numeric) =====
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

-- ===== settle_invoices_atomic(jsonb) | prosecdef=True | proconfig=search_path=public | acl=postgres=X/postgres , authenticated=X/postgres | provolatile=v | proisstrict=False | owner=postgres | returns=jsonb =====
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


-- =====================================================================
-- APPENDIX — the 39, with direction (published newer / main newer)
-- =====================================================================
-- | function | main len | published len | newer side |
-- | private.can_view_money | 8217 | 8134 | main |
-- | private.doc_state | 533 | 924 | published |
-- | private.money_field_real | 896 | 937 | published |
-- | private.state_log_trg | 3513 | 3570 | published |
-- | public._has_posted_journal | 218 | 240 | published |
-- | public.approve_invoice_posted | 4516 | 4333 | main |
-- | public.auto_assign_default_tenant | 421 | 820 | published |
-- | public.backup_health | 1431 | 1626 | published |
-- | public.cancel_credit_note | 2735 | 2890 | published |
-- | public.confirm_credit_note | 3312 | 3499 | published |
-- | public.create_journal_for_delivery_note | 2992 | 4144 | published |
-- | public.create_journal_for_goods_receipt | 2754 | 3754 | published |
-- | public.ensure_credit_note_posting_accounts | 1010 | 987 | main |
-- | public.ensure_logistics_posting_accounts | 2169 | 2162 | main |
-- | public.get_ar_aging_mv | 108 | 238 | published |
-- | public.get_current_tenant | 388 | 679 | published |
-- | public.get_customer_balance_at | 1157 | 243 | main |
-- | public.get_customer_stats | 599 | 221 | main |
-- | public.get_dashboard_overview | 5641 | 1866 | main |
-- | public.get_supplier_aging | 1885 | 234 | main |
-- | public.get_supplier_chart_data | 2152 | 239 | main |
-- | public.get_supplier_financial_summary | 2030 | 246 | main |
-- | public.get_supplier_health_score | 4978 | 241 | main |
-- | public.get_supplier_statement | 1700 | 378 | main |
-- | public.get_user_limits | 2021 | 4947 | published |
-- | public.handle_new_user | 211 | 1032 | published |
-- | public.has_role | 162 | 145 | main |
-- | public.is_tenant_member | 123 | 549 | published |
-- | public.nz_app_record_denial | 829 | 788 | main |
-- | public.nz_dispatch_events | 3375 | 3657 | published |
-- | public.prevent_posted_journal_mutation | 827 | 1639 | published |
-- | public.prevent_posted_payment_mutation | 815 | 948 | published |
-- | public.refresh_mv_dashboard_counts | 237 | 1388 | published |
-- | public.resolve_posting_account | 121 | 471 | published |
-- | public.reverse_journal_for_credit_note | 1654 | 2759 | published |
-- | public.reverse_stock_for_credit_note | 1716 | 2492 | published |
-- | public.save_invoice_with_items | 11426 | 11203 | main |
-- | public.save_role_section_permissions | 3316 | 2205 | main |
-- | public.save_user_limits | 4378 | 9456 | published |
