# DRIZZLE FROZEN — supabase/migrations is the only source of schema

**Status: frozen 2026-12-26.** `drizzle/migrations` (22 files) and `drizzle.config.ts` are a second,
parallel migration path. They are kept as a historical record and are not to be run again.

## Why

- No application code imports `drizzle-orm`, and no `package.json` script runs `drizzle-kit`; both
  are still listed as dependencies.
- `drizzle.config.ts` reads `LOVABLE_DB_MIGRATION_URL` — the old Lovable database, which is out of scope.
- The files were applied by hand to the published database; `docs/governance/` names several of them
  as applied migrations (0000 tenant isolation, 0005 definer surface, 0006 notification RPC,
  0009 period reopen approval, POSTF1, REM_BND05).
- They are therefore the only record of some live objects, and the reason a build from
  `supabase/migrations` alone is not the published schema.

## Measured on a clean build — 2026-12-26

280/280 supabase migration files, PostgreSQL 16.2, Supabase-managed pieces emulated (roles, `auth`,
`storage`, `cron`, extensions, default privileges). Every function named by a drizzle file was
looked up in `pg_proc`.

**Not created by any migration (repo-side gap):**

| object | what it protects |
|---|---|
| `guard_period_reopening` | `fiscal_periods.is_closed` — BEFORE UPDATE guard |
| `guard_journal_dimension_tenant` | `journal_entries` dimensions (journal_id, account_id, cost_center_id, project_id, department_id, tenant_id) |
| `prevent_tenant_reassignment` | `tenant_id` on every tenant-scoped table — BEFORE UPDATE guard, installed per table |
| `guard_employee_self_salary` | `employees` — BEFORE UPDATE guard |
| `guard_customer_credit_limit` | customer credit ceiling — trigger `trg_guard_customer_credit_limit` |
| `restore_reference_contract` | called by `supabase/functions/restore-backup/index.ts` |
| `restore_table_contract` | called by `supabase/functions/restore-backup/index.ts` |

**Absence is correct:** `atomic_customer_balance_update` and `atomic_supplier_balance_update` were
deliberately dropped by `20261205190000_customer_balance_single_source.sql` and
`20261205200000_supplier_balance_single_source.sql`.

## Rule

- No new file in `drizzle/`. Schema changes go to `supabase/migrations` only.
- Nothing from `drizzle/` is converted into a migration until the published database has been read
  and each object is classified as a **template gap** (exists live, missing from the repo) or a
  **new decision** (does not exist live — adding it needs the partner's review).
- Production data repairs go to `supabase/repairs/` and never into a migration
  (see `supabase/repairs/README.md`).
