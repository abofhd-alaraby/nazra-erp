# function-lock

`function-lock.mjs` catches one failure mode: **a migration that replaces an earlier definition
without anyone noticing.** Every `create or replace function` in `supabase/migrations` is a
definition, and the one in the highest-numbered migration wins at build time. A branch that carries
an older body under a higher version therefore deletes a fix with no merge conflict and no failing
test.

The script records the last definition of every function — the version that supplies it and an md5
of its body — in `scripts/db/function-lock.json`, then recomputes that record from the tree and
fails when the two disagree.

## Run it

```
node scripts/db/function-lock.mjs            # check, exit 1 on any difference
node scripts/db/function-lock.mjs --write    # regenerate the lock after an intended change
```

## When it fails

The output names each function with the locked version and the version now in the tree.

- **Intended change** (a fix, a new function, a function removed on purpose): regenerate and commit
  the lock in the same change.

  ```
  node scripts/db/function-lock.mjs --write
  git add scripts/db/function-lock.json
  ```

- **Not intended**: a migration numbered above the locked version is overriding an earlier
  definition. Open the migration named on the `in tree:` line and decide which body should be last.
  Do not regenerate the lock to make the failure go away — that is the bug, made quiet.

## Adding it to CI

Not wired into `.github/workflows/db-gates.yml` by this change. To wire it, add one step next to
the existing version check:

```yaml
      - name: Function definitions — last definition must match the lock
        run: node scripts/db/function-lock.mjs
```

It needs nothing beyond Node and the working tree.

## What it does not catch

- **Files outside `supabase/migrations`** — seeds, repairs, pending, rollbacks. The CLI does not
  apply them, so they cannot be the last definition of anything. A function redefined only in
  `supabase/repairs/` is invisible to this check until that file becomes a migration.
- **Anything applied to a database outside this repository.** Out-of-band DDL has no file to read.
- **Whether the new body is correct.** It reports that the last definition changed, not that the
  change is wrong. A bad fix that lands deliberately passes.
- **A body changed in a way the parser cannot see**: `CREATE FUNCTION` without `OR REPLACE` (a
  genuinely new overload, which shows up as NEW), `BEGIN ATOMIC` bodies with no dollar quoting, and
  functions created by dynamic SQL (`EXECUTE 'create or replace function ...'`). The parser only
  reads static `create or replace function … as $tag$ … $tag$` blocks; today every definition in the
  tree is written that way.
- **Two branches that each add a new function** and neither touches the lock of an existing one:
  no conflict, no failure — correct, because nothing was overridden. The lock conflicts only when
  both sides change the *same* function's last definition, which is exactly the case worth stopping.

## Identity of a function

The lock key is `schema.name(canonical args)`, where the argument list has comments and `DEFAULT`
clauses stripped and whitespace collapsed. `text` and `text default null::text` are the same
signature; `(uuid)` and `(uuid, uuid)` are different functions. Parameter *names* are kept, so
renaming a parameter shows as one GONE plus one NEW rather than a REPLACED.
