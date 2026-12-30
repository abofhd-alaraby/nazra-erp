BEGIN;
INSERT INTO public.tenants (id, name, slug, is_active)
VALUES ('b0000000-0000-0000-0000-0000000000b1', 'مستأجر اختبار العزل', 'isolation-test', true)
ON CONFLICT DO NOTHING;
INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
                        created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
VALUES ('c0000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated', 'isolation-test@example.invalid', crypt('x', gen_salt('bf')), now(),
        now(), now(), '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb);
UPDATE public.user_tenants SET tenant_id = 'b0000000-0000-0000-0000-0000000000b1'
WHERE user_id = 'c0000000-0000-0000-0000-0000000000c1';
INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default)
VALUES ('c0000000-0000-0000-0000-0000000000c1', 'b0000000-0000-0000-0000-0000000000b1', 'admin', true)
ON CONFLICT DO NOTHING;
SELECT set_config('request.jwt.claims',
  '{"sub":"c0000000-0000-0000-0000-0000000000c1","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;
SELECT 'current_tenant' AS check, COALESCE(public.get_current_tenant()::text,'null') AS n
UNION ALL SELECT 'customers_visible', count(*)::text FROM public.customers
UNION ALL SELECT 'invoices_visible', count(*)::text FROM public.invoices
UNION ALL SELECT 'suppliers_visible', count(*)::text FROM public.suppliers
UNION ALL SELECT 'journals_visible', count(*)::text FROM public.journals;
RESET ROLE;
ROLLBACK;
