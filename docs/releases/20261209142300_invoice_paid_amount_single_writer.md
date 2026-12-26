# Release record — migration 20261209142300 (single writer for invoices.paid_amount)

This file exists because the migration header no longer carries the fingerprint of the applied
artifact. The fingerprint is kept here, outside the migration, so the repository still has an anchor
that ties the file to what ran on the published database.

## The migration

| field | value |
|---|---|
| stamp | `20261209142300` |
| file | `supabase/migrations/20261209142300_invoice_paid_amount_single_writer.sql` |
| what it creates | 5 functions, 4 triggers (single writer + guard for `invoices.paid_amount`) |
| rollback | `supabase/rollbacks/20261209142300_invoice_paid_amount_single_writer.rollback.sql` |

## Fingerprints

| version | sha256 | how it was obtained |
|---|---|---|
| **applied artifact** | `fbe602adb0f2ef977d7518d04a2f0a1d71a19cf5e8f1dd65fbc7b569ea2f60f1` | recorded in the original file header; **not recomputable** here — the artifact itself is not in the repository |
| repository version at `3a11bde0`, whole file | `37c9f0b44b1de1cfb0c3736b4c7e00910d54e1fcc0b569785f6fa76746557935` | `git show 3a11bde0:…` then sha256 |
| repository version at `3a11bde0`, lines 2..N | `3ba684258d3b12509f0448176c922c7873b7695498dbb26351f1f494ac1fc814` | same file, line 1 removed; **matches the value the original header recorded**, so this anchor is verified |
| after the split (2026-12-26), whole file, **as pushed** | `b88f3e34c5267a19c21934c129b08617534ed64314ad1ae8a7d137855a6d5a2f` | 690 lines; this is the file the partner review covered |

The applied artifact differs from the repository version only in its header block (as the original
header stated), which is why the whole-file hashes differ while the body hash matches.

Parts 1–7 are unchanged by the split. Verify it directly: diff the file against
`3a11bde0:supabase/migrations/20261209142300_invoice_paid_amount_single_writer.sql` and confirm that only
the header block and the trailing part-8 block differ. No fingerprint is recorded for that comparison,
because a fingerprint nobody can reproduce is worse than none.

The identifiers are held in the project's Drive record, outside this repository.

## The decision that changed the file

| field | value |
|---|---|
| date | 2026-12-26 |
| change | part 8 (one-time data correction bound to two production invoice rows) moved out of the transaction into `supabase/repairs/20261209142300_invoice_paid_amount_measured_values.apply.sql`, kept as a non-executable record |
| reason | the correction aborted the whole transaction on any database that is not production (`ONETIME_TARGET_ROWS_MISSING`), so a clean build stopped at file 268 of 280 and the 5 functions and 4 triggers were never created |
| measured effect | clean build 267/280 → **280/280**; `public` functions 212 → 217; triggers 304 → 308; the guard present in `pg_trigger` |
| stamp decision | unchanged, because production is expected to have recorded this version already (per the work log; the applied-migrations history has not been read, so expected, not proven) |
| known consequence | if the deploy tooling stores a per-migration statement hash it may report drift for this version on the next push |
