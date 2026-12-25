# v9 — behavioural evidence

Environment: local PostgreSQL 17.12, database `restore25`, restored from the
2026-12-25 03:38 EET backup export (`sha256 eb90abd5…`), which is the state of
the published database after v8 was applied. 361 rows in `public.audit_trail`.
Nothing here touched the published database.

Each case ran inside a transaction and was rolled back. `P0001` = append-only
refusal, `42501` = privilege refusal.

Counting: **20 numbered cases, V1–V19 behavioural and V20 the closing state check**,
plus one sub-case inside V15 (a client reading the grant table and a client writing
it, both 42501). Summary tables that group owner UPDATE/DELETE/TRUNCATE into one
line, or `service_role`'s three operations into one line, cover the same 20 numbers
in fewer rows; the numbers here are the ones in the scripts that ran.

| # | Case | Result |
|---|---|---|
| V1 | UPDATE as owner (postgres) | P0001 ✅ |
| V2 | DELETE as owner | P0001 ✅ |
| V3 | TRUNCATE as owner | P0001 ✅ |
| V4 | UPDATE as `authenticated` | 42501 ✅ |
| V5 | UPDATE as `service_role` | P0001 ✅ |
| V6 | DELETE as `service_role` | P0001 ✅ |
| V7 | TRUNCATE as `service_role` | P0001 ✅ |
| V8 | `service_role` sets `nazra.audit_retention`, then DELETE | P0001 ✅ |
| V9 | member of `nazra_retention` + DELETE + BYPASSRLS, sets the GUC, then DELETE | **P0001** ✅ (v8: 361 rows deleted) |
| V10 | member + DELETE, no GUC | P0001 ✅ |
| V11 | member + EXECUTE: purge | deletes only the >365-day row (1 → 0) ✅ |
| V12 | member + EXECUTE + DELETE: purge, then own DELETE in the same transaction | P0001 ✅ |
| V13 | non-member with EXECUTE: purge | P0001 ✅ |
| V14 | `authenticated` calls purge | 42501 ✅ |
| V15 | client SELECT / INSERT on `private.audit_retention_grant` | 42501 both ✅ |
| V16 | `TRUNCATE tenants CASCADE` | P0001 ✅ |
| V17 | INSERT with `{"password": …}` | redacted on write ✅ |
| V18 | owner calls purge | succeeds, deletes only old rows ✅ |
| V19 | purge twice in one transaction | succeeds, grant table back to 0 rows ✅ |
| V20 | grant table and row count after all cases | 0 rows in the grant table, 361 rows in `audit_trail` ✅ |

Round trip: v9 rollback → v8 guard back (`current_setting` present, grant table
dropped) → v9 re-applied → `CHECK OK`. Both directions are idempotent.
