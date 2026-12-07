-- ============================================================================
-- FILE TYPE : rollback. Never applied as a migration. Run only after the STEP 0 read.
-- FILE      : supabase/rollbacks/20261206162000_approved_invoice_definition.rollback.sql
-- NOT       : a migration, and not a second copy of the apply file.
-- ============================================================================
-- Rollback for 20261206162000_approved_invoice_definition.sql
--
-- ONE CASE, ONE BODY BLOCK. 20261206162000 may be applied over exactly one state: one function with
-- md5(pg_get_functiondef) a7bfff7e8ff4ebe2fa56695d3af3a226. Its own pre-apply gate raises on every
-- other state, so that body is the only one this rollback can ever have to put back. There is no
-- block for a function that was absent, for the 20261206104000 body, or for an unfamiliar body: the
-- apply never runs over those states, and shipping a block for a state the package cannot reach would
-- be shipping an untested path as if it were a way back.
--
-- STEP 0 - the reads, taken BEFORE 20261206162000 and kept:
--
--   begin read only;
--   select p.oid::regprocedure::text                  as signature,
--          md5(pg_get_functiondef(p.oid))            as definition_md5,
--          coalesce(p.proacl::text,'(default)')      as acl,
--          coalesce(obj_description(p.oid,'pg_proc'),'(none)') as comment
--     from pg_proc p
--    where p.pronamespace = 'public'::regnamespace
--      and p.proname = 'is_approved_invoice';
--   commit;
--
-- and the ACL read the ACL block is generated from, one row per privilege:
--
--   select case when g.grantee = 0 then 'PUBLIC' else g.grantee::regrole::text end as grantee,
--          g.grantor::regrole::text     as grantor,
--          g.privilege_type             as privilege_type,
--          case when g.is_grantable then 't' else 'f' end as is_grantable
--     from pg_proc p, aclexplode(p.proacl) g
--    where p.oid = to_regprocedure('public.is_approved_invoice(public.document_status,text)')
--    order by 2, 1;
--
-- (when proacl is NULL the acl file holds the single line DEFAULT)
--
-- BLOCK B is generated from the STEP 0 read, never hand-written:
--
--   bash supabase/rollbacks/make_approved_invoice_rollback.sh \
--        --expect-md5 a7bfff7e8ff4ebe2fa56695d3af3a226 \
--        step0_definition.sql step0_comment.txt step0_acl.tsv
--
-- It refuses any read whose md5 is not a7bfff7e, and it prints nothing at all when it refuses.
--
-- The order is fixed: BLOCK B, then BLOCK E. BLOCK B carries no privilege statement on purpose. If it
-- did, running it and forgetting BLOCK E would leave the function on the package's privileges, which
-- is the opposite of a rollback, and nothing would say so.
--
-- ===== BLOCK B - put the 20261206105000 body back =====
begin;

create or replace function public.is_approved_invoice(_status document_status, _approval text)
 returns boolean
 language sql
 immutable
 set search_path to 'public'
as $function$
  select coalesce(_approval, '') = 'approved' and _status <> 'cancelled'::document_status;
$function$;

comment on function public.is_approved_invoice(public.document_status, text) is
  'Single definition of an approved invoice (decision د-6): approval_status = approved. The status column is kept in sync by trg_sync_invoice_status.';

commit;

-- ===== BLOCK E - the ACL block, built from the STEP 0 aclexplode read. MANDATORY =====
-- Do not hand-write grants, and do not parse proacl::text. Take the STEP 0 acl rows into a file and
-- run:
--
--   bash supabase/rollbacks/make_approved_invoice_rollback.sh --acl-only step0_acl.tsv
--
-- It prints a begin;/commit; block that revokes every entry the package or the target held and then
-- re-grants exactly the recorded rows, each grant executed as its recorded grantor and carrying
-- "with grant option" where is_grantable was true, and running whoever granted to a grantor first.
-- Measured on a local PostgreSQL 17.12 clone with a two-grantor ACL and a grant option: every entry
-- comes back, anon keeps its grant option and its grantor. The order of proacl::text is not preserved
-- by a restore and this file does not claim it is
-- (supabase/verification/r9_acl_grantor_and_grant_option.out).
--
-- Mandatory: the body block carries no privilege statement, so without BLOCK E the function keeps the
-- privileges the package set - PUBLIC and anon off it - which is exactly the narrowing a rollback is
-- supposed to undo.
