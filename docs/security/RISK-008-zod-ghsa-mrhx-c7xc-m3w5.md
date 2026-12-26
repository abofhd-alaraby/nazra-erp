# RISK-008 — `zod` GHSA-mrhx-c7xc-m3w5: accepted risk, with evidence

- **Date:** 2026-12-26
- **Trigger:** Dependabot alert on the default branch — `zod` `3.25.76`, severity High, advisory `GHSA-mrhx-c7xc-m3w5`, first patched release `4.6.6`.
- **Status:** **Accepted risk — not remediated by a version upgrade.** Re-review trigger in §5.
- **Branch of record:** `chore/dependabot-safe-bumps` (evidence commit), no merge, no deploy.

## 1. The advisory, as it actually stands

| Field | Value |
|---|---|
| Advisory | `GHSA-mrhx-c7xc-m3w5` — https://github.com/advisories/GHSA-mrhx-c7xc-m3w5 |
| CVE | `CVE-2023-54404` — **REJECTED by the CNA (VulnCheck) on 2026-10-28** |
| CVSS 3.1 | `AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:N/A:H` (7.5) — availability only |
| Affected range | all `zod` `< 4.6.6`; no fix published on the 3.x line |
| GitHub state | not withdrawn (`withdrawn_at` null); withdrawal request open in `github/advisory-database` |

The advisory describes unbounded memory growth when a `z.array(...)` schema without a size
bound parses a large array: zod accumulates one issue object per failing element.

Two facts shape the verdict:

1. **The CNA rejected the CVE.** Stated reason: the memory use grows in proportion to input
   `JSON.parse` already allocated, it is reachable only when the application has no request-size
   limit, and it reflects expected validator behaviour rather than a defect in zod.
2. **No 3.x fix exists and none will be cut.** The maintainer closed the `3.25.77` release path
   (2026-10-29) on the grounds that the CVE was rejected. The only version that clears the alert
   is `4.6.6`+, and even there the change covers only arrays bounded by a `.max()`/`.length()`/
   `.size()` placed before any refinement — unbounded arrays are unchanged.

So the alert cannot be closed by taking a patch; it can only be closed by a major upgrade or by
evidence that the affected pattern is absent.

## 2. Code audit (main `3c2baae`)

`zod` is imported in 26 files: form dialogs and `src/lib/validations.ts` (browser + SSR),
`src/lib/pdf/**` diagnostics, `src/lib/credit-notes/draftSelection.ts`, and
`src/lib/mcp/tools/*` (edge bundle).

| Check | Result |
|---|---|
| `ZodError.errors` usage | **none** in application code (the 72 `.errors` hits are a project validator's own `validation.errors`, not zod) |
| `z.array(` schemas | 6: four `src/lib/pdf/diagnostics/*` schemas over data this application generates (with `.max(5000)` / `.max(10000)`), `draftSelection` over `localStorage`, one optional `items` field |
| Server request parsing with zod | **none** — no `createServerFn` and no server handler parses a request body with zod; the only `request.json()` calls are test mocks |
| Edge functions using zod | only the generated `supabase/functions/mcp/index.ts` bundle; its three tool schemas are scalars (`limit: z.number().int().min(1).max(100)`, `search: z.string()`, `only_active: z.boolean()`) — no `z.array` |
| Browser exposure | zod parses the signed-in user's own form input; the worst case is a user exhausting their own tab, not a third-party attack |

## 3. Determination

No path in this repository feeds an outsider-controlled array into a zod `z.array(...)` schema.
The affected pattern is absent, so the alert is an advisory-state artefact rather than a live
exposure.

Compensating bounds, recorded as the reason the risk is accepted:

- every zod parse site is local: user-entered form values, `localStorage`, or data this
  application generated itself;
- the only edge surface that validates input (`mcp`) validates scalars only and sits behind a
  bearer token;
- no server code parses untrusted JSON bodies with zod, so there is no place for a large array
  to reach a validator before an input limit applies.

## 4. If the code changes

Re-open this finding when any of the following appears: a `z.array(...)` schema (or a
`z.record`/`z.set`/`z.map`) whose input crosses a trust boundary — an API route, a server
function, an edge function, an uploaded file, an import, or data from another tenant rendered
in a victim's browser — or a new dependency that parses untrusted arrays through zod 3.

When that happens, the fix is an enforced request-size limit at the boundary first; a zod
version change alone does not bound an unbounded array.

## 5. The upgrade we did not take

Measured, not estimated, on a scratch copy of `chore/dependabot-safe-bumps` with
`zod@4.6.7` installed:

- `tsc --noEmit` → **4 errors in 2 files**: `src/hooks/useFormDialog.ts` (`ZodTypeDef` removed
  from zod 4, `ZodType` signature change) and `src/lib/pdf/config/pdfConfigSchema.ts`
  (`.default({})` now rejects an incomplete object);
- `vite build` → passes; the MCP bundle would switch to `npm:zod@^4.6.7`;
- not covered by that measurement: `@hookform/resolvers` 3.10.0 types target zod 3, and zod 4
  changes `z.coerce` input to `unknown` and errors on a missing key (17 `z.coerce` sites). Those
  need a test run plus manual form smoke before any upgrade is called safe.

Verdict: a moderate, contained upgrade — but not one this finding requires.

## 6. Related, not covered here

The `@modelcontextprotocol/sdk` chain (`GHSA-f897-62hf-6gxq`, `GHSA-46jr-4wx8-v453`,
`GHSA-rvq5-wwqv-78pq`, `GHSA-22jm-h49p-29qw`) is **live in production**: the `mcp` edge function
is deployed and answering (401 vs 404 probe). That is a separate finding and needs its own
decision, including an edge-function redeploy.
