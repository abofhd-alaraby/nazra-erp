# What a test may assert

One page, written after four tests in a single day measured something other than what they
claimed. Every one of them was green, and every one of them was wrong.

## The rule: a session, or the catalogue. There is no third way.

A test that asserts something about a **row** must have a real session:

- `SET LOCAL request.jwt.claims` (or `SET LOCAL ROLE` plus the claim), **and**
- a row in `user_tenants` for that user, **and**
- the permission row the policy reads.

A test that asserts something about **the schema** - a privilege, a column, a function, a
policy - reads it from the catalogue: `has_column_privilege`, `has_table_privilege`,
`pg_policies`, `information_schema`. No session is needed and none should be simulated.

What a test may never do is write a row as `authenticated` with no session and read the result
back. Without claims, `auth.uid()` is null, `get_current_tenant()` is null, the policy matches
no row, and the statement reports success having changed nothing.

## The four cases that made this rule necessary (2027-01-01)

| # | What it claimed | What it measured | Why it passed |
|---|---|---|---|
| 28 | "the API role can still edit a business column" | a row UPDATE that matched zero rows, because the real policy needs a session | the local harness had a permissive `expenses_api_all USING (true)` policy |
| 13 | "an under-funded drawer is refused" | "some error was raised" | the assertion accepted any error, so a foreign guard's failure read as a pass |
| drawer | "the drawer is funded" | a balance the fixture never set | the fixture created the register, not the movement |
| `log_activity` | "the audit row names the verified actor" | the pre-fix body, which reads `auth.uid()` | the harness carried its own copy of the function |

The first is the rule above. The second is its cousin: name the error you expect
(`AUDIT_WRITE_FAILED`), never "an error". The third and fourth are why the harness no longer
holds a second copy of the schema: it now builds from the migrations, so there is nothing to
drift.

## Two more rules, same family

**Build from the commit, not from the disk.** `scripts/db/build-local-db.mjs` exports the commit
with `git archive` and builds that. A working tree can be missing files - this one was missing
448 of them - and a build that reads the disk then reports "function does not exist" about a
function the commit defines. A false finding is worse than no finding: it sends someone to fix
a thing that is not broken.

**The database is UTF8, always.** The runner creates it `ENCODING 'UTF8' TEMPLATE template0` and
fails if the encoding is anything else. In `SQL_ASCII`, `length()` counts bytes: the same Arabic
body is 5734 "characters" there and 5209 in CI, and a guard that compares lengths then fails
locally and passes in CI with no schema difference at all.

## Where the gates are

- `scripts/db/build-local-db.mjs` - the local database, from the migrations, with six declared
  environment exceptions (`pg_cron`, `supabase_realtime`, and two grant self-checks). It prints
  the table on every run and fails on any undeclared failure.
- `scripts/audits/check-schema-fingerprint.mjs` - compares two live databases: functions by
  signature and `md5(prosrc)`, tables and columns, policies in full (`qual`, `with_check`,
  roles), triggers. It runs in `db-gates.yml` between the CI build and the local build. A local
  green and a CI green that are built differently do not mean the same thing.

## A green pipeline is not a deployment

Pushing to `main` does not touch the published database. Checked on 2027-01-01:

- five workflows (`ci.yml`, `db-gates.yml`, `secret-scan.yml`, `ux2a-exit-gate.yml`,
  `ux3a-wave1-gate.yml`), none of them runs `supabase db push` or `supabase link`, and
  `grep -rhno 'secrets\.[A-Za-z_]*' .github/workflows/` returns nothing: no workflow holds a
  credential for a remote database;
- every `supabase` call in them is local - `init`, `start`, `db reset --yes`, `status`, `stop`;
- there is no `vercel.json`, `netlify.toml`, `fly.toml`, `render.yaml` or `.husky` in the repo.

Deployment is the manual sequence in `docs/DEPLOYMENT_GUIDE.md`: `psql` over
`supabase/migrations`, then `repairs`, then `pending`, each step recorded in
`docs/deployment/DEPLOYMENT-LOG.md`. That guide says why there is no `db push` (the migration
history table does not match the files).

So merging a migration is not running it. It does make the file part of `main`, which means any
future build of a database - a fresh local one, or a rebuild of the published one - will apply
it. A merge is a commitment, not an execution, and the two must not be confused in either
direction.
