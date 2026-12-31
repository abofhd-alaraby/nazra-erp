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
  -- **التوقيع الكامل** مفتاحًا، مش الاسم: مع overload الاسم لوحده مش بيثبت الدالة.
  function_signature text primary key,
  expected_acl       text[] not null,
  source             text not null,
  recorded_at        timestamptz not null default now()
);

-- الجدول مرجع للحارس: مفيش كتابة من أي دور غير المالك.
alter table public.nz_function_acl_baseline enable row level security;
revoke all on public.nz_function_acl_baseline from public;
revoke all on public.nz_function_acl_baseline from anon;
revoke all on public.nz_function_acl_baseline from authenticated;

comment on table public.nz_function_acl_baseline is
  'المصدر الوحيد لمنح الدوال الحسّاسة. مأخوذ من proacl على البناء المرجعي قبل الحزمة.';

insert into public.nz_function_acl_baseline (function_signature, expected_acl, source) values
  ('get_inventory_valuation_mv()', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}',
   'proacl مقروء على قاعدة استرجاع ٢٨ ديسمبر قبل تطبيق الحزمة — وصف، مش أثر مستقل'),
  ('get_sales_summary_mv()',       '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}',
   'proacl مقروء على قاعدة استرجاع ٢٨ ديسمبر قبل تطبيق الحزمة — وصف، مش أثر مستقل'),
  ('refresh_customer_stats_mv()',  '{postgres=X/postgres,service_role=X/postgres}',
   'proacl مقروء على قاعدة استرجاع ٢٨ ديسمبر قبل تطبيق الحزمة — وصف، مش أثر مستقل'),
  ('refresh_enterprise_mvs()',     '{postgres=X/postgres,service_role=X/postgres}',
   'proacl مقروء على قاعدة استرجاع ٢٨ ديسمبر قبل تطبيق الحزمة — وصف، مش أثر مستقل')
on conflict (function_signature) do update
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
  v_cnt bigint;
begin
  -- (١) الأساس نفسه لازم يكون كامل: أربع صفوف بالظبط
  if (select count(*) from public.nz_function_acl_baseline) <> 4 then
    raise exception 'ACL_BASELINE: الأساس فيه % صف بدل ٤ — حارس على أساس ناقص مش حارس',
      (select count(*) from public.nz_function_acl_baseline);
  end if;

  for r in select * from public.nz_function_acl_baseline order by function_signature loop
    -- (٢) مطابقة بالتوقيع الكامل، وبلا LIMIT: صفر أو أكتر من واحد = فشل
    select count(*), min(p.proacl)
      into v_cnt, v_actual
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' = r.function_signature;

    if v_cnt = 0 then
      raise exception 'ACL_BASELINE: الدالة % مش موجودة', r.function_signature;
    end if;
    if v_cnt > 1 then
      raise exception 'ACL_BASELINE: % ليها % تعريف بنفس التوقيع — مش قادر أحدد',
        r.function_signature, v_cnt;
    end if;

    if v_actual is null then
      raise exception 'ACL_BASELINE: % صلاحياتها DEFAULT (PUBLIC execute) — المتوقع %',
        r.function_signature, r.expected_acl;
    end if;

    if (select array_agg(x::text order by x::text) from unnest(v_actual) x)
       is distinct from
       (select array_agg(y::text order by y::text) from unnest(r.expected_acl) y) then
      raise exception 'ACL_BASELINE: % خرجت عن الأساس. المتوقع % · الموجود %',
        r.function_signature, r.expected_acl, v_actual;
    end if;
  end loop;
end;
$function$;

revoke all on function public.nz_assert_function_acl() from public;
revoke all on function public.nz_assert_function_acl() from anon;
revoke all on function public.nz_assert_function_acl() from authenticated;
grant execute on function public.nz_assert_function_acl() to service_role;

select public.nz_assert_function_acl();
