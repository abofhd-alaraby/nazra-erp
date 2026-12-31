-- COST6 rollback — يرجّع العمود لـnumeric(12,2).
--
-- **الرجوع بيقصّر الدقة:** أي تكلفة اتخزنت بـ6 خانات هتترد لقرشين والكسر بيتشال.
-- الرجوع بيرجّع نوع العمود مش الأرقام اللي اتغيّرت بسببه.
--
-- قبل الرجوع، شوف اللي هيتقص:
--   select count(*) filter (where cost_price <> round(cost_price,2)) as سيتقص,
--          max(abs(cost_price - round(cost_price,2))) as أقصى_كسر
--     from public.products;

begin;

-- ١) الدالة اللي بترجع SETOF نوع الـMV — لازم تتشال قبل الـMV
drop function if exists public.get_inventory_valuation_mv();

-- ٢) الفهرس والـMV
drop index if exists extensions.idx_mv_inventory_valuation;
drop materialized view if exists extensions.mv_inventory_valuation;

-- ٣) العمود
alter table public.products
  alter column cost_price type numeric(12,2);

-- ٤) الـMV والفهرس بيرجعوا بنفس التعريف
create materialized view extensions.mv_inventory_valuation as
 SELECT p.tenant_id,
    p.id AS product_id,
    p.name AS product_name,
    p.sku,
    COALESCE(sum(ps.quantity), (0)::bigint) AS total_quantity,
    p.cost_price,
    ((COALESCE(sum(ps.quantity), (0)::bigint))::numeric * COALESCE(p.cost_price, (0)::numeric)) AS valuation
   FROM (public.products p
     LEFT JOIN public.product_stock ps ON ((ps.product_id = p.id)))
  WHERE (p.tenant_id IS NOT NULL)
  GROUP BY p.tenant_id, p.id, p.name, p.sku, p.cost_price;

create unique index idx_mv_inventory_valuation
  on extensions.mv_inventory_valuation (tenant_id, product_id);

-- ٥) الدالة بترجع بنفس التوقيع
CREATE OR REPLACE FUNCTION public.get_inventory_valuation_mv()
 RETURNS SETOF extensions.mv_inventory_valuation
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
  SELECT * FROM extensions.mv_inventory_valuation WHERE tenant_id = get_current_tenant() ORDER BY valuation DESC;
$function$;
-- إعادة المنح: الـdrop فوق بيرجّع ACL للافتراضي (PUBLIC execute)، فالدالة كانت
-- بترجع أوسع من الأصل.
--
-- **اللقطة — من قراءة على البناء المرجعي، مش من اليد.** الأمر على استرجاع ٢٨ ديسمبر
-- (قاعدة `postgres`، قبل تطبيق الحزمة):
--   select p.proname, pg_get_userbyid(p.proowner), p.proacl
--   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--   where n.nspname = 'public' and p.proname = 'get_inventory_valuation_mv';
--
--   المخرج:
--     get_inventory_valuation_mv | postgres | {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
revoke all on function public.get_inventory_valuation_mv() from public;
revoke all on function public.get_inventory_valuation_mv() from anon;
grant execute on function public.get_inventory_valuation_mv() to authenticated;
grant execute on function public.get_inventory_valuation_mv() to service_role;


commit;
