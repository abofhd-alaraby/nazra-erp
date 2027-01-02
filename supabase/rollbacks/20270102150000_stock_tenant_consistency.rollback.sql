-- rollback for 20270102150000_stock_tenant_consistency
-- Restores the single-column foreign keys with the actions they had, and drops the three
-- unique constraints the composite keys needed. After this the tenant of a stock row is no
-- longer tied to the tenant of its product, its warehouse or its variant by the database.
begin;

alter table public.stock_movements
  drop constraint if exists stock_movements_variant_product_fkey;
alter table public.stock_movements
  add constraint stock_movements_variant_id_fkey
    foreign key (variant_id) references public.product_variants (id) on delete cascade;

alter table public.stock_movements
  drop constraint if exists stock_movements_to_warehouse_tenant_fkey;
alter table public.stock_movements
  add constraint stock_movements_to_warehouse_id_fkey
    foreign key (to_warehouse_id) references public.warehouses (id);

alter table public.stock_movements
  drop constraint if exists stock_movements_from_warehouse_tenant_fkey;
alter table public.stock_movements
  add constraint stock_movements_from_warehouse_id_fkey
    foreign key (from_warehouse_id) references public.warehouses (id);

alter table public.stock_movements
  drop constraint if exists stock_movements_product_tenant_fkey;
alter table public.stock_movements
  add constraint stock_movements_product_id_fkey
    foreign key (product_id) references public.products (id) on delete cascade;

alter table public.product_stock
  drop constraint if exists product_stock_variant_product_fkey;
alter table public.product_stock
  add constraint product_stock_variant_id_fkey
    foreign key (variant_id) references public.product_variants (id) on delete cascade;

alter table public.product_stock
  drop constraint if exists product_stock_warehouse_tenant_fkey;
alter table public.product_stock
  add constraint product_stock_warehouse_id_fkey
    foreign key (warehouse_id) references public.warehouses (id) on delete cascade;

alter table public.product_stock
  drop constraint if exists product_stock_product_tenant_fkey;
alter table public.product_stock
  add constraint product_stock_product_id_fkey
    foreign key (product_id) references public.products (id) on delete cascade;

alter table public.product_variants
  drop constraint if exists product_variants_id_product_id_key;
alter table public.warehouses
  drop constraint if exists warehouses_id_tenant_id_key;
alter table public.products
  drop constraint if exists products_id_tenant_id_key;

commit;
