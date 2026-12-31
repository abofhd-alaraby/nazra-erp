-- تراجع W2-04
begin;
drop policy if exists invoice_items_delete_permission_gate on public.invoice_items;
create policy invoice_items_delete_policy on public.invoice_items
  for delete to authenticated
  using (tenant_id = public.get_current_tenant()
         and (public.has_role(auth.uid(), 'admin'::public.app_role)
              or public.has_role(auth.uid(), 'sales'::public.app_role)));

drop policy if exists "platform admins manage rate limit config" on public.rate_limit_config;
create policy "Admins can manage rate limit config" on public.rate_limit_config
  for all to authenticated using (public.has_role(auth.uid(), 'admin'::public.app_role));
commit;
