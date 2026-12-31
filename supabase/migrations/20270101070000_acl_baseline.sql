-- خط أساس منح الدوال — **مصدر واحد + حارس، مش ترحيل بيمسح الغلط.**
--
-- الفكرة: `drop function` بيرجّع ACL للافتراضي (PUBLIC execute)، فأي ترحيل بيعمل
-- drop + إنشاء من غير إعادة revoke بيلغي كل revoke سابق. النمط ده حصل أربع مرات
-- في الحزمة، ومحدش لاحظ لأن مفيش حاجة كانت بتقارن.
--
-- الترحيل ده **ما بيصلحش أي انحراف بصمت**. بيعرّف الأساس في مكان واحد، وبيتحقق
-- إن كل دالة مطابقة له. لو حد ضاف drop+create من غير revoke، الحزمة **تفشل**.
--
-- الأساس من قراءة على البناء المرجعي (استرجاع ٢٨ ديسمبر، قبل تطبيق الحزمة):
--   select p.proname, p.proacl from pg_proc p join pg_namespace n on n.oid=p.pronamespace
--   where n.nspname='public' and p.proname in (...);

create table if not exists public.nz_function_acl_baseline (
  function_name text primary key,
  expected_acl  text[] not null,
  source        text not null,
  recorded_at   timestamptz not null default now()
);

comment on table public.nz_function_acl_baseline is
  'المصدر الوحيد لمنح الدوال الحسّاسة. مأخوذ من proacl على البناء المرجعي قبل الحزمة.';

insert into public.nz_function_acl_baseline (function_name, expected_acl, source) values
  ('get_inventory_valuation_mv', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}',
   'proacl على استرجاع ٢٨ ديسمبر قبل الحزمة'),
  ('get_sales_summary_mv',       '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}',
   'proacl على استرجاع ٢٨ ديسمبر قبل الحزمة'),
  ('refresh_customer_stats_mv',  '{postgres=X/postgres,service_role=X/postgres}',
   'proacl على استرجاع ٢٨ ديسمبر قبل الحزمة'),
  ('refresh_enterprise_mvs',     '{postgres=X/postgres,service_role=X/postgres}',
   'proacl على استرجاع ٢٨ ديسمبر قبل الحزمة')
on conflict (function_name) do update
  set expected_acl = excluded.expected_acl,
      source       = excluded.source,
      recorded_at  = now();

-- الحارس: بيرمي استثناء لو أي دالة خرجت عن الأساس. مش بيصلح.
create or replace function public.nz_assert_function_acl()
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  r record;
  v_actual text[];
begin
  for r in select * from public.nz_function_acl_baseline order by function_name loop
    select p.proacl into v_actual
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = r.function_name
     limit 1;

    if not found then
      raise exception 'ACL_BASELINE: الدالة % مش موجودة', r.function_name;
    end if;

    if v_actual is null then
      raise exception 'ACL_BASELINE: % صلاحياتها DEFAULT (PUBLIC execute) — المتوقع %',
        r.function_name, r.expected_acl;
    end if;

    if (select array_agg(x::text order by x::text) from unnest(v_actual) x)
       is distinct from
       (select array_agg(y::text order by y::text) from unnest(r.expected_acl) y) then
      raise exception 'ACL_BASELINE: % خرجت عن الأساس. المتوقع % · الموجود %',
        r.function_name, r.expected_acl, v_actual;
    end if;
  end loop;
end;
$function$;

revoke all on function public.nz_assert_function_acl() from public;
revoke all on function public.nz_assert_function_acl() from anon;
revoke all on function public.nz_assert_function_acl() from authenticated;
grant execute on function public.nz_assert_function_acl() to service_role;

select public.nz_assert_function_acl();
