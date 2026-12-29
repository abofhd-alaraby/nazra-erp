# `react-hooks/exhaustive-deps` — 39 warnings, classified

Measured on `main` on 2026-12-29 (`npx eslint . -f json`). The rule is a lint
warning, but the warnings are not one thing: some are pure performance, and one
group is a real defect. Each entry below was read, not counted.

## Defect: the `?action=new` deep link is dropped while permissions load

Seven pages open a create dialog from a URL like `/customers?action=new`:

| page | effect |
|---|---|
| `src/pages/customers/CustomersPage.tsx:133` | `openAdd()` |
| `src/pages/expenses/ExpensesPage.tsx:140` | `setIsDialogOpen(true)` |
| `src/pages/inventory/InventoryPage.tsx:66` | `setWarehouseDialogOpen(true)` |
| `src/pages/products/ProductsPage.tsx:82` | `list.handleAdd()` |
| `src/pages/sales-orders/SalesOrdersPage.tsx:97` | `setDialogOpen(true)` |
| `src/pages/tasks/TasksPage.tsx:73` | `setIsDialogOpen(true)` |
| `src/pages/treasury/TreasuryPage.tsx:52` | create dialog |

Each one starts with `if (!hasPermission(section, "create")) return;`, and none
lists `hasPermission` in its dependency array.

`hasPermission` comes from `usePermissions()`, which reads `isAdmin` from
`useAuth()` and `sectionPermissions` from a query — **both asynchronous**. On the
first render after navigation both are still empty, so `hasPermission(...)`
returns `false`, the effect returns early, and it never re-runs because the
permission values are not dependencies.

Result: the link is dropped silently. No dialog, no error, no retry. It is a
race, so it looks intermittent, which is worse than a consistent failure.

The fix is not "add the function to the array": `hasPermission` is re-created on
every render, so adding it as-is would make the effect run on every render.
It needs `useCallback` in `usePermissions` (deps `isAdmin`, `sectionPermissions`)
first, then the seven arrays.

## Defect class: cleanup reads a ref that has moved on

- `src/hooks/useDashboardRealtime.ts:79` — the effect cleanup reads
  `pending.current`. By cleanup time the ref may point at a different node. Copy
  the ref into a local inside the effect and use that.

## To read before touching

- `src/routes/index.tsx:39` missing `decision.to`, and `:41` has a complex
  expression in the array. This is a redirect; a stale target is user-visible.
- `src/hooks/invoices/useInvoicesList.ts:280` missing `pagination`.
- `src/components/customers/details/CustomerTimelineDrawer.tsx:130` missing
  `creditNotes`.
- `src/pages/collections/CollectionDashboard.tsx:67,110` missing `today`.
- `src/pages/invoices/InvoiceV5Page.tsx:415` missing `persistence.*`.
- `src/components/customers/profile/CustomerBottomSections.tsx:193` missing
  `preview`.

## Performance only — the value is re-created each render

`StatementOfAccount.tsx:68` (×2) · `CashFlowReport.tsx:34,35,36` ·
`useCustomerProfileV19.ts:57` · `useInvoicesList.ts:389` ·
`useNotificationPreferences.ts:102` (×3) · `KPIDashboard.tsx:87`.

## No behaviour at all

`src/pages/dev/PdfTelemetryPage.tsx:24` and `src/pages/reports/ReportsPage.tsx:64`
list a dependency the memo does not read. Removing it is safe.

## Stable-looking, still to confirm

`reset` / `restoreDraft` / `toast` (`CustomerFormDialog.tsx:215`,
`ProductFormDialog.tsx:97`) · `wizard` (`:245`, `:134`) · `applyFresh`
(`CreditNoteFormDialog.tsx:224`) · `uploadFile` (`LogoUpload.tsx:109`) ·
`handleShortcutAction` (`useKeyboardShortcuts.ts:66`) · `list`
(`ProductsPage.tsx:131`) · `setQuickFilter` (`CustomersPage.tsx:229`) ·
`mobileSecondaryReady` (`useCustomerDetail.ts:113`) · `filters`
(`CustomersPage.tsx:133`).
