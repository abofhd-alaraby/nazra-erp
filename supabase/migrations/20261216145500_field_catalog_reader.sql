-- 20261216145500  field_catalog: who reads each field
--
-- The catalogue started with four fields, all read by the app (useMoneyVisibility). The money gate on
-- the review branch reads a different, larger vocabulary — 38 real column names such as
-- invoices.subtotal, customers.credit_limit, dashboard.today_revenue — and it reads them per section.
--
-- Two vocabularies, two readers. Without a column saying which is which, the 38 gate fields would look
-- like rows nobody reads (they are not), and a future inventory would count them as dead. So each row
-- declares its reader:
--
--   'client' — read by the app (useMoneyVisibility / usePermissions). These are the switches the
--              permissions screen shows, and the only ones save_role_field_permissions accepts.
--   'gate'   — read by private.can_view_money in the database. Seeded by the money-gate package, not
--              written from the screen.
--
-- The screen shows 'client' only. A 'gate' field is still a live field: the rule is "no field without
-- a reader", not "every field is a switch".

alter table public.field_catalog
  add column if not exists reader text not null default 'client';

do $constraints$
begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.field_catalog'::regclass
                    and conname = 'field_catalog_reader_known') then
    alter table public.field_catalog
      add constraint field_catalog_reader_known
      check (reader in ('client','gate'));
  end if;
end
$constraints$;

comment on column public.field_catalog.reader is
  'client = read by the app and shown on the permissions screen; gate = read by private.can_view_money in the database.';

-- The four fields already seeded are the app's master switches.
update public.field_catalog set reader = 'client' where reader is null or reader = '';

do $chk$
declare
  v_client int;
  v_gate int;
begin
  select count(*) filter (where reader = 'client'), count(*) filter (where reader = 'gate')
    into v_client, v_gate
    from public.field_catalog;

  if v_client <> 4 then
    raise exception 'CHECK FAILED: expected the 4 app fields to be reader=client, found %', v_client;
  end if;

  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.field_catalog'::regclass
                    and conname = 'field_catalog_reader_known') then
    raise exception 'CHECK FAILED: the reader constraint is missing';
  end if;

  raise notice 'CHECK OK: field_catalog carries reader (client=%, gate=%)', v_client, v_gate;
end
$chk$;
