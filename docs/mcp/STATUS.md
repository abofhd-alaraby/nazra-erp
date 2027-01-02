# MCP program status

**Status:** ⏸ paused until UX-3A Wave 10.

The three shipped MCP tools (`list-customers`, `list-recent-invoices`,
`search-products`) remain operational. No new tools, no Foundation work
(registry, policy, telemetry, cache, W0 contracts), no additional Edge
Functions until Wave 10.

## Why

Per **ADR-0027** (UX-3A Roadmap Freeze), the frontend platform is the
critical path. MCP is a downstream consumer of the read layer; wiring
tools before the read layer stabilizes multiplies churn.

## When we resume

Wave 10 executes the plan already reviewed and revised across
Waves W0 – W3.5 (Foundation → read tools → simulation tools → write
tools). That plan is preserved in prior chat history and will be
re-issued as its own `plan--create` at Wave 10 start.

## What is protected in the meantime

- `src/lib/mcp/**` — no changes.
- `.lovable/mcp/manifest.json` — no changes.
- `supabase/functions/mcp/**` — no changes.
- `src/pages/OAuthConsent.tsx` — no changes.

Any PR touching the above must reference an approved MCP-wave ADR.

## Generated artifacts — build requirement

`supabase/functions/mcp/index.ts` is written by `mcpPlugin()` on every
build, and `.lovable/mcp/manifest.json` carries the same issuer. Both get
the OAuth issuer host from the Supabase project ref, and the plugin
resolves that ref from `VITE_SUPABASE_PROJECT_ID` first, then from the
top-level `project_id` in `supabase/config.toml` — which is deliberately
neutral (`nazra-local`).

**التوليد لازم يتم بمتغيّر `VITE_SUPABASE_PROJECT_ID` مضبوط على ref
الإنتاج، وإلا الملف بيطلع بـ`nazra-local` بهدوء.** A bundle with that
placeholder still loads, rejects every token, and says nothing at build
time.

Vercel carries `VITE_SUPABASE_PROJECT_ID` for Production and Preview
(checked 2026-01-02), so its builds are fine. A build run anywhere else
must set it too. `npm run build` now ends with
`scripts/check-mcp-generated.mjs`: it **fails** the build when the ref does
not match `VITE_SUPABASE_PROJECT_ID`, and when a placeholder is generated
on a deploy build (`VERCEL=1`). On a build with no expected ref — CI builds
the app without the variable, and never commits these artifacts — it prints
the same warning and does not fail, so the gate stays meaningful instead of
turning every pull request red.
