/**
 * Legacy Quotations Repository
 * ------------------------------------------------------------
 * Wraps the legacy `quotations` / `quotation_items` tables which are still
 * powering `src/pages/quotations/*`. The canonical sales-cycle quote lives
 * in `quotes` / `quote_items` (see quotationRepository.ts).
 *
 * Purpose: eliminate `supabase.from()` leakage from page components while
 * we plan the migration that copies legacy rows into the canonical tables.
 * No business logic — only typed data access.
 */

import { supabase } from "@/integrations/supabase/client";
import type { InsertOf } from '@/integrations/supabase/insertTypes';
import type { Database, Json } from "@/integrations/supabase/types";
import { mapRepoError } from "./_base";
import { sanitizeSearch } from "@/lib/utils/sanitize";

type Tables = Database["public"]["Tables"];
type QuotationRow = Tables["quotations"]["Row"];
type QuotationInsert = Tables["quotations"]["Insert"];
type QuotationItemRow = Tables["quotation_items"]["Row"];
type QuotationItemInsert = Tables["quotation_items"]["Insert"];

export type LegacyQuotationWithCustomer = QuotationRow & {
  customers: Tables["customers"]["Row"] | null;
};


export type LegacyQuotationItemWithRefs = QuotationItemRow & {
  products?: { id: string; name: string; sku: string | null } | null;
  product_variants?: { id: string; name: string } | null;
};

type QuotationHeaderPayload = InsertOf<Omit<QuotationInsert, "id" | "created_at" | "updated_at">>;
type QuotationItemPayload = InsertOf<Omit<QuotationItemInsert, "id" | "quotation_id" | "created_at">>;

/**
 * Header + lines in one transaction, through `save_legacy_quotation_with_items`
 * (SECURITY DEFINER, migration 20261218120000). The function replaces the lines
 * itself, so the browser never deletes or inserts into `quotation_items` —
 * DELETE is revoked on that table (migration 20261218121000).
 *
 * Not `save_quotation_with_items`: that one owns the canonical quotes/quote_items
 * pair, and these screens read public.quotations.
 */
async function saveWithItems(
  id: string | null,
  header: QuotationHeaderPayload,
  items: QuotationItemPayload[],
  fallbackMessage: string,
): Promise<string> {
  const { data, error } = await supabase.rpc("save_legacy_quotation_with_items", {
    p_id: id as unknown as string, // the function treats null as "create new"
    p_header: header as unknown as Json,
    p_items: items as unknown as Json,
  });
  if (error) throw mapRepoError(error, fallbackMessage);
  return data as string;
}

export const legacyQuotationsRepository = {
  // -------- List page --------
  async count(search?: string): Promise<number> {
    let q = supabase
      .from("quotations")
      .select("*", { count: "exact", head: true });
    if (search) q = q.or(`quotation_number.ilike.%${sanitizeSearch(search)}%`);
    const { count, error } = await q;
    if (error) throw mapRepoError(error, "تعذّر عدّ عروض الأسعار.");
    return count ?? 0;
  },

  async list(params: {
    search?: string;
    from: number;
    to: number;
  }): Promise<LegacyQuotationWithCustomer[]> {
    let q = supabase
      .from("quotations")
      .select("*, customers(id, name)")
      .order("created_at", { ascending: false })
      .range(params.from, params.to);
    if (params.search)
      q = q.or(`quotation_number.ilike.%${sanitizeSearch(params.search)}%`);
    const { data, error } = await q;
    if (error) throw mapRepoError(error, "تعذّر تحميل عروض الأسعار.");
    return (data ?? []) as LegacyQuotationWithCustomer[];
  },

  // -------- Details page --------
  async findById(id: string): Promise<LegacyQuotationWithCustomer | null> {
    const { data, error } = await supabase
      .from("quotations")
      .select("*, customers(*)")
      .eq("id", id)
      .maybeSingle();
    if (error) throw mapRepoError(error, "تعذّر تحميل عرض السعر.");
    return (data as LegacyQuotationWithCustomer) ?? null;
  },

  async listItems(quotationId: string): Promise<LegacyQuotationItemWithRefs[]> {
    const { data, error } = await supabase
      .from("quotation_items")
      .select(
        "*, products(id, name, sku), product_variants(id, name)",
      )
      .eq("quotation_id", quotationId);
    if (error) throw mapRepoError(error, "تعذّر تحميل بنود عرض السعر.");
    return (data ?? []) as LegacyQuotationItemWithRefs[];
  },

  async listLinkedSalesOrders(quotationId: string) {
    const { data, error } = await supabase
      .from("sales_orders")
      .select("*")
      .eq("quotation_id", quotationId)
      .order("created_at", { ascending: false });
    if (error) throw mapRepoError(error, "تعذّر تحميل أوامر البيع المرتبطة.");
    return data ?? [];
  },

  // -------- Writes --------
  // tenant_id / quotation_number are filled by BEFORE INSERT triggers, so callers may omit them.
  async create(
    header: QuotationHeaderPayload,
    items: QuotationItemPayload[],
  ): Promise<QuotationRow> {
    const id = await saveWithItems(null, header, items, "تعذّر إنشاء عرض السعر.");

    const { data: row, error } = await supabase
      .from("quotations")
      .select()
      .eq("id", id)
      .single();
    if (error || !row) throw mapRepoError(error, "تعذّر تحميل عرض السعر بعد الحفظ.");
    return row as QuotationRow;
  },

  async delete(id: string): Promise<void> {
    // Lines go with the header: quotation_items.quotation_id is ON DELETE CASCADE and
    // the cascade runs with the owner's rights, so it needs no DELETE on the line table.
    const { error } = await supabase.from("quotations").delete().eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر حذف عرض السعر.");
  },

  async updateWithItems(
    id: string,
    header: QuotationHeaderPayload,
    items: QuotationItemPayload[],
  ): Promise<string> {
    return saveWithItems(id, header, items, "تعذّر تحديث عرض السعر.");
  },

  // -------- Form helper reads --------
  async listItemsForEditor(quotationId: string) {
    const { data, error } = await supabase
      .from("quotation_items")
      .select("*, products(name)")
      .eq("quotation_id", quotationId);
    if (error) throw mapRepoError(error, "تعذّر تحميل بنود عرض السعر.");
    return data ?? [];
  },
};

export type LegacyQuotationHeaderPayload = InsertOf<Omit<QuotationInsert, "id" | "created_at" | "updated_at">>;
export type LegacyQuotationItemInputPayload = InsertOf<Omit<QuotationItemInsert, "id" | "quotation_id" | "created_at">>;
