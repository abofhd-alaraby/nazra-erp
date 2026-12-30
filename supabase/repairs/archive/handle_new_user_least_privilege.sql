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
  -- Least privilege: only the account that just created its own tenant becomes admin.
  -- Anyone joining an existing tenant starts on a view-only custom role and an admin must promote them.
  INSERT INTO public.user_roles (user_id, role, tenant_id, custom_role_id)
    SELECT NEW.id,
           CASE WHEN created_tenant OR EXISTS (
                  SELECT 1 FROM public.user_tenants ut
                   WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
                ) THEN 'admin'::public.app_role ELSE 'sales'::public.app_role END,
           tid,
           CASE WHEN created_tenant OR EXISTS (
                  SELECT 1 FROM public.user_tenants ut
                   WHERE ut.user_id = NEW.id AND ut.tenant_id = tid AND ut.role = 'owner'
                ) THEN NULL
                ELSE (SELECT id FROM public.custom_roles WHERE name = 'مشاهد' LIMIT 1) END
    WHERE NOT EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = NEW.id);
  RETURN NEW;
END;
$function$;

