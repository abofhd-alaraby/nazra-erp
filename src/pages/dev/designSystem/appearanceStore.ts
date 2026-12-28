/**
 * The one place the identity editor talks to the database.
 *
 * `tenant_appearance` holds the look the whole company is using; its `draft`
 * column holds the one pending edit. Publishing copies the draft onto the live
 * columns and writes a row into `tenant_appearance_versions` — the migration
 * `20261226140000_tenant_appearance_draft_versions.sql` does both in one
 * transaction, so this file never writes two things that could disagree.
 *
 * The table is not applied to every database. When it is missing the editor
 * says so and keeps the publish control out of reach instead of pretending to
 * save.
 */
import { supabase } from "@/integrations/supabase/client";

/**
 * The generated `Database` type is built from the schema that is applied to the
 * database. `tenant_appearance.draft`, `tenant_appearance_versions` and the two
 * functions come from a migration that is not applied yet, so they are not in
 * the generated types and a typed call would not compile. This untyped handle
 * is the seam: regenerate the types once the migration has run, then delete it
 * and the calls become typed again.
 */
interface LooseQuery {
  select: (columns?: string) => LooseQuery;
  update: (values: Record<string, unknown>) => LooseQuery;
  not: (column: string, operator: string, value: unknown) => LooseQuery;
  order: (column: string, options: { ascending: boolean }) => LooseQuery;
  limit: (count: number) => LooseQuery;
  maybeSingle: () => Promise<{ data: unknown; error: { code?: string; message?: string } | null }>;
  then: <T>(onFulfilled: (value: { data: unknown; error: { code?: string; message?: string } | null }) => T) => Promise<T>;
}

const db = supabase as unknown as {
  from: (table: string) => LooseQuery;
  rpc: (fn: string, args?: Record<string, unknown>) => Promise<{ data: unknown; error: { code?: string; message?: string } | null }>;
};

export interface AppearanceVersion {
  version_no: number;
  published_at: string;
  published_by: string | null;
}

export type AppearanceState =
  | { kind: "loading" }
  | { kind: "ready"; hasDraft: boolean; draftUpdatedAt: string | null }
  | { kind: "unavailable"; reason: string }
  | { kind: "error"; message: string };

const MISSING_TABLE = ["42P01", "PGRST205", "PGRST106"];

function describe(error: { code?: string; message?: string }): AppearanceState {
  if (error.code && MISSING_TABLE.includes(error.code)) {
    return {
      kind: "unavailable",
      reason: "الحفظ مش مفعّل على القاعدة دي بعد — ميجريشن المسودة والنسخ لسه ما اتطبّقش.",
    };
  }
  const message = error.message ?? "";
  if (/failed to fetch|networkerror|load failed/i.test(message)) {
    return { kind: "error", message: "مش قادر أوصل للسيرفر — الحفظ والنشر مش متاحين دلوقتي." };
  }
  return { kind: "error", message: "تعذّر الوصول لبيانات المظهر." };
}

export async function loadAppearance(): Promise<AppearanceState> {
  const { data, error } = await db
    .from("tenant_appearance")
    .select("draft, draft_updated_at")
    .maybeSingle();
  if (error) return describe(error);
  if (!data) {
    return {
      kind: "unavailable",
      reason: "مفيش صف مظهر للشركة دي بعد — الحفظ مش متاح لحد ما الصف يتعمل.",
    };
  }
  const row = data as { draft: unknown; draft_updated_at: string | null };
  return {
    kind: "ready",
    hasDraft: row.draft !== null,
    draftUpdatedAt: row.draft_updated_at,
  };
}

/** Writes the pending edit. Never touches the columns the screens read. */
export async function saveDraft(draft: Record<string, unknown>): Promise<AppearanceState> {
  const { error } = await db
    .from("tenant_appearance")
    .update({
      draft,
      draft_updated_at: new Date().toISOString(),
    })
    .not("tenant_id", "is", null);
  if (error) return describe(error);
  return { kind: "ready", hasDraft: true, draftUpdatedAt: new Date().toISOString() };
}

export async function publishDraft(): Promise<{ ok: true; version: number } | { ok: false; state: AppearanceState }> {
  const { data, error } = await db.rpc("publish_tenant_appearance");
  if (error) return { ok: false, state: describe(error) };
  const row = Array.isArray(data) ? data[0] : data;
  const version = Number((row as { version_no?: number } | null)?.version_no ?? 0);
  return { ok: true, version };
}

/** A published version goes back into the draft, not onto the screens. */
export async function restoreVersion(version: number): Promise<AppearanceState> {
  const { error } = await db.rpc("restore_tenant_appearance_version", { p_version_no: version });
  if (error) return describe(error);
  return { kind: "ready", hasDraft: true, draftUpdatedAt: new Date().toISOString() };
}

export async function listVersions(): Promise<AppearanceVersion[]> {
  const { data, error } = await db
    .from("tenant_appearance_versions")
    .select("version_no, published_at, published_by")
    .order("version_no", { ascending: false })
    .limit(50);
  if (error || !data) return [];
  return data as AppearanceVersion[];
}
