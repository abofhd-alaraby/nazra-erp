-- معرّفات محجوبة من المستودع العام — تتحدد وقت التشغيل
DELETE FROM public.user_tenants WHERE user_id='{{USER_ID}}' AND tenant_id='{{TENANT_ID}}';
DELETE FROM public.tenants WHERE id='{{TENANT_ID}}' AND NOT EXISTS (SELECT 1 FROM public.user_tenants ut WHERE ut.tenant_id='{{TENANT_ID}}');
CREATE UNIQUE INDEX IF NOT EXISTS user_tenants_one_default_per_user ON public.user_tenants(user_id) WHERE is_default;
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
BEGIN
  tname := COALESCE(NULLIF(NEW.raw_user_meta_data ->> 'full_name', ''), split_part(NEW.email, '@', 1));
  tslug := lower(regexp_replace(tname, '[^a-zA-Z0-9]+', '-', 'g')) || '-' || substr(NEW.id::text, 1, 8);
  INSERT INTO public.profiles (id, full_name) VALUES (NEW.id, tname) ON CONFLICT (id) DO NOTHING;
  SELECT ut.tenant_id INTO tid FROM public.user_tenants ut WHERE ut.user_id = NEW.id AND ut.is_default LIMIT 1;
  IF tid IS NULL THEN
    INSERT INTO public.tenants (name, slug) VALUES (tname, tslug) RETURNING id INTO tid;
    INSERT INTO public.user_tenants (user_id, tenant_id, role, is_default) VALUES (NEW.id, tid, 'owner', true);
  END IF;
  INSERT INTO public.user_roles (user_id, role, tenant_id)
    SELECT NEW.id, 'admin', tid
    WHERE NOT EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = NEW.id);
  RETURN NEW;
END;
$function$;
