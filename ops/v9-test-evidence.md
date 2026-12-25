# v9 — behavioural evidence

Environment: local PostgreSQL 17.12, database restored from the 2026-12-25 03:38 EET
backup export (`sha256 eb90abd5…`), which is the state of the published database after
v8 was applied. 361 rows in `public.audit_trail`. Nothing here touched the published
database; every case ran inside a transaction and was rolled back.

`P0001` is the append-only refusal raised by the guard; `42501` is PostgreSQL's plain
privilege refusal. The two are deliberately different events and stay distinguishable.

## Results, V1–V20

| # | Case | Result |
|---|---|---|
| V1 | UPDATE as the table owner | refused, P0001 |
| V2 | DELETE as the table owner | refused, P0001 |
| V3 | TRUNCATE as the table owner | refused, P0001 |
| V4 | UPDATE as the authenticated client role | refused, 42501 (table privilege, before the trigger) |
| V5 | UPDATE as service_role | refused, P0001 |
| V6 | DELETE as service_role | refused, P0001 |
| V7 | TRUNCATE as service_role | refused, P0001 |
| V8 | service_role sets the old retention GUC itself, then DELETEs | refused, P0001 |
| V9 | a member of nazra_retention holding DELETE on the table sets the old GUC itself, then DELETEs (the v8 hole) | refused, P0001 — under v8 this same case deleted all 361 rows |
| V10 | the same member DELETEs without setting the GUC | refused, P0001 |
| V11 | the member calls the purge function with one row older than 365 days present | succeeded; that row removed, 1 → 0 |
| V12 | the member calls purge, then issues its own DELETE in the same transaction | refused, P0001 |
| V13 | a non-member holding EXECUTE calls purge | refused, P0001 |
| V14 | the authenticated client role calls purge | refused, 42501 (no EXECUTE) |
| V15a | a client role reads the grant table | refused, 42501 |
| V15b | a client role writes the grant table | refused, 42501 |
| V16 | TRUNCATE of the tenants table CASCADE, which reaches audit_trail | refused, P0001 |
| V17 | INSERT carrying a sensitive key | value redacted on write |
| V18 | the table owner calls purge | succeeded; only rows older than 365 days removed |
| V19 | purge called twice in one transaction | both calls succeeded; grant table back to zero rows |
| V20 | closing state check | grant table zero rows, audit_trail 361 rows, five triggers enabled |
| V21 | a grant row left behind by a finished transaction, then a DELETE by a member of nazra_retention holding DELETE | refused, P0001 — the row belongs to an earlier transaction id and does not open the door; the row was removed afterwards |
| V22 | the retention role absent by name, then a DELETE by a client role holding DELETE | refused, P0001 — the guard refuses on its own exception, not with "role does not exist" |

V1–V19 and V21–V22 are behavioural cases; V20 is the closing state check. V15
carries two sub-cases (read and write), so the table has 23 rows for 22 numbers.

## Why the closing check counts five triggers while the migration checks four

The migration verifies the four triggers it owns by name. The closing state check
compares every non-internal trigger on `audit_trail`, which is five: the four package
triggers plus `set_tenant_id_default`. That fifth one is not this package's: the
pre-apply export of 2026-12-24 already lists it (`BEFORE INSERT ... FOR EACH ROW`),
and it is unchanged and enabled (`O`) before and after v9 and before and after the
rollback.

## Round trip

v9 rollback, then v9 again: the rollback put the v8 guard and the v8 retention
function back (the guard reads the settable GUC again and is no longer SECURITY
DEFINER; the retention function sets that GUC again), dropped the grant table, left
the `private` schema in place, left the function privileges as v8 had them, and left
the five triggers byte-identical. The v8 hole came back with it: the same case as V9
deleted all 361 rows again inside a rolled-back transaction. Re-applying v9 restored
`SHAPE OK` and `CHECK OK`, the same five triggers, and 361 rows.
