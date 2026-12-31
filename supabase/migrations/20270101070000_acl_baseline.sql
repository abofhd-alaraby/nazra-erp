-- خط أساس منح الدوال — **قايمة بيضا على مستوى المخطط، مش قايمة أسماء ثابتة.**
--
-- الحارس القديم كان بيحمي أربع أسماء معروفة ساعتها. أي دالة جديدة تتفتح ومش في
-- القايمة كانت بتعدّي في صمت — وده بالظبط اللي حصل: الحزمة فتحت ٧ دوال في مسار
-- المخزون والتكلفة، ومحدش لاحظ.
--
-- المنطق هنا مقلوب: **مفيش دالة في public منحها PUBLIC أو anon إلا اللي في
-- القايمة البيضا.** أي دالة تتفتح، دلوقتي أو بعد سنة، الفحص بيفشل. مش محتاج حد
-- يفتكر يضيفها.
--
-- القايمة البيضا فاضية: الحالة المرجعية مفيهاش أي دالة معتمدة بمنح PUBLIC أو anon.
--
-- ونطاق العمل: `nz_apply_acl_baseline()` **بتسحب** EXECUTE من public و anon من كل
-- دوال public اللي مش في القايمة. **بتسحب بس، ومابتمنحش.** والحارس بيفشل لو
-- المجموعة اختلفت — فمفيش دالة تتفتح صامتة.

create table if not exists public.nz_function_acl_allowlist (
  function_signature text primary key,
  reason             text not null,
  approved_at        timestamptz not null default now()
);

comment on table public.nz_function_acl_allowlist is
  'الدوال المسموح لها بمنح PUBLIC أو anon في مخطط public. الفحص بيفشل لو المجموعة اختلفت.';

alter table public.nz_function_acl_allowlist enable row level security;
revoke all on public.nz_function_acl_allowlist from public;
revoke all on public.nz_function_acl_allowlist from anon;
revoke all on public.nz_function_acl_allowlist from authenticated;

-- سحب PUBLIC/anon من كل دالة مش في القايمة البيضا. عملية متكررة آمنة.
create or replace function public.nz_apply_acl_baseline()
returns integer
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  r record;
  n integer := 0;
begin
  for r in
    select p.oid, p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as sig
      from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and not exists (select 1 from public.nz_function_acl_allowlist a where a.function_signature = p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')')
       and (p.proacl is null
            or exists (select 1 from unnest(p.proacl) x where x::text like '=X/%' or x::text like 'anon=%'))
  loop
    execute format('revoke all on function public.%s from public', r.oid::regprocedure);
    execute format('revoke all on function public.%s from anon', r.oid::regprocedure);
    n := n + 1;
  end loop;
  return n;
end;
$function$;

revoke all on function public.nz_apply_acl_baseline() from public;
revoke all on function public.nz_apply_acl_baseline() from anon;
revoke all on function public.nz_apply_acl_baseline() from authenticated;
grant execute on function public.nz_apply_acl_baseline() to service_role;

-- الحارس: مجموعة المفتوح == القايمة البيضا بالحرف. مش بيصلح.
create or replace function public.nz_assert_function_acl()
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_open text[];
  v_allowed text[];
begin
  select coalesce(array_agg(sig order by sig), '{}') into v_open
    from (
      select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as sig
        from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
       where ns.nspname = 'public'
         and (p.proacl is null
              or exists (select 1 from unnest(p.proacl) x where x::text like '=X/%' or x::text like 'anon=%'))
    ) s;

  select coalesce(array_agg(function_signature order by function_signature), '{}') into v_allowed
    from public.nz_function_acl_allowlist;

  if v_open is distinct from v_allowed then
    raise exception 'ACL_BASELINE: مجموعة الدوال المفتوحة (PUBLIC/anon) مش مطابقة للقايمة البيضا.'
      using detail = format('مفتوحة: %s · مسموح: %s', v_open, v_allowed);
  end if;
end;
$function$;

revoke all on function public.nz_assert_function_acl() from public;
revoke all on function public.nz_assert_function_acl() from anon;
revoke all on function public.nz_assert_function_acl() from authenticated;
grant execute on function public.nz_assert_function_acl() to service_role;

select public.nz_apply_acl_baseline();
select public.nz_assert_function_acl();
