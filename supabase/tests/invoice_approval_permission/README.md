# Acceptance tests: invoice approval permission + self-approval log

Covers `supabase/migrations/20261207200000_invoice_approval_permission_and_self_approval_log.sql`
and its rollback. The decisions behind it are in
`/memory/knowledge/decisions/nazra-document-rules.md`: approval is its own per-user permission
(default admin + accountant, closed for sales/storekeeper/hr/viewer), and self-approval is allowed
but must appear in the activity log.

    DB_URL="postgres://postgres:@localhost:5432/nazra_test" bash supabase/tests/invoice_approval_permission/run.sh

Run it on a **scratch database only**. `run.sh` refuses a `DB_URL` that points at a hosted Supabase
project, because the tests write rows and replace functions.

## What runs, in order

1. **Dependency gate, part 1** — the migration must refuse to apply when `invoices.approve` is
   missing from `permission_catalog`, inside a transaction that rolls back.
2. **fixture.sql** — a small schema with one tenant, four users and five custom roles, including the
   two edge cases the grant rule turns on (a custom role with no `base_role` used only by
   accountants, and one used by an accountant and a viewer).
3. **The real permission functions** — `effective_permission_item` and `check_permission_item` are
   extracted verbatim from `20261204075100_missing_objects_functions_triggers.sql` by `run.sh`.
   They are never retyped here, so the tests cannot pass against a stale copy of the rule.
4. **Dependency gate, part 2** — the migration must refuse to apply while a user with the
   accountant role has no `custom_role_id`, because the item permission cannot reach that user and
   the switch would lock them out.
5. **The migration**, then `test_approval_permission.sql` (12 cases).
6. **The rollback**, then `test_rollback.sql` (5 cases: guard body back to `20261206115000`, trigger
   back to UPDATE-only, role gate back, grants removed, accountant still able to approve).
7. **The migration again** — it must re-apply cleanly.
8. **`scripts/check-function-grants.sh`** — the FIX-051 guard: nothing in `public` may be callable
   with the anon key.

## What a green run does NOT prove

The fixture is a **simplified schema**, not a copy of the database. There are no RLS policies, no
other invoice triggers, no `journals` table and no real `handle_new_user`. `post_invoice_journal` is
a stub, because this package does not change posting.

So a green run proves the logic of `approve_invoice_posted`, `guard_invoice_self_approval` and the
grant rule, and that the migration applies, rolls back and re-applies. It does **not** prove how the
production schema behaves with its policies and other triggers in place. That needs a run against a
build of the full migration chain.
