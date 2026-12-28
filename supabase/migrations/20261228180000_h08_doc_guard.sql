-- ============================================================================
-- H08 — حراسة المستندات وآلة الحالة — سكربت التنفيذ
-- البنود: 2.2 · 2.4 · 2.5 · 2.6 · 2.7 · 4.19 · 9.5
-- القاعدة المستهدفة: نسخة القياس nazra_measure (127.0.0.1:5434) ثم المنشورة بحكم المراجع.
-- لا يغيّر أي رقم مالي، ولا يحذف صفوفًا، ولا يلمس RLS ولا المنح ولا دوال الترحيل.
-- المرحلة الافتراضية بعد التنفيذ: observe (يسجّل ما كان سيُرفض، ولا يرفض شيئًا).
-- ============================================================================
\set ON_ERROR_STOP on

DO $$ BEGIN
  RAISE NOTICE 'H08 execute | db=% | user=% | server=%', current_database(), current_user, current_setting('server_version');
END $$;

-- ---------------------------------------------------------------------------
-- 1) إعدادات الحارس: مرحلة مستقلة تُقلَب بصف واحد بلا DDL
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS private.doc_guard_config (
  id         boolean PRIMARY KEY DEFAULT true CHECK (id),
  phase      text NOT NULL DEFAULT 'observe' CHECK (phase IN ('off','observe','enforce')),
  install_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.doc_guard_config ADD COLUMN IF NOT EXISTS install_at timestamptz NOT NULL DEFAULT now();
INSERT INTO private.doc_guard_config (id, phase, install_at) VALUES (true, 'observe', now())
  ON CONFLICT (id) DO NOTHING;

-- allowlist بالأعمدة: الدالة المسموحة ليها أعمدة محددة بس
ALTER TABLE private.writer_allowlist ADD COLUMN IF NOT EXISTS allowed_cols text[];

CREATE OR REPLACE FUNCTION private.doc_guard_phase()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'private'
AS $$ SELECT phase FROM private.doc_guard_config WHERE id $$;

-- ---------------------------------------------------------------------------
-- 2) قواعد الانتقال: (من حالة) → (إلى حالة) لكل نوع مستند
--    via_fn = اسم الدالة المسموح لها بهذا الانتقال (NULL = أي منادي، بشرط شرعية الانتقال)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS private.doc_transition_rules (
  doc_type    text NOT NULL,
  from_status text NOT NULL,
  to_status   text NOT NULL,
  via_fn      text,
  note        text,
  PRIMARY KEY (doc_type, from_status, to_status)
);

INSERT INTO private.doc_transition_rules (doc_type, from_status, to_status, via_fn, note) VALUES
  -- فواتير البيع (document_status)
  ('invoices','draft','pending',        'save_invoice_with_items',      'إرسال للمراجعة'),
  ('invoices','draft','cancelled',      'void_invoice',                 'إلغاء مسودة'),
  ('invoices','pending','draft',        'save_invoice_with_items',      'إرجاع لمسودة'),
  ('invoices','pending','approved',     'approve_invoice_posted',       'اعتماد = اعتماد + قيد في خطوة واحدة'),
  ('invoices','pending','cancelled',    'void_invoice',                 'إلغاء قبل الاعتماد'),
  ('invoices','approved','pending',     'reset_approval_on_invoice_edit','تعديل يعيد الاعتماد'),
  ('invoices','approved','cancelled',   'void_invoice',                 'إلغاء رسمي بقيد عكسي'),
  ('invoices','approved','completed',   NULL,                           'إغلاق بعد التحصيل'),
  -- إشعارات دائن (text)
  ('credit_notes','draft','confirmed',  'confirm_credit_note',          'تأكيد'),
  ('credit_notes','draft','cancelled',  'cancel_credit_note',           'إلغاء مسودة'),
  ('credit_notes','confirmed','cancelled','cancel_credit_note',         'إلغاء مؤكد بعكس'),
  -- إيصالات استلام (goods_receipt_status)
  ('goods_receipts','draft','posted',   'post_goods_receipt',           'ترحيل مع حركة مخزون'),
  ('goods_receipts','draft','cancelled','cancel_goods_receipt',         'إلغاء مسودة'),
  ('goods_receipts','posted','cancelled','cancel_goods_receipt',        'إلغاء بعكس المخزون'),
  -- إشعارات تسليم (delivery_note_status)
  ('delivery_notes','draft','in_transit','post_delivery_note',          'خروج'),
  ('delivery_notes','draft','delivered', 'post_delivery_note',          'تسليم مباشر'),
  ('delivery_notes','in_transit','delivered','post_delivery_note',      'تسليم'),
  ('delivery_notes','draft','cancelled', 'cancel_delivery_note',        'إلغاء مسودة'),
  ('delivery_notes','in_transit','cancelled','cancel_delivery_note',    'إلغاء بعكس المخزون'),
  -- فواتير الشراء (purchase_invoice_status)
  ('purchase_invoices','draft','posted','post_purchase_invoice',        'ترحيل'),
  ('purchase_invoices','draft','cancelled',NULL,                        'إلغاء مسودة'),
  ('purchase_invoices','posted','paid',  NULL,                          'سداد'),
  ('purchase_invoices','posted','cancelled',NULL,                       'إلغاء بعد الترحيل'),
  -- عروض الأسعار (quote_status)
  ('quotes','draft','sent',              NULL,                          'إرسال'),
  ('quotes','sent','accepted',           NULL,                          'قبول العميل'),
  ('quotes','sent','rejected',           NULL,                          'رفض العميل'),
  ('quotes','sent','expired',            NULL,                          'انتهاء الصلاحية'),
  ('quotes','draft','cancelled',         NULL,                          'إلغاء'),
  ('quotes','draft','converted',         'convert_quote_to_order',      'تحويل لأمر بيع'),
  ('quotes','sent','converted',          'convert_quote_to_order',      'تحويل لأمر بيع'),
  ('quotes','accepted','converted',      'convert_quote_to_order',      'تحويل لأمر بيع'),
  -- أوامر البيع
  ('sales_orders','draft','pending',     'convert_quote_to_order',      'من عرض'),
  ('sales_orders','draft','approved',    NULL,                          'اعتماد'),
  ('sales_orders','pending','approved',  NULL,                          'اعتماد'),
  ('sales_orders','draft','completed',   'convert_order_to_invoice',    'فوترة'),
  ('sales_orders','approved','completed','convert_order_to_invoice',    'فوترة'),
  ('sales_orders','draft','cancelled',   NULL,                          'إلغاء'),
  ('sales_orders','pending','cancelled', NULL,                          'إلغاء'),
  -- أوامر الشراء
  ('purchase_orders','draft','approved', NULL,                          'اعتماد'),
  ('purchase_orders','approved','completed',NULL,                       'استلام'),
  ('purchase_orders','draft','cancelled',NULL,                          'إلغاء')
ON CONFLICT (doc_type, from_status, to_status) DO NOTHING;

-- ---------------------------------------------------------------------------
-- 3) إكمال قائمة الكتاب المسموح لهم (كانت ناقصة)
--    approve_invoice_posted و create_payment_posted مش موجودين، مع إنهم المسار الشرعي:
--    177 تغيير اعتماد + 52 تغيير سداد في سجل المراقبة كانوا هيترفضوا غلط.
-- ---------------------------------------------------------------------------
INSERT INTO private.writer_allowlist (fn, note, allowed_cols) VALUES
  ('approve_invoice_posted',      'اعتماد فاتورة + قيدها',            ARRAY['status','approval_status','approved_at','approved_by','approval_source','submitted_at','rejection_reason']),
  ('create_payment_posted',       'تسجيل دفعة وترحيلها',              ARRAY['paid_amount','payment_status']),
  ('record_payment_posted',       'تسجيل دفعة (نسخة أقدم)',           ARRAY['paid_amount','payment_status']),
  ('approve_expense_posted',      'اعتماد مصروف',                     ARRAY['status','approval_status','approved_at','approved_by']),
  ('settle_invoices_atomic',      'مقاصة فواتير',                     ARRAY['paid_amount','payment_status']),
  ('nz_post_credit_note_inventory','مخزون الإشعار الدائن',            ARRAY['status']),
  ('reverse_stock_for_credit_note','عكس مخزون الإشعار الدائن',        ARRAY['status']),
  ('reverse_journal_for_credit_note','عكس قيد الإشعار الدائن',        ARRAY['status']),
  ('nz_recompute_journal_totals', 'إعادة حساب مجاميع قيد',            ARRAY['paid_amount'])
ON CONFLICT (fn) DO UPDATE SET allowed_cols = EXCLUDED.allowed_cols, note = EXCLUDED.note;

-- كل via_fn في قواعد الانتقال لازم يكون كاتبًا مسموحًا، وإلا الانتقال المصرّح بيقع على بوابة الأعمدة.
INSERT INTO private.writer_allowlist (fn, note, allowed_cols)
SELECT DISTINCT r.via_fn, 'via_fn من قواعد الانتقال', ARRAY['status']
  FROM private.doc_transition_rules r
 WHERE r.via_fn IS NOT NULL
ON CONFLICT (fn) DO UPDATE
  SET allowed_cols = ARRAY(SELECT DISTINCT unnest(COALESCE(private.writer_allowlist.allowed_cols, ARRAY[]::text[]) || EXCLUDED.allowed_cols));

-- بقية الدوال الموجودة: نطاق صريح لكل واحدة بالاسم (أقل صلاحية).
-- الافتراضي لأي دالة ما اتسمّتش: ARRAY['status'] فقط.
-- الستة اللي بتكتب على الجداول المحروسة ومكانوش في القايمة (فحص ميكانيكي على الكتالوج)
INSERT INTO private.writer_allowlist (fn, note, allowed_cols) VALUES
  ('save_invoice_with_items',              'حفظ فاتورة وبنودها',      ARRAY['status','approval_status','approved_at','approved_by','paid_amount','payment_status','created_by','tenant_id']),
  ('save_quotation_with_items',            'حفظ عرض سعر وبنوده',      ARRAY['status']),
  ('recompute_invoice_paid_amount',        'إعادة حساب المسدد',        ARRAY['paid_amount','payment_status']),
  ('reset_approval_on_invoice_item_change','تعديل بند يعيد الاعتماد',  ARRAY['status','approval_status','approved_at','approved_by']),
  ('sync_credit_note_amount',              'مزامنة مبلغ الإشعار',      ARRAY['status']),
  ('_payment_row_and_journal',             'دفعة وترحيلها',            ARRAY['paid_amount','payment_status'])
ON CONFLICT (fn) DO UPDATE SET allowed_cols = EXCLUDED.allowed_cols, note = EXCLUDED.note;

UPDATE private.writer_allowlist SET allowed_cols = ARRAY['status'] WHERE allowed_cols IS NULL;

UPDATE private.writer_allowlist SET allowed_cols = ARRAY['status','posted_at','posted_by']
 WHERE fn IN ('post_document_atomic','post_purchase_invoice','post_goods_receipt','post_delivery_note');
UPDATE private.writer_allowlist SET allowed_cols = ARRAY['paid_amount','payment_status']
 WHERE fn IN ('reverse_payment_on_delete');
UPDATE private.writer_allowlist SET allowed_cols = ARRAY['status','tenant_id','created_by']
 WHERE fn IN ('merge_customers_atomic');
UPDATE private.writer_allowlist SET allowed_cols = ARRAY['status']
 WHERE fn IN ('void_invoice','cancel_credit_note','cancel_delivery_note','cancel_goods_receipt',
              'confirm_credit_note','convert_quote_to_order','convert_order_to_invoice','convert_invoice_to_delivery');

-- ---------------------------------------------------------------------------
-- 4) حارس الكتابة: شرعية الانتقال + من كتب الحالة المالية
--    observe: يسجّل في private.state_log بلا رفض. enforce: يرفض برسالة عربية.
--    لا يوجد استثناء لدور postgres: التطبيق نفسه بيتصل بدور postgres.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.doc_write_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
AS $$
DECLARE
  _doc      text := TG_ARGV[0];
  _phase    text;
  _writer   text;
  _allowed  text[];
  _o jsonb; _n jsonb; _ref jsonb; _id uuid; _tenant uuid;
  _from text; _to text; _rule record; _chg text[] := '{}';
  _state_cols text[] := ARRAY['status','approval_status','approved_at','approved_by','paid_amount',
                              'payment_status','created_by','tenant_id','approval_source','posted_at','posted_by'];
  _verdict text := NULL; _msg text := NULL; _c text; _locked boolean := false;
BEGIN
  -- قراءة المرحلة بحماية: أي عطل في الإعداد أو الدالة = observe، مش تعطيل للمستندات
  BEGIN
    SELECT g.phase INTO _phase FROM private.doc_guard_config g WHERE g.id;
  EXCEPTION WHEN OTHERS THEN
    _phase := 'observe';
  END;
  _phase := COALESCE(_phase, 'observe');

  IF _phase = 'off' THEN RETURN COALESCE(NEW, OLD); END IF;

  -- الجسم كله محمي: في observe أي عطل داخلي بيرجّع الصف كما هو بدل ما يوقف المستندات.
  -- رفضنا المقصود بيطلع بـ ERRCODE 'NZ001' فالالتقاط العام ما بيلهوش.
  BEGIN
    _writer := NULLIF(current_setting('app.writer', true), '');
    SELECT w.allowed_cols INTO _allowed FROM private.writer_allowlist w WHERE w.fn = _writer;

    _o   := CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) END;
    _n   := CASE WHEN TG_OP IN ('UPDATE','INSERT') THEN to_jsonb(NEW) END;
    _ref := COALESCE(_o, _n);
    _id  := (_ref->>'id')::uuid;
    _tenant := NULLIF(_ref->>'tenant_id','')::uuid;

    _locked := CASE _doc
      WHEN 'invoices'          THEN COALESCE(_o->>'status','') = 'completed'
                                    OR private.has_posted_journal('invoice', _id)
      WHEN 'purchase_invoices' THEN COALESCE(_o->>'status','') IN ('posted','paid')
      WHEN 'goods_receipts'    THEN COALESCE(_o->>'status','') = 'posted'
      WHEN 'delivery_notes'    THEN COALESCE(_o->>'status','') IN ('in_transit','delivered')
      WHEN 'sales_orders'      THEN COALESCE(_o->>'status','') = 'completed'
      WHEN 'purchase_orders'   THEN COALESCE(_o->>'status','') = 'completed'
      WHEN 'quotes'            THEN COALESCE(_o->>'status','') = 'converted'
      ELSE false END;

    IF TG_OP = 'INSERT' THEN
      IF _allowed IS NULL
         AND ( COALESCE(_n->>'status','draft') NOT IN ('draft','pending')
               OR COALESCE((_n->>'paid_amount')::numeric, 0) <> 0
               OR COALESCE(_n->>'payment_status','pending') <> 'pending' ) THEN
        _verdict := 'would_reject_insert';
        _msg := format('INSERT_UNFLAGGED: إنشاء %s بحالة %s خارج دوال المستندات المسموح بها',
                       _doc, COALESCE(_n->>'status','<null>'));
      END IF;

    ELSIF TG_OP = 'DELETE' THEN
      IF _allowed IS NULL AND _locked THEN
        _verdict := 'would_reject_locked';
        _msg := format('DOC_LOCKED: %s مرحّل/مكتمل — الحذف ممنوع. استخدم الإلغاء الرسمي.', _doc);
      END IF;

    ELSE  -- UPDATE
      _from := COALESCE(_o->>'status','');
      _to   := COALESCE(_n->>'status','');

      IF _from IS DISTINCT FROM _to THEN
        SELECT * INTO _rule FROM private.doc_transition_rules r
         WHERE r.doc_type = _doc AND r.from_status = _from AND r.to_status = _to;

        IF NOT FOUND THEN
          _verdict := 'would_reject_transition';
          _msg := format('ILLEGAL_TRANSITION: %s من «%s» إلى «%s» غير مسموح', _doc, _from, _to);
        ELSIF _rule.via_fn IS NOT NULL AND _writer IS DISTINCT FROM _rule.via_fn THEN
          _verdict := 'would_reject_wrong_writer';
          _msg := format('TRANSITION_NEEDS_FUNCTION: %s «%s»→«%s» لازم تتم من %s', _doc, _from, _to, _rule.via_fn);
        END IF;
      END IF;

      IF _verdict IS NULL THEN
        FOREACH _c IN ARRAY _state_cols LOOP
          IF _o ? _c AND (_o->_c) IS DISTINCT FROM (_n->_c) THEN _chg := _chg || _c; END IF;
        END LOOP;

        IF cardinality(_chg) > 0 THEN
          IF _allowed IS NULL THEN
            IF _locked THEN
              _verdict := 'would_reject_locked';
              _msg := format('DOC_LOCKED: %s مرحّل/مكتمل — تعديل (%s) ممنوع. استخدم مستندًا عكسيًا.', _doc, array_to_string(_chg,','));
            ELSE
              _verdict := 'would_reject_unflagged';
              _msg := format('STATE_WRITE_UNFLAGGED: تعديل (%s) على %s خارج دوال المستندات المسموح بها', array_to_string(_chg,','), _doc);
            END IF;
          ELSIF NOT (_chg <@ _allowed) THEN
            _verdict := 'would_reject_column_outside_grant';
            _msg := format('COLUMN_NOT_ALLOWED: %s مسموح لها تعديل (%s) فقط — الأعمدة (%s) خارج نطاقها',
                           _writer, array_to_string(_allowed,','),
                           array_to_string(ARRAY(SELECT unnest(_chg) EXCEPT SELECT unnest(_allowed)),','));
          END IF;
        END IF;
      END IF;
    END IF;

    IF _verdict IS NULL THEN RETURN COALESCE(NEW, OLD); END IF;

    BEGIN
      PERFORM private.state_log_write(_doc, TG_OP, _id, _tenant, _chg, _o, _n, auth.uid(),
        COALESCE(NULLIF(current_setting('role', true),'none'), current_user)::text,
        COALESCE(NULLIF(current_setting('request.jwt.claim.role', true),''),
                 NULLIF(current_setting('request.jwt.claims', true),'')::jsonb->>'role'),
        _writer, _locked, _verdict);
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'doc_write_guard log failed (ignored): %', SQLERRM;
    END;

    IF _phase = 'enforce' THEN
      RAISE EXCEPTION '%', _msg USING ERRCODE = 'NZ001';
    END IF;

    RETURN COALESCE(NEW, OLD);

  EXCEPTION
    WHEN SQLSTATE 'NZ001' THEN
      RAISE;
    WHEN OTHERS THEN
      IF _phase = 'enforce' THEN
        RAISE;
      END IF;
      RAISE WARNING 'doc_write_guard failed open (observe): %', SQLERRM;
      RETURN COALESCE(NEW, OLD);
  END;
END $$;

-- التريجرات على الجداول السبعة
DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.invoices;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.invoices
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('invoices');

DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.credit_notes;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.credit_notes
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('credit_notes');

DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.goods_receipts;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.goods_receipts
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('goods_receipts');

DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.delivery_notes;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.delivery_notes
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('delivery_notes');

DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.purchase_invoices;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.purchase_invoices
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('purchase_invoices');

DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.quotes;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.quotes
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('quotes');

DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.sales_orders;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.sales_orders
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('sales_orders');

DROP TRIGGER IF EXISTS trg_nz_doc_guard ON public.purchase_orders;
CREATE TRIGGER trg_nz_doc_guard BEFORE INSERT OR UPDATE OR DELETE ON public.purchase_orders
  FOR EACH ROW EXECUTE FUNCTION private.doc_write_guard('purchase_orders');

-- ---------------------------------------------------------------------------
-- 4ب) 2.6/9.2 — لا اعتماد بلا قيد: فحص مؤجَّل عند الـCOMMIT
--     الفحص الفوري مستحيل لأن القيد يُرحَّل بعد تحديث الحالة، فالفحص المؤجل هو المكان الصحيح.
--     مستقل تمامًا عن علم app.writer: أي فاتورة تصبح معتمدة لازم يكون لها قيد مرحّل عند الـCOMMIT.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.assert_invoice_approved_posted()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public', 'private', 'pg_temp'
AS $$
DECLARE _phase text := private.doc_guard_phase();
BEGIN
  IF NEW.approval_status <> 'approved' THEN RETURN NULL; END IF;
  IF NEW.status IN ('cancelled','completed') THEN RETURN NULL; END IF;
  IF private.has_posted_journal('invoice', NEW.id) THEN RETURN NULL; END IF;

  BEGIN
    PERFORM private.state_log_write('invoices', 'COMMIT_CHECK', NEW.id, NEW.tenant_id,
      ARRAY['approval_status'], to_jsonb(OLD), to_jsonb(NEW), auth.uid(),
      current_user::text, NULL, 'assert_invoice_approved_posted', false, 'would_reject_no_journal');
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'assert_invoice_approved_posted log failed (ignored): %', SQLERRM;
  END;

  IF _phase = 'enforce' THEN
    RAISE EXCEPTION 'APPROVAL_WITHOUT_JOURNAL: الفاتورة % معتمدة بلا قيد محاسبي مرحّل — الاعتماد لازم يكون مع القيد في خطوة واحدة',
      COALESCE(NEW.invoice_number, NEW.id::text)
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS trg_nz_invoice_approved_needs_journal ON public.invoices;
CREATE CONSTRAINT TRIGGER trg_nz_invoice_approved_needs_journal
  AFTER INSERT OR UPDATE OF approval_status, status ON public.invoices
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION private.assert_invoice_approved_posted();

-- ---------------------------------------------------------------------------
-- 5) 9.5 — void_invoice: قفل الصف وإعادة الفحص بعد القفل (نفس نمط approve_invoice_posted)
--    كان: SELECT بلا قفل ⇒ جلستان تعدّيان الفحص وتُنشئان قيدين عكسيين لفاتورة واحدة.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.void_invoice(_invoice_id uuid, _reason text DEFAULT NULL::text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _inv record;
  _orig_journal record;
  _new_journal_id uuid;
  _new_journal_no text;
  _period_id uuid;
  _line record;
  _ln int := 1;
  _tenant uuid;
BEGIN
  PERFORM set_config('app.writer', 'void_invoice', true);

  -- H08/9.5: القفل أولًا. بدونه جلستان متزامنتان تُنشئان قيدين عكسيين لنفس الفاتورة.
  SELECT * INTO _inv FROM public.invoices WHERE id = _invoice_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found';
  END IF;
  _tenant := _inv.tenant_id;

  IF auth.uid() IS NOT NULL THEN
    IF _tenant IS DISTINCT FROM public.get_current_tenant() THEN
      RAISE EXCEPTION 'NOT_FOUND';
    END IF;
    IF NOT public.check_section_permission(auth.uid(), 'invoices', 'delete') THEN
      RAISE EXCEPTION 'PERMISSION_DENIED: voiding an invoice needs invoices delete'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- إعادة الفحص بعد الحصول على القفل
  IF _inv.status = 'cancelled' THEN
    RAISE EXCEPTION 'ALREADY_CANCELLED: الفاتورة ملغية بالفعل' USING ERRCODE = 'check_violation';
  END IF;
  IF EXISTS (SELECT 1 FROM public.journals j
              WHERE j.source_type = 'invoice_void' AND j.source_id = _invoice_id) THEN
    RAISE EXCEPTION 'ALREADY_VOIDED: يوجد قيد عكسي لهذه الفاتورة بالفعل' USING ERRCODE = 'check_violation';
  END IF;

  IF _inv.paid_amount > 0 THEN
    RAISE EXCEPTION 'Cannot void invoice with payments. Refund payments first.';
  END IF;

  SELECT * INTO _orig_journal
  FROM public.journals
  WHERE source_type = 'invoice' AND source_id = _invoice_id
    AND tenant_id = _tenant
  ORDER BY created_at ASC
  LIMIT 1;

  SELECT id INTO _period_id
  FROM public.fiscal_periods
  WHERE tenant_id = _tenant
    AND CURRENT_DATE BETWEEN start_date AND end_date
    AND COALESCE(is_closed, false) = false
  LIMIT 1;

  IF _period_id IS NULL THEN
    RAISE EXCEPTION 'No open fiscal period for today';
  END IF;

  IF _orig_journal.id IS NOT NULL THEN
    _new_journal_no := 'REV-' || to_char(now(), 'YYYYMMDD') || '-' || substr(gen_random_uuid()::text, 1, 6);

    INSERT INTO public.journals (
      tenant_id, journal_number, journal_date, description,
      fiscal_period_id, source_type, source_id, is_posted, posted_at,
      total_debit, total_credit, created_by
    ) VALUES (
      _tenant, _new_journal_no, CURRENT_DATE,
      'إلغاء الفاتورة ' || _inv.invoice_number || COALESCE(' — ' || _reason, ''),
      _period_id, 'invoice_void', _invoice_id, true, now(),
      _orig_journal.total_credit, _orig_journal.total_debit,
      auth.uid()
    ) RETURNING id INTO _new_journal_id;

    FOR _line IN
      SELECT account_id, debit_amount, credit_amount, memo
      FROM public.journal_entries
      WHERE journal_id = _orig_journal.id
      ORDER BY line_number
    LOOP
      INSERT INTO public.journal_entries (
        tenant_id, journal_id, line_number, account_id,
        debit_amount, credit_amount, memo
      ) VALUES (
        _tenant, _new_journal_id, _ln, _line.account_id,
        COALESCE(_line.credit_amount, 0), COALESCE(_line.debit_amount, 0),
        'عكس: ' || COALESCE(_line.memo, '')
      );
      _ln := _ln + 1;
    END LOOP;
  END IF;

  UPDATE public.invoices
  SET status = 'cancelled',
      rejection_reason = COALESCE(_reason, rejection_reason),
      updated_at = now()
  WHERE id = _invoice_id;

  RETURN jsonb_build_object(
    'success', true,
    'invoice_id', _invoice_id,
    'reversing_journal_id', _new_journal_id,
    'reversing_journal_number', _new_journal_no
  );
END;
$function$;

-- ---------------------------------------------------------------------------
-- 6) 2.5 + 4.19 — سلسلة الموافقات وفصل المهام: تُطبَّق فقط عند وجود إعداد فعّال
--    (لا سلسلة ولا قاعدة ⇒ سلوك اليوم كما هو، فلا تغيير تشغيلي)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.nz_approval_chain_satisfied(_entity_type text, _entity_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.approval_records r
     WHERE r.entity_type = _entity_type
       AND r.entity_id = _entity_id
       AND r.status = 'approved'
  );
$$;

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

-- ---------------------------------------------------------------------------
-- 7) تحقق ما بعد التنفيذ
-- ---------------------------------------------------------------------------
DO $$
DECLARE n_rules int; n_writers int; n_trg int; ph text; n_gap int; v_gap text;
BEGIN
  SELECT count(*), string_agg(DISTINCT via_fn, ', ') INTO n_gap, v_gap
    FROM private.doc_transition_rules r
   WHERE r.via_fn IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM private.writer_allowlist w WHERE w.fn = r.via_fn);
  IF n_gap > 0 THEN
    RAISE EXCEPTION 'H08 VERIFY FAILED: via_fn خارج قائمة الكتاب المسموحين: %', v_gap;
  END IF;
  SELECT count(*) INTO n_rules   FROM private.doc_transition_rules;
  SELECT count(*) INTO n_writers FROM private.writer_allowlist;
  SELECT count(*) INTO n_trg     FROM pg_trigger WHERE tgname='trg_nz_doc_guard' AND NOT tgisinternal;
  SELECT private.doc_guard_phase() INTO ph;
  RAISE NOTICE 'H08 VERIFY | rules=% allowlist=% triggers=% phase=%', n_rules, n_writers, n_trg, ph;
END $$;

