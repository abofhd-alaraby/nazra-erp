-- 20261226203000_chart_global_accounts.sql
--
-- الغرض: الحسابات العامة (tenant_id IS NULL) تبقى قابلة للترحيل من جلسة مستخدم مسجّل،
-- والترحيل يمر على مصدر واحد للحل: public.resolve_posting_account.
--
-- الحالة المقيسة قبل الترحيل:
--   · الشجرة المزروعة ٢٩ حسابًا، كلها tenant_id = NULL ما عدا 1250 و1290.
--   · صفوف posting_account_map العشرة للمستأجر المزروع بتشاور كلها على حسابات عامة.
--   · recalc_account_balance بترفض أي حساب tenant_id بتاعه مش المستأجر الحالي (RAISE 'NOT_FOUND')
--     لأي مستخدم مسجّل — وsettle_invoices_atomic بترفض أي تسوية بلا هوية مستخدم (SERVICE_ROLE_ONLY)،
--     يعني الشرط دايماً شغال في مسار التسوية.
--   · post_document_atomic بتدوّر على الكود بشرط coa.tenant_id = v_tenant، فما بتلاقيش الحساب العام.
--   · مقيس: مستأجر جديد بصفوف خريطة مزروعة، تسوية ٤٠٠ كجلسة authenticated → NOT_FOUND عند أول سطر قيد.
--
-- التغيير:
--   ١) recalc_account_balance: الشرط يقبل الحساب العام —
--      (t.tenant_id is null or t.tenant_id = get_current_tenant()) — ومعه القاعدة المشتركة
--      public.compat_global_allowed(get_current_tenant(), p_account_id): وضع existing، و(تثبيت فيه
--      مستأجر واحد، أو الحساب مربوط بالمستأجر ده ومش مربوط بأي مستأجر تاني). نفس الدالة اللي
--      resolve_posting_account بيناديها — قاعدة واحدة مكتوبة مرة واحدة.
--      Compatibility path for existing installations. Not proven isolation, and not a launch-scope
--      decision. Under review. الشركات الجديدة بتاخد شجرة ملكها من التزويد، وما بتمرش على المسار ده.
--   ٢) post_document_atomic: الحل عبر public.resolve_posting_account بدل تكرار البحث
--      (خريطة ← شجرة المستأجر بالكود ← الشجرة العامة بالكود ← NULL).
--   لا تغيير في ensure_credit_note_posting_accounts: شرطها أصلًا (tenant_id = v_tenant OR tenant_id IS NULL).
--   لا تغيير في ensure_logistics_posting_accounts: شكلها مختلف، بتنشئ حسابات خاصة بالمستأجر بأكواد
--     (1.1.4 · 2.1.5 · 1.1.6 · 4.2.2) غير موجودة في الشجرة العامة، وما بتقارنش بـget_current_tenant.
--     ومقيس إنها بتفشل قبل أي إسناد: {"success": false, "error": "type \"normal_balance_type\" does not exist",
--     "sqlstate": "42704"} — النوع اللي بتصبّه مش موجود في السكيما أصلًا. عيب قائم في الدالة، مش من الترحيل، ومش بيتصلح هنا.
--
-- مُقرَّر ومنفّذ في 20261226200000 (مش بنود مفتوحة):
--   أ. «الشركة» = صف المستأجر: مفيش جدول companies/organizations/branches في السكيما (مقيس)،
--      وcompany_settings مربوط بـtenant_id. أي شركة تانية = مستأجر تاني.
--   ب. حالة التثبيت صريحة في public.installation_settings (صف واحد، mode = 'existing' | 'fresh')،
--      وresolve بيقراها بدل استنتاج الحالة من صفوف الخريطة.
--   ج. مسار إصلاح الخريطة الجزئية: public.repair_posting_accounts(uuid) — أداة إدارية idempotent،
--      بترمي PARTIAL_MAP_NEEDS_MANUAL_REVIEW لو المستأجر عنده حسابات وخريطة جزئية.
--   هـ. Engineering decisions taken under delegated technical authority. Not Mohamed's decisions,
--      and not a launch-scope decision.
--
--   د. تشخيص الأب المعكوس: private.account_tree_diagnostics — تقرير للقراءة بس، بلا تعديل تلقائي.
--
-- بنود مفتوحة (١٣ بندًا):
--   1. تعريف الرصيد مكتوب مرة واحدة في 20261226200000: الرصيد مرتبط بصف الحساب، والحساب العام
--      مسار توافق لتثبيت قائم فيه شركة واحدة. مفيش تعريف تاني هنا.
--   2. الرصيد المشترك على الحساب العام: isolation غير مُثبت — under review.
--   3. إعادة الحساب أوسع من الحل: recalc_account_balance بتجمّع قيود journal_entries على مستوى
--      account_id بلا بُعد مستأجر، وتكتب current_balance على صف الحساب. ضبط الحل (resolve) ما
--      بيضبطش التجميع نفسه. ده جوهر بند التعدد، ومش بيتحل في الترحيل ده.
--   4. تعريف current_balance ما اتغيّرش وما اتحوّلش لرصيد لكل شركة — بند التعدد.
--   5. المستأجر الموجود اللي صفوفه بتشاور على حسابات عامة: مسار توافق معلن، ومعالجته بند التعدد.
--   6. مستأجر خريطته فاضية ومالوش حسابات خاصة: الحل بالمفتاح بيرجّع NULL (فشل بصوت عالي) لحد ما
--      يتصلّح بـrepair_posting_accounts أو يتزوّد.
--   7. إنشاء مستخدم جديد بيرمي CUSTOM_ROLE_REQUIRED لأن handle_new_user بيسند دور غير مزروع.
--   8. ensure_logistics_posting_accounts بترمي type normal_balance_type does not exist (42704) — عيب قائم.
--   9. الشجرة العامة قالب: لو ناقصة، التزويد بيرمي TEMPLATE_INCOMPLETE بدل ربط بحساب مشترك.
--  10. الـbackfill بيزوّد المستأجرين اللي خريطتهم فاضية تمامًا بس؛ خريطة جزئية ما بتتصلحش تلقائيًا.
--  11. مفيش إصلاح تلقائي لشجرة قائمة فيها دورة أو أب لمستأجر تاني — التقرير بيشخّص بس.
--  12. الربط المزدوج (حساب عام مربوط بأكتر من مستأجر) بيترفض للاتنين، وفكّ الربط إجراء يدوي — مفيش أداة له.
--  13. باقي بنود المراجعة الأخيرة: محتاج نصها الحرفي من التقرير — ما بيتكتبش من الذاكرة.
-- Rollback: out of scope for this review.

BEGIN;

CREATE OR REPLACE FUNCTION public.recalc_account_balance(p_account_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_normal text;
  v_debit numeric;
  v_credit numeric;
  v_balance numeric;
BEGIN
  -- direct calls (not from a trigger) need accounting/edit
  IF pg_trigger_depth() = 0 AND auth.uid() IS NOT NULL
     AND NOT public.check_section_permission(auth.uid(), 'accounting', 'edit') THEN
    RAISE EXCEPTION 'PERMISSION_DENIED';
  END IF;
  -- tenant guard: the record must belong to the caller's company
  -- Signed-in callers: the account must belong to their company.
  -- auth.uid() IS NULL means service_role / cron / migration (trusted server contexts, no tenant context):
  -- there get_current_tenant() is NULL by design, so the check would reject every legitimate posting.
  if auth.uid() is not null and not exists (
    select 1 from public.chart_of_accounts t
     where t.id = p_account_id and (t.tenant_id is null or t.tenant_id = public.get_current_tenant())
  ) then
    raise exception 'NOT_FOUND';
  end if;

  -- نفس القاعدة المشتركة اللي resolve بيناديها: وضع existing + (مستأجر واحد أو الحساب ملك ده ومش مربوط بغيره).
  if exists (select 1 from public.chart_of_accounts t
              where t.id = p_account_id and t.tenant_id is null)
     and not public.compat_global_allowed(public.get_current_tenant(), p_account_id) then
    raise exception 'GLOBAL_ACCOUNT_NOT_ALLOWED: الحساب % عام ومش مسموح للمستأجر الحالي — الشجرة لازم تكون ملك الشركة، والحساب المشترك مش مسار تعدد شركات', p_account_id
      using errcode = 'check_violation';
  end if;

  IF p_account_id IS NULL THEN RETURN; END IF;

  -- lock the account first: a concurrent posting waits here, then sums with a fresh snapshot,
  -- so its total includes the other posting and a stale total is never written back
  SELECT normal_balance::text INTO v_normal
  FROM public.chart_of_accounts WHERE id = p_account_id FOR UPDATE;
  IF v_normal IS NULL THEN RETURN; END IF;

  SELECT COALESCE(SUM(e.debit_amount), 0), COALESCE(SUM(e.credit_amount), 0)
    INTO v_debit, v_credit
  FROM public.journal_entries e
  JOIN public.journals j ON j.id = e.journal_id
  WHERE e.account_id = p_account_id
    AND j.is_posted = true;

  IF lower(v_normal) = 'credit' THEN
    v_balance := v_credit - v_debit;
  ELSE
    v_balance := v_debit - v_credit;
  END IF;

  PERFORM set_config('app.balance_writer', '1', true);
  UPDATE public.chart_of_accounts
     SET current_balance = v_balance,
         updated_at = now()
   WHERE id = p_account_id
     AND current_balance IS DISTINCT FROM v_balance;
  PERFORM set_config('app.balance_writer', '', true);
END
$function$;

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
     AND status = 'open'
   ORDER BY start_date DESC LIMIT 1;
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

      v_account_id := public.resolve_posting_account(v_tenant, v_account_code);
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
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.log_posting_failure(v_tenant, p_source_type, p_source_id, p_event, SQLERRM);
    RAISE;
  END;
END;
$function$;

COMMIT;
