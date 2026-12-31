-- خط أساس منح الدوال — **سجل حالة، مش تغيير حالة.**
--
-- الترحيل ده **مابيسحبش ومابيمنحش** على دوال public: صفر `grant` وصفر `revoke`
-- على الدوال. بيعمل تلات حاجات: يسجّل اللقطة المقاسة، ويحط حارس، ويمنع أي فتح
-- جديد يعدّي صامت.
--
-- السبب: السحب محتاج مجموعة مستدعين **مقاسة ومراجعة**. لحد ما دي تبقى موجودة، أي
-- سحب يا إما بيكسر تثبيت جديد (دوال بتحمل حقها من PUBLIC لوحدها)، يا إما بيثبّت
-- صلاحيات غير مقصودة بمنح صريح. الاتنين أسوأ من التأجيل.
--
-- اللقطة في `supabase/verification/01-invoices-core/acl_allowlist.txt`، وكل سطر فيها
-- معلّم `UNREVIEWED`: **حالة مقاسة، مش اعتماد**. التضييق مشروع منفصل، سطر سطر.
--
-- الحارس بيفشل لو أي دالة في public بقت مفتوحة (منح PUBLIC أو anon) و**مش موجودة
-- في اللقطة**. الدوال اللي في اللقطة واتقفلت مش سبب فشل — دي تقدم.
--
-- مطابقة الدور **بالاسم الكامل** (aclexplode + rolname = 'anon')، مش ببادئة نصية.

-- جداول من نسخ سابقة من الترحيل ده. على قاعدة حملتها، لازم تتشال قبل إنشاء الجديد.
-- اللقطة مش بيانات أصلية: هي مشتقة من الترحيل نفسه، فإعادة إنشائها مش فقد بيانات.
drop table if exists public.nz_function_acl_baseline;
drop table if exists public.nz_function_acl_allowlist;

create table public.nz_function_acl_allowlist (
  function_signature text primary key,
  review_status      text not null default 'UNREVIEWED',
  measured_on        text not null,
  approved_at        timestamptz not null default now()
);

comment on table public.nz_function_acl_allowlist is
  'لقطة حالة مقاسة غير مراجعة: كل دالة كانت مفتوحة (PUBLIC/anon) على البناء الموصوف في measured_on. مفيش اعتماد هنا. التضييق مشروع منفصل.';

alter table public.nz_function_acl_allowlist enable row level security;
revoke all on public.nz_function_acl_allowlist from public;
revoke all on public.nz_function_acl_allowlist from anon;
revoke all on public.nz_function_acl_allowlist from authenticated;

-- اللقطة — مولّدة من البناءين المقاسين، وكل سطر معلّم UNREVIEWED.
insert into public.nz_function_acl_allowlist (function_signature, review_status, measured_on) values
  ('get_inventory_valuation_mv()', 'UNREVIEWED', 'EXPORT'),
  ('get_sales_summary_mv()', 'UNREVIEWED', 'EXPORT'),
  ('nz_apply_weighted_cost(_product_id uuid, _qty numeric, _unit_cost numeric)', 'UNREVIEWED', 'EXPORT'),
  ('nz_default_warehouse(_tenant_id uuid)', 'UNREVIEWED', 'EXPORT'),
  ('nz_invoice_cost_lines(_invoice_id uuid)', 'UNREVIEWED', 'EXPORT'),
  ('nz_invoice_move_stock(_invoice_id uuid)', 'UNREVIEWED', 'EXPORT'),
  ('nz_invoice_owns_stock(_invoice_id uuid)', 'UNREVIEWED', 'EXPORT'),
  ('nz_invoice_reverse_stock()', 'UNREVIEWED', 'EXPORT'),
  ('nz_invoice_set_warehouse()', 'UNREVIEWED', 'EXPORT'),
  ('nz_stock_adjust(p_product_id uuid, p_warehouse_id uuid, p_delta numeric, p_reason text, p_variant_id uuid)', 'UNREVIEWED', 'EXPORT'),
  ('refresh_customer_stats_mv()', 'UNREVIEWED', 'EXPORT'),
  ('refresh_enterprise_mvs()', 'UNREVIEWED', 'EXPORT'),
  ('user_permission_matrix(_user_id uuid)', 'UNREVIEWED', 'FRESH')
on conflict (function_signature) do update
  set review_status = excluded.review_status,
      measured_on    = excluded.measured_on;

-- الحارس: أي دالة مفتوحة **مش في اللقطة** = فشل. مش بيصلح ومابيسحبش.
create or replace function public.nz_assert_function_acl()
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_open    text[];
  v_new     text[];
  v_snap    text[];
  v_scanned integer := 0;
begin
  select count(*) into v_scanned
    from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
   where ns.nspname = 'public';
  -- الدالة دي نفسها موجودة، فقراءة سليمة لازم تشوفها. صفر = القراءة فاشلة.
  if v_scanned = 0 then
    raise exception 'ACL_SNAPSHOT: قراءة كتالوج دوال public رجّعت صفر — الحارس مش هيقول ✔ على قراءة فاشلة.';
  end if;

  select coalesce(array_agg(function_signature order by function_signature), '{}')
    into v_snap
    from public.nz_function_acl_allowlist;
  if cardinality(v_snap) = 0 then
    raise exception 'ACL_SNAPSHOT: اللقطة فاضية — مش هعدّي بلقطة مش مسجّلة.';
  end if;

  select coalesce(array_agg(sig order by sig), '{}') into v_open
    from (
      select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as sig
        from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
       where ns.nspname = 'public'
         and (p.proacl is null
              or exists (select 1
                           from aclexplode(p.proacl) e
                           left join pg_roles ro on ro.oid = e.grantee
                          where e.privilege_type = 'EXECUTE'
                            and (e.grantee = 0 or ro.rolname = 'anon')))
    ) s;

  select coalesce(array_agg(x order by x), '{}') into v_new
    from unnest(v_open) x
   where not (x = any (v_snap));

  if cardinality(v_new) > 0 then
    raise exception 'ACL_SNAPSHOT: % دالة اتفتحت وليست في اللقطة المقاسة.', cardinality(v_new)
      using detail = format('جديدة: %s', v_new);
  end if;

  raise notice 'ACL_SNAPSHOT: الحارس ✔ — % مفتوحة، كلها في اللقطة (% صف · UNREVIEWED)', cardinality(v_open), cardinality(v_snap);
end;
$function$;

revoke all on function public.nz_assert_function_acl() from public;
revoke all on function public.nz_assert_function_acl() from anon;
revoke all on function public.nz_assert_function_acl() from authenticated;
grant execute on function public.nz_assert_function_acl() to service_role;

select public.nz_assert_function_acl();
