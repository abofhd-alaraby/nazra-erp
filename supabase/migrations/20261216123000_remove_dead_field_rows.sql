-- 20261216123000  delete the field-permission rows that no reader asks for
--
-- MEASURED on the published export of 16 Dec 2026 03:34: role_field_permissions holds 10 rows, five
-- (section, field) pairs across two roles. Four of the five are read by the app:
-- invoices.money, invoices.total_amount, invoices.paid_amount, customers.money (useMoneyVisibility).
-- The fifth, `invoices.remaining`, is read by nothing: the screen builds its switches from its own
-- field list, and no gate reads the column. Two rows carry it — one for أمين مخزن, one for مشاهد,
-- both can_view = false.
--
-- A row nobody reads is worse than a missing row: the screen will show a switch, the admin will save
-- it, and nothing will change. So they go.
--
-- SCOPE: only rows whose (section, field_name) has no active row in public.field_catalog. Today that
-- is exactly the two `invoices.remaining` rows. When the money keys arrive they are seeded in
-- field_catalog first, so a legitimate row can never be caught by this delete on a later run.
--
-- Runs after 20261216121000 (the catalogue). If the catalogue is missing, this refuses to run rather
-- than deleting on a guess.

do $cleanup$
declare
  v_deleted int;
  v_list text;
begin
  if to_regclass('public.field_catalog') is null then
    raise exception 'ABORTED: public.field_catalog does not exist. Apply 20261216121000 first; this migration will not delete rows on a guess.';
  end if;

  select count(*), string_agg(section || '.' || field_name || ' (' || count::text || ')', ', ')
    into v_deleted, v_list
    from (
      select section, field_name, count(*) as count
        from public.role_field_permissions rfp
       where not exists (
         select 1 from public.field_catalog fc
          where fc.section = rfp.section
            and fc.field_name = rfp.field_name
            and fc.is_active)
       group by section, field_name
    ) s;

  if v_deleted = 0 then
    raise notice 'CLEANUP: nothing to delete — every field-permission row has an active catalogue field';
    return;
  end if;

  raise notice 'CLEANUP: deleting % field-permission pair(s) with no reader: %', v_deleted, v_list;

  delete from public.role_field_permissions rfp
   where not exists (
     select 1 from public.field_catalog fc
      where fc.section = rfp.section
        and fc.field_name = rfp.field_name
        and fc.is_active);

  raise notice 'CLEANUP: done';
end
$cleanup$;

-- Self-check: nothing that has no reader is left behind.
do $chk$
declare
  v_left int;
begin
  select count(*) into v_left
    from public.role_field_permissions rfp
   where not exists (
     select 1 from public.field_catalog fc
      where fc.section = rfp.section
        and fc.field_name = rfp.field_name
        and fc.is_active);
  if v_left > 0 then
    raise exception 'CHECK FAILED: % row(s) still carry a field with no reader', v_left;
  end if;
  raise notice 'CHECK OK: every remaining field-permission row is backed by an active catalogue field';
end
$chk$;
