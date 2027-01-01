-- تراجع W2-04 · مراجعة #93 اعتراض ٧: بيرجّع السياسات اللي كانت موجودة بس،
-- من اللقطة اللي الحزمة لقطتها. مش بينشئ سياسة ماكانتش موجودة.
begin;

do $$
declare
  r record;
  _restored int := 0;
begin
  if to_regclass('private.w2_policy_snapshot') is null then
    raise notice 'W2-04 rollback: مفيش لقطة سياسات — مفيش حاجة تترجع';
    return;
  end if;

  -- نشيل اللي الحزمة ضافته
  drop policy if exists invoice_items_delete_permission_gate on public.invoice_items;
  drop policy if exists "platform admins manage rate limit config" on public.rate_limit_config;
  drop policy if exists "Admins can view rate limit config" on public.rate_limit_config;

  -- نرجّع اللي كان موجود قبل الحزمة، بنفس تعريفه
  for r in select * from private.w2_policy_snapshot where run_tag = 'W2-04'
  loop
    execute format('drop policy if exists %I on %I.%I', r.policyname, r.schemaname, r.tablename);
    -- (مراجعة #93) سياسة ما كانتش موجودة قبل الحزمة: تتشال وما تتعادش.
    if not coalesce(r.existed, true) then
      continue;
    end if;
    execute format(
      'create policy %I on %I.%I as %s for %s to %s %s %s',
      r.policyname, r.schemaname, r.tablename,
      case when r.permissive = 'RESTRICTIVE' then 'restrictive' else 'permissive' end,
      case r.cmd when 'ALL' then 'all' when 'SELECT' then 'select' when 'INSERT' then 'insert'
                 when 'UPDATE' then 'update' when 'DELETE' then 'delete' else 'all' end,
      array_to_string(r.roles, ', '),
      case when r.qual is not null then 'using (' || r.qual || ')' else '' end,
      case when r.with_check is not null then 'with check (' || r.with_check || ')' else '' end
    );
    _restored := _restored + 1;
  end loop;

  raise notice 'W2-04 rollback: % سياسة اترجعت من اللقطة', _restored;
end $$;


-- (مراجعة #93، اعتراض ٣) نهاية الرجوع = مفيش سجل تشغيل للحزمة دي في أي جدول لقطات.
-- من غير التنظيف ده، إعادة التطبيق بترفض (خط الأساس غير قابل للاستبدال).
do $w2tag$
declare
  _tbl text;
  _tables text[] := array[
    'private.w2_definition_snapshot','private.w2_acl_snapshot','private.w2_grant_snapshot',
    'private.w2_object_snapshot','private.w2_policy_snapshot','private.w2_revoke_decisions'
  ];
  _tag text := 'W2-04';
begin
  foreach _tbl in array _tables loop
    if to_regclass(_tbl) is null then continue; end if;
    execute format('delete from %s where run_tag = $1', _tbl) using _tag;
  end loop;
  raise notice '% rollback: سجل التشغيل (%) اتشال — إعادة التطبيق ممكنة', _tag, _tag;
end $w2tag$;

commit;
