DELETE FROM public.company_settings a
USING public.company_settings b
WHERE a.tenant_id = b.tenant_id AND a.created_at > b.created_at;
CREATE UNIQUE INDEX IF NOT EXISTS company_settings_one_per_tenant ON public.company_settings(tenant_id);
