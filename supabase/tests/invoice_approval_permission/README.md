# Acceptance tests: invoice approval permission + self-approval log

Covers `supabase/migrations/20261207200000_invoice_approval_permission_and_self_approval_log.sql`
and its rollback. The decisions behind it are in
`/memory/knowledge/decisions/nazra-document-rules.md`: approval is its own per-user permission
(default admin + accountant, closed for sales/storekeeper/hr/viewer), and self-approval is allowed
but must appear in the activity log.

    DB_URL="postgres://postgres:@localhost:5432/nazra_test" bash supabase/tests/invoice_approval_permission/run.sh

Never point `DB_URL` at the hosted project: `run.sh` refuses it, because the tests write rows and
replace functions.

What runs, in order:

1. **Dependency gate** — the migration must refuse to apply when `invoices.approve` is missing from
   `permission_catalog`, inside a transaction that rolls back.
2. **fixture.sql** — a small schema with one tenant, four users and five custom roles, including the
   two edge cases the grant rule turns on (a custom role with no `base_role` used only by
   accountants, and one used by an accountant and a viewer).
3. **The real permission functions** — `effective_permission_item` and `check_permission_item` are
   extracted verbatim from `20261204075100_missing_objects_functions_triggers.sql` by `run.sh`.
   They are never retyped here, so the tests cannot pass against a stale copy of the rule.
4. **The migration**, then `test_approval_permission.sql` (12 cases).
5. **The rollback**, then `test_rollback.sql` (5 cases: guard body back to `20261206115000`, trigger
   back to UPDATE-only, role gate back, grants removed, accountant still able to approve).
6. **The migration again** — it must re-apply cleanly.
7. **`scripts/check-function-grants.sh`** — the FIX-051 guard: nothing in `public` may be callable
   with the anon key.

`post_invoice_journal` is stubbed: this package does not change posting, only the permission gate and
the guard.
