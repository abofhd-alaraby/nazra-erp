/**
 * v5 invoice screen — read models.
 *
 * One place for the small, purpose-built queries the approved v5 screen needs.
 * They are read-only and bounded: the screen never writes through this module.
 */
import { supabase } from "@/integrations/supabase/client";

export interface InvoiceCustomerOption {
  id: string;
  name: string;
  code: string | null;
  credit_limit: number | null;
  current_balance: number | null;
  price_list_id: string | null;
  payment_terms_days: number | null;
  preferred_payment_method: string | null;
  phone: string | null;
}

export interface InvoiceProductOption {
  id: string;
  name: string;
  sku: string | null;
  selling_price: number | null;
  unit: string;
  category_id: string | null;
}

export interface InvoiceWarehouseOption {
  id: string;
  name: string;
  is_active: boolean | null;
}

export interface InvoiceSalesRepOption {
  id: string;
  full_name: string;
}

export interface InvoicePriceListOption {
  id: string;
  name: string;
  is_default: boolean | null;
}

export interface InvoicePriceListEntry {
  price_list_id: string;
  product_id: string;
  price: number;
  discount_percentage: number | null;
  min_quantity: number | null;
}

export interface StockRow {
  product_id: string;
  warehouse_id: string | null;
  quantity: number;
}

export async function listInvoiceCustomers(
  limit = 500,
): Promise<InvoiceCustomerOption[]> {
  const { data, error } = await supabase
    .from("customers")
    .select(
      "id, name, credit_limit, current_balance, price_list_id, payment_terms_days, preferred_payment_method, phone",
    )
    .eq("is_active", true)
    .order("name")
    .limit(limit);
  if (error) throw error;
  return (data ?? []).map((row) => ({
    id: row.id,
    name: row.name,
    // customers has no display code column; the mockup's CUS-00024 marker is
    // built from the id when a real code does not exist.
    code: null,
    credit_limit: row.credit_limit == null ? null : Number(row.credit_limit),
    current_balance:
      row.current_balance == null ? null : Number(row.current_balance),
    price_list_id: row.price_list_id ?? null,
    payment_terms_days:
      row.payment_terms_days == null ? null : Number(row.payment_terms_days),
    preferred_payment_method: row.preferred_payment_method ?? null,
    phone: row.phone ?? null,
  }));
}

export async function listInvoiceProducts(
  limit = 1000,
): Promise<InvoiceProductOption[]> {
  const { data, error } = await supabase
    .from("products")
    .select("id, name, sku, selling_price, category_id")
    .eq("is_active", true)
    .order("name")
    .limit(limit);
  if (error) throw error;
  return (data ?? []).map((row) => ({
    id: row.id,
    name: row.name,
    sku: row.sku ?? null,
    selling_price: row.selling_price == null ? null : Number(row.selling_price),
    unit: "قطعة",
    category_id: row.category_id ?? null,
  }));
}

export async function listInvoiceWarehouses(): Promise<
  InvoiceWarehouseOption[]
> {
  const { data, error } = await supabase
    .from("warehouses")
    .select("id, name, is_active")
    .order("name");
  if (error) throw error;
  return (data ?? []) as InvoiceWarehouseOption[];
}

export async function listInvoiceSalesReps(): Promise<InvoiceSalesRepOption[]> {
  const { data, error } = await supabase
    .from("employees")
    .select("id, full_name")
    .eq("employment_status", "active")
    .order("full_name")
    .limit(200);
  if (error) throw error;
  return (data ?? []) as InvoiceSalesRepOption[];
}

export async function listInvoicePriceLists(): Promise<
  InvoicePriceListOption[]
> {
  const { data, error } = await supabase
    .from("price_lists")
    .select("id, name, is_default")
    .eq("is_active", true)
    .order("name");
  if (error) throw error;
  return (data ?? []) as InvoicePriceListOption[];
}

export async function listPriceListEntries(
  priceListId: string,
): Promise<InvoicePriceListEntry[]> {
  const { data, error } = await supabase
    .from("price_list_items")
    .select(
      "price_list_id, product_id, price, discount_percentage, min_quantity",
    )
    .eq("price_list_id", priceListId);
  if (error) throw error;
  return (data ?? []).map((row) => ({
    price_list_id: row.price_list_id,
    product_id: row.product_id,
    price: Number(row.price),
    discount_percentage:
      row.discount_percentage == null ? null : Number(row.discount_percentage),
    min_quantity: row.min_quantity == null ? null : Number(row.min_quantity),
  }));
}

export async function listStock(
  warehouseId: string | null,
): Promise<StockRow[]> {
  let query = supabase
    .from("product_stock")
    .select("product_id, warehouse_id, quantity");
  if (warehouseId) query = query.eq("warehouse_id", warehouseId);
  const { data, error } = await query;
  if (error) throw error;
  return (data ?? []).map((row) => ({
    product_id: row.product_id,
    warehouse_id: row.warehouse_id ?? null,
    quantity: Number(row.quantity ?? 0),
  }));
}

/**
 * The next invoice number the database would hand out. Read-only: it peeks at
 * the counter and never advances it, so two open tabs show the same suggestion.
 */
export async function peekNextInvoiceNumber(): Promise<string | null> {
  const { data, error } = await supabase
    .from("document_counters")
    .select("prefix, doc_year, last_value")
    .ilike("prefix", "INV%")
    .order("doc_year", { ascending: false })
    .limit(1)
    .maybeSingle();
  if (error) throw error;
  if (!data) return null;
  const next = Number(data.last_value ?? 0) + 1;
  return `${data.prefix}-${data.doc_year}-${next}`;
}
