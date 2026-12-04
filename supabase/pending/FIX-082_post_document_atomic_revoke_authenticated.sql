-- FIX-082 (APPLIED 2026-12-04 13:56:49 Cairo; file content as of commit 150d7a4f; the file is kept in pending/ only as the record): post_document_atomic must not be callable by signed-in users.
--
-- Measured 2026-12-04 13:50 (Cairo) on duturldzxmligtqhnzwx, inside BEGIN..ROLLBACK:
--   a user with role 'sales' called
--   post_document_atomic('ZZ-CTRL-EVENT','invoice',<approved invoice 3d1f43d3>, two balanced lines of 100)
--   -> returned a journal id; journal was is_posted=true, source_type='invoice', total_debit=100,
--   and private.has_posted_journal('invoice', 3d1f43d3...) became true (the invoice got frozen).
-- Cause: the function checks tenant only. No role, no permission, and it never reads the source
-- document. Amounts, accounts, dates and source ids all come from the caller.
--
-- Who legitimately calls it (from code at ac82f5c):
--   supabase/functions/_shared/posting.ts:112       via supabaseAdmin (service_role)
--   supabase/functions/approve-invoice/index.ts:264 (comment only; goes through _shared/posting.ts)
--   src/lib/financial-engine/dispatcher.ts:100      postDocument() wrapper with the user token.
--     postDocument is exported but has no importer in src/ outside __tests__ (grep, 0 runtime callers).
-- So no known runtime path needs authenticated to execute it. NOT measured: any caller that builds the
-- name dynamically, and the live app screens (not clicked through).
--
-- This diff only removes EXECUTE. It does not edit the function body and does not touch the frozen
-- guard family (guard_child_lines, _parent_doc_status, _has_posted_journal, private.doc_state,
-- private.has_posted_journal).
--
-- Rollback: GRANT EXECUTE ON FUNCTION public.post_document_atomic(text,text,uuid,jsonb) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.post_document_atomic(text, text, uuid, jsonb) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.post_document_atomic(text, text, uuid, jsonb) FROM anon;
REVOKE EXECUTE ON FUNCTION public.post_document_atomic(text, text, uuid, jsonb) FROM authenticated;
GRANT  EXECUTE ON FUNCTION public.post_document_atomic(text, text, uuid, jsonb) TO service_role;

-- Verification (run after applying, expect: f | f | f | t):
--   SELECT has_function_privilege('anon',          'public.post_document_atomic(text,text,uuid,jsonb)', 'EXECUTE'),
--          has_function_privilege('authenticated', 'public.post_document_atomic(text,text,uuid,jsonb)', 'EXECUTE'),
--          has_function_privilege('public'::name,  'public.post_document_atomic(text,text,uuid,jsonb)', 'EXECUTE'),
--          has_function_privilege('service_role',  'public.post_document_atomic(text,text,uuid,jsonb)', 'EXECUTE');
-- And as a 'sales' user (SET LOCAL ROLE authenticated + jwt claims), the same call as in the measurement
-- must fail with 42501 (permission denied for function post_document_atomic).
--
-- Follow-up (separate design, not in this file): the service_role path still trusts p_context lines.
-- A later step should compute the lines from the stored document instead of accepting them.
