-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: d1e18d1046dce1e93792232e47325754abec3304b4440d278ace6e7b8137057b

-- ============================================================================
-- H16 — إيراد المنصّة بعملته: get_platform_stats ما يرجّعش رقم بلا عملة
-- العيب: الصفحة بتعرض مجموع إيراد كل الشركات في آخر ٣٠ يوم كرقم واحد، والعملة كانت
-- بتتكتب في الواجهة يدويًا «ج.م». يعني لو شركة بقيت بعملة تانية، الرقم بيبقى غلط بصمت:
-- مجموع جنيه ودولار في رقم واحد، ومكتوب جنبه جنيه.
--
-- الحل هنا: الدالة بترجّع تقسيم الإيراد بالعملة، من إعدادات كل شركة (company_settings.currency
-- لصاحب الفاتورة). الواجهة بعدها تعرض عملة واحدة لو العملة واحدة، وتفصلهم لو أكتر من واحدة.
-- مفاتيح الدالة القديمة كلها زي ما هي (مافيش كسر لمستهلك تاني)، والمنح مش بتتغيّر
-- لأن CREATE OR REPLACE بيحافظ على صلاحيات الدالة.
--
-- monthly_revenue القديم لسه موجود ولازم يتقرأ كـ«مجموع مختلط» لو فيه أكتر من عملة؛
-- أي مستهلك جديد يستخدم monthly_revenue_by_currency ومش monthly_revenue.
-- ما بيغيّرش أي رقم محفوظ، ولا بيكتب صف، ولا بيلمس RLS ولا صلاحيات.
-- ============================================================================

DO $$ BEGIN
  RAISE NOTICE 'H16 execute | db=% | user=%', current_database(), current_user;
END $$;

CREATE OR REPLACE FUNCTION public.get_platform_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  result jsonb;
  v_by_currency jsonb;
  v_currency_count int;
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Access denied: not a platform admin';
  END IF;

  -- إيراد آخر ٣٠ يوم مقسوم بعملة الشركة اللي الفاتورة بتاعتها.
  -- عملة الإعدادات نص حر (الافتراضي 'ج.م')، والقيمة الفاضية بتترجع للافتراضي.
  -- أكتر من صف إعدادات لنفس الشركة مش المفروض يحصل؛ LATERAL بياخد الأحدث بدل ما يضاعف المبلغ.
  WITH rev AS (
    SELECT COALESCE(NULLIF(btrim(cs.currency), ''), 'ج.م') AS currency,
           COALESCE(SUM(i.total_amount), 0)::numeric(15,2) AS amount,
           COUNT(*)::int AS invoices
      FROM public.invoices i
      LEFT JOIN LATERAL (
        SELECT s.currency
          FROM public.company_settings s
         WHERE s.tenant_id = i.tenant_id
         ORDER BY s.updated_at DESC NULLS LAST, s.id DESC
         LIMIT 1
      ) cs ON true
     WHERE i.created_at > now() - interval '30 days'
       AND public.is_approved_invoice(i.status, i.approval_status)
     GROUP BY 1
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object('currency', currency, 'amount', amount, 'invoices', invoices)
             ORDER BY currency
           ),
           '[]'::jsonb
         ),
         count(*)::int
    INTO v_by_currency, v_currency_count
    FROM rev;

  SELECT jsonb_build_object(
    'total_tenants', (SELECT COUNT(*) FROM public.tenants),
    'active_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = true),
    'suspended_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = false),
    'total_users', (SELECT COUNT(*) FROM public.profiles),
    'basic_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'basic'),
    'professional_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'professional'),
    'enterprise_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'enterprise'),
    'monthly_invoices', (SELECT COUNT(*) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status)),
    'monthly_revenue', (SELECT COALESCE(SUM(total_amount), 0) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status)),
    -- الجديد: العملة مع الرقم. مجموع بلا عملة مش رقم.
    'monthly_revenue_by_currency', v_by_currency,
    'monthly_revenue_currencies', (
      SELECT COALESCE(jsonb_agg(e->>'currency' ORDER BY e->>'currency'), '[]'::jsonb)
        FROM jsonb_array_elements(v_by_currency) e
    ),
    'monthly_revenue_mixed_currency', (v_currency_count > 1),
    'monthly_revenue_currency', CASE WHEN v_currency_count = 1 THEN (v_by_currency->0->>'currency') ELSE NULL END
  ) INTO result;

  RETURN result;
END;
$function$;

DO $$
DECLARE
  v_src text;
  v_def boolean;
BEGIN
  SELECT prosrc, prosecdef INTO v_src, v_def
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'get_platform_stats'
     AND pg_get_function_identity_arguments(p.oid) = '';

  IF v_src IS NULL THEN
    RAISE EXCEPTION 'H16 VERIFY FAILED: get_platform_stats() مش موجودة';
  END IF;
  IF NOT v_def THEN
    RAISE EXCEPTION 'H16 VERIFY FAILED: get_platform_stats() لازم تكون SECURITY DEFINER';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = 'get_platform_stats'
       AND p.proconfig::text LIKE '%public, pg_temp%'
  ) THEN
    RAISE EXCEPTION 'H16 VERIFY FAILED: search_path لازم يكون public قبل pg_temp. pg_temp لوحدها موجودة في الترتيب الغلط (pg_temp, public) أخطر من غيابها، لأن المخطط المؤقت بيتفحص الأول';
  END IF;
  IF v_src NOT LIKE '%monthly_revenue_by_currency%' THEN
    RAISE EXCEPTION 'H16 VERIFY FAILED: النسخة القديمة لسه شغالة (مفيش تقسيم بالعملة)';
  END IF;
  IF v_src NOT LIKE '%''monthly_revenue''%' THEN
    RAISE EXCEPTION 'H16 VERIFY FAILED: مفتاح monthly_revenue القديم ضاع';
  END IF;
  RAISE NOTICE 'H16 VERIFY | get_platform_stats ok | md5=%', md5(v_src);
END $$;
