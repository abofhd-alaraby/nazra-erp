# ARCHIVED RECORD — PROJECT_MAP.md, the UX-2B architecture lock

> **This is a historical record, not a live document. Do not edit it.**
> Corrections or follow-up decisions belong in a new document.

## What this is

The full content of `PROJECT_MAP.md` as it stood at commit
`d8f4025020ade564ee1495b7beb4da4958dd3807` (2026-07-09 00:10:36 +0000). That
is the version the five baseline tags (NAZRA-002, UX2B-001, UX3A-000,
UX3A-001, UX4-001) sealed at sha256 `10acbd70...`.

At that point the file was an **architecture lock document for UX-2B**: the
finance layer diagram (composition root / domain / application /
infrastructure / invoice_events), the "Dependency rules (enforced)" table,
the "Active fitness checks (22)" list, "Key contracts at this lock"
(ADR-0012 / ADR-0010), and the UX-3A Wave 1 and Wave 2 sections.

## What happened to it, and when

- **2026-12-04 02:20:32 +0200 — commit `b1bdcc0e`** (+143/-101) replaced
  `PROJECT_MAP.md` in full with a general repository map (what this is,
  stack, layout, runtime architecture, core flows, deployment, known drift,
  orphans and pending, conventions). It was a **replacement, not an
  update**: the lock content above stopped being part of the tree at that
  commit and has existed only in git history since.
- Why the document was replaced instead of edited: **reason not recorded**.
  The commit carries a subject line only ("docs: add PROJECT_MAP"), and none
  of the five commits that touched the document has a message body.
- The four later commits (`a7d75da6`, `00ad28ff`, `b88ecb22`, `7942aa25`,
  all 2026-12-04) edited the new repository map; they did not restore any of
  the lock content.

## Why it is kept here

The baseline fingerprints were still sealing the lock version, so the
replacement was invisible to the gate except as a hash mismatch. Restoring
the content as a standalone document keeps the lock reviewable without
pretending the live map is the lock.

Decision recorded 2026-12-08: restore the lock content as its own document
**first**, then re-seal the baselines, then merge. Still open: whether living
documents should be part of baseline composition at all (ADR-0013).

---

## Verbatim content of `PROJECT_MAP.md` at `d8f40250`


# PROJECT MAP — UX-2B (locked at Wave 2B)

A one-page topographical index of the Finance-side runtime stack as of
ADR-0012 acceptance. Layers and their boundaries:

```text
        ┌──────────────────────────────────────────────────┐
        │  UI / App shell  (out of finance scope, untouched)│
        └────────────────────────┬─────────────────────────┘
                                 │ depends on
                                 ▼
        ┌──────────────────────────────────────────────────┐
        │  Composition Root        src/composition/         │
        │   • createFinanceModule(deps) — the ONLY file     │
        │     allowed to import domain + application +      │
        │     infrastructure in the same module.            │
        └────────┬───────────────┬───────────────┬─────────┘
                 │               │               │
                 ▼               ▼               ▼
   ┌──────────────────┐  ┌────────────────┐  ┌────────────────────────────┐
   │ Domain           │  │ Application    │  │ Infrastructure             │
   │ src/domain/      │  │ src/application/│ │ src/infrastructure/        │
   │   finance/       │  │   finance/      │ │   finance/invoice/          │
   │                  │  │                 │ │                             │
   │ Invoice          │  │ IssueInvoice    │ │ SupabaseInvoiceRepository   │
   │ Money / TaxRate  │  │ ApplyPayment    │ │ EventCodecRegistry          │
   │ InvoiceLine      │  │ VoidInvoice     │ │ EventStreamRehydrator       │
   │ Events (v1)      │  │ AppError union  │ │ pgErrorMap                  │
   │ Ports            │  │ Surface manifest│ │ Codecs (Issued/Paid/Voided) │
   └──────────────────┘  └────────────────┘  └────────────────────────────┘
                                                         │
                                                         ▼
                                          ┌─────────────────────────────┐
                                          │ DB     public.invoice_events │
                                          │   RLS  tenant_id = current_tenant()│
                                          │   Unique (aggregate_id, sequence)  │
                                          └─────────────────────────────┘
```

## Dependency rules (enforced)

| Direction                                | Allowed? | Enforced by                                            |
|------------------------------------------|----------|--------------------------------------------------------|
| Domain → Application                     | No       | `check-domain-purity`                                  |
| Domain → Infrastructure                  | No       | `check-ui-infrastructure-isolation`                    |
| Domain → UI                              | No       | `check-ui-infrastructure-isolation`                    |
| Application → Domain                     | Yes      | (via `@/domain/finance` barrel only)                   |
| Application → Infrastructure             | No       | `check-adapter-error-boundary` (Direction 2)           |
| Application → UI                         | No       | `check-ui-infrastructure-isolation`                    |
| Infrastructure → Domain                  | Yes      | (via `@/domain/finance` barrel + own internals)        |
| Infrastructure → Application             | No       | `check-adapter-error-boundary` (Direction 1)           |
| Infrastructure → UI                      | No       | `check-adapter-error-boundary` Direction 1 + R4 UI bans|
| Composition → Domain/App/Infra together  | Yes      | `check-composition-root-uniqueness` (exactly 1 root)   |

## Active fitness checks (22)

Read order (see `scripts/fitness/run-all.mjs`):

1. check-temporal-authority      8. check-domain-purity            15. check-domain-api-stability
2. check-identity-authority      9. check-domain-service-purity    16. check-domain-bigint-boundary
3. check-retryability-single-source  10. check-error-mapping       17. check-domain-strictness
4. check-no-deep-imports         11. check-repository-failure-taxonomy  18. check-application-purity
5. check-aggregate-boundaries    12. check-handler-signature       19. check-application-surface
6. check-domain-events-immutable 13. check-ui-infrastructure-isolation  20. check-adapter-error-boundary
                                 14. check-composition-root-uniqueness  21. check-transaction-finality
                                                                       22. **check-metadata-non-domain** (new, Wave 2B)

## Key contracts at this lock

* Events are ordered by `(aggregate_id, sequence)` and ONLY by sequence
  (ADR-0012 §D-0012-08).
* `metadata` is operational; domain code never reads it (ADR-0012
  §D-0012-09; enforced by `check-metadata-non-domain`).
* `RepositoryFailure` carries `CorruptedPersistenceData` for at-rest
  invariant breaks (ADR-0012 §D-0012-01); `isRetryable` is the single
  classifier (ADR-0010 R-0010-03).
* `EventCodecRegistry` is the ONLY module that handles `schemaVersion`;
  `SupabaseInvoiceRepository` is schema-version blind.
* `current_tenant()` returns NULL for orphaned users; RLS filters them
  out on SELECT and rejects them on INSERT (TenantOrphan scenario).

---

## UX-3A Wave 1 — Frontend Platform (BASELINE-UX3A-001)

- `src/kernel/**` — pure primitives (identity, clock, culture, i18n, env, flags, tenant, permissions).
- `src/platform/**` — `runtime/`, `ports/` (+ `adapters/{browser,memory}/`), `shell/`, `registries/` (reserved), `modules/` (reserved), `ai/` (slot constants only).
- `src/components/layout/AppLayout.tsx` imports `@/platform/shell` only. `AdaptiveShell.tsx` deprecated (composed by `PlatformShell` only).
- Fitness: `check-platform-layering` (enforcing), `check-kernel-browser-globals`, `check-port-adapter-parity`, `check-port-registry-completeness`, `check-platform-shell-single-entry`, `check-no-new-adaptiveshell-imports`.
- References: [DEPENDENCY_RULES](docs/architecture/DEPENDENCY_RULES.md), [UX3A reference](docs/architecture/reference/UX3A-FRONTEND-PLATFORM.md), ADR-0014/0015/0023/0024.

## UX-3A Wave 2 — Design System Consolidation (in progress)

- ADRs: 0027 (Roadmap Freeze), 0028 (DS v2 + `ui-kit` sunset), 0030 (Theme Registry).
- Docs: `docs/architecture/UX3A-ROADMAP.md`, `DESIGN-TOKENS-V2.md`, `design-decisions/` (DS-001..003), `mcp/STATUS.md` (MCP paused until Wave 10).
- Code:
  - `src/ui/providers/themeRegistry.ts` — new registry (ADR-0030).
  - `src/ui/providers/ThemeProvider.tsx` — resolves via registry.
  - `src/index.css` — `[data-theme="high-contrast"]` stub (QA in Wave 8).
  - `src/components/ui-kit/index.ts` — frozen with `@deprecated` + dev warn.
- Discovery: `scripts/audits/{design-system-inventory,ui-kit-usage,component-duplication,ui-complexity,rendering-cost,ui-dep-graph,build-wave-scorecard}.mjs`.
- Fitness (warn → enforcing at wave close): `check-no-raw-colors`, `check-typography-tokens`, `check-spacing-elevation`, `check-design-system-inventory`, `check-no-new-ui-kit-imports`.
- Baseline: `BASELINE-UX3A-002` (pending seal). Wave 2.5 (UI API Standardization, ADR-0029) is scoped and planned; enforcing check `check-ui-api-uniformity` currently in warn mode.
