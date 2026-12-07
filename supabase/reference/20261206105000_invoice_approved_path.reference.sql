-- ============================================================================
-- FILE TYPE : reference only - a prior definition kept verbatim so BLOCK B of the rollback can be read.
-- FILE      : supabase/reference/20261206105000_invoice_approved_path.reference.sql
-- SOURCE    : supabase/migrations/20261206105000_invoice_approved_path.sql on branch
--             feat/decisions-2026-12-06, the is_approved_invoice statement only, verbatim. That
--             migration path is in the repository, not in this archive: the text it holds is the
--             text below.
-- NOT       : a migration in this package's apply order. Never apply this file as part of the package.
-- NOTE      : measured on the local PostgreSQL 17.12 clone: running this statement and hashing the
--             result with md5(pg_get_functiondef) gives a7bfff7e8ff4ebe2fa56695d3af3a226, which is
--             the md5 BLOCK B is selected by. A md5(prosrc) hash of this body is a different kind of
--             hash and is not comparable with that number.
--             This body writes 'cancelled'::document_status; the body 20261206162000 installs writes
--             'cancelled'::public.document_status, so the two hash differently with the same logic.
-- ============================================================================
CREATE OR REPLACE FUNCTION public.is_approved_invoice(_status document_status, _approval text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select coalesce(_approval, '') = 'approved' and _status <> 'cancelled'::document_status;
$function$;
