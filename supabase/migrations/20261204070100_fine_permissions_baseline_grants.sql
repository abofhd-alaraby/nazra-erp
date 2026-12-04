-- 2026-12-04  keep today's behaviour for the fine keys (baseline grants)
--
-- The catalogue starts empty, and an empty catalogue would deny every fine key to
-- every non-admin: discounts and price edits blocked by the new triggers, drafts
-- hidden. To change nothing for existing users, every existing custom role is
-- granted every fine key of the sections it can already see. Admins are unaffected
-- (always allowed). Tightening later is a normal role/user edit, not a code change.
--
-- Additive: inserts only, on conflict do nothing.

insert into public.role_permission_items (tenant_id, role_id, item_key, allowed)
select r.tenant_id, r.id, c.key, true
from public.custom_roles r
join public.permission_catalog c on true
on conflict (role_id, item_key) do nothing;
