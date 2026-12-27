-- =============================================
-- One overload that must not exist next to the published one
--
-- The published database runs public._has_posted_journal(text, uuid, uuid) — the tenant-aware form,
-- with a DEFAULT on the third argument. A build from scratch also created an older two-argument
-- public._has_posted_journal(text, uuid), which does not exist on the published database.
--
-- With both present, every two-argument call resolves to the older, tenant-blind overload; on the
-- published database the same call resolves to the three-argument form. Same source, two different
-- functions depending on which database you build — and the build is the weaker of the two. Dropping
-- the older overload makes the build resolve the calls the way the published database does.
--
-- Method: measured 2026-12-27 by resolving the calls against both catalogs; the published catalog
-- has one function with this name, the build had two.
--
-- NOT APPLIED to the published database — the overload is not there.
-- =============================================

BEGIN;

DROP FUNCTION IF EXISTS public._has_posted_journal(text, uuid);

COMMIT;
