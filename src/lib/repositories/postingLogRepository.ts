/**
 * Document Posting Log Repository — read-only audit feed for auto-posting.
 *
 * Inserts are restricted to `service_role` (see Phase 1 hardening); the UI
 * only ever reads. The `ensure_logistics_posting_accounts` RPC is exposed
 * for one-click account/link bootstrapping from the PostingLog page.
 */
import { supabase } from "@/integrations/supabase/client";
import { mapRepoError } from "./_base";

export interface PostingLogRow {
  id: string;
  document_type: string;
  document_id: string;
  document_number: string | null;
  journal_id: string | null;
  status: "success" | "skipped" | "failed";
  reason: string | null;
  total_amount: number | null;
  created_at: string;
}

export interface EnsureAccountsResult {
  success: boolean;
  created?: Array<{ code: string; name: string }>;
  linked?: Array<{ link: string; code: string }>;
  error?: string;
  /**
   * Correlation id for a failure. The technical detail (SQLSTATE and the raw
   * database message) is written to a restricted log under this id; the screen
   * only ever shows the general text plus this reference.
   */
  ref?: string;
  /** Posting keys that failed, with their SQLSTATE — no raw database text. */
  errors?: Array<{ key: string; sqlstate?: string }>;
}

/**
 * Builds the message the screen shows on failure: the general text, the keys
 * that failed, and the reference support needs to read the technical detail.
 */
function describeEnsureAccountsFailure(res: EnsureAccountsResult | undefined): string {
  const base = res?.error || "فشل إعداد حسابات الترحيل.";
  const keys = res?.errors?.length
    ? ` (${res.errors.map((e) => e.key).join(" · ")})`
    : "";
  const ref = res?.ref ? ` — المرجع: ${res.ref}` : "";
  return `${base}${keys}${ref}`;
}

/** DB rows carry `posted` (and legacy `error`); the UI speaks success/skipped/failed. */
function normalizeStatus(raw: unknown): PostingLogRow["status"] {
  const s = String(raw ?? "").toLowerCase();
  if (s === "success" || s === "posted" || s === "ok") return "success";
  if (s === "skipped") return "skipped";
  return "failed";
}

const round2 = (n: number | null) =>
  n == null ? null : Math.round(Number(n) * 100) / 100;

export const postingLogRepository = {
  async listRecent(limit = 200): Promise<PostingLogRow[]> {
    const { data, error } = await supabase
      .from("document_posting_log" as never)
      .select("*")
      .order("created_at", { ascending: false })
      .limit(limit);
    if (error) throw mapRepoError(error, "تعذّر تحميل سجل الترحيل.");
    return ((data ?? []) as unknown as PostingLogRow[]).map((r) => ({
      ...r,
      status: normalizeStatus(r.status),
      total_amount: round2(r.total_amount),
    }));
  },

  async ensureLogisticsAccounts(): Promise<EnsureAccountsResult> {
    const { data, error } = await supabase.rpc(
      "ensure_logistics_posting_accounts" as never,
    );
    if (error) throw mapRepoError(error, "تعذّر إعداد حسابات الترحيل.");
    const res = data as unknown as EnsureAccountsResult;
    if (!res?.success) throw new Error(describeEnsureAccountsFailure(res));
    return res;
  },
};

export type PostingLogRepository = typeof postingLogRepository;
