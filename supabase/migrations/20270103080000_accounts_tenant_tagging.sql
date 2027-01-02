-- 20270102085000_accounts_tenant_tagging.sql
--
-- Split out of 20270102090000 on purpose, and numbered before it: the guard in that file requires
-- every mapped account to belong to the tenant, so the tagging has to run first. On a database
-- built from these migrations, 27 of the 29 accounts have
-- tenant_id null: the guard was right, an account with no tenant is not this tenant's account.
--
-- Tagging is unambiguous only with one company. With two, a tenant-less account could belong to
-- either, and guessing would hand one company another's balances. So this block decides:
--   * no null accounts -> say so and move on;
--   * one tenant       -> tag the null rows with it;
--   * more than one    -> raise, and write nothing.
--
-- It lives in its own file so that a database where the answer is "more than one" fails HERE,
-- with a message about tagging, instead of failing the migration that widens the key check and
-- installs the provisioning guard - three unrelated changes refused because of one ambiguous
-- data question.
--
-- Effect, measured before and after on the local build: the four restrictive policies on
-- chart_of_accounts filter tenant_id = get_current_tenant(), so a null-tenant account is
-- invisible to every authenticated user today. After tagging they are visible to their own
-- tenant, and the joins that resolve an account by code start finding them instead of returning
-- nothing. Nothing is hidden by this; the direction is exposure to the owning tenant only.

BEGIN;

do $tag$
declare
  _tenants integer;
  _nulls integer;
  _tagged integer;
begin
  select count(*) into _tenants from public.tenants;
  select count(*) into _nulls from public.chart_of_accounts where tenant_id is null;

  if _nulls = 0 then
    raise notice 'ACCOUNT_TAGGING nothing to do: no account without a tenant';
    return;
  end if;

  if _tenants <> 1 then
    raise exception 'ACCOUNT_TAGGING_AMBIGUOUS: % accounts have no tenant and the database has % companies. Tagging would guess which company owns which balance. Resolve this by hand.', _nulls, _tenants
      using errcode = '23514';
  end if;

  update public.chart_of_accounts c set tenant_id = t.id from public.tenants t where c.tenant_id is null;
  get diagnostics _tagged = row_count;
  raise notice 'ACCOUNT_TAGGING tagged=% of % null accounts onto the only company', _tagged, _nulls;
end $tag$;

COMMIT;
