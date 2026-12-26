# supabase/verifications

Two kinds of verifier live here:

- **Package verifiers** (one file per migration/stage) assert exact function bodies and catalog facts.
- **Behaviour verifiers** (`*.behaviour.verify.sql`) run real calls inside a transaction and roll back.
  They belong on a test copy, never as a run command against a target.

## Stage markers — ownership rule

Two package verifiers carry a **retirement gate**:

- `20261225230000_post_document_atomic.verify.sql`
- `20261225233000_settle_invoices_atomic.verify.sql`

and the central verifier `verify_stage.sql` carries the matching `261200` fingerprints.

The gate fires on **one known body fingerprint** of `public.approve_expense_posted(uuid)`
(`3487` / `8223b17ea98b289c50aed762abadaba8`). It is a known version, not "anything after
20261226120000", and it is a full-body md5, never a partial text difference.

**Any migration that changes the body of `approve_expense_posted` MUST update, in the same change:**

1. the retirement marker in both package verifiers above,
2. the `261200` fingerprints in `verify_stage.sql`.

A stale marker does not fail loudly: it silently re-enables a retired verifier, which then fails
falsely on a healthy database. That is the failure this rule exists to prevent.

The retirement message has three states and describes only what was measured (the approve body, and
the reject body: matching, absent, or different). Bodies prove bodies; they do not prove which
migrations are recorded, so the message points at the migration log on the database.

## Stage map

`verify_stage.sql -v stage=<n>` accepts `230000 · 231000 · 232000 · 233000 · 234000 · 236000 · 261200`.
Any other value is `STAGE_UNKNOWN` with a non-zero exit. The final state is the last stage.

The `261200` checks are catalog-only: qualified signatures (`to_regprocedure('public.<fn>(<args>)')`),
body fingerprints, grants, and guard text. No application function is called and no application
object is written. The only writes in the whole script are result rows in the session temp tables
`_r` and `_s`.
