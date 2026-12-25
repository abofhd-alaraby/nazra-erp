-- 20261225230000_post_document_atomic_period_lock_idempotency_tenant.sql
--
-- الغرض: قفل تلات فجوات في public.post_document_atomic — الدالة اللي بتعمل القيد المحاسبي
-- لأي مستند. الدالة نفسها بتفضل زي ما هي؛ التعديل في خمس مواضع بس:
--   ١) FOR SHARE على صف الفترة المالية
--   ٢) advisory lock قبل الفحص المسبق للتكرار
--   ٣) معالج unique_violation بيرجع القيد اللي كسب بدل ما يرمي خطأ
--   ٤) التأكد إن الفهرس الفريد uq_dpl_source_event موجود
--   ٥) قراءة tenant_id المستند نفسه من جدوله ومقارنته بشركة الترحيل
--
-- الفجوة ١ — قفل الفترة:
--   الدالة كانت بتقرا الفترة المفتوحة (fiscal_periods.status='open') بلا قفل، ومفيش إعادة
--   فحص بعد القراءة. قفل الفترة في نفس اللحظة كان بيكمّل (UPDATE على fiscal_periods) في
--   الوقت اللي فيه ترحيل لسه ما عملش commit، فالقيد بيدخل في فترة مقفولة من غير ما عملية
--   القفل تشوفه أصلًا.
--   التعديل: FOR SHARE على صف الفترة. القفل بيفضل لحد الـcommit، فأي UPDATE على الصف
--   (وده اللي بيحصل عند قفل الفترة) بيستنى الترحيل يخلص. الترحيلات المتزامنة في نفس الفترة
--   مش بتستنى بعض (FOR SHARE مش بيتعارض مع FOR SHARE).
--
-- الفجوة ٢ — منع التكرار:
--   الفحص المسبق على document_posting_log لوحده، بلا ON CONFLICT. الفهرس الفريد
--   uq_dpl_source_event موجود أصلًا من 20260526081514، فمفيش صفوف مكررة، لكن طلبين
--   متزامنين لنفس المستند: التاني كان بيطلع للـcaller خطأ unique_violation بدل ما يرجع
--   القيد الموجود (وده بيبان في التطبيق كفشل اعتماد لمستند معمول له قيد فعلًا).
--   التعديل: advisory lock على (الشركة | نوع المستند | رقم المستند) قبل الفحص، عشان
--   الفحص يبقى حصري لنفس المستند، + معالج unique_violation بيلفّ كل خطوات الترحيل ويرجع
--   القيد اللي كسب. الفهرس بيتأكد إنه موجود (IF NOT EXISTS) وبيوقف الترحيل لو فيه تكرار قديم.
--
-- الفجوة ٣ — مطابقة الشركة:
--   tenant_id كان جاي من p_context->>'tenant_id' أو get_current_tenant()، ومفيش تحقق إن
--   المستند نفسه بتاع نفس الشركة. نداء بـservice_role (auth.uid() = null — وده مسار
--   دوال Edge) كان يقدر يترحّل مستند شركة أ في شركة ب، والقيد بيتسجل في الشركة الغلط.
--   التعديل: قراءة tenant_id المستند من جدوله (invoices / expenses / payments) ومقارنته؛
--   مستند مش موجود = رفض، ونوع مستند مش في الجدول = رفض صريح (SOURCE_UNMAPPED) بدل
--   ما يترحّل بلا تحقق.
--
-- القياس (PostgreSQL 16.2 محلي، قاعدة مبنية من ملفات الريبو نفسها: 280 ترحيل + 19 إصلاح،
-- مش Supabase — مخطط auth/roles متعمل له shim). الأرقام دي بتخص البيئة المحلية بس،
-- ومش دليل على سلوك القاعدة المنشورة:
--   ترحيل عادي (فاتورة)                          قبل: نجح            بعد: نجح
--   ترحيل بعد قفل الفترة                          قبل: مرفوض          بعد: مرفوض
--   ترحيلين متزامنين لنفس المستند                 قبل: واحد ناجح + التاني خطأ 23505
--                                                 بعد: الاتنين بيرجعوا نفس القيد (idempotent)
--   ترحيل مستند شركة أ في شركة ب                  قبل: نجح (قيد في الشركة الغلط)
--                                                 بعد: مرفوض TENANT_MISMATCH (42501)
--   مسار المصروف والدفعة                          قبل: نجح            بعد: نجح
--   نوع مستند مش معروف (credit_note)              قبل: نجح بلا تحقق   بعد: مرفوض SOURCE_UNMAPPED
--   مستند مش موجود                                قبل: نجح            بعد: مرفوض SOURCE_NOT_FOUND
--   قفل الفترة أثناء ترحيل جاري                   قبل: القفل خلص في 22ms والترحيل كمّل بعده
--                                                 بعد: القفل استنى 2032ms لحد ما الترحيل عمل commit
--   مستخدم مسجّل (auth.uid موجود) بشركته          قبل: نجح            بعد: نجح
--   مستخدم مسجّل بشركة تانية في السياق            قبل: مرفوض          بعد: مرفوض
--   نداء بدور غير المالك (authenticated)          —                   نجح
--   مستند بـtenant_id = NULL (اختبار مصطنع)       —                   مرفوض SOURCE_TENANT_NULL
--   زمن الترحيل (٦٠ فاتورة، p50)                  قبل: 1.57–1.60ms    بعد: 1.62–1.65ms (فرق داخل تشتت القياس)
--
-- بصمة الدالة قبل: prosrc len=6127 · md5=5ec39936c29ba953a6a73501b4863d61
-- بصمة الدالة بعد: prosrc len=9409 · md5=e0f9e4498746e3b73d81114a9aad151f (مقاسة بـmd5(prosrc) من القاعدة)
--
-- أثر متوقع:
--   • أي كود بينادي post_document_atomic بـsource_type غير invoice/expense/payment هيقف
--     برسالة SOURCE_UNMAPPED. جرد نداءات الريبو وقت الكتابة: مفيش غير التلاتة دول
--     (save_invoice_with_items · approve_invoice_posted · approve-invoice · approve-expense ·
--     process-payment). أي نوع جديد لازم يتضاف للـCASE في الدالة.
--   • الترحيلات في نفس الفترة المالية بقت بتاخد قفل مشترك على صف الفترة: مش بيتعارضوا
--     مع بعض، لكن قفل/فتح فترة بيستنى أي ترحيل جاري (أجزاء من الثانية).
--   • مفيش تغيير في الصلاحيات: الدالة SECURITY DEFINER ونفس التوقيع، والـgrant بيتأكد
--     في آخر الملف.
--
-- tenant_id = NULL: الأعمدة tenant_id في invoices وexpenses وpayments كلها NOT NULL،
--   فالحالة دي مش ممكنة في الجداول التلاتة على المخطط الحالي (اتأكدنا من information_schema).
--   الفرع اتحط احتياطيًا واتقاس بتجربة مصطنعة (شيلنا NOT NULL مؤقتًا على نسخة محلية).
--   الانتشار الحقيقي على المنشورة مش مقيس — مفيش قراءة على المنشورة.
--
-- حدود على مستوى المستدعي (مهم — مش بتتحل بالترحيل ده): approve-expense/index.ts (حول
--   السطر 266) وprocess-payment/index.ts (حول السطر 281) بيمسكوا فشل الترحيل في catch
--   وبيسجلوه "non-fatal" ويكمّلوا، فالاعتماد/الدفعة بيتموا من غير قيد. الرفض اللي الترحيل
--   بيرجعه بيتبلع هناك. approve-invoice مختلف: بينادي approve_invoice_posted اللي بترحّل
--   جوه نفس المعاملة وبترجع الخطأ. إصلاح الاتنين دول تغيير على دوال Edge (أو دالة SQL
--   زي approve_expense_posted) — بره نطاق الترحيل ده.
--
-- نطاق التغطية (مهم): التحقق من الشركة بيغطي invoice وexpense وpayment بس — دول التلاتة
-- اللي بينادوا post_document_atomic في الريبو. مسارات الترحيل التانية (إشعار دائن، استلام
-- بضاعة، إشعار تسليم، فاتورة مشتريات، دفعات موردين) بتعمل قيودها من خلال دوالها الخاصة
-- (create_journal_for_*) ومش بتمر على الدالة دي، فمش مغطاة بالتحقق ده.
--
-- ترتيب الأقفال (واحد في كل المسار): (١) advisory lock على (شركة|نوع|رقم المستند)
--   → (٢) FOR SHARE على صف الفترة → (٣) إدخال القيد وسطوره وسجل الترحيل. مفيش مسار
--   بياخدهم بترتيب معاكس، فمفيش دورة أقفال في المسارات اللي اتقرت — وده مش حكم شامل
--   على كل مسارات النظام.
--
-- سجل الفشل: log_posting_failure بيكتب صف status='failed' جوه معاملة المستدعي نفسها.
--   لو المستدعي عمل rollback، الصف بيرجع معاه — يعني سجل الفشل مش دائم ومش دليل على
--   إن الرفض اتسجل.
--
-- الفهرس: التعريف مطابق للموجود من 20260526081514 (نفس الأعمدة والتعبير والشرط الجزئي
--   status='posted'). لو اتعمل هنا، بياخد قفل كتابة قصير على document_posting_log أثناء
--   الإنشاء. الرجوع مش بيتمسحه (مش من الترحيل ده).
--
-- الصلاحيات: مش بتتغير — SECURITY DEFINER · search_path=public · نفس التوقيع · نفس المنح
--   (authenticated + service_role، مفيش anon). كلها متفحوصة في سكربت التحقق.
--
-- الرجوع اتجرّب: الملف رجّع الدالة لـlen=6127 · md5=5ec39936c29ba953a6a73501b4863d61،
-- وسكربت التحقق فشل زي المتوقع (مفيش FOR SHARE)، وبعدها الترحيل اتعاد تاني ونفس البصمة.
--
-- مش متحقق هنا:
--   • مفيش قراءة ولا كتابة على قاعدة نظرة المنشورة. القياس على قاعدة مبنية من الريبو.
--   • وجود uq_dpl_source_event على القاعدة المنشورة مفترض من ملف الترحيل 20260526081514،
--     مش متأكد بالقراءة (المشروع في وضع تجميد كتابة). الملف بيتأكد منه ويوقّف لو مفيش.
--   • وجود صفوف مكررة قديمة على القاعدة المنشورة مش مقيس؛ الملف بيرفض الترحيل لو لقى.
--
-- ملف الرجوع: supabase/rollbacks/20261225230000_post_document_atomic_period_lock_idempotency_tenant.rollback.sql
-- سكربت التحقق: supabase/verifications/20261225230000_post_document_atomic.verify.sql

BEGIN;

-- (٠) شروط مسبقة: مفيش صفوف ترحيل مكررة قبل ما الفهرس الفريد يتفرض.
DO $$
DECLARE
  v_dups int;
BEGIN
  SELECT count(*) INTO v_dups
    FROM (
      SELECT 1
        FROM public.document_posting_log
       WHERE status = 'posted'
       GROUP BY tenant_id, document_type, document_id, COALESCE(reason,'')
      HAVING count(*) > 1
    ) d;
  IF v_dups > 0 THEN
    RAISE EXCEPTION 'DUPLICATE_POSTINGS: % مفتاح ترحيل مكرر في document_posting_log — نظّفهم قبل الترحيل', v_dups
      USING ERRCODE = 'check_violation';
  END IF;
END $$;

-- (١) الفهرس الفريد اللي منع التكرار بيعتمد عليه: موجود من 20260526081514، بنتأكد بس.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
     WHERE schemaname = 'public' AND indexname = 'uq_dpl_source_event'
  ) THEN
    CREATE UNIQUE INDEX uq_dpl_source_event
      ON public.document_posting_log (tenant_id, document_type, document_id, COALESCE(reason,''))
      WHERE status = 'posted';
  END IF;
END $$;

-- (٢) الدالة: نفس الجسم، خمس مواضع معدّلة (معلّمة بـGAP).

CREATE OR REPLACE FUNCTION public.post_document_atomic(p_event text, p_source_type text, p_source_id uuid, p_context jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid; v_existing uuid; v_journal_id uuid; v_period_id uuid;
  v_journal_date date; v_journal_number text;
  v_lines jsonb; v_line jsonb;
  v_account_id uuid; v_account_code text;
  v_amount numeric(15,2); v_side text;
  v_total_debit numeric(15,2) := 0; v_total_credit numeric(15,2) := 0;
  v_line_no int := 0; v_description text;
  v_rows int := 0;
  v_cc uuid; v_pr uuid; v_dp uuid;
  v_doc_table text; v_doc_tenant uuid; v_doc_rows int;
  v_constraint text;
BEGIN
  PERFORM set_config('app.writer', 'post_document_atomic', true);
  -- A signed-in caller can only post into their own company. The tenant_id inside the
  -- context is honoured only for the service-role edge functions (auth.uid() is null).
  IF auth.uid() IS NOT NULL THEN
    v_tenant := get_current_tenant();
    IF NULLIF(p_context->>'tenant_id','') IS NOT NULL
       AND (p_context->>'tenant_id')::uuid IS DISTINCT FROM v_tenant THEN
      RAISE EXCEPTION 'tenant mismatch' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_tenant := COALESCE(NULLIF(p_context->>'tenant_id','')::uuid, get_current_tenant());
  END IF;
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'لا يمكن تحديد المستأجر للترحيل' USING ERRCODE = 'check_violation';
  END IF;

  IF p_source_type IS NULL OR p_source_id IS NULL THEN
    RAISE EXCEPTION 'SOURCE_INVALID: مصدر المستند ناقص (type=%, id=%)', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  END IF;

  -- GAP 3 (company match): the document itself must belong to the company being posted into.
  -- p_context->>'tenant_id' is caller-supplied, so it proves nothing about the document.
  v_doc_table := CASE p_source_type
                   WHEN 'invoice' THEN 'invoices'
                   WHEN 'expense' THEN 'expenses'
                   WHEN 'payment' THEN 'payments'
                 END;
  IF v_doc_table IS NULL THEN
    RAISE EXCEPTION 'SOURCE_UNMAPPED: نوع المستند % مالوش جدول معروف — الترحيل مرفوض بدل ما يترحّل بلا تحقق شركة', p_source_type
      USING ERRCODE = 'check_violation';
  END IF;
  -- ثلاث حالات مختلفة، وكل واحدة ليها رسالة وERRCODE مختلف:
  --   (أ) مفيش صف خالص            → SOURCE_NOT_FOUND
  --   (ب) صف موجود وtenant_id NULL → SOURCE_TENANT_NULL (مستند بلا شركة — عيب بيانات،
  --       مش مستند مش موجود، ومينفعش يترحّل في شركة عشوائية)
  --   (ج) صف موجود لشركة تانية     → TENANT_MISMATCH
  EXECUTE format('SELECT tenant_id FROM public.%I WHERE id = $1', v_doc_table)
     INTO v_doc_tenant USING p_source_id;
  GET DIAGNOSTICS v_doc_rows = ROW_COUNT;   -- أدق من FOUND مع EXECUTE
  IF v_doc_rows = 0 THEN
    RAISE EXCEPTION 'SOURCE_NOT_FOUND: المستند % (%) مش موجود', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS NULL THEN
    RAISE EXCEPTION 'SOURCE_TENANT_NULL: المستند % (%) موجود بلا شركة (tenant_id = NULL) — حالة مش واردة على المخطط الحالي (tenant_id NOT NULL في invoices/expenses/payments)؛ بتظهر بس لو القيد اتشال', p_source_type, p_source_id
      USING ERRCODE = 'check_violation';
  ELSIF v_doc_tenant IS DISTINCT FROM v_tenant THEN
    RAISE EXCEPTION 'TENANT_MISMATCH: المستند بتاع شركة تانية (%) — الترحيل في الشركة % مرفوض', v_doc_tenant, v_tenant
      USING ERRCODE = '42501';
  END IF;

  -- GAP 2 (idempotency): serialise concurrent postings of the same document, so two sessions
  -- cannot both pass the pre-check below. Released automatically at commit/rollback.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_tenant::text || '|' || p_source_type || '|' || p_source_id::text, 0));

  SELECT journal_id INTO v_existing
    FROM public.document_posting_log
   WHERE tenant_id = v_tenant AND document_type = p_source_type
     AND document_id = p_source_id
     AND COALESCE(reason,'') = COALESCE(p_event,'')
     AND status = 'posted'
   LIMIT 1;
  IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;

  v_lines        := COALESCE(p_context->'lines','[]'::jsonb);
  v_journal_date := COALESCE((p_context->>'journal_date')::date, CURRENT_DATE);
  v_description  := COALESCE(p_context->>'description', p_event);

  IF jsonb_array_length(v_lines) < 2 THEN
    RAISE EXCEPTION 'يجب توفير سطرين محاسبيين على الأقل' USING ERRCODE = 'check_violation';
  END IF;

  SELECT id INTO v_period_id FROM public.fiscal_periods
   WHERE tenant_id = v_tenant
     AND v_journal_date BETWEEN start_date AND end_date
     AND status = 'open' AND is_closed IS NOT TRUE   -- الشرطين مع بعض: status وis_closed (فيه trigger بيزامنهم)
   ORDER BY start_date DESC LIMIT 1
     FOR SHARE;   -- GAP 1: hold the period row until commit, so a concurrent close waits for us
  IF v_period_id IS NULL THEN
    RAISE EXCEPTION 'لا توجد فترة محاسبية مفتوحة للتاريخ %', v_journal_date USING ERRCODE = 'check_violation';
  END IF;

  v_journal_number := 'JV-' || to_char(v_journal_date,'YYYYMMDD') || '-' || substr(replace(gen_random_uuid()::text,'-',''),1,8);

  BEGIN
    INSERT INTO public.journals(
      tenant_id, fiscal_period_id, journal_number, journal_date, description,
      is_posted, posted_at, source_type, source_id, created_by
    ) VALUES (
      v_tenant, v_period_id, v_journal_number, v_journal_date, v_description,
      true, now(), p_source_type, p_source_id, auth.uid()
    ) RETURNING id INTO v_journal_id;

    FOR v_line IN SELECT * FROM jsonb_array_elements(v_lines) LOOP
      v_line_no := v_line_no + 1;
      v_account_code := v_line->>'account_code';
      IF v_line->>'amount' IS NULL THEN
        RAISE EXCEPTION 'AMOUNT_MISSING: سطر من غير مبلغ — لا يُرحَّل مستند بسطر ناقص'
          USING ERRCODE = 'check_violation';
      END IF;
      v_amount := round((v_line->>'amount')::numeric, 2);
      IF v_amount < 0 THEN
        RAISE EXCEPTION 'AMOUNT_NEGATIVE: سطر بمبلغ سالب (%) — لا يُرحَّل مستند بمبلغ سالب', v_amount
          USING ERRCODE = 'check_violation';
      END IF;
      IF v_amount = 0 THEN CONTINUE; END IF;

      v_side := lower(v_line->>'side');
      IF v_side IS NULL OR v_side NOT IN ('debit','credit') THEN
        RAISE EXCEPTION 'SIDE_INVALID: سطر بجهة غير debit/credit (%) — لا يُرحَّل مستند بجهة غير معروفة', COALESCE(v_side,'NULL')
          USING ERRCODE = 'check_violation';
      END IF;

      SELECT pam.account_id INTO v_account_id
        FROM public.posting_account_map pam
       WHERE pam.tenant_id = v_tenant AND pam.posting_key = v_account_code
       LIMIT 1;
      IF v_account_id IS NULL THEN
        SELECT coa.id INTO v_account_id
          FROM public.chart_of_accounts coa
         WHERE coa.tenant_id = v_tenant AND coa.code = v_account_code
         LIMIT 1;
      END IF;
      IF v_account_id IS NULL THEN
        RAISE EXCEPTION 'لم يتم العثور على الحساب: %', v_account_code USING ERRCODE = 'check_violation';
      END IF;

      v_cc := NULLIF(v_line->>'cost_center_id','')::uuid;
      v_pr := NULLIF(v_line->>'project_id','')::uuid;
      v_dp := NULLIF(v_line->>'department_id','')::uuid;

      INSERT INTO public.journal_entries(
        tenant_id, journal_id, account_id, line_number, debit_amount, credit_amount, memo,
        cost_center_id, project_id, department_id
      ) VALUES (
        v_tenant, v_journal_id, v_account_id, v_line_no,
        CASE WHEN v_side='debit'  THEN v_amount ELSE 0 END,
        CASE WHEN v_side='credit' THEN v_amount ELSE 0 END,
        v_line->>'memo',
        v_cc, v_pr, v_dp
      );
      v_rows := v_rows + 1;

      IF v_side='debit'  THEN v_total_debit  := round(v_total_debit + v_amount, 2); END IF;
      IF v_side='credit' THEN v_total_credit := round(v_total_credit + v_amount, 2); END IF;
    END LOOP;

    IF v_rows = 0 THEN
      RAISE EXCEPTION 'EMPTY_JOURNAL: قيد بلا سطور — لا يُرحَّل مستند بلا مبلغ'
        USING ERRCODE = 'check_violation';
    END IF;

    IF abs(v_total_debit - v_total_credit) > 0.01 THEN
      RAISE EXCEPTION 'القيد غير متوازن: مدين=% / دائن=%', v_total_debit, v_total_credit USING ERRCODE = 'check_violation';
    END IF;

    UPDATE public.journals SET total_debit = v_total_debit, total_credit = v_total_credit WHERE id = v_journal_id;

    INSERT INTO public.document_posting_log(
      tenant_id, document_type, document_id, journal_id, status, reason, total_amount, created_by
    ) VALUES (
      v_tenant, p_source_type, p_source_id, v_journal_id, 'posted', p_event, v_total_debit, auth.uid()
    );

    RETURN v_journal_id;
  EXCEPTION
    WHEN unique_violation THEN
      -- GAP 2 belt and braces: if the log row was inserted by another session between our
      -- pre-check and our insert, this block is rolled back with our journal and we return
      -- the journal that won, instead of failing the caller.
      -- مقصورة على الفهرس المتوقع uq_dpl_source_event: أي تعارض تاني (زي journal_number)
      -- بيتصعّد زي ما هو، مش بيتحول لنجاح.
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
      IF v_constraint IS DISTINCT FROM 'uq_dpl_source_event' THEN RAISE; END IF;
      SELECT journal_id INTO v_existing
        FROM public.document_posting_log
       WHERE tenant_id = v_tenant AND document_type = p_source_type
         AND document_id = p_source_id
         AND COALESCE(reason,'') = COALESCE(p_event,'')
         AND status = 'posted'
       LIMIT 1;
      IF v_existing IS NOT NULL THEN RETURN v_existing; END IF;
      RAISE;
    WHEN OTHERS THEN
      PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
      RAISE;
  END;
END;
$function$;

-- (٣) الصلاحيات: CREATE OR REPLACE بيحافظ عليها، وبنعيد تأكيدها صريح.
REVOKE ALL ON FUNCTION public.post_document_atomic(text,text,uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_document_atomic(text,text,uuid,jsonb) TO authenticated, service_role;

COMMIT;
