/**
 * v5 invoice screen — saved note templates ("نص جاهز").
 *
 * The mockup opens a small list of ready-made customer notes next to the notes
 * box. The approved list lives in `system_settings` under one key per tenant, so
 * it is shared by every user of the company and needs no new table:
 *
 *   setting_key   = 'invoice_note_templates'
 *   setting_value = JSON array of strings
 *
 * When the row is missing the screen falls back to the three templates the
 * approved mockup shows, and saving writes the row.
 */
import { supabase } from "@/integrations/supabase/client";

export const NOTE_TEMPLATES_KEY = "invoice_note_templates";

export const DEFAULT_NOTE_TEMPLATES = [
  "الدفع عند الاستلام",
  "التقسيط على 3 دفعات",
  "الأسعار سارية 15 يوم",
] as const;

export function parseTemplates(raw: string | null | undefined): string[] {
  if (!raw) return [...DEFAULT_NOTE_TEMPLATES];
  try {
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [...DEFAULT_NOTE_TEMPLATES];
    const clean = parsed.filter(
      (item): item is string =>
        typeof item === "string" && item.trim().length > 0,
    );
    return clean.length ? clean : [...DEFAULT_NOTE_TEMPLATES];
  } catch {
    return [...DEFAULT_NOTE_TEMPLATES];
  }
}

export async function loadNoteTemplates(): Promise<string[]> {
  const { data, error } = await supabase
    .from("system_settings")
    .select("setting_value")
    .eq("setting_key", NOTE_TEMPLATES_KEY)
    .maybeSingle();
  if (error) throw error;
  const raw = data?.setting_value;
  return parseTemplates(typeof raw === "string" ? raw : null);
}

export async function saveNoteTemplates(templates: string[]): Promise<void> {
  const { error } = await supabase.from("system_settings").upsert(
    {
      setting_key: NOTE_TEMPLATES_KEY,
      setting_value: JSON.stringify(templates),
      category: "invoices",
      description: "نصوص جاهزة لملاحظات الفاتورة (شاشة v5)",
    },
    { onConflict: "tenant_id,setting_key" },
  );
  if (error) throw error;
}

/** Appends a template to the note text without duplicating it */
export function appendTemplate(note: string, template: string): string {
  const trimmed = note.trim();
  if (!trimmed) return template;
  if (trimmed.includes(template)) return trimmed;
  return `${trimmed}\n${template}`;
}
