-- rollback: 20261230107000_grants_tenants_write_authenticated
revoke insert, update, delete on table public.tenants      from authenticated;
revoke insert, update, delete on table public.user_tenants from authenticated;
