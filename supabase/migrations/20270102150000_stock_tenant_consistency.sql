-- 20270102150000_stock_tenant_consistency
--
-- The hole: a delivery-note item in company A could take stock from a product, a
-- warehouse or a variant that belongs to company B. Nothing in the schema connected the
-- row's tenant to the tenant of what it pointed at; the only thing tying them together was
-- `set_dn_item_tenant`, which copies the note's tenant onto the item and never asks whether
-- the product, the warehouse or the variant agrees.
--
-- The in-function checks close the write paths we know about. This closes the shape: a
-- composite foreign key makes the database itself refuse a row whose tenant does not match
-- the tenant of what it names, whichever path wrote it. The two are not alternatives — the
-- checks stop today's callers, the constraint stops the next path nobody has written yet.
--
-- What changes, per relationship, is a replacement rather than an addition: each
-- single-column foreign key on (product_id), (warehouse_id), (from_warehouse_id),
-- (to_warehouse_id), (variant_id) is dropped and re-created as a composite key carrying the
-- same ON DELETE action. One constraint per relationship, not two overlapping ones.
--
--   product_stock.product_id    → products(id, tenant_id)           ON DELETE CASCADE
--   product_stock.warehouse_id  → warehouses(id, tenant_id)         ON DELETE CASCADE
--   product_stock.variant_id    → product_variants(id, product_id)  ON DELETE CASCADE
--   stock_movements.product_id        → products(id, tenant_id)         ON DELETE CASCADE
--   stock_movements.from_warehouse_id → warehouses(id, tenant_id)       (no action)
--   stock_movements.to_warehouse_id   → warehouses(id, tenant_id)       (no action)
--   stock_movements.variant_id        → product_variants(id, product_id) ON DELETE CASCADE
--
-- The variant key does not name tenant_id: it ties the variant to the product the row
-- already names, and the product key above ties that product to the row's tenant. Together
-- they say "this variant belongs to this product, and this product belongs to my company",
-- which is the property a tenant_id on the variant would only restate. A variant row's own
-- tenant_id is denormalised and is not what ownership rests on here.
--
-- `from_warehouse_id`, `to_warehouse_id` and `variant_id` are nullable: a receipt has no
-- source warehouse, an issue has no destination, and a product without variants has no
-- variant. A composite key with a NULL in it is not checked, which is exactly the wanted
-- behaviour — a movement that names one end must have that end in its own company; one that
-- names neither is not a cross-company reference.
--
-- Measured before writing this (live, published database, 2027-01-02 10:53, 80 rows in
-- product_stock, read-only): zero rows where the stock tenant disagrees with the product,
-- the warehouse or the variant tenant; zero movements that disagree; zero NULL tenants in
-- products, warehouses or product_variants. That is one moment on 80 rows: it says there is
-- no old debt to repair, not that nothing violating can arrive tomorrow. The constraint is
-- what stops that.
--
-- This migration assumes no existing row violates the rule. It does not repair rows: if one
-- violates, the ALTER fails and the migration stops, which is the correct outcome — a
-- violating row is a data decision, not something to paper over inside a schema change.

begin;

-- 1. The unique targets the composite keys need ---------------------------------
-- Each of these is unique on `id` alone; a composite foreign key needs a unique
-- constraint on the exact column list it references.
alter table public.products
  drop constraint if exists products_id_tenant_id_key;
alter table public.products
  add constraint products_id_tenant_id_key unique (id, tenant_id);

alter table public.warehouses
  drop constraint if exists warehouses_id_tenant_id_key;
alter table public.warehouses
  add constraint warehouses_id_tenant_id_key unique (id, tenant_id);

alter table public.product_variants
  drop constraint if exists product_variants_id_product_id_key;
alter table public.product_variants
  add constraint product_variants_id_product_id_key unique (id, product_id);

-- 2. product_stock: the tenant of the balance = the tenant of the product = the tenant
--    of the warehouse, and the variant belongs to that product --------------------
alter table public.product_stock
  drop constraint if exists product_stock_product_id_fkey;
alter table public.product_stock
  add constraint product_stock_product_tenant_fkey
    foreign key (product_id, tenant_id) references public.products (id, tenant_id)
    on delete cascade;

alter table public.product_stock
  drop constraint if exists product_stock_warehouse_id_fkey;
alter table public.product_stock
  add constraint product_stock_warehouse_tenant_fkey
    foreign key (warehouse_id, tenant_id) references public.warehouses (id, tenant_id)
    on delete cascade;

alter table public.product_stock
  drop constraint if exists product_stock_variant_id_fkey;
alter table public.product_stock
  add constraint product_stock_variant_product_fkey
    foreign key (variant_id, product_id) references public.product_variants (id, product_id)
    on delete cascade;

-- 3. stock_movements: the same four, because a constraint that stops at the balance
--    table leaves the same mix possible in the movement log -----------------------
alter table public.stock_movements
  drop constraint if exists stock_movements_product_id_fkey;
alter table public.stock_movements
  add constraint stock_movements_product_tenant_fkey
    foreign key (product_id, tenant_id) references public.products (id, tenant_id)
    on delete cascade;

alter table public.stock_movements
  drop constraint if exists stock_movements_from_warehouse_id_fkey;
alter table public.stock_movements
  add constraint stock_movements_from_warehouse_tenant_fkey
    foreign key (from_warehouse_id, tenant_id) references public.warehouses (id, tenant_id);

alter table public.stock_movements
  drop constraint if exists stock_movements_to_warehouse_id_fkey;
alter table public.stock_movements
  add constraint stock_movements_to_warehouse_tenant_fkey
    foreign key (to_warehouse_id, tenant_id) references public.warehouses (id, tenant_id);

alter table public.stock_movements
  drop constraint if exists stock_movements_variant_id_fkey;
alter table public.stock_movements
  add constraint stock_movements_variant_product_fkey
    foreign key (variant_id, product_id) references public.product_variants (id, product_id)
    on delete cascade;

-- 4. Prove the shape, in the migration itself -----------------------------------
do $$
declare
  v_missing text;
begin
  select string_agg(want.tbl || '.' || want.con, ', ') into v_missing
    from (values
      ('product_stock',   'product_stock_product_tenant_fkey',          array['product_id', 'tenant_id']),
      ('product_stock',   'product_stock_warehouse_tenant_fkey',        array['warehouse_id', 'tenant_id']),
      ('product_stock',   'product_stock_variant_product_fkey',         array['variant_id', 'product_id']),
      ('stock_movements', 'stock_movements_product_tenant_fkey',        array['product_id', 'tenant_id']),
      ('stock_movements', 'stock_movements_from_warehouse_tenant_fkey', array['from_warehouse_id', 'tenant_id']),
      ('stock_movements', 'stock_movements_to_warehouse_tenant_fkey',   array['to_warehouse_id', 'tenant_id']),
      ('stock_movements', 'stock_movements_variant_product_fkey',       array['variant_id', 'product_id'])
    ) as want(tbl, con, cols)
    left join pg_class c on c.oid = format('public.%s', want.tbl)::regclass
    left join pg_constraint k on k.conrelid = c.oid and k.conname = want.con
   where k.oid is null
      or (select array_agg(a.attname::text order by a.attname)
            from pg_attribute a
           where a.attrelid = k.conrelid and a.attnum = any(k.conkey))
         <> (select array_agg(x order by x) from unnest(want.cols) x);
  if v_missing is not null then
    raise exception 'STOCK_TENANT_FK_MISSING_OR_WRONG: %', v_missing;
  end if;

  raise notice 'stock tenant consistency: 7 composite keys in place, single-column keys replaced';
end
$$;

commit;
