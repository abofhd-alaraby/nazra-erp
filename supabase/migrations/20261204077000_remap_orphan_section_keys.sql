-- 2026-12-04  remap orphan section keys to real sections
--
-- 18 policies pass section keys that do not exist in role_section_permissions
-- ('sales', 'purchases', 'supplier_payments'), so check_section_permission always
-- returns false for a non-admin there: the control cannot be granted from the
-- sections screen and toggling purchase_orders or sales_orders has no effect on
-- those documents.
--
-- Mapping: sales -> sales_orders, purchases -> purchase_orders,
--          supplier_payments -> payments.
--
-- ALTER POLICY only (no policy is dropped, no role branch is touched). Because
-- role_section_permissions is all-false for every custom role today, this changes
-- nobody's access right now: it turns an ungrantable control into a grantable one.

do $$
declare
  r record;
  new_qual text;
  new_check text;
  map_key text;
  mapped text;
begin
  for r in
    select schemaname, tablename, policyname, qual, with_check
      from pg_policies
     where schemaname='public'
       and (coalesce(qual,'') ~ '''(sales|purchases|supplier_payments)''::text'
            or coalesce(with_check,'') ~ '''(sales|purchases|supplier_payments)''::text')
  loop
    new_qual := r.qual;
    new_check := r.with_check;

    foreach map_key in array array['sales','purchases','supplier_payments'] loop
      mapped := case map_key
                  when 'sales' then 'sales_orders'
                  when 'purchases' then 'purchase_orders'
                  else 'payments'
                end;

      if new_qual is not null then
        new_qual := replace(new_qual, 'check_section_permission(auth.uid(), ''' || map_key || '''::text',
                                        'check_section_permission(auth.uid(), ''' || mapped || '''::text');
      end if;
      if new_check is not null then
        new_check := replace(new_check, 'check_section_permission(auth.uid(), ''' || map_key || '''::text',
                                          'check_section_permission(auth.uid(), ''' || mapped || '''::text');
      end if;
    end loop;

    if new_qual is distinct from r.qual then
      execute format('alter policy %I on %I.%I using (%s)', r.policyname, r.schemaname, r.tablename, new_qual);
    end if;
    if new_check is distinct from r.with_check then
      execute format('alter policy %I on %I.%I with check (%s)', r.policyname, r.schemaname, r.tablename, new_check);
    end if;
  end loop;
end $$;
