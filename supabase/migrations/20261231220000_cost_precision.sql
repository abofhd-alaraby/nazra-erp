-- COST6 — ترقية products.cost_price من numeric(12,2) لـnumeric(18,6).
--
-- ليه: المتوسط المرجّح بيتخزن بقرشين، والفرق بيتراكم مع كل استلام بسعر جديد.
-- مقاس: استلام 10 وحدات على رصيد 41 خلّى الهوية (أرصدة × تكلفة = رصيد 1140) تفرق 0.10.
--
-- العائق المكتشف: extensions.mv_inventory_valuation بتعتمد على العمود، والدالة
-- get_inventory_valuation_mv بترجع SETOF نوع الـMV — فالاتنين لازم يتشالوا ويترجعوا.
-- والـMV غير معمول لها populate أصلًا (ispopulated = f)، وrefresh_enterprise_mvs
-- بتعمل REFRESH CONCURRENTLY عليه — يعني بتفشل من الأصل.
--
-- الدقة في القاعدة مش في الواجهة: أي عرض بيقرّب لقرشين بيفضل زي ما هو.

begin;

-- ١) الدالة اللي بترجع SETOF نوع الـMV — لازم تتشال قبل الـMV
drop function if exists public.get_inventory_valuation_mv();

-- ٢) الفهرس والـMV
drop index if exists extensions.idx_mv_inventory_valuation;
drop materialized view if exists extensions.mv_inventory_valuation;

-- ٣) العمود
alter table public.products
  alter column cost_price type numeric(18,6);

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
-- إعادة المنح بعد الإنشاء: الإنشاء بلا drop مش بيلمس ACL، لكن أي drop
-- بيرجّعه للافتراضي (PUBLIC execute). اللقطة من البناء المرجعي (استرجاع
-- ٢٨ ديسمبر، قبل الحزمة):
--   get_inventory_valuation_mv | {postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}
revoke all on function public.get_inventory_valuation_mv() from public;
revoke all on function public.get_inventory_valuation_mv() from anon;
grant execute on function public.get_inventory_valuation_mv() to authenticated;
grant execute on function public.get_inventory_valuation_mv() to service_role;


commit;
