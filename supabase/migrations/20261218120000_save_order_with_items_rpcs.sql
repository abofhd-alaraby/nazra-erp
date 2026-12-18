-- 20261218120000  save_order_with_items_rpcs
--
-- WHY
-- Invoices already write their lines through one SECURITY DEFINER function
-- (save_invoice_with_items), so the browser never touches invoice_items itself.
-- Sales orders, purchase orders and the legacy quotations pair had no such path:
-- the repositories deleted and re-inserted their item rows straight from the
-- client, in two or three separate statements. That is what blocks revoking
-- DELETE on the item tables (20261218121000) and it is also what leaves a
-- half-saved document behind when the second statement fails.
--
-- WHAT
-- Three save functions, same shape as save_quotation_with_items
-- (20261209131500) and save_invoice_with_items (20261209142300):
--   * save_sales_order_with_items(p_id, p_header, p_items)
--   * save_purchase_order_with_items(p_id, p_header, p_items)
--   * save_legacy_quotation_with_items(p_id, p_header, p_items)
-- Each one: tenant guard, section permission (create/edit), header insert or
-- update, lines replaced inside the same transaction, id returned.
--
-- save_quotation_with_items is NOT reused for the legacy pair on purpose: it
-- writes public.quotes / public.quote_items, while src/pages/quotations/* still
-- reads public.quotations / public.quotation_items. Pointing the legacy screen
-- at that function would save the document into a different table than the one
-- the screen shows. Moving the legacy rows onto quotes/quote_items is a separate
-- decision (see the note at the top of quotationRepository.ts).
--
-- WHAT IS DELIBERATELY NOT CHANGED
--   * No new status freeze. Today an order can be edited whatever its status
--     (RLS is the only gate); these functions keep that. save_invoice_with_items
--     freezes posted invoices, but adding the same rule here would change what
--     the screens allow, so it is not part of this change.
--   * Numbers still come from the zz_doc_number_* triggers: the header may pass
--     order_number / quotation_number (the edit forms echo the current one), and
--     an empty or machine-shaped value is replaced by next_doc_number as before.
--   * tenant_id, created_by, totals and line columns keep the meaning the
--     repositories gave them, so the screens see the same rows in the same order.
--   * private.enforce_field runs in observe phase (as in the invoice function):
--     it logs a sent-vs-server difference and never rejects today.
--
-- NOT APPLIED: file only. Nothing here has been run against any database.

begin;

-- ---------------------------------------------------------------------------
-- 1. Sales orders
-- ---------------------------------------------------------------------------
create or replace function public.save_sales_order_with_items(p_id uuid, p_header jsonb, p_items jsonb)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_id            uuid;
  v_tenant        uuid := public.get_current_tenant();
  v_action        text := case when p_id is null then 'create' else 'edit' end;
  v_stored_status text;
  v_status        document_status;
begin
  if v_tenant is null then
    raise exception 'No tenant context';
  end if;

  if not public.check_section_permission(auth.uid(), 'sales_orders', v_action) then
    raise exception 'PERMISSION_DENIED';
  end if;

  if p_id is not null then
    select status::text into v_stored_status
      from public.sales_orders
     where id = p_id and tenant_id = v_tenant
       for update;
    if not found then
      raise exception 'Sales order not found or access denied';
    end if;
  end if;

  v_status := case
                when nullif(p_header->>'status', '') is not null
                then (p_header->>'status')::document_status
              end;

  perform private.enforce_field('save_sales_order_with_items', 'status', p_header->>'status',
            coalesce(v_status::text, v_stored_status, 'draft'), v_tenant, p_id);
  perform private.enforce_field('save_sales_order_with_items', 'created_by', nullif(p_header->>'created_by', ''),
            coalesce((select created_by::text from public.sales_orders where id = p_id), auth.uid()::text), v_tenant, p_id);
  perform private.log_totals_mismatch('save_sales_order_with_items', p_header, p_items, v_tenant, p_id);

  if p_id is null then
    insert into public.sales_orders (
      customer_id, quotation_id, order_number,
      delivery_date, delivery_address, notes,
      subtotal, discount_amount, tax_amount, total_amount,
      status, created_by, tenant_id
    ) values (
      (p_header->>'customer_id')::uuid,
      nullif(p_header->>'quotation_id', '')::uuid,
      nullif(p_header->>'order_number', ''),           -- zz_doc_number_sales_orders fills it
      nullif(p_header->>'delivery_date', '')::date,
      nullif(p_header->>'delivery_address', ''),
      nullif(p_header->>'notes', ''),
      coalesce((p_header->>'subtotal')::numeric, 0),
      coalesce((p_header->>'discount_amount')::numeric, 0),
      coalesce((p_header->>'tax_amount')::numeric, 0),
      coalesce((p_header->>'total_amount')::numeric, 0),
      coalesce(v_status, 'draft'::document_status),
      coalesce(nullif(p_header->>'created_by', '')::uuid, auth.uid()),
      v_tenant
    )
    returning id into v_id;
  else
    update public.sales_orders set
      customer_id      = coalesce((p_header->>'customer_id')::uuid, customer_id),
      quotation_id     = case when p_header ? 'quotation_id'
                              then nullif(p_header->>'quotation_id', '')::uuid
                              else quotation_id end,
      delivery_date    = case when p_header ? 'delivery_date'
                              then nullif(p_header->>'delivery_date', '')::date
                              else delivery_date end,
      delivery_address = case when p_header ? 'delivery_address'
                              then nullif(p_header->>'delivery_address', '')
                              else delivery_address end,
      notes            = case when p_header ? 'notes'
                              then nullif(p_header->>'notes', '')
                              else notes end,
      subtotal         = coalesce((p_header->>'subtotal')::numeric, subtotal),
      discount_amount  = coalesce((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount       = coalesce((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount     = coalesce((p_header->>'total_amount')::numeric, total_amount),
      status           = coalesce(v_status, status),
      updated_at       = now()
    where id = p_id and tenant_id = v_tenant
    returning id into v_id;

    if v_id is null then
      raise exception 'Sales order not found or access denied';
    end if;

    delete from public.sales_order_items where order_id = v_id;
  end if;

  if jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) > 0 then
    insert into public.sales_order_items (
      order_id, product_id, variant_id, quantity, unit_price,
      discount_percentage, total_price, notes, tenant_id
    )
    select
      v_id,
      (it->>'product_id')::uuid,
      nullif(it->>'variant_id', '')::uuid,
      coalesce((it->>'quantity')::numeric, 1),
      coalesce((it->>'unit_price')::numeric, 0),
      coalesce((it->>'discount_percentage')::numeric, 0),
      coalesce((it->>'total_price')::numeric, 0),
      nullif(it->>'notes', ''),
      v_tenant
    from jsonb_array_elements(p_items) it;
  end if;

  return v_id;
end $function$;

comment on function public.save_sales_order_with_items(uuid, jsonb, jsonb) is
  'Atomic save of a sales order and its lines (create when p_id is null). Replaces the client-side delete/insert of sales_order_items.';

-- ---------------------------------------------------------------------------
-- 2. Purchase orders (no discount on the header, no discount on the lines)
-- ---------------------------------------------------------------------------
create or replace function public.save_purchase_order_with_items(p_id uuid, p_header jsonb, p_items jsonb)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_id            uuid;
  v_tenant        uuid := public.get_current_tenant();
  v_action        text := case when p_id is null then 'create' else 'edit' end;
  v_stored_status text;
  v_status        document_status;
begin
  if v_tenant is null then
    raise exception 'No tenant context';
  end if;

  if not public.check_section_permission(auth.uid(), 'purchase_orders', v_action) then
    raise exception 'PERMISSION_DENIED';
  end if;

  if p_id is not null then
    select status::text into v_stored_status
      from public.purchase_orders
     where id = p_id and tenant_id = v_tenant
       for update;
    if not found then
      raise exception 'Purchase order not found or access denied';
    end if;
  end if;

  v_status := case
                when nullif(p_header->>'status', '') is not null
                then (p_header->>'status')::document_status
              end;

  perform private.enforce_field('save_purchase_order_with_items', 'status', p_header->>'status',
            coalesce(v_status::text, v_stored_status, 'draft'), v_tenant, p_id);
  perform private.enforce_field('save_purchase_order_with_items', 'created_by', nullif(p_header->>'created_by', ''),
            coalesce((select created_by::text from public.purchase_orders where id = p_id), auth.uid()::text), v_tenant, p_id);
  perform private.log_totals_mismatch('save_purchase_order_with_items', p_header, p_items, v_tenant, p_id);

  if p_id is null then
    insert into public.purchase_orders (
      supplier_id, order_number, expected_date, notes,
      subtotal, tax_amount, total_amount,
      status, created_by, tenant_id
    ) values (
      (p_header->>'supplier_id')::uuid,
      nullif(p_header->>'order_number', ''),           -- zz_doc_number_purchase_orders fills it
      nullif(p_header->>'expected_date', '')::date,
      nullif(p_header->>'notes', ''),
      coalesce((p_header->>'subtotal')::numeric, 0),
      coalesce((p_header->>'tax_amount')::numeric, 0),
      coalesce((p_header->>'total_amount')::numeric, 0),
      coalesce(v_status, 'draft'::document_status),
      coalesce(nullif(p_header->>'created_by', '')::uuid, auth.uid()),
      v_tenant
    )
    returning id into v_id;
  else
    update public.purchase_orders set
      supplier_id   = coalesce((p_header->>'supplier_id')::uuid, supplier_id),
      expected_date = case when p_header ? 'expected_date'
                           then nullif(p_header->>'expected_date', '')::date
                           else expected_date end,
      notes         = case when p_header ? 'notes'
                           then nullif(p_header->>'notes', '')
                           else notes end,
      subtotal      = coalesce((p_header->>'subtotal')::numeric, subtotal),
      tax_amount    = coalesce((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount  = coalesce((p_header->>'total_amount')::numeric, total_amount),
      status        = coalesce(v_status, status),
      updated_at    = now()
    where id = p_id and tenant_id = v_tenant
    returning id into v_id;

    if v_id is null then
      raise exception 'Purchase order not found or access denied';
    end if;

    delete from public.purchase_order_items where order_id = v_id;
  end if;

  if jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) > 0 then
    insert into public.purchase_order_items (
      order_id, product_id, variant_id, quantity, unit_price,
      total_price, notes, tenant_id
    )
    select
      v_id,
      (it->>'product_id')::uuid,
      nullif(it->>'variant_id', '')::uuid,
      coalesce((it->>'quantity')::numeric, 1),
      coalesce((it->>'unit_price')::numeric, 0),
      coalesce((it->>'total_price')::numeric, 0),
      nullif(it->>'notes', ''),
      v_tenant
    from jsonb_array_elements(p_items) it;
  end if;

  return v_id;
end $function$;

comment on function public.save_purchase_order_with_items(uuid, jsonb, jsonb) is
  'Atomic save of a purchase order and its lines (create when p_id is null). Replaces the client-side delete/insert of purchase_order_items.';

-- ---------------------------------------------------------------------------
-- 3. Legacy quotations (public.quotations / public.quotation_items)
--    Still used by src/pages/quotations/* (details page: edit + duplicate).
--    Kept apart from save_quotation_with_items, which owns quotes/quote_items.
-- ---------------------------------------------------------------------------
create or replace function public.save_legacy_quotation_with_items(p_id uuid, p_header jsonb, p_items jsonb)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_id            uuid;
  v_tenant        uuid := public.get_current_tenant();
  v_action        text := case when p_id is null then 'create' else 'edit' end;
  v_stored_status text;
  v_status        document_status;
begin
  if v_tenant is null then
    raise exception 'No tenant context';
  end if;

  if not public.check_section_permission(auth.uid(), 'quotations', v_action) then
    raise exception 'PERMISSION_DENIED';
  end if;

  if p_id is not null then
    select status::text into v_stored_status
      from public.quotations
     where id = p_id and tenant_id = v_tenant
       for update;
    if not found then
      raise exception 'Quotation not found or access denied';
    end if;
  end if;

  v_status := case
                when nullif(p_header->>'status', '') is not null
                then (p_header->>'status')::document_status
              end;

  perform private.enforce_field('save_legacy_quotation_with_items', 'status', p_header->>'status',
            coalesce(v_status::text, v_stored_status, 'draft'), v_tenant, p_id);
  perform private.enforce_field('save_legacy_quotation_with_items', 'created_by', nullif(p_header->>'created_by', ''),
            coalesce((select created_by::text from public.quotations where id = p_id), auth.uid()::text), v_tenant, p_id);
  perform private.log_totals_mismatch('save_legacy_quotation_with_items', p_header, p_items, v_tenant, p_id);

  if p_id is null then
    insert into public.quotations (
      customer_id, quotation_number, valid_until, notes,
      subtotal, discount_amount, tax_amount, total_amount,
      status, created_by, tenant_id
    ) values (
      (p_header->>'customer_id')::uuid,
      nullif(p_header->>'quotation_number', ''),       -- zz_doc_number_quotations fills it
      nullif(p_header->>'valid_until', '')::date,
      nullif(p_header->>'notes', ''),
      coalesce((p_header->>'subtotal')::numeric, 0),
      coalesce((p_header->>'discount_amount')::numeric, 0),
      coalesce((p_header->>'tax_amount')::numeric, 0),
      coalesce((p_header->>'total_amount')::numeric, 0),
      coalesce(v_status, 'draft'::document_status),
      coalesce(nullif(p_header->>'created_by', '')::uuid, auth.uid()),
      v_tenant
    )
    returning id into v_id;
  else
    update public.quotations set
      customer_id      = coalesce((p_header->>'customer_id')::uuid, customer_id),
      valid_until      = case when p_header ? 'valid_until'
                              then nullif(p_header->>'valid_until', '')::date
                              else valid_until end,
      notes            = case when p_header ? 'notes'
                              then nullif(p_header->>'notes', '')
                              else notes end,
      subtotal         = coalesce((p_header->>'subtotal')::numeric, subtotal),
      discount_amount  = coalesce((p_header->>'discount_amount')::numeric, discount_amount),
      tax_amount       = coalesce((p_header->>'tax_amount')::numeric, tax_amount),
      total_amount     = coalesce((p_header->>'total_amount')::numeric, total_amount),
      status           = coalesce(v_status, status),
      updated_at       = now()
    where id = p_id and tenant_id = v_tenant
    returning id into v_id;

    if v_id is null then
      raise exception 'Quotation not found or access denied';
    end if;

    delete from public.quotation_items where quotation_id = v_id;
  end if;

  if jsonb_typeof(p_items) = 'array' and jsonb_array_length(p_items) > 0 then
    insert into public.quotation_items (
      quotation_id, product_id, variant_id, quantity, unit_price,
      discount_percentage, total_price, notes, tenant_id
    )
    select
      v_id,
      (it->>'product_id')::uuid,
      nullif(it->>'variant_id', '')::uuid,
      coalesce((it->>'quantity')::numeric, 1),
      coalesce((it->>'unit_price')::numeric, 0),
      coalesce((it->>'discount_percentage')::numeric, 0),
      coalesce((it->>'total_price')::numeric, 0),
      nullif(it->>'notes', ''),
      v_tenant
    from jsonb_array_elements(p_items) it;
  end if;

  return v_id;
end $function$;

comment on function public.save_legacy_quotation_with_items(uuid, jsonb, jsonb) is
  'Atomic save of a legacy quotation (public.quotations) and its lines. Same shape as save_quotation_with_items, which owns the quotes/quote_items pair.';

-- ---------------------------------------------------------------------------
-- 4. Grants: signed-in users only, through the functions above
-- ---------------------------------------------------------------------------
revoke all on function public.save_sales_order_with_items(uuid, jsonb, jsonb) from public, anon;
revoke all on function public.save_purchase_order_with_items(uuid, jsonb, jsonb) from public, anon;
revoke all on function public.save_legacy_quotation_with_items(uuid, jsonb, jsonb) from public, anon;

grant execute on function public.save_sales_order_with_items(uuid, jsonb, jsonb) to authenticated;
grant execute on function public.save_purchase_order_with_items(uuid, jsonb, jsonb) to authenticated;
grant execute on function public.save_legacy_quotation_with_items(uuid, jsonb, jsonb) to authenticated;

commit;
