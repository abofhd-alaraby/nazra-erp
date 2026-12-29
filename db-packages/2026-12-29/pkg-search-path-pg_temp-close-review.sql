-- =====================================================================
-- pkg-search-path-pg_temp-close · وثيقة المراجعة
-- ليست كودًا ولا تُنفَّذ. SELECT يُقرأ.
-- تُنتج على البيئة المستهدفة قبل التطبيق: كل دالة definer في (public, private)،
-- مسارها الحالي، وما ستفعله الحزمة بها. القائمة المقيسة هي مرجع المراجعة؛
-- الحزمة نفسها لا تحتوي قائمة.
--
-- ملاحظة على action = 'set:no-path': هذه دوال definer بلا search_path إطلاقًا.
--   الحزمة تضع لها pg_catalog, public, pg_temp (اصطلاح أخواتها) — وهذا المكان
--   الوحيد الذي «يختار» فيه المسار بدل أن يُلحق به. راجعها بالاسم.
--   والإرجاع لا يعيدها إلى «بلا مسار» (المسار الناتج لا يفرّق الحالتين)،
--   فرجوعها الحرفي سطر RESET يدوي باسمها.
-- =====================================================================

SELECT
  n.nspname                                AS schema,
  p.proname                                AS function,
  pg_get_function_identity_arguments(p.oid) AS args,
  (SELECT trim(split_part(c,'=',2))
     FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
    WHERE c LIKE 'search_path=%' LIMIT 1)  AS current_search_path,
  CASE
    WHEN NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
                      WHERE c LIKE 'search_path=%')
      THEN 'set:no-path'
    WHEN EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
                  WHERE c LIKE 'search_path=%'
                    AND trim(split_part(c,'=',2)) ~ '(^|, )pg_temp$')
      THEN 'skip:already-closed'
    ELSE 'change'
  END                                      AS action
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE p.prosecdef AND n.nspname IN ('public','private')
ORDER BY action, n.nspname, p.proname, pg_get_function_identity_arguments(p.oid);

-- ملخّص: الأرقام التي ستطبعها الحزمة في P_SCOPE / P_PRE_OPEN / P_PRE_CLOSED
SELECT
  count(*)                                                                   AS scope,
  count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
                                      WHERE c LIKE 'search_path=%'))         AS no_path,
  count(*) FILTER (WHERE EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
                                  WHERE c LIKE 'search_path=%'
                                    AND trim(split_part(c,'=',2)) ~ '(^|, )pg_temp$')) AS already_closed
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE p.prosecdef AND n.nspname IN ('public','private');

-- وصفة الإرجاع الحرفية لهذه البيئة (لو مطلوب إرجاع مضبوط بدل حزمة الإرجاع العامة):
--   SELECT format('ALTER FUNCTION %I.%I(%s) SET search_path TO %s;',
--                 n.nspname, p.proname, pg_get_function_identity_arguments(p.oid),
--                 (SELECT trim(split_part(c,'=',2)) FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
--                   WHERE c LIKE 'search_path=%' LIMIT 1))
--     FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
--    WHERE p.prosecdef AND n.nspname IN ('public','private')
--      AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig,'{}'::text[])) c
--                       WHERE c LIKE 'search_path=%'
--                         AND trim(split_part(c,'=',2)) ~ '(^|, )pg_temp$');
