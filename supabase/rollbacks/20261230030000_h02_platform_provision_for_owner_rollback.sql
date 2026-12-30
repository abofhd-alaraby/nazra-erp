-- H02 rollback — إزالة دالتَي المنصة. مفيش بيانات بتتلمس، ومفيش جدول بيتغير.
drop function if exists public.platform_provision_tenant_for_owner(uuid, text, text, text, int);
drop function if exists public.platform_owner_candidates(text, int);
