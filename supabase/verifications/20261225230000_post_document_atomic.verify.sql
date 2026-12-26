-- 20261225230000_post_document_atomic.verify.sql  (covers 20261225231000 as well)
--
-- تحقق قراءة-فقط لترحيل 20261225230000. مش بيكتب حاجة: BEGIN + READ ONLY + ROLLBACK.
-- شغّله بعد الترحيل:  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/verifications/20261225230000_post_document_atomic.verify.sql
-- كل سطر بيطلع PASS أو FAIL، وآخر سطر الحصيلة. لو فيه FAIL واحد على الأقل، الترحيل مش مكتمل.

BEGIN;

-- ---------------------------------------------------------------------------
-- Stage marker ownership. The marker below is ONE known body fingerprint
-- (3487 / 8223b17ea98b289c50aed762abadaba8), not "anything after 20261226120000". Any migration
-- that changes the body of approve_expense_posted MUST update this marker here, in the sibling
-- verifier, and the 261200 fingerprints in verify_stage.sql, in the same change. A stale marker
-- does not fail loudly: it silently re-enables a retired verifier. The marker is a full-body md5,
-- never a partial text difference.
-- ---------------------------------------------------------------------------
-- ---------------------------------------------------------------------------
-- Retirement gate — ONE stage marker, not "any difference".
-- The only signal used is the body of the function that migration 20261226120000 is defined to
-- change: approve_expense_posted. When its body equals the post-20261226120000 body
-- (8223b17ea98b289c50aed762abadaba8), this file's v8 assertions describe a superseded state.
-- Any OTHER drift — in any of the functions asserted below, or in approve_expense_posted itself
-- for a different reason — does NOT retire this file: those checks stay FAIL conditions and
-- report the drift, which is exactly what a verifier is for.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_proc p
              WHERE p.oid = to_regprocedure('public.approve_expense_posted(uuid)')
                AND md5(p.prosrc) = '8223b17ea98b289c50aed762abadaba8')
  THEN
    RAISE EXCEPTION '%',
      'VERIFY RETIRED: this file asserts the v8 contract (approve_expense_posted body 0c9e98a0/3060). The approve body now matches the post-20261226120000 fingerprint (3487 / 8223b17ea98b289c50aed762abadaba8), so these checks describe a superseded state. ' ||
      CASE
        WHEN COALESCE((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.reject_expense_posted(uuid,text)')), '') = 'd5464124eb37ee2387985d4d3f92cb35'
          THEN 'Measured: approve and reject bodies both match the shipped post-migration fingerprints (3487 / 8223b17e…, 3382 / d5464124…). The full behaviour verifier expects exactly this pair: supabase/verifications/20261226120000_expense_approval.behaviour.verify.sql. Bodies prove bodies, not which migrations are recorded: read the migration log on this database.'
        WHEN to_regprocedure('public.reject_expense_posted(uuid,text)') IS NULL
          THEN 'Measured: approve body matches the post-20261226120000 fingerprint; reject_expense_posted is absent, so the full behaviour verifier cannot run (it calls that function). Until it exists, use the stage-1 fingerprint check from the deployment order: SELECT length(prosrc), md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure(''public.approve_expense_posted(uuid)''); expect 3487 / 8223b17ea98b289c50aed762abadaba8. Which migrations are recorded as applied: read the migration log on this database.'
        ELSE 'Measured: approve body matches the post-20261226120000 fingerprint; reject_expense_posted exists with a different body (shipped 3382 / d5464124eb37ee2387985d4d3f92cb35, found ' || COALESCE((SELECT length(p.prosrc)::text || ' / ' || md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.reject_expense_posted(uuid,text)')), 'unknown') || '). The full behaviour verifier may not match this state. Read the migration log and the function body before choosing a verifier.'
      END;
  END IF;
END $$;

SET TRANSACTION READ ONLY;

WITH checks AS (
  SELECT 'function exists' AS check_name,
         to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)') IS NOT NULL AS ok,
         coalesce((SELECT 'prosrc len=' || length(prosrc) || ' md5=' || md5(prosrc) FROM pg_proc
                    WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), 'missing')
         || CASE WHEN (SELECT md5(prosrc) FROM pg_proc
                        WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)'))
                    = 'e0f9e4498746e3b73d81114a9aad151f' THEN ' (matches expected)' ELSE ' (MISMATCH — expected e0f9e4498746e3b73d81114a9aad151f)' END AS detail
  UNION ALL
  SELECT 'gap 1: period row is locked (FOR SHARE)',
         coalesce((SELECT prosrc FROM pg_proc
                    WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '')
           LIKE '%ORDER BY start_date DESC LIMIT 1%FOR SHARE%',
         'look for FOR SHARE after the fiscal_periods lookup'
  UNION ALL
  SELECT 'gap 2: advisory lock before the pre-check',
         coalesce((SELECT prosrc FROM pg_proc
                    WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '')
           LIKE '%pg_advisory_xact_lock%',
         'look for pg_advisory_xact_lock'
  UNION ALL
  SELECT 'gap 2: unique index uq_dpl_source_event',
         EXISTS (SELECT 1 FROM pg_indexes
                  WHERE schemaname = 'public' AND indexname = 'uq_dpl_source_event'),
         'partial unique index on (tenant_id, document_type, document_id, COALESCE(reason,'''')) where status = ''posted'''
  UNION ALL
  SELECT 'gap 2: no duplicate posted rows',
         NOT EXISTS (SELECT 1 FROM public.document_posting_log
                      WHERE status = 'posted'
                      GROUP BY tenant_id, document_type, document_id, COALESCE(reason,'')
                     HAVING count(*) > 1),
         'duplicates in document_posting_log would block the unique index'
  UNION ALL
  SELECT 'gap 3: document tenant is verified',
         coalesce((SELECT prosrc FROM pg_proc
                    WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '')
           LIKE '%TENANT_MISMATCH%',
         'look for TENANT_MISMATCH'
  UNION ALL
  SELECT 'function is SECURITY DEFINER with search_path=public',
         coalesce((SELECT prosecdef FROM pg_proc
                    WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), false)
         AND coalesce((SELECT proconfig FROM pg_proc
                        WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '{}')
             @> ARRAY['search_path=public'],
         'prosecdef + proconfig'
  UNION ALL
  SELECT 'unique index definition matches (columns, expression, partial predicate)',
         EXISTS (SELECT 1 FROM pg_indexes
                  WHERE schemaname = 'public' AND indexname = 'uq_dpl_source_event'
                    AND regexp_replace(indexdef, '\s+', ' ', 'g')
                        LIKE '%UNIQUE INDEX uq_dpl_source_event ON public.document_posting_log USING btree (tenant_id, document_type, document_id, COALESCE(reason, %::text)) WHERE (status = %posted%::text)%'),
         'not just the name: same columns, same COALESCE(reason,'''') expression, same status = ''posted'' predicate'
  UNION ALL
  SELECT 'approve_expense_posted body matches expected fingerprint',
         coalesce((SELECT md5(prosrc) FROM pg_proc
                    WHERE oid = to_regprocedure('public.approve_expense_posted(uuid)')), '') = '0c9e98a047290fc34808cfb92263a7a0',
         'expected md5 0c9e98a047290fc34808cfb92263a7a0 (v8: SELF_APPROVAL + admin/accountant policy)'
  UNION ALL
  SELECT 'record_payment_posted body matches expected fingerprint',
         coalesce((SELECT md5(prosrc) FROM pg_proc
                    WHERE oid = to_regprocedure('public.record_payment_posted(uuid)')), '') = '0ea9c51ef3848f720febf400292bcac8',
         'expected md5 0ea9c51ef3848f720febf400292bcac8 (v8: section policy)'
  UNION ALL
  SELECT 'approve_expense_posted / record_payment_posted are SECURITY DEFINER + search_path=public',
         coalesce((SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure('public.approve_expense_posted(uuid)')), false)
         AND coalesce((SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure('public.record_payment_posted(uuid)')), false)
         AND coalesce((SELECT proconfig FROM pg_proc WHERE oid = to_regprocedure('public.approve_expense_posted(uuid)')), '{}') @> ARRAY['search_path=public']
         AND coalesce((SELECT proconfig FROM pg_proc WHERE oid = to_regprocedure('public.record_payment_posted(uuid)')), '{}') @> ARRAY['search_path=public'],
         'prosecdef + proconfig on both'
  UNION ALL
  SELECT 'create_payment_posted body matches expected fingerprint',
         coalesce((SELECT md5(prosrc) FROM pg_proc
                    WHERE oid = to_regprocedure('public.create_payment_posted(jsonb)')), '') = '9d9305e23c0baf0346f13e16160cb5e4',
         'expected md5 9d9305e23c0baf0346f13e16160cb5e4 (v8: delegates to _payment_row_and_journal)'
  UNION ALL
  SELECT 'create_payment_posted is SECURITY DEFINER + search_path=public + grants',
         coalesce((SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure('public.create_payment_posted(jsonb)')), false)
         AND coalesce((SELECT proconfig FROM pg_proc WHERE oid = to_regprocedure('public.create_payment_posted(jsonb)')), '{}') @> ARRAY['search_path=public']
         AND has_function_privilege('authenticated','public.create_payment_posted(jsonb)','EXECUTE')
         AND NOT has_function_privilege('service_role','public.create_payment_posted(jsonb)','EXECUTE')
         AND NOT has_function_privilege('anon','public.create_payment_posted(jsonb)','EXECUTE'),
         'prosecdef + proconfig + grants (v8: authenticated only — service_role مسحوب)'
  UNION ALL
  SELECT 'grants: service_role only — authenticated revoked (v8 closes the direct-call bypass)',
         NOT has_function_privilege('authenticated','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
         AND has_function_privilege('service_role','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
         AND NOT has_function_privilege('anon','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE'),
         'v8: المسارات بتشتغل SECURITY DEFINER بصلاحية المالك، فمفيش داعي لمنح مستخدم مسجّل'
)
SELECT check_name,
       CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END AS result,
       detail
  FROM checks
 ORDER BY check_name;

WITH checks AS (
  SELECT (to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)') IS NOT NULL) AS c1,
         coalesce((SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '') LIKE '%FOR SHARE%' AS c2,
         coalesce((SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '') LIKE '%pg_advisory_xact_lock%' AS c3,
         EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname='public' AND indexname='uq_dpl_source_event') AS c4,
         NOT EXISTS (SELECT 1 FROM public.document_posting_log WHERE status='posted'
                      GROUP BY tenant_id, document_type, document_id, COALESCE(reason,'') HAVING count(*)>1) AS c5,
         coalesce((SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '') LIKE '%TENANT_MISMATCH%' AS c6,
         coalesce((SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), false) AS c7,
         coalesce((SELECT proconfig FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')), '{}') @> ARRAY['search_path=public'] AS c8,
         NOT has_function_privilege('authenticated','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
           AND has_function_privilege('service_role','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
           AND NOT has_function_privilege('anon','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE') AS c9,
         coalesce((SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')),'') = 'e0f9e4498746e3b73d81114a9aad151f' AS c10,
         coalesce((SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.approve_expense_posted(uuid)')),'') = '0c9e98a047290fc34808cfb92263a7a0' AS c11,
         coalesce((SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.record_payment_posted(uuid)')),'') = '0ea9c51ef3848f720febf400292bcac8' AS c12,
         has_function_privilege('authenticated','public.approve_expense_posted(uuid)','EXECUTE')
           AND NOT has_function_privilege('anon','public.approve_expense_posted(uuid)','EXECUTE')
           AND NOT has_function_privilege('service_role','public.approve_expense_posted(uuid)','EXECUTE')
           AND has_function_privilege('authenticated','public.record_payment_posted(uuid)','EXECUTE')
           AND NOT has_function_privilege('anon','public.record_payment_posted(uuid)','EXECUTE')
           AND NOT has_function_privilege('service_role','public.record_payment_posted(uuid)','EXECUTE') AS c13,
         coalesce((SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.create_payment_posted(jsonb)')),'') = '9d9305e23c0baf0346f13e16160cb5e4' AS c14,
         coalesce((SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure('public.create_payment_posted(jsonb)')), false)
           AND has_function_privilege('authenticated','public.create_payment_posted(jsonb)','EXECUTE')
           AND NOT has_function_privilege('service_role','public.create_payment_posted(jsonb)','EXECUTE')
           AND NOT has_function_privilege('anon','public.create_payment_posted(jsonb)','EXECUTE') AS c15
)
SELECT CASE WHEN c1 AND c2 AND c3 AND c4 AND c5 AND c6 AND c7 AND c8 AND c9 AND c10 AND c11 AND c12 AND c13 AND c14 AND c15
            THEN 'RESULT: ALL CHECKS PASSED'
            ELSE 'RESULT: FAILED — الترحيل مش مكتمل'
       END AS summary
  FROM checks;

ROLLBACK;
