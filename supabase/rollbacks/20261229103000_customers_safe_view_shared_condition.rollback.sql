-- Rollback for 20261229103000_customers_safe_view_shared_condition.sql | sha256 of lines 2..N = 59c2ef4b215393960b34d65cd73227905b6183e6f9df20f090d8dcf21d5cad05
-- يعيد customers_safe إلى تعريفها غير الملفوف (كما في ميجريشن الريبو 20260505222500)، ويتحقق بنيويًا قبل وبعد.
-- BEGIN/COMMIT مقصودان: الرجوع يُشغَّل يدويًا بـpsql -f بلا رانر يلفّه؛ بدون معاملة، فشل في النصف = قاعدة نصف مرجوعة.
-- ON_ERROR_STOP لازم: بدونه أي raise في الفحوص يمرّ للـCOMMIT فيطبع ROLLBACK بكود خروج صفر.
-- الفحوص بتعتمد على الرسم بعد تطبيع المسافات والاقتباس، ومع search_path مثبّت: كل نداءات has_role لازم ترجع عارية (3)،
-- ولا واحد ملفوف. لا md5 على نص التعريف.
\set ON_ERROR_STOP on
BEGIN;
set local lock_timeout='5s';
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
  if total_hr <> 3 then raise exception 'PRECHECK: expected 3 has_role calls, found %; not the view this rollback targets', total_hr; end if;
  if wrapped_hr <> total_hr then
    raise exception 'PRECHECK: only % of % conditions are hoisted; view is not in the post-fix state, refusing to roll back blindly', wrapped_hr, total_hr;
  end if;
  if not ('security_invoker=true' = any(o)) then raise exception 'PRECHECK: security_invoker is off; refusing'; end if;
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
    WHEN public.has_role(auth.uid(), 'admin'::public.app_role)
      OR public.check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone
    ELSE CASE WHEN c.phone IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone) - 4, 0)) || right(c.phone, 4) END
  END AS phone,
  CASE
    WHEN public.has_role(auth.uid(), 'admin'::public.app_role)
      OR public.check_section_permission(auth.uid(), 'customers', 'edit')
    THEN c.phone2
    ELSE CASE WHEN c.phone2 IS NULL THEN NULL ELSE repeat('*', GREATEST(length(c.phone2) - 4, 0)) || right(c.phone2, 4) END
  END AS phone2,
  CASE
    WHEN public.has_role(auth.uid(), 'admin'::public.app_role)
      OR public.check_section_permission(auth.uid(), 'customers', 'edit')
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
declare d text; o text[]; n int; total_hr int; wrapped_hr int;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  select lower(regexp_replace(regexp_replace(pg_get_viewdef('public.customers_safe'::regclass, true), '[[:space:]]+', '', 'g'), '"', '', 'g')) into d;
  select reloptions into o from pg_class where relname = 'customers_safe';
  select count(*) into n from information_schema.columns where table_schema='public' and table_name='customers_safe';
  select count(*) into total_hr   from regexp_matches(d, 'has_role', 'g');
  select count(*) into wrapped_hr from regexp_matches(d, '\(selecthas_role', 'g');
  if n <> 26 then raise exception 'POSTCHECK: column count changed to %', n; end if;
  if total_hr <> 3 then raise exception 'POSTCHECK: expected 3 bare has_role calls after rollback, found %', total_hr; end if;
  if wrapped_hr <> 0 then raise exception 'POSTCHECK: % hoisted conditions remain after rollback', wrapped_hr; end if;
  if not ('security_invoker=true' = any(o)) then raise exception 'POSTCHECK: security_invoker lost after rollback'; end if;
end $post$;

COMMIT;
