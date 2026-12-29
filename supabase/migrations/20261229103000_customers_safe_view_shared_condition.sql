-- H19 · 7.7ب — customers_safe: الشرط المشترك (has_role OR check_section_permission) يُحسب مرة واحدة لكل استعلام
-- مبني على تعريف الـview في ميجريشن الريبو 20260505222500 (لا على نص القاعدة المنشورة)،
-- فينتج نفس التعريف على أي بيئة: نظيفة أو منشورة.
-- القياس (2026-12-29، 40 صفًا، RLS مفعّل، وسيط 7): صف كامل 7.958ms ← 1.458ms (5.5×)؛ بحث العملاء 7.224 ← 1.713 (4.2×).
-- الفحوص بتعتمد على الرسم بعد تطبيع المسافات والاقتباس، ومع search_path مثبّت: كل نداءات has_role لازم تكون ملفوفة
-- (العدد الكلي = العدد الملفوف)، وأفرع التقنيع سليمة، وعدد الأعمدة 26. لا md5 على نص التعريف.
--
-- search_path مثبّت على 3 مستويات، كل واحد لسبب مختلف:
--   1) `set local` هنا: يغطي الـDDL لو كان الرانر يلفّ الملف في معاملة (حالة الـCI).
--   2) set_config(..., true) أول سطر في كل بلوك DO: محصور بالبلوك، فيعمل حتى لو نُفِّذ الملف عبارةً عبارة
--      حيث `set local` بلا معاملة صريحة لا أثر له (تحذير فقط). الرسم وقت الفحص هو ما يعنينا، فيجب تثبيته هناك.
--   3) أسماء الـDDL مؤهَّلة بالكامل (public.app_role، public.get_current_tenant، public.customers): فالـDDL نفسه
--      لا يعتمد على search_path إطلاقًا. التأهيل لا يغيّر التعريف المرسوم (مثبت: الرسم تحت المسار الافتراضي متطابق حرفيًا).
set local search_path = pg_catalog, public;

do $pre$
declare d text; o text[]; n int; total_hr int; wrapped_hr int;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  select lower(regexp_replace(regexp_replace(pg_get_viewdef('public.customers_safe'::regclass, true), '[[:space:]]+', '', 'g'), '"', '', 'g')) into d;
  select reloptions into o from pg_class where relname = 'customers_safe';
  select count(*) into n from information_schema.columns where table_schema='public' and table_name='customers_safe';
  select count(*) into total_hr   from regexp_matches(d, 'has_role', 'g');
  select count(*) into wrapped_hr from regexp_matches(d, '\(selecthas_role', 'g');
  if n <> 26 then raise exception 'PRECHECK: customers_safe has % columns, expected 26', n; end if;
  if total_hr <> 3 then
    raise exception 'PRECHECK: expected 3 has_role calls in the view, found %; this is not the view the migration targets', total_hr;
  end if;
  if wrapped_hr <> 0 then
    raise exception 'PRECHECK: % of 3 conditions already hoisted; refusing to double-apply', wrapped_hr;
  end if;
  if not ('security_invoker=true' = any(o)) then
    raise exception 'PRECHECK: security_invoker is off; refusing to touch a view that bypasses RLS';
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
    ELSE CASE WHEN c.phone IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone) - 4, 0)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN (select public.has_role(auth.uid(), 'admin'::public.app_role)
           OR public.check_section_permission(auth.uid(), 'customers', 'edit'))
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone2) - 4, 0)) || right(c.phone2, 4) END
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
declare d text; o text[]; n int; total_hr int; wrapped_hr int; wrapped_csp int; masks int;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  select lower(regexp_replace(regexp_replace(pg_get_viewdef('public.customers_safe'::regclass, true), '[[:space:]]+', '', 'g'), '"', '', 'g')) into d;
  select reloptions into o from pg_class where relname = 'customers_safe';
  select count(*) into n from information_schema.columns where table_schema='public' and table_name='customers_safe';
  select count(*) into total_hr    from regexp_matches(d, 'has_role', 'g');
  select count(*) into wrapped_hr  from regexp_matches(d, '\(selecthas_role', 'g');
  select count(*) into wrapped_csp from regexp_matches(d, 'check_section_permission', 'g');
  select count(*) into masks       from regexp_matches(d, 'repeat\(', 'g');
  if n <> 26 then raise exception 'POSTCHECK: column count changed to %', n; end if;
  if total_hr <> 3 then raise exception 'POSTCHECK: expected 3 has_role calls, found %', total_hr; end if;
  if wrapped_hr <> total_hr then
    raise exception 'POSTCHECK: % of % has_role calls are not hoisted', total_hr - wrapped_hr, total_hr;
  end if;
  if wrapped_csp <> 3 then raise exception 'POSTCHECK: expected 3 check_section_permission calls, found %', wrapped_csp; end if;
  if masks <> 2 then raise exception 'POSTCHECK: masking branches changed (repeat count %)', masks; end if;
  if not ('security_invoker=true' = any(o)) then raise exception 'POSTCHECK: security_invoker lost after replace'; end if;
end $post$;
