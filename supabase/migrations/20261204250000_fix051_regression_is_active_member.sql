-- FIX-051 regression: is_active_member(uuid) was created by FIX-050 (3/3) after FIX-051 ran,
-- so it came up with the default PUBLIC execute and was callable with the anon key (it tells a
-- caller whether any user id belongs to an active account). Same pattern as the other 20.
revoke execute on function public.is_active_member(uuid) from public, anon;
grant execute on function public.is_active_member(uuid) to authenticated, service_role;
