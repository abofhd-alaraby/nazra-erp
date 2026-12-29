-- Rollback for 20261229103000_customers_safe_view_shared_condition.sql | sha256 of lines 2..N = 2ce78b3c4d038628001a5c30d14435688c22051ffe19b7f4c3848bec0b072856
-- يعيد customers_safe إلى تعريفها غير الملفوف (كما في ميجريشن الريبو 20260505222500).
--
-- ⚠ الحد: الرجوع ده **إعادة تعريف، مش استعادة لقطة**. بيرجّع لتعريف الريبو، مش لحالة البيئة قبل الحزمة:
--   لو البيئة كانت منحرفة قبل الحزمة، الانحراف السابق مش بيرجع. (الحزمة نفسها بترفض التطبيق على تعريف منحرف،
--   فالحالة اللي الحزمة اتطبّقت عليها هي الحالة المعتمدة.)
--   ولو الملكية أو المنح اتغيّرت، CREATE OR REPLACE بيحافظ عليها زي ما هي — مش بيرجّعها.
--
-- ⚠ psql فقط: `\set ON_ERROR_STOP on` مش SQL، فمش بيتنفّذ عبر أي رانر أو عميل تاني.
--   BEGIN/COMMIT مقصودان: الرجوع يُشغَّل يدويًا بلا رانر يلفّه؛ بدون معاملة، فشل في النصف = قاعدة نصف مرجوعة.
--   ON_ERROR_STOP لازم: بدونه أي raise في الفحوص يمرّ للـCOMMIT فيطبع ROLLBACK بكود خروج صفر.
--
-- الفحوص: بصمة md5 على الرسم بعد تطبيع المسافات والاقتباس ومع search_path مثبّت.
--   قبل الرجوع لازم تكون 1e196157e8e5b04aeb11ae1c63062136 (حالة ما بعد الحزمة)، وبعده لازم ترجع 3fde3b742361d773c308a6d4983433d3 (الحالة المعتمدة).
\set ON_ERROR_STOP on
BEGIN;
set local lock_timeout='5s';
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
    raise exception 'PRECHECK: security_invoker is off or unreadable (reloptions=%); refusing', coalesce(o::text, 'NULL');
  end if;
  if n <> 26 then raise exception 'PRECHECK: customers_safe has % columns, expected 26', n; end if;
  if md5(d) <> '1e196157e8e5b04aeb11ae1c63062136' then
    raise exception 'PRECHECK: view is not in the post-package state (md5=%, expected 1e196157e8e5b04aeb11ae1c63062136); refusing to roll back blindly', md5(d);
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
declare d text; o text[]; n int;
begin
  perform set_config('search_path', 'pg_catalog, public', true);
  select lower(regexp_replace(regexp_replace(pg_get_viewdef('public.customers_safe'::regclass, true), '[[:space:]]+', '', 'g'), '"', '', 'g')) into d;
  select reloptions into o from pg_class where relnamespace = 'public'::regnamespace and relname = 'customers_safe';
  select count(*) into n from pg_attribute a join pg_class c on c.oid = a.attrelid
   where c.relnamespace = 'public'::regnamespace and c.relname = 'customers_safe' and a.attnum > 0 and not a.attisdropped;
  if coalesce('security_invoker=true' = any(o), false) is not true then
    raise exception 'POSTCHECK: security_invoker lost after rollback (reloptions=%)', coalesce(o::text, 'NULL');
  end if;
  if n <> 26 then raise exception 'POSTCHECK: column count changed to %', n; end if;
  if md5(d) <> '3fde3b742361d773c308a6d4983433d3' then
    raise exception 'POSTCHECK: rollback did not land on the approved pre-package definition (md5=%, expected 3fde3b742361d773c308a6d4983433d3)', md5(d);
  end if;
end $post$;

COMMIT;
