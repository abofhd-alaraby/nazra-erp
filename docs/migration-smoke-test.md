# Rule: smoke-test posting after every migration

Added 2026-12-04 at the partner's request after a migration (20261204085000) silently broke journal posting
for service_role for hours (see docs/handoff-fixer.md). The edge functions swallow posting errors
("Auto-posting failed (non-fatal)"), so nothing looked wrong.

1. After every migration, on the test tenant, run `docs/measurement/smoke_posting.sql` through the real
   path (service_role calling `post_document_atomic`, the same call `_shared/posting.ts` makes).
2. Pass = a journal row appears with is_posted=true and debit = credit. The script rolls back.
3. Record the Cairo time and the result next to the migration name in the handoff doc.
4. A failed smoke test means: stop, do not apply the next migration, report.
5. When approve-invoice / process-payment / approve-expense can be run with a test user session, run one
   test document through each as well and confirm a journal appears.
