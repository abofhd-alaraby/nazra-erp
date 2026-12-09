# DataGrid Contract — ERP-1

**Status:** draft for review. Not approved.
**Owner of the mapping decisions:** Mohamed. **Implementation:** Instinct. **Review:** external reviewer, after implementation (not a gate before work starts).
**Files this contract governs:** `src/ui/contracts/DataGridContract.ts` (types), `src/ui/composites/data/financialStates.ts` (state → tone → label, one place), `src/ui/composites/data/density.ts` (density variables), `src/ui/composites/data/DataGrid.tsx` (component).

Every number in this document is either measured (and says where from) or marked **مش مقاس** (not measured).

---

## 1. Scope and invariants

The grid is a **UI-state component**. It owns: sort UI state, selection UI state, density, column visibility, and the visual rules below.

It does **not** own: fetching, pagination strategy, server semantics, business predicates, or permission decisions. Those stay in the application layer. (Existing invariant C9, kept.)

Invariants added by this contract:

- **C11 — a financial state is never colour alone.** Label always; glyph for urgent states.
- **C12 — no colour value, size or spacing literal inside the grid.** Everything comes from tokens or from `density.ts`.
- **C13 — money and dates only through `@/lib/format`.** No `toLocale*` in a cell renderer.
- **C14 — a number cell never truncates.** No ellipsis, no clipping, no wrapping of an amount.

---

## 2. Financial states

### 2.1 The mapping (single source: `financialStates.ts`)

12 states are actually used in the code today — counted by occurrence: `pending` 93 · `paid` 51 · `approved` 36 · `partial` 34 · `draft` 30 · `cancelled` 24 · `overdue` 23 · `rejected` 14 · `accepted` 10 · `sent` 2 · `unpaid` 1 · `escalated` 1.

| state | tone | label (Arabic) | glyph | urgent |
|---|---|---|---|---|
| `paid` | success | مدفوع | check | – |
| `approved` | success | معتمد | check | – |
| `accepted` | success | مقبول | check | – |
| `partial` | warning | جزئي | clock | ✔ |
| `unpaid` | warning | غير مدفوع | clock | ✔ |
| `pending` | warning | معلق | clock | – |
| `overdue` | destructive | متأخر | alert | ✔ |
| `rejected` | destructive | مرفوض | ban | ✔ |
| `cancelled` | destructive | ملغي | ban | – |
| `draft` | neutral | مسودة | pencil | – |
| `sent` | neutral | مُرسل | send | – |
| `escalated` | neutral | مصعّدة | – | – |

Changing a state's colour = changing one line in `FINANCIAL_STATES`. No screen is touched.

### 2.2 The tone colours are measured

Text contrast of the four tone tokens against the card background (WCAG 2.x, computed from the hex values in `src/styles.css`):

| tone | token | light text / card | dark text / card |
|---|---|---|---|
| success | `--success-text` | #0d5e2b on #ffffff = **7.89:1** | #3fde7a on #141f38 = **9.33:1** |
| warning | `--warning-text` | #7f5305 on #ffffff = **6.70:1** | #f8ba4f on #141f38 = **9.41:1** |
| destructive | `--destructive-text` | #a00e0e on #ffffff = **8.22:1** | #e48b8b on #141f38 = **6.53:1** |
| neutral | `--muted-foreground` / `--foreground` | #65758b on #ffffff = **4.72:1** | #94a3b8 on #141f38 = **6.36:1** |
| neutral chip on `--muted` | `--foreground` | #0f1729 on #f1f5f9 = **16.31:1** | #f8fafc on #222f44 = **12.86:1** |

Threshold: 4.5:1 for normal text (the state label is 12–14px). All pass. The chip variant (`bg-<tone>/15` over the card) was also measured: worst case 4.75:1 across every tint/panel combination (dark, `info` at fill/30 over `--surface-3`).

**Found and fixed while writing this:** the neutral chip first used `text-muted-foreground` on `bg-muted`, which measures **4.30:1 in light** (below 4.5). The chip now uses `text-foreground` on `--muted` (16.31 light / 12.86 dark / 18.38 high-contrast). The plain-text variant keeps `--muted-foreground`, which sits on the card at 4.72:1.

### 2.3 Label conflicts found in the app (decide once, here)

Two states are labelled differently on different screens today:

- `pending` → **معلق** in `CustomerTabInvoices.tsx:24`, but **قيد الانتظار** in `LogisticsDialogs`/`DomainEventsPage.tsx:35`.
- `paid` → **مدفوع** in `CustomerTabInvoices.tsx:22`, but **مدفوعة** in `logistics/StatusBadges.tsx:22` (feminine, for invoices).

The contract keeps one canonical label per state. Screens with a grammatically different form (مدفوعة for فاتورة) are an accepted exception and are listed in `financialStates.ts`'s header comment.

---

## 3. Density — three variables, two modes

| variable | compact | comfortable |
|---|---|---|
| row height | 32px | 44px |
| cell padding | 8px | 16px |
| font size / line height | 13px / 18px | 14px / 20px |

(`DensityMode` in the existing contract also carries `medium` — 38px / 12px / 13px·19px — because the type shipped with three values in UX-1D. The contract offers only compact and comfortable; `medium` is kept so the type stays satisfied.)

**These numbers are a proposal, not a measurement.** They get locked after the invoices screen is measured in phase م2.

Rules:

1. All three variables move together. Reducing font size to gain density is not allowed.
2. Compact is for accounting tables, inventory, and mouse-heavy work. Comfortable is for forms and touch.
3. The numbers live in `density.ts` only. A screen may choose a mode; it may not choose its own numbers.

Current state, for comparison (measured from the code): header `h-12` = 48px, cell `p-4` = 16px, text `text-sm` = 14px, and the existing `DataGrid` changes only padding (`py-1.5`).

---

## 4. RTL — an engineering standard, not a guideline

1. **Logical properties only.** `ms-*/me-*`, `ps-*/pe-*`, `text-start/text-end`, `start-*/end-*`. No `left/right`. (The current `components/ui/table.tsx` already does this: `text-start`, `pe-0`.)
2. **Numbers inside a cell:** the cell keeps the RTL flow; the numeric value is rendered `dir="ltr"` so a minus sign and grouping stay readable.
3. **Icon mirroring:** mirror navigation and progress glyphs (chevron, arrow-back, indent). Do not mirror media controls, checkmarks, clocks, alerts, or brand marks.
4. **Button order:** primary action on the start side, destructive separated to the end side.
5. **Mixed content test is mandatory:** a row with Arabic text + Latin code + amount + date must be tested at three widths.
6. **The RTL test is visual.** A screenshot of a real row with mixed content, not a check that `dir="rtl"` exists.

---

## 5. Numbers

Policy is by **data type**, not one rule for everything:

| data | policy | rule |
|---|---|---|
| money, quantities used in arithmetic | `formatted` | `@/lib/format` only; `tabular-nums`; never truncated |
| document numbers, codes, IDs | `literal-code` | Latin digits, no grouping, no reformatting, `dir="ltr"` |
| text the user typed | `as-typed` | shown exactly as typed, never reformatted |
| dates | `formatted` | `@/lib/format` only |

Rules:

1. Zero `toLocale*` in any cell renderer. (Measured today: 0 outside the format module.)
2. Every numeric column is right-aligned on the **start** side of the number, with `font-variant-numeric: tabular-nums`.
3. `amount` and `date` cells: `white-space: nowrap`, no `text-overflow: ellipsis`, and a `min-width` derived from the widest formatted value the column can produce.
4. A negative amount keeps a plain minus sign; no bidi marks (the format module strips them — this was a real bug caught by a test).
5. Zero in a table renders as `-` (existing app convention, kept).

---

## 6. Print

The grid prints as a document, not as a screenshot:

1. Same columns, same numbers, same formatters as the screen.
2. Header row repeats on every page.
3. No row is split across pages.
4. Totals row pinned at the end; signature block position fixed for A4.
5. Long Arabic text wraps inside the cell instead of clipping.
6. Contrast holds in black and white.
7. Print-only / screen-only columns are declared in `GridPrintSpec`, not hidden with CSS hacks.

Print colours are their own token set (136 of the app's 251 literal colours live in `src/lib/pdf` + print templates, measured). That token set is phase م4, not this contract.

---

## 7. Permissions

1. Actions are filtered by **permission**, not by role name (`GridPermission`).
2. **Hide** an action the user cannot perform. **Disable** only when the action exists but is not currently applicable (e.g. approve before saving), and then explain why on hover/focus.
3. Row-level actions and bulk actions use the same permission source.
4. Acceptance test: sign in as a role without `approve` and confirm the approve action is absent from both the row menu and the bulk bar.

---

## 8. States — four, all designed

| state | what the user sees | acceptance |
|---|---|---|
| `loading` | skeleton rows matching the column widths, not a spinner over the whole page | no layout jump when data lands |
| `ready` | the grid | – |
| `empty` | one line saying what is missing + the primary create action (permission-filtered) | empty is not an error |
| `error` | what failed + retry button; the last good data stays visible if any | retry re-runs the same query |

---

## 9. Acceptance criteria for the component (phase م1)

| # | criterion | how it is checked |
|---|---|---|
| 1 | RTL direction and alignment correct | screenshot, mixed Arabic + Latin row |
| 2 | numbers formatted by the shared module | `rg 'toLocale' src/ui` = 0 |
| 3 | financial state = label + tone (+ glyph) | 12 states rendered in one demo table |
| 4 | density compact + comfortable | two screenshots at the same width |
| 5 | loading / empty / error present | three screenshots |
| 6 | permission-filtered actions | demo with a role lacking `approve` |
| 7 | amounts never truncated | longest formatted amount + narrowest width |
| 8 | tokens only, no new literals | `rg` for hex/rgb in the grid files = 0 |
| 9 | no ellipsis on numeric columns | code check + screenshot |
| 10 | external review | after implementation |

---

## 10. Open items

1. **Density numbers** are proposals until measured on the invoices screen (م2).
2. **`neutral` tone** is now measured (§2.2); the chip uses `--foreground`, not `--muted-foreground`.
3. **Print token set** does not exist yet (م4).
4. **`escalated` has no glyph** — it is a workflow state, not a money state. Confirm with Mohamed.
5. The comparison report (`nazra-design-system-comparison-2026-12-09-15ae16b6.pdf`) was not available to the implementer, so none of its numbers are used here.
