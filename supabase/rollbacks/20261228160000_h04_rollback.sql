-- =====================================================================
-- H04-v1 ROLLBACK — يعيد الحالة المنشورة المقيسة 2026-12-28 14:10 القاهرة
-- ترتيب معاكس تمامًا لملف التنفيذ. مفيش أي بيانات مستخدم بتتمسح.
-- =====================================================================

-- 4.24 رجوع: تريجر التأكيد والدوال الجديدة (قبل إرجاع handle_new_user)
drop trigger if exists on_auth_user_confirmed on auth.users;
drop function if exists public.claim_invite_on_confirm();
drop function if exists public.claim_invite(text);
drop function if exists public.redeem_invite(uuid, text);

-- 4.17 رجوع
drop trigger if exists audit_user_limit_overrides on public.user_limit_overrides;
alter table public.user_limit_overrides alter column created_by drop default;

-- 4.24 رجوع: handle_new_user الأصلي (منقول حرفيًا من المنشورة 2026-12-28 14:14)
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $fn$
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
$fn$;

-- 4.24 رجوع: الدوال والجدول
drop function if exists public.revoke_invite(uuid);
drop function if exists public.list_invites();
drop function if exists public.create_invite(text, public.app_role, uuid, integer);
-- الدعوات اللي اتعملت بعد التنفيذ مش بتتمسح: بتتحفظ في جدول أرشيف قبل إسقاط الجدول
do $$
begin
  if exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
              where n.nspname='public' and c.relname='invite_redemption_attempts' and c.relkind='r')
     and exists (select 1 from public.invite_redemption_attempts) then
    execute 'create table if not exists public.invite_attempts_rollback_archive as select * from public.invite_redemption_attempts';
  end if;
end $$;
drop table if exists public.invite_redemption_attempts cascade;
do $$
begin
  if exists (select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
              where n.nspname='public' and c.relname='invites' and c.relkind='r')
     and exists (select 1 from public.invites) then
    execute 'create table if not exists public.invites_rollback_archive as select * from public.invites';
  end if;
end $$;
drop table if exists public.invites cascade;

