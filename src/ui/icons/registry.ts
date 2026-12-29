/**
 * Icon registry — the one place the app names an icon.
 *
 * Every icon import goes through this module instead of `lucide-react`, so a
 * glyph can be changed once for the whole system, and the meaning of a name
 * ("finance.collections") is separate from the glyph that draws it.
 *
 * Phase 1 keeps every existing icon and size: the re-export below makes each
 * current import resolve to the exact same component, so nothing changes on
 * screen. Phase 2 swaps glyphs here, by name.
 *
 * The dollar sign family (Receipt · DollarSign · CircleDollarSign) is a
 * standing owner decision: it stays as it is.
 */
export * from "lucide-react";

/** Semantic names used by screens. The glyph is chosen here, once. */
export const ICONS = {
  sales: { invoice: "FileText", quote: "FileText", cart: "Store" },
  inventory: {
    warehouse: "Warehouse",
    package: "Package",
    transfer: "ArrowLeftRight",
  },
  finance: { collections: "Wallet", banks: "Landmark", expenses: "Receipt" },
  system: { settings: "Settings", audit: "History" },
} as const;

export type IconRegistry = typeof ICONS;
