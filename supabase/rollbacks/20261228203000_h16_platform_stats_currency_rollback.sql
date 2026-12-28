-- PENDING PARTNER REVIEW — DO NOT APPLY TO PRODUCTION
-- الملف ده معلّق مش متنفّذ. الكوميت مش تنفيذ.
-- sha256 المستلم: c06fa96bff566148f6573a3f1934ad3c91871bde2aab8e343a427a26f29e802c

-- رجوع الحزمة H16 — إرجاع get_platform_stats لنسختها اللي قبل تقسيم العملة
-- التكلفة: الصفحة بترجع تعرض مجموع بلا عملة (الرقم اللي كان قبل الحزمة).
-- مفيش بيانات بتضيع: الدالة قراءة فقط.

DO $$ BEGIN
  RAISE NOTICE 'H16 rollback | db=% | user=%', current_database(), current_user;
END $$;

CREATE OR REPLACE FUNCTION public.get_platform_stats()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  result jsonb;
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'Access denied: not a platform admin';
  END IF;

  SELECT jsonb_build_object(
    'total_tenants', (SELECT COUNT(*) FROM public.tenants),
    'active_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = true),
    'suspended_tenants', (SELECT COUNT(*) FROM public.tenants WHERE is_active = false),
    'total_users', (SELECT COUNT(*) FROM public.profiles),
    'basic_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'basic'),
    'professional_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'professional'),
    'enterprise_tier', (SELECT COUNT(*) FROM public.tenants WHERE subscription_tier = 'enterprise'),
    'monthly_invoices', (SELECT COUNT(*) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status)),
    'monthly_revenue', (SELECT COALESCE(SUM(total_amount), 0) FROM public.invoices WHERE created_at > now() - interval '30 days' AND public.is_approved_invoice(status, approval_status))
  ) INTO result;

  RETURN result;
END;
$function$;

DO $$
DECLARE v_src text;
BEGIN
  SELECT prosrc INTO v_src FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname = 'get_platform_stats';
  IF v_src LIKE '%monthly_revenue_by_currency%' THEN
    RAISE EXCEPTION 'H16 ROLLBACK FAILED: النسخة الجديدة لسه شغالة';
  END IF;
  RAISE NOTICE 'H16 ROLLBACK VERIFY | back to the single total';
END $$;
