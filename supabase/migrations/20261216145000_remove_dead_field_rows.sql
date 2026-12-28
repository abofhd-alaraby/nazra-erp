-- 20261216145000  dead field-permission rows: REPORT ONLY, no delete
--
-- This number was first pushed with a DELETE. It is not applied anywhere, and the delete is withdrawn:
-- removing a permission row is a decision, not a cleanup, and it saves nothing today. What is left is
-- a report — it counts the rows that no reader asks for and says so, and changes nothing.
--
-- MEASURED (published export 16 Dec 2026 03:34): role_field_permissions holds 10 rows, five
-- (section, field) pairs across two roles. Four of the five are read by the app (useMoneyVisibility):
-- invoices.money, invoices.total_amount, invoices.paid_amount, customers.money. The fifth,
-- `invoices.remaining`, is read by nothing — the screen builds its switches from its own field list and
-- no gate reads the column. Two rows carry it, both can_view = false (أمين مخزن, مشاهد).
--
-- WHAT TO DO WITH THEM: nothing in this package. If they are ever removed, that is its own package with
-- its own decision, and by then the same report below will say whether the count is still two.
--
-- This migration creates no object, changes no row and writes no data. It is here so the number stays
-- in the chain and nobody re-uses it for a delete.

do $report$
declare
  v_rows int;
  v_pairs text;
  v_total int;
begin
  select count(*) into v_total from public.role_field_permissions;

  select count(*), string_agg(section || '.' || field_name || ' (' || n::text || ' rows)', ', ')
    into v_rows, v_pairs
    from (
      select section, field_name, count(*) as n
        from public.role_field_permissions
       group by section, field_name
      having count(*) > 0
    ) s
   where not exists (
     select 1 from public.field_catalog fc
      where fc.section = s.section and fc.field_name = s.field_name and fc.is_active);

  raise notice 'REPORT 20261216145000: role_field_permissions has % rows in total', v_total;

  if v_rows is null or v_rows = 0 then
    raise notice 'REPORT 20261216145000: every field-permission row is backed by an active catalogue field — nothing unused';
  else
    raise notice 'REPORT 20261216145000: % (section, field) pair(s) have no active reader: % — NOT deleted; a removal needs its own decision', v_rows, v_pairs;
  end if;

  raise notice 'REPORT 20261216145000: no rows changed, no object created';
end
$report$;
