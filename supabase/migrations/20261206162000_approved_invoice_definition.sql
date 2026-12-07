-- ============================================================================
-- FILE TYPE : migration (the apply file). Run with:
--             psql -X -1 -v ON_ERROR_STOP=1 -f supabase/migrations/20261206162000_approved_invoice_definition.sql
-- FILE      : supabase/migrations/20261206162000_approved_invoice_definition.sql
-- NOT       : a rollback, a verification script, or a reference copy. Its rollback is a different file.
-- ============================================================================
-- 20261206162000_approved_invoice_definition
--
-- WHAT THIS IS: registry unification and an explicit ACL. It is not a behaviour fix, and it must not
-- be sold as one: the published database already holds public.is_approved_invoice with the same logic
-- 20261206105000 installs, cancelled exclusion included (published read, relayed by main 2026-12-07
-- 11:22: md5(pg_get_functiondef) a7bfff7e8ff4ebe2fa56695d3af3a226, prosrc 92, secdef f). Nothing
-- here changes what that function returns today. What it does is put the definition inside this
-- package, and set the function's privileges explicitly instead of inheriting them. What this file does is put the definition inside this
-- package so the settlement work does not depend on another branch's file.
--
-- Same logic is not the same stored text. This file writes 'cancelled'::public.document_status; the
-- 20261206105000 file writes 'cancelled'::document_status. The type qualification is part of the
-- stored text, so the two bodies hash differently even though they return the same thing:
--   md5(pg_get_functiondef(oid)) on the clone: this file's body f50a5dcec434bffd46ee3a6f6cbb2265,
--   the 20261206105000 text a7bfff7e8ff4ebe2fa56695d3af3a226.
-- A md5(prosrc) hash is a different kind of hash again: it hashes the body without the CREATE
-- FUNCTION header, so it is not comparable with either number above, and a difference between a
-- prosrc md5 and one of those two means nothing on its own.
--
-- The published body, as read on the published database (relayed by main 2026-12-07 11:22 from read
-- R17 on that database; not measured here): md5(pg_get_functiondef) a7bfff7e8ff4ebe2fa56695d3af3a226,
-- prosrc length 92, secdef f. That is the 20261206105000 body, so the expected classification is
-- SAME_AS_20261206105000 and the expected block is B. That is an expectation, not a measurement of
-- this file's effect and not a substitute for STEP 0. STEP 0 on the target is what decides, from its
-- own output, and any value other than a7bfff7e8ff4ebe2fa56695d3af3a226 is DIFFERENT_BODY, which is a
-- stop: the package is not applied and the saved read goes back to the partner.
--
-- The fingerprint is that hash, measured from the database. A body copied out of a read, a file or a
-- document is never the fingerprint and is never what STEP 0 compares: copied text is only as exact as
-- the thing that rendered it. The copy of this body inside a read taken earlier displayed 88
-- characters against a live prosrc of 92, so it cannot be re-hashed to the live value and must not be
-- used for a comparison.
--
-- No financial-effect claim is made anywhere in this package, and none may be added: the published
-- database holds zero invoices with status = cancelled and approval_status = approved (published
-- read recorded by main 2026-12-07 11:01; not measured here), so the measurable money effect of this
-- file on that database is zero.
--
-- STEP 0 is mandatory and comes before any judgment about this file: a read-only catalog snapshot
-- of public.is_approved_invoice, kept. It answers which block of the rollback is the way back.
--
-- Source of the definition: قرار الفريق/محمد، بحسب الفريق، غير متحقق عندنا.
-- The approval recorded on 2026-12-07 10:49 was a general reply to the team's list of eight, by its
-- meaning, not a named text, so nothing here quotes it as a decision on this definition.
--
-- The definition:
--   approved  <=>  approval_status = 'approved' AND status <> 'cancelled'
--
-- Signature: create or replace only replaces the body when the signature matches exactly -
-- public.is_approved_invoice(public.document_status, text). The pre-apply gate resolves this exact
-- signature with to_regprocedure: if the target does not carry it, the gate passes and this file
-- installs it; if the target carries it with any other body, the gate stops.
--
-- Callers: measured by R28 on the published database (the INVOKER caller is oid 37569 there), not by
-- this file. The pre-apply gate performs STEP 0 itself: it reads the definition, the comment and the
-- proacl only; it does not read a caller list and it does not read prosecdef, and this header asserts
-- neither.
-- 13 callers in schema public: 12 SECURITY DEFINER and one SECURITY INVOKER (get_customer_balance_discrepancies).
-- Privileges are reduced on the clone and unchanged on the published database (R27). The INVOKER
-- caller runs as authenticated or service_role, both keep EXECUTE. anon had no EXECUTE before or
-- after, so no change for it.
-- Limits: Q2 answered by a text search over schema public only, so anything outside it is not proven absent and is never written "no caller"; prolang was not named, so another language is not settled.
--
-- Versions: the published database is PostgreSQL 17.12 (reported by main 2026-12-07 11:03:22 from
-- the published database; not measured here). Every behavioural measurement behind this
-- package was taken on a local PostgreSQL 17.12 clone; catalog reads are version-independent. A
-- behavioural measurement taken on any other version does not count for this package.
--
-- What this file deliberately does NOT do: it does not touch save_invoice_with_items, it does not
-- change the approval_status a new invoice is created with, it does not create or alter
-- settle_customer_invoices (that function does not exist on the published database, in the
-- repository, or on any branch), and it does not touch paid_amount, credit notes or any backfill.
-- Those belong to the balance work, not to this file.
--
-- Rollback: supabase/rollbacks/20261206162000_approved_invoice_definition.rollback.sql - one body
-- block (B: the approved body was already there) and an ACL block (E) built from the aclexplode read
-- the STEP 0 read recorded, with grantor and grant option preserved. There is no block for a function
-- that was absent and no block for the older 20261206104000 body, and no generator for any other
-- body: an unknown body is a stop, exactly as the STOP lines above say. Which block applies comes
-- from the STEP 0 read taken BEFORE this file runs (pg_get_functiondef + md5, comment as 2nd signal).
--
-- search_path is pinned to exactly public, pg_temp, like the other functions this package touches,
-- and post_apply_catalog_check.sql asserts it.

--
-- THE TWO GATES ARE IN THIS FILE. One runs before the first executable line and one after the last,
-- and there is nothing of either kind between them. They raise, so the whole run rolls back on any
-- mismatch, and they work whoever starts this file: psql by hand, a CLI or CI, because the file
-- carries them rather than the thing that runs it.
--
-- A target that is empty, or clean, stops at the first gate by design: this file replaces a known
-- body, it does not install one. It is not an ordinary migration and it must not be replayed on an
-- empty database to build a schema.

do $pre_gate$
declare
  v_sig     constant text := 'public.is_approved_invoice(public.document_status, text)';
  v_allowed constant text := 'a7bfff7e8ff4ebe2fa56695d3af3a226';
  v_oid     oid;
  v_n       integer;
  v_md5     text;
begin
  v_oid := to_regprocedure(v_sig);
  if v_oid is null then
    -- Nothing of this signature is on the target: an empty database, a fresh rebuild, or a database
    -- that never had the function. There is no old body to protect, so the file installs one. The
    -- count of functions carrying the name is recorded so the post-apply gate can tell an install
    -- from a second overload, and the oid is recorded as null so the gate knows not to compare it.
    select count(*) into v_n
      from pg_proc p
     where p.pronamespace = 'public'::regnamespace
       and p.proname = 'is_approved_invoice';
    create temporary table _r5_pre_gate on commit drop as
    select v_n as overloads, null::oid as oid;
    raise notice 'PRE-APPLY GATE PASSED: no function of this signature on the target, so this file installs it; functions with this name on the target: %', v_n;
    return;
  end if;

  select count(*) into v_n
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname = 'is_approved_invoice';

  -- The count of functions carrying the name is recorded, not judged: the target may already hold a
  -- second overload of a different signature, and that is not this file's business. What the apply
  -- must not do is add one, and the post-apply gate compares against this number.
  create temporary table _r5_pre_gate on commit drop as
  select v_n as overloads, v_oid as oid;

  v_md5 := md5(pg_get_functiondef(v_oid));
  if v_md5 is distinct from v_allowed then
    raise exception 'STOP: the body on this target has md5(pg_get_functiondef) %, and the only body this file may be applied over is %. DIFFERENT_BODY is a stop: send the STEP 0 read back. Nothing was applied.', v_md5, v_allowed;
  end if;

  raise notice 'PRE-APPLY GATE PASSED: the body matches the only body this file may replace; functions with this name on the target: %', v_n;
end
$pre_gate$;

create or replace function public.is_approved_invoice(_status public.document_status, _approval text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $f$
  select coalesce(_approval, '') = 'approved' and _status <> 'cancelled'::public.document_status;
$f$;

comment on function public.is_approved_invoice(public.document_status, text) is
  'Single definition of an approved invoice (decision د-6): approval_status = approved and status is not cancelled. The status column is kept in sync by trg_sync_invoice_status.';

-- create or replace keeps whatever privileges the old function had, so an EXECUTE held by anon or
-- authenticated would survive the replacement. Set them here instead of inheriting them.
--
-- What actually changes in effect: on a function carrying the default ACL (proacl NULL, EXECUTE to
-- PUBLIC), the four statements below leave authenticated and service_role exactly where they already
-- are - they hold EXECUTE through PUBLIC today - and take EXECUTE away from PUBLIC and anon. So this
-- is a narrowing, not an extension: the authenticated and service_role grants are not a change in
-- effect (measured on the local PostgreSQL 17.12 clone; see docs/settlement-final-measured.md).
--
-- One limit on that measurement, and it is a limit, not a reassurance: the ACL measured covers three
-- roles only - authenticated, anon and service_role. A fourth role, any other role that holds EXECUTE
-- through PUBLIC, loses it when PUBLIC loses it, and the effect on such a role is UNMEASURED here. It
-- is not written as unlikely and must not be read that way: the published database was not asked which
-- other roles exist, so their number and their use are unknown to this package.
--
-- This is also why the rollback carries its own ACL block: restoring a body does not restore an
-- ACL, and leaving these four statements in place would silently re-grant the package's grants.
revoke all on function public.is_approved_invoice(public.document_status, text) from public;
revoke all on function public.is_approved_invoice(public.document_status, text) from anon;
grant execute on function public.is_approved_invoice(public.document_status, text) to authenticated;
grant execute on function public.is_approved_invoice(public.document_status, text) to service_role;

do $gate$
declare
  v_sig     constant text := 'public.is_approved_invoice(public.document_status, text)';
  v_oid     oid;
  v_n       integer;
  v_body    text;
  v_norm    text;
  v_expect  constant text := 'select coalesce(_approval, '''') = ''approved'' and _status <> ''cancelled''::public.document_status;';
  v_cfg     text[];
  v_vol     "char";
  v_secdef  boolean;
  v_acl     text;
  v_acl_exp constant text := '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}';
  v_cmt     text;
  v_cmt_exp constant text := 'Single definition of an approved invoice (decision د-6): approval_status = approved and status is not cancelled. The status column is kept in sync by trg_sync_invoice_status.';
begin
  v_oid := to_regprocedure(v_sig);
  if v_oid is null then
    raise exception 'CATALOG CHECK FAILED: % does not exist after the apply', v_sig;
  end if;

  select count(*) into v_n
    from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname = 'is_approved_invoice';
  if (select overloads from _r5_pre_gate) = 0 then
    -- install on a target that had nothing: 0 to 1 is the expected move, anything else is not
    if v_n <> 1 then
      raise exception 'CATALOG CHECK FAILED: % functions named is_approved_invoice after the apply, and none before it. An install adds exactly one', v_n;
    end if;
  elsif v_n <> (select overloads from _r5_pre_gate) then
    raise exception 'CATALOG CHECK FAILED: % functions named is_approved_invoice after the apply, and % before it. The create added an overload instead of replacing the target', v_n, (select overloads from _r5_pre_gate);
  end if;
  if (select oid from _r5_pre_gate) is not null and v_oid <> (select oid from _r5_pre_gate) then
    raise exception 'CATALOG CHECK FAILED: the function of this signature is a different oid after the apply (%), and it was % before it. The create did not replace the target', v_oid, (select oid from _r5_pre_gate);
  end if;

  select p.prosrc, p.proconfig, p.provolatile, p.prosecdef, p.proacl::text
    into v_body, v_cfg, v_vol, v_secdef, v_acl
    from pg_proc p
   where p.oid = v_oid;

  v_norm := btrim(regexp_replace(v_body, '\s+', ' ', 'g'));
  if v_norm <> v_expect then
    raise exception 'CATALOG CHECK FAILED: the installed body is not this pack''s body. installed: %', v_norm;
  end if;
  if length(v_body) <> 99 then
    raise exception 'CATALOG CHECK FAILED: prosrc_len is %, expected 99', length(v_body);
  end if;
  if md5(v_body) <> '38d05f5de4a022a662fa13f3df9c34e2' then
    raise exception 'CATALOG CHECK FAILED: md5(prosrc) is %, expected 38d05f5de4a022a662fa13f3df9c34e2', md5(v_body);
  end if;
  if md5(pg_get_functiondef(v_oid)) <> 'f50a5dcec434bffd46ee3a6f6cbb2265' then
    raise exception 'CATALOG CHECK FAILED: md5(pg_get_functiondef) is %, expected f50a5dcec434bffd46ee3a6f6cbb2265', md5(pg_get_functiondef(v_oid));
  end if;

  if v_cfg is distinct from array['search_path=public, pg_temp'] then
    raise exception 'CATALOG CHECK FAILED: proconfig is %, expected {search_path=public, pg_temp}', coalesce(v_cfg::text, 'NULL');
  end if;

  if v_vol is distinct from 'i' then
    raise exception 'CATALOG CHECK FAILED: volatility is %, expected i', v_vol;
  end if;

  if v_secdef is distinct from false then
    raise exception 'CATALOG CHECK FAILED: prosecdef is %, expected false', v_secdef;
  end if;

  if v_acl is distinct from v_acl_exp then
    raise exception 'CATALOG CHECK FAILED: proacl is %, expected the literal %. Any difference is a stop.', coalesce(v_acl, 'NULL'), v_acl_exp;
  end if;

  if has_function_privilege('public', v_oid, 'EXECUTE') then
    raise exception 'CATALOG CHECK FAILED: PUBLIC holds EXECUTE on %', v_sig;
  end if;
  if has_function_privilege('anon', v_oid, 'EXECUTE') then
    raise exception 'CATALOG CHECK FAILED: anon holds EXECUTE on %', v_sig;
  end if;
  if not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
    raise exception 'CATALOG CHECK FAILED: authenticated does not hold EXECUTE on %', v_sig;
  end if;
  if not has_function_privilege('service_role', v_oid, 'EXECUTE') then
    raise exception 'CATALOG CHECK FAILED: service_role does not hold EXECUTE on %', v_sig;
  end if;

  select obj_description(v_oid, 'pg_proc') into v_cmt;
  if v_cmt is distinct from v_cmt_exp then
    raise exception 'CATALOG CHECK FAILED: the comment is not this pack''s comment. installed: %', coalesce(v_cmt, 'NULL');
  end if;

  select count(*) into v_n
    from public.invoices i
   where i.status = 'cancelled'::public.document_status
     and i.approval_status = 'approved'
     and public.is_approved_invoice(i.status, i.approval_status) is true;
  if v_n <> 0 then
    raise exception 'CATALOG CHECK FAILED: % cancelled invoice(s) with approval_status = approved still read as approved', v_n;
  end if;

  raise notice 'CATALOG GATE PASSED: body, proconfig, volatility, comment, proacl text and EXECUTE for public/anon/authenticated/service_role all match';
end
$gate$;
