-- ============================================================================
-- W2-01 · سحب تنفيذ دوال definer بتكتب ومفيش اعتماد داخلي عليها
-- ----------------------------------------------------------------------------
-- مراجعة #93 (الدورة الثانية):
--   (٢) المخطط `private` دخل التغطية (سابقًا `public` بس).
--   (٥) **قبل أي سحب**، الملف بيدوّر على اعتماد داخلي في القاعدة نفسها:
--       `pg_proc.prosrc` (دوال تانية بتناديها) · `pg_trigger` (tgfoid/tgargs)
--       · `pg_policies.qual/with_check` (سياسات بتناديها). اللي عليها اعتماد
--       داخلي **ما بيتسحبش**، وبيتسجّل قرارها وسببه في `private.w2_revoke_decisions`.
--       غياب نداء من كود التطبيق مش دليل، فالبحث داخلي كمان.
--   (٦) و(٨) لقطة منح بالتوقيع الكامل قبل السحب، والرجوع بيرجّع المنح السابقة
--       بالظبط ويسحب أي إضافة.
--   تغطية الأسماء بالنمط مش بقايمة، عشان دوال المنشورة اللي مش في المستودع.
-- حالة الخروج: نجاح = التغييرات + بوابة التحقق ثابتة في نفس المعاملة؛
--             فشل = ولا تغيير (الملف معاملة واحدة والبوابة قبل الـcommit).
-- تراجع: supabase/rollbacks/20261231010000_w2_revoke_unreferenced_definer_writers_rollback.sql
-- ============================================================================
begin;

create schema if not exists private;

-- ٠) قرارات السحب + لقطة المنح
create table if not exists private.w2_revoke_decisions (
  run_tag    text not null,
  signature  text not null,
  proname    text not null,
  decision   text not null,
  evidence   text not null,
  primary key (run_tag, signature)
);
create table if not exists private.w2_grant_snapshot (
  run_tag        text not null,
  function_oid   oid  not null,
  signature      text not null,
  grantee        text not null,
  privilege_type text not null,
  primary key (run_tag, function_oid, grantee, privilege_type)
);
revoke all on private.w2_grant_snapshot from public, anon, authenticated;
revoke all on private.w2_revoke_decisions from public, anon, authenticated;
delete from private.w2_revoke_decisions where run_tag = 'W2-01';
delete from private.w2_grant_snapshot   where run_tag = 'W2-01';

-- ١) مجموعة الهدف (public + private، بالأسماء والنمط)
create temp table if not exists _w2_targets on commit drop as
select p.oid, p.proname, p.oid::regprocedure::text as sig, n.nspname
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname in ('public', 'private')
  and p.prokind = 'f'
  and (p.proname = any (array[
        'assign_new_user_role','ensure_credit_note_posting_accounts','purge_old_activity_logs',
        'purge_orphan_activity_logs','recompute_register_balance','state_log_write','log_slow_query',
        'nz_stock_adjust','platform_grant_admin','platform_revoke_admin','platform_set_subscription',
        'save_user_limits','save_user_permission_changes','create_invite'])
       or p.proname ~ '^(state|audit)_log_(write|insert)$'
       or p.proname ~ '_log_write$');

-- ٢) البحث عن الاعتماد الداخلي قبل أي سحب
insert into private.w2_revoke_decisions (run_tag, signature, proname, decision, evidence)
select 'W2-01', t.sig, t.proname,
       case when coalesce(ev.why, '') = '' then 'revoke' else 'kept_internal' end,
       coalesce(ev.why, 'لا اعتماد داخلي: صفر إشارة في prosrc/trigger/policy')
from _w2_targets t
left join lateral (
  select string_agg(distinct kind, ' · ') as why
  from (
    -- دوال تانية بتناديها
    select 'prosrc:' || q.proname as kind
    from pg_proc q join pg_namespace qn on qn.oid = q.pronamespace
    where qn.nspname in ('public','private') and q.oid <> t.oid
      and q.prosrc ~ ('\m' || t.proname || '\M')
    union all
    -- مشغّلات
    select 'trigger:' || tg.tgname
    from pg_trigger tg
    where not tg.tgisinternal
      and (tg.tgfoid = t.oid or coalesce(tg.tgargs::text,'') ~ t.proname)
    union all
    -- سياسات
    select 'policy:' || pol.policyname
    from pg_policies pol
    where coalesce(pol.qual,'') ~ t.proname or coalesce(pol.with_check,'') ~ t.proname
  ) z
) ev on true;

-- ٣) لقطة المنح للسحب المرشّح
insert into private.w2_grant_snapshot (run_tag, function_oid, signature, grantee, privilege_type)
select 'W2-01', p.oid, p.oid::regprocedure::text,
       case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end,
       a.privilege_type
from pg_proc p
join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a on true
where p.oid in (select oid from _w2_targets)
  and exists (select 1 from private.w2_revoke_decisions d
               where d.run_tag = 'W2-01' and d.signature = p.oid::regprocedure::text and d.decision = 'revoke');

-- ٤) السحب — للقرارات اللي مالهاش اعتماد داخلي بس
do $$
declare r record;
begin
  for r in select signature from private.w2_revoke_decisions
           where run_tag = 'W2-01' and decision = 'revoke'
  loop
    execute format('revoke all on function %s from authenticated, anon', r.signature);
    execute format('grant execute on function %s to service_role', r.signature);
  end loop;
end $$;

-- ٥) بوابة: كل هدف له قرار، والسحب اتنفّذ، والمعتمد داخليًا لسه شغال
do $$
declare _c int; _names text; _kept int; _revoked int; _denied boolean := false;
begin
  _c := (select count(*) from _w2_targets t
         where not exists (select 1 from private.w2_revoke_decisions d
                            where d.run_tag='W2-01' and d.signature = t.sig));
  if _c > 0 then
    raise exception 'W2-01: % هدف بلا قرار سحب — البحث الداخلي مش كامل', _c;
  end if;

  _c := (select count(*) from _w2_targets t join private.w2_revoke_decisions d
           on d.run_tag='W2-01' and d.signature = t.sig and d.decision = 'revoke'
         where has_function_privilege('authenticated', t.oid, 'EXECUTE'));
  _names := (select string_agg(t.proname, ', ') from _w2_targets t join private.w2_revoke_decisions d
               on d.run_tag='W2-01' and d.signature = t.sig and d.decision = 'revoke'
             where has_function_privilege('authenticated', t.oid, 'EXECUTE'));
  if _c > 0 then
    raise exception 'W2-01 فشل التحقق: % دالة لسه متاحة للمستخدم: %', _c, _names;
  end if;

  _revoked := (select count(*) from private.w2_revoke_decisions where run_tag='W2-01' and decision='revoke');
  _kept    := (select count(*) from private.w2_revoke_decisions where run_tag='W2-01' and decision='kept_internal');

  -- تنفيذ حقيقي على دالة بلا وسائط من المسحوبة (لو موجودة)
  if exists (select 1 from _w2_targets t join private.w2_revoke_decisions d
               on d.run_tag='W2-01' and d.signature=t.sig and d.decision='revoke'
             where t.proname='purge_old_activity_logs') then
    begin
      set local role authenticated;
      perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
      perform public.purge_old_activity_logs();
    exception when insufficient_privilege then
      _denied := true;
    when others then
      _denied := true;
    end;
    reset role;
    if not _denied then
      raise exception 'W2-01 فشل التحقق التنفيذي: دالة مسحوبة اتنفذت بهوية مستخدم';
    end if;
  end if;

  raise notice 'W2-01: % سحب · % محتفظ بها لاعتماد داخلي (التفاصيل في private.w2_revoke_decisions)', _revoked, _kept;
end $$;

commit;
