/**
 * One place that turns what the user typed into a ceiling, and decides what the row means.
 *
 * The three states are explicit and never inferred from a parse result:
 *   inherit  the user carries no override, the role's ceiling applies   -> null
 *   block    the override is 0, nothing above zero passes               -> 0
 *   limit    the override is the ceiling itself                         -> number
 *
 * A failed parse never produces null. It produces an error, and the screen refuses to save.
 */

export type LimitKey = "invoice" | "credit" | "discount";

/** money ceilings are numeric in the database, the discount is a percentage */
export type LimitKind = "money" | "percent";

export type LimitState = "inherit" | "block" | "limit";

export type LimitResult =
  | { ok: true; value: number | null }
  | { ok: false; error: string };

const ARABIC_INDIC = "٠١٢٣٤٥٦٧٨٩";
const EXTENDED_ARABIC_INDIC = "۰۱۲۳۴۵۶۷۸۹";

/** thousands grouping: 1,234 · 12,345 · 123,456 */
const GROUPED = /^\d{1,3}(,\d{3})+$/;
/** a comma used as the decimal separator: 12,5 */
const DECIMAL_COMMA = /^\d+,\d{1,2}$/;

/** Arabic-Indic digits to Latin, the Arabic decimal separator to a dot, grouping spaces dropped */
export const normalizeLimitText = (raw: string): string =>
  raw
    .replace(/[٠-٩]/g, (d) => String(ARABIC_INDIC.indexOf(d)))
    .replace(/[۰-۹]/g, (d) => String(EXTENDED_ARABIC_INDIC.indexOf(d)))
    .replace(/[٬\s\u00a0\u202f]/g, "")
    .replace(/٫/g, ".")
    .trim();

/**
 * What the user typed, as a number.
 *
 * The grammar is deliberately narrow: digits, one decimal separator, at most two decimals.
 * Anything else is refused with a message instead of being coerced, so "1e9", "0x10", "-5",
 * "Infinity" and letters cannot reach the payload. A value the user really means is typed out.
 */
export function parseLimitInput(raw: string): LimitResult {
  const s = normalizeLimitText(raw);
  if (s === "") {
    return { ok: false, error: "اكتب السقف، أو اقفل «حد مخصص» علشان يرجع لسقف الدور." };
  }
  if (/[^0-9.,]/.test(s)) {
    return { ok: false, error: "أرقام بس، من غير حروف أو رموز." };
  }
  if ((s.match(/\./g) ?? []).length > 1) {
    return { ok: false, error: "فاصلة عشرية واحدة بس." };
  }

  let plain = s;
  if (s.includes(".")) {
    // the dot is the decimal separator, so any comma left can only be grouping
    const [head, tail] = s.split(".");
    if (head.includes(",") && !GROUPED.test(head)) {
      return { ok: false, error: "صيغة الرقم غير مفهومة." };
    }
    plain = `${head.replace(/,/g, "")}.${tail}`;
  } else if (s.includes(",")) {
    if (GROUPED.test(s)) plain = s.replace(/,/g, "");
    else if (DECIMAL_COMMA.test(s)) plain = s.replace(",", ".");
    else return { ok: false, error: "صيغة الرقم غير مفهومة." };
  }

  const decimals = plain.split(".")[1] ?? "";
  if (decimals.length > 2) {
    return { ok: false, error: "خانتين عشريتين على الأكثر." };
  }

  const n = Number(plain);
  if (!Number.isFinite(n)) {
    return { ok: false, error: "رقم غير صالح." };
  }
  return { ok: true, value: n };
}

/** what a stored override means; the same three states the database reads (ulim_state) */
export function stateOfOverride(override: number | null): LimitState {
  if (override === null) return "inherit";
  if (override === 0) return "block";
  return "limit";
}

/**
 * The payload value for one row, from its state and what is typed.
 * "inherit" and "block" do not look at the text at all.
 */
export function resolveLimit(
  state: LimitState,
  raw: string,
  kind: LimitKind,
): LimitResult {
  if (state === "inherit") return { ok: true, value: null };
  if (state === "block") return { ok: true, value: 0 };

  const parsed = parseLimitInput(raw);
  if (!parsed.ok) return parsed;
  const n = parsed.value as number;
  // unreachable through the grammar above; kept so a change to the grammar cannot open it
  if (n < 0) return { ok: false, error: "السقف مينفعش يكون أقل من صفر." };
  if (kind === "percent" && n > 100) {
    return { ok: false, error: "نسبة الخصم مينفعش تعدّي 100%." };
  }
  return { ok: true, value: n };
}

/**
 * What the panel sends: all three keys, every time, with the state spelled out.
 *
 * A missing key is never relied on. The body deployed on the published database is an older one
 * (measured: it still deletes rows and does not mention cleared_at), and a body that reads a
 * missing key as null would wipe the other two ceilings on every save, behind a save that looked
 * successful. Sending all three is correct under both the deployed body and the shipping one:
 * inherit is an explicit null, block is 0, a limit is the number.
 */
export function fullLimits(
  next: Record<LimitKey, number | null>,
): Record<LimitKey, number | null> {
  return {
    invoice: next.invoice,
    credit: next.credit,
    discount: next.discount,
  };
}

/**
 * The keys that actually changed, for the screen only (is there anything to save, what needs a
 * confirmation). It is NOT the payload: the payload is always the full state.
 */
export function changedLimits(
  next: Record<LimitKey, number | null>,
  saved: Record<LimitKey, number | null>,
): Partial<Record<LimitKey, number | null>> {
  const out: Partial<Record<LimitKey, number | null>> = {};
  (Object.keys(next) as LimitKey[]).forEach((k) => {
    if (next[k] !== saved[k]) out[k] = next[k];
  });
  return out;
}

/** the keys that had a ceiling and are being sent back to inherit: a write, so it asks first */
export function clearedLimits(
  next: Record<LimitKey, number | null>,
  saved: Record<LimitKey, number | null>,
): LimitKey[] {
  return (Object.keys(next) as LimitKey[]).filter(
    (k) => saved[k] !== null && next[k] === null,
  );
}
