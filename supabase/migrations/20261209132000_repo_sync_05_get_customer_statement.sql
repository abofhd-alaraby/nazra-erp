-- 20261209132000_repo_sync_05_get_customer_statement.sql · sha256(lines 2..N) = 4a8acc1b48b6c30fcbfe9eaefaaa7d373f10d25b85890c9391bfcb559b129a26
-- repo_sync 05/05 — get_customer_statement: نوع الإرجاع اتغيّر، فالـCREATE OR REPLACE مش كفاية.
-- التوقيع: public.get_customer_statement(uuid, date, date) · المنشورة هي المرجع.
-- جرد التبعيات على المنشورة قبل الكتابة: pg_depend على الدالة = صفر صفوف؛
--   صفر view، صفر policy، صفر دالة تانية بتذكرها في prosrc.
-- قبل الحذف على المنشورة: proacl = postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres
--   · owner = postgres · obj_description = NULL · anon = false.
-- بعد الإنشاء بيتم رجوع نفس المنح بالظبط: REVOKE من PUBLIC (الإنشاء الافتراضي بيمنح PUBLIC)
-- ثم EXECUTE لـauthenticated و service_role — نفس اللي على المنشورة، و anon مش عليه منح.
-- جوّه transaction واحدة: DROP + CREATE + GRANT. لو أي خطوة فشلت الكل بيرجع.
-- idempotent: DROP FUNCTION IF EXISTS + CREATE → إعادة بناء نفس الجسم.

BEGIN;

DROP FUNCTION IF EXISTS public.get_customer_statement(uuid, date, date);

CREATE OR REPLACE FUNCTION public.get_customer_statement(_customer_id uuid, _date_from date DEFAULT NULL::date, _date_to date DEFAULT NULL::date)
 RETURNS TABLE(entry_date timestamp with time zone, entry_type text, reference text, debit numeric, credit numeric, running_balance numeric, balance_before numeric, balance_after numeric, in_balance boolean, status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.customers t
                  WHERE t.id = _customer_id AND t.tenant_id = public.get_current_tenant()) THEN
    RAISE EXCEPTION 'NOT_FOUND';
  END IF;

  RETURN QUERY
  WITH opening AS (
    SELECT COALESCE(c.opening_balance, 0)::numeric AS v FROM public.customers c WHERE c.id = _customer_id
  ),
  all_entries AS (
    -- الفواتير المعتمدة (مدين)
    SELECT i.created_at AS entry_date, 'فاتورة'::text AS entry_type, i.invoice_number::text AS reference,
           i.total_amount AS debit, 0::numeric AS credit, 1 AS sort_rank, true AS in_balance,
           CASE i.payment_status WHEN 'paid' THEN 'مسدد' WHEN 'partial' THEN 'جزئي' ELSE 'معلق' END AS status
      FROM public.invoices i
     WHERE i.customer_id = _customer_id
       AND i.status <> 'cancelled'
       AND public.is_approved_invoice(i.status, i.approval_status)

    UNION ALL

    -- الدفعات المرتبطة بفواتير معتمدة (دائن، داخل الرصيد)
    SELECT p.payment_date::timestamptz, 'دفعة'::text, p.payment_number::text,
           0::numeric, p.amount, 2, true, 'مسدد'::text
      FROM public.payments p
      JOIN public.invoices i ON i.id = p.invoice_id
     WHERE p.customer_id = _customer_id
       AND i.status <> 'cancelled'
       AND public.is_approved_invoice(i.status, i.approval_status)

    UNION ALL

    -- إشعارات الدائن (دائن)
    SELECT cn.created_at, 'مرتجع'::text, cn.credit_note_number::text,
           0::numeric, cn.amount, 3, true,
           CASE cn.status WHEN 'approved' THEN 'معتمد' ELSE 'معلق' END
      FROM public.credit_notes cn
     WHERE cn.customer_id = _customer_id AND cn.status <> 'cancelled'

    UNION ALL

    -- الدفعات على مستندات غير معتمدة: سطر واحد مجمّع، بره الرصيد
    SELECT MAX(p.payment_date)::timestamptz, 'دفعات على مستندات غير معتمدة'::text,
           (COUNT(*)::text || ' دفعة')::text, 0::numeric, SUM(p.amount), 4, false, 'خارج الرصيد'::text
      FROM public.payments p
      JOIN public.invoices i ON i.id = p.invoice_id
     WHERE p.customer_id = _customer_id
       AND i.status <> 'cancelled'
       AND NOT public.is_approved_invoice(i.status, i.approval_status)
    HAVING COUNT(*) > 0
  ),
  filtered AS (
    SELECT ae.* FROM all_entries ae
     WHERE (_date_from IS NULL OR ae.entry_date >= _date_from::timestamptz)
       AND (_date_to IS NULL OR ae.entry_date <= (_date_to::timestamptz + interval '1 day' - interval '1 second'))
  ),
  ordered AS (
    SELECT f.*, ROW_NUMBER() OVER (ORDER BY f.entry_date ASC, f.sort_rank ASC, f.reference ASC) AS seq
      FROM filtered f
  ),
  running AS (
    SELECT o.*,
           (SELECT v FROM opening)
             + COALESCE(SUM(CASE WHEN o.in_balance THEN o.debit - o.credit ELSE 0 END)
                        OVER (ORDER BY o.seq ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 0) AS after_bal,
           (SELECT v FROM opening)
             + COALESCE(SUM(CASE WHEN o.in_balance THEN o.debit - o.credit ELSE 0 END)
                        OVER (ORDER BY o.seq ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS before_bal
      FROM ordered o
  )
  SELECT r.entry_date, r.entry_type, r.reference, r.debit, r.credit,
         r.after_bal, r.before_bal, r.after_bal, r.in_balance, r.status
    FROM running r
   ORDER BY r.seq;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_customer_statement(uuid, date, date) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.get_customer_statement(uuid, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_statement(uuid, date, date) TO service_role;

COMMIT;
