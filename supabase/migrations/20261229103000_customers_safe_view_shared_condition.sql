-- H19 · 7.7ب — customers_safe: الشرط المشترك يُحسب مرة واحدة + إصلاح تقنيع القيم القصيرة
-- مبني على تعريف الـview في ميجريشن الريبو 20260505222500 (لا على نص القاعدة المنشورة)، فينتج نفس التعريف على أي بيئة.
--
-- ⚠ المعاملة: الملف بيتطبّق في معاملة واحدة يفرضها الرانر — مفيش BEGIN/COMMIT هنا عن قصد.
--   لو الرانر مش بيلفّ الملف في معاملة، الـDDL والـPOSTCHECK مش مضمونين مع بعض: الـDDL يثبت والـPOSTCHECK يفشل بعده،
--   فتسيب الـview الجديدة بلا تحقق. التشغيل اليدوي لازم يبقى: psql --single-transaction -f هذا_الملف.
--
-- القياس (2026-12-29، 40 صفًا، RLS مفعّل، 7 تشغيلات، وسيط، تقييم مُجبَر بـmd5(string_agg(x::text,'|' order by id))،
--   توقيت السيرفر من EXPLAIN ANALYZE): صف كامل بلا لفّ 7.531ms ← ملفوف 1.748ms (4.3×) · بحث العملاء 7.887 ← 1.733 (4.6×)
--   · مسح فقط بلا تقنيع 0.957ms. الشكل count(*) مرفوض كقياس: بيرجع 0.87ms للشكلين لأنه بيلغي تقييم التعبيرات.
--
-- search_path مثبّت على 3 مستويات، كل واحد لسبب مختلف:
--   1) `set local` هنا — يغطي الـDDL لو كان الرانر بيلفّ الملف في معاملة.
--   2) set_config(..., true) أول سطر في كل بلوك DO — محصور بالبلوك، فيعمل حتى لو نُفِّذ الملف عبارةً عبارة
--      (حيث `set local` بلا معاملة صريحة لا أثر له).
--   3) أسماء الـDDL مؤهَّلة بالكامل — فالـDDL نفسه ما بيعتمدش على search_path إطلاقًا.
--
-- المرجع المعتمد: بصمة md5 على الرسم بعد تطبيع المسافات والاقتباس ومع search_path مثبّت — بتمسك أي تغيير في أي عمود
--   أو أي شرط، لا العدّ البنيوي وحده:
--   قبل 3fde3b742361d773c308a6d4983433d3 (1110 حرفًا) — متطابقة على القاعدة المنشورة وعلى بناء نظيف من ميجريشن الريبو.
--   بعد 1e196157e8e5b04aeb11ae1c63062136 (1221 حرفًا).
set local search_path = pg_catalog, public;

do $pre$
declare d text; o text[]; n int;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  if to_regclass('public.customers_safe') is null then
    raise exception 'PRECHECK: public.customers_safe does not exist';
  end if;
  select lower(regexp_replace(regexp_replace(pg_get_viewdef('public.customers_safe'::regclass, true), '[[:space:]]+', '', 'g'), '"', '', 'g')) into d;
  select reloptions into o from pg_class where relnamespace = 'public'::regnamespace and relname = 'customers_safe';
  select count(*) into n from pg_attribute a join pg_class c on c.oid = a.attrelid
   where c.relnamespace = 'public'::regnamespace and c.relname = 'customers_safe' and a.attnum > 0 and not a.attisdropped;
  if coalesce('security_invoker=true' = any(o), false) is not true then
    raise exception 'PRECHECK: security_invoker is off or unreadable (reloptions=%); refusing to touch a view that bypasses RLS', coalesce(o::text, 'NULL');
  end if;
  if n <> 26 then raise exception 'PRECHECK: customers_safe has % columns, expected 26', n; end if;
  if md5(d) <> '3fde3b742361d773c308a6d4983433d3' then
    raise exception 'PRECHECK: view definition is not the approved pre-package definition (md5=%, expected 3fde3b742361d773c308a6d4983433d3); refusing', md5(d);
  end if;
end $pre$;

create or replace view public.customers_safe
WITH (security_invoker = true)
AS
SELECT
  c.id, c.tenant_id, c.name, c.customer_type, c.vip_level, c.category_id,
  c.governorate, c.city,
  c.current_balance, c.credit_limit, c.discount_percentage,
  c.payment_terms_days, c.preferred_payment_method,
  c.tax_number, c.is_active, c.image_url,
  c.contact_person, c.contact_person_role,
  CASE
    WHEN (select public.has_role(auth.uid(), 'admin'::public.app_role)
           OR public.check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL
         WHEN length(c.phone) <= 4 THEN repeat('*', 4)
         ELSE repeat('*', GREATEST(length(c.phone) - 4, 1)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN (select public.has_role(auth.uid(), 'admin'::public.app_role)
           OR public.check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL
         WHEN length(c.phone2) <= 4 THEN repeat('*', 4)
         ELSE repeat('*', GREATEST(length(c.phone2) - 4, 1)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN (select public.has_role(auth.uid(), 'admin'::public.app_role)
           OR public.check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.email
    ELSE CASE
      WHEN c.email IS NULL OR position('@' in c.email) = 0 THEN NULL
      ELSE left(c.email, 1) || '***@' || split_part(c.email, '@', 2)
    END
  END AS email,
  c.notes, c.created_at, c.updated_at, c.last_activity_at, c.last_transaction_date
FROM public.customers c
WHERE c.tenant_id = public.get_current_tenant();

do $post$
declare d text; o text[]; n int;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  select lower(regexp_replace(regexp_replace(pg_get_viewdef('public.customers_safe'::regclass, true), '[[:space:]]+', '', 'g'), '"', '', 'g')) into d;
  select reloptions into o from pg_class where relnamespace = 'public'::regnamespace and relname = 'customers_safe';
  select count(*) into n from pg_attribute a join pg_class c on c.oid = a.attrelid
   where c.relnamespace = 'public'::regnamespace and c.relname = 'customers_safe' and a.attnum > 0 and not a.attisdropped;
  if coalesce('security_invoker=true' = any(o), false) is not true then
    raise exception 'POSTCHECK: security_invoker lost after replace (reloptions=%)', coalesce(o::text, 'NULL');
  end if;
  if n <> 26 then raise exception 'POSTCHECK: column count changed to %', n; end if;
  if md5(d) <> '1e196157e8e5b04aeb11ae1c63062136' then
    raise exception 'POSTCHECK: rendered definition differs from the approved post-package definition (md5=%, expected 1e196157e8e5b04aeb11ae1c63062136)', md5(d);
  end if;
end $post$;
