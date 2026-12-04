DO $$
DECLARE t uuid := 'a0000000-0000-0000-0000-000000000001';
BEGIN
  UPDATE public.chart_of_accounts SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.product_categories SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.customer_categories SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.system_settings SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.warehouses SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.custom_roles SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.fiscal_periods SET tenant_id=t WHERE tenant_id IS NULL;
  UPDATE public.company_settings SET tenant_id=t WHERE tenant_id IS NULL;
END $$;
