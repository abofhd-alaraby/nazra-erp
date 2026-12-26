-- 20261226230000_post_document_atomic_gaps.verify.sql
-- تحقق قراءة-فقط. BEGIN + READ ONLY + ROLLBACK. كل سطر PASS/FAIL، وآخر سطر الحصيلة.
BEGIN;
SET TRANSACTION READ ONLY;

WITH f AS (
  SELECT coalesce(prosrc,'') AS src,
         coalesce(prosecdef,false) AS definer,
         coalesce(proconfig, '{}') AS cfg
    FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)')
), checks AS (
  SELECT 'function exists' AS check_name,
         to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)') IS NOT NULL AS ok,
         '' AS detail
  UNION ALL SELECT 'gap 1: fiscal period read is locked FOR SHARE', (SELECT src LIKE '%LIMIT 1%FOR SHARE%' FROM f), 'ORDER BY start_date DESC LIMIT 1 FOR SHARE'
  UNION ALL SELECT 'gap 2: advisory xact lock before the pre-check', (SELECT src LIKE '%pg_advisory_xact_lock%' FROM f), 'pg_advisory_xact_lock on tenant|type|id|event'
  UNION ALL SELECT 'gap 3: document tenant is verified', (SELECT src LIKE '%TENANT_MISMATCH%' FROM f), 'TENANT_MISMATCH raised when the document belongs to another tenant'
  UNION ALL SELECT 'security: SECURITY DEFINER + search_path=public', (SELECT definer AND cfg @> ARRAY['search_path=public'] FROM f), ''
  UNION ALL SELECT 'unique index uq_dpl_source_event exists', EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname='public' AND indexname='uq_dpl_source_event'), ''
  UNION ALL SELECT 'unique index definition matches', EXISTS (
      SELECT 1 FROM pg_indexes WHERE schemaname='public' AND indexname='uq_dpl_source_event'
        AND regexp_replace(indexdef,'\s+',' ','g') LIKE '%(tenant_id, document_type, document_id, COALESCE(reason, %::text)) WHERE (status = %posted%::text)%'), ''
  UNION ALL SELECT 'no duplicate posted rows', NOT EXISTS (
      SELECT 1 FROM public.document_posting_log WHERE status='posted'
       GROUP BY tenant_id, document_type, document_id, COALESCE(reason,'') HAVING count(*) > 1), ''
  UNION ALL SELECT 'grants: authenticated+service_role yes, anon no',
      has_function_privilege('authenticated','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
      AND has_function_privilege('service_role','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE')
      AND NOT has_function_privilege('anon','public.post_document_atomic(text,text,uuid,jsonb)','EXECUTE'), ''
)
SELECT check_name, CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END AS result, detail FROM checks ORDER BY check_name;

WITH f AS (SELECT coalesce(prosrc,'') AS src FROM pg_proc WHERE oid = to_regprocedure('public.post_document_atomic(text,text,uuid,jsonb)'))
SELECT CASE WHEN (SELECT src LIKE '%FOR SHARE%' FROM f)
             AND (SELECT src LIKE '%pg_advisory_xact_lock%' FROM f)
             AND (SELECT src LIKE '%TENANT_MISMATCH%' FROM f)
             AND EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname='public' AND indexname='uq_dpl_source_event')
            THEN 'RESULT: ALL CHECKS PASSED' ELSE 'RESULT: FAILED' END AS summary;

ROLLBACK;
