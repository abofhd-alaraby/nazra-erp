-- FIX-001 chunk 1 — customer_contacts and payment_promises.
--
-- Both tables were scoped only by tenant + membership + parent-customer ownership.
-- Measured before this change: every role in the company, including مشاهد and
-- موارد بشرية, could read and write both tables.
--
-- Screens and roles that write them (from the code): the customer profile screen
-- (customerProfileRepository.addContact / addPromise / setPromiseStatus), reached from
-- the customers section. Roles that hold customers view/create/edit today: admin RCED,
-- accountant RCED, sales RCE, warehouse R, viewer R. Payment promises are a collection
-- activity, so the accountant's payments grant counts too (admin RCED, accountant RCED,
-- sales RC).
--
-- Additive only: nothing is dropped. A restrictive policy ANDs with the existing
-- permissive ones, so the tenant and parent-customer checks stay exactly as they are
-- and the section check is added on top.

-- customer_contacts
drop policy if exists customer_contacts_section_select on public.customer_contacts;
create policy customer_contacts_section_select on public.customer_contacts
  as restrictive for select
  using (public.check_section_permission(auth.uid(), 'customers', 'view'));

drop policy if exists customer_contacts_section_write on public.customer_contacts;
create policy customer_contacts_section_write on public.customer_contacts
  as restrictive for insert
  with check (
    public.check_section_permission(auth.uid(), 'customers', 'create')
    or public.check_section_permission(auth.uid(), 'customers', 'edit')
  );

drop policy if exists customer_contacts_section_update on public.customer_contacts;
create policy customer_contacts_section_update on public.customer_contacts
  as restrictive for update
  using (
    public.check_section_permission(auth.uid(), 'customers', 'create')
    or public.check_section_permission(auth.uid(), 'customers', 'edit')
  )
  with check (
    public.check_section_permission(auth.uid(), 'customers', 'create')
    or public.check_section_permission(auth.uid(), 'customers', 'edit')
  );

-- payment_promises
drop policy if exists payment_promises_section_select on public.payment_promises;
create policy payment_promises_section_select on public.payment_promises
  as restrictive for select
  using (
    public.check_section_permission(auth.uid(), 'customers', 'view')
    or public.check_section_permission(auth.uid(), 'payments', 'view')
  );

drop policy if exists payment_promises_section_insert on public.payment_promises;
create policy payment_promises_section_insert on public.payment_promises
  as restrictive for insert
  with check (
    public.check_section_permission(auth.uid(), 'payments', 'create')
    or public.check_section_permission(auth.uid(), 'customers', 'edit')
  );

drop policy if exists payment_promises_section_update on public.payment_promises;
create policy payment_promises_section_update on public.payment_promises
  as restrictive for update
  using (
    public.check_section_permission(auth.uid(), 'payments', 'edit')
    or public.check_section_permission(auth.uid(), 'customers', 'edit')
  )
  with check (
    public.check_section_permission(auth.uid(), 'payments', 'edit')
    or public.check_section_permission(auth.uid(), 'customers', 'edit')
  );
