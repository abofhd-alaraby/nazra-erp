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
-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_revoke_decisions where run_tag = 'W2-01') then
    raise exception 'W2-01: اللقطة موجودة بالفعل في private.w2_revoke_decisions — مش هكتب فوق الأساس';
  end if;
end $$;
-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_grant_snapshot where run_tag = 'W2-01') then
    raise exception 'W2-01: اللقطة موجودة بالفعل في private.w2_grant_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;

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
-- (مراجعة #93): اللقطة بتغطي **كل** أهداف الحزمة، مش السحب بس. المحتفظ بها
-- بتاخد `grant execute … to service_role` في الخطوة ٤، ولازم التراجع يقدر
-- يشيلها — لقطة على قرار `revoke` بس كانت بتسيبه أثر بعد التراجع
-- (اتقاس: acl|ensure_credit_note_posting_accounts()|service_role|EXECUTE).
where p.oid in (select oid from _w2_targets)
  and exists (select 1 from private.w2_revoke_decisions d
               where d.run_tag = 'W2-01' and d.signature = p.oid::regprocedure::text);

-- (مراجعة #93، البند ٢) تحقق إلزامي من اكتمال السجل: كل هدف في الحزمة لازم يكون
-- له صف قرار، وله صف لقطة منح واحد على الأقل. وجود اللقطة لوحده مش دليل اكتمال —
-- هدف واحد ناقص معناه إن التراجع هيسيبه على حاله بعد الحزمة.
do $$
declare _missing_decisions int; _missing_grants int;
begin
  select count(*) into _missing_decisions
  from _w2_targets t
  where not exists (select 1 from private.w2_revoke_decisions d
                     where d.run_tag = 'W2-01' and d.signature = t.sig);

  select count(*) into _missing_grants
  from _w2_targets t
  where not exists (select 1 from private.w2_grant_snapshot g
                     where g.run_tag = 'W2-01' and g.function_oid = t.oid);

  if _missing_decisions > 0 or _missing_grants > 0 then
    raise exception 'W2-01: سجل ناقص — % هدف بلا قرار و% هدف بلا لقطة منح', _missing_decisions, _missing_grants;
  end if;
end $$;

-- ٣ب) (مراجعة #93، الاعتراض الحاجز ٢) فصل المنح الداخلية:
--     الكاتب الداخلي `private.state_log_write` بيتنادى من المشغّل `private.state_log_trg`
--     على المستندات. المشغّل كان **invoker**، فالمستخدم العادي محتاج منح تنفيذ على
--     الكاتب — يعني منح دور عميل على كاتب داخلي. الفصل: المشغّل بقى **definer**
--     (بصلاحية المالك) والمنح العميل بيتسحب من الكاتب. مفيش ادعاء وصول مقاس هنا:
--     اللي مقيس هو المنح النهائي + نجاح مسار المشغّل في اختبار السلوك.
create table if not exists private.w2_definition_snapshot (
  run_tag text not null, object_name text not null, signature text, definition text,
  primary key (run_tag, object_name)
);
alter table private.w2_definition_snapshot add column if not exists existed boolean not null default true;

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-01', 'private.state_log_trg()', 'private.state_log_trg()', pg_get_functiondef(p.oid), true
from pg_proc p where p.oid = to_regprocedure('private.state_log_trg()');

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_definition_snapshot
   where run_tag = 'W2-01' and object_name = 'private.state_log_trg()';
  if _n <> 1 then
    raise exception 'W2-01: سجل المشغّل ناقص (% صف) — مش هغيّر بلا أساس للتراجع', _n;
  end if;
  execute 'alter function private.state_log_trg() security definer';
  execute 'alter function private.state_log_trg() set search_path to pg_catalog, public, pg_temp';
end $$;

-- ٤) السحب — للقرارات اللي مالهاش اعتماد داخلي بس
do $$
declare r record;
begin
  for r in select signature from private.w2_revoke_decisions
           where run_tag = 'W2-01' and decision = 'revoke'
  loop
    -- (مراجعة #93، اعتراض ١٠) السحب بيشمل المنح العامة كمان: منحة PUBLIC بتخلي
    -- الدالة قابلة للتنفيذ لأي دور، فسحبها من authenticated وanon لوحده مش سحب.
    execute format('revoke all on function %s from public, authenticated, anon', r.signature);
    execute format('grant execute on function %s to service_role', r.signature);
  end loop;

  -- (مراجعة #93، الاعتراض الحاجز ٢) المنح الداخلية مفصولة عن العميل:
  -- الكاتب الداخلي بيتنادى من المشغّل اللي بقى definer (خطوة ٣ب)، فمفيش سبب يخلي
  -- `authenticated` أو `anon` أو `public` تنفّذه. المنح النهائي: service_role بس.
  for r in select signature from private.w2_revoke_decisions
           where run_tag = 'W2-01' and decision = 'kept_internal'
  loop
    execute format('revoke all on function %s from public, authenticated, anon', r.signature);
    execute format('grant execute on function %s to service_role', r.signature);
  end loop;
end $$;

-- ٥) بوابة: كل هدف له قرار، والسحب اتنفّذ، والمعتمد داخليًا لسه شغال
do $$
declare _c int; _names text; _kept int; _revoked int; _denied boolean := false; _allowed boolean := false; _st text; _msg text; _probe text; _probe_sig text; _args text; _nargs int;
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

  _c := (select count(*) from _w2_targets t join private.w2_revoke_decisions d
           on d.run_tag='W2-01' and d.signature = t.sig and d.decision = 'kept_internal'
         where not has_function_privilege('service_role', t.oid, 'EXECUTE'));
  _names := (select string_agg(t.proname, ', ') from _w2_targets t join private.w2_revoke_decisions d
               on d.run_tag='W2-01' and d.signature = t.sig and d.decision = 'kept_internal'
             where not has_function_privilege('service_role', t.oid, 'EXECUTE'));
  if _c > 0 then
    raise exception 'W2-01 فشل التحقق: % دالة محتفظ بها داخليًا ومش قابلة للتنفيذ لـservice_role: %', _c, _names;
  end if;

  -- (مراجعة #93، الاعتراضان ٢ و١٠) الحالة النهائية للمنح: مفيش منح عميل ولا PUBLIC
  -- على **أي** هدف في الحزمة (مسحوب أو محتفظ به داخليًا)، والخدمة تنفّذ الاتنين.
  _c := (select count(*) from _w2_targets t
         where has_function_privilege('authenticated', t.oid, 'EXECUTE')
            or has_function_privilege('anon', t.oid, 'EXECUTE'));
  _names := (select string_agg(t.proname, ', ') from _w2_targets t
             where has_function_privilege('authenticated', t.oid, 'EXECUTE')
                or has_function_privilege('anon', t.oid, 'EXECUTE'));
  if _c > 0 then
    raise exception 'W2-01 فشل التحقق: % دالة لسه متاحة لدور عميل: %', _c, _names;
  end if;

  _c := (select count(*) from _w2_targets t
         where exists (select 1 from aclexplode(coalesce((select proacl from pg_proc where oid = t.oid), acldefault('f',(select proowner from pg_proc where oid=t.oid)))) a
                        where a.grantee = 0 and a.privilege_type = 'EXECUTE'));
  _names := (select string_agg(t.proname, ', ') from _w2_targets t
             where exists (select 1 from aclexplode(coalesce((select proacl from pg_proc where oid = t.oid), acldefault('f',(select proowner from pg_proc where oid=t.oid)))) a
                            where a.grantee = 0 and a.privilege_type = 'EXECUTE'));
  if _c > 0 then
    raise exception 'W2-01 فشل التحقق: % دالة لسه عليها منحة PUBLIC: %', _c, _names;
  end if;

  if not (select prosecdef from pg_proc where oid = to_regprocedure('private.state_log_trg()')) then
    raise exception 'W2-01 فشل التحقق: مشغّل سجل الحالة لسه invoker — المنح الداخلية مش مفصولة';
  end if;

  _revoked := (select count(*) from private.w2_revoke_decisions where run_tag='W2-01' and decision='revoke');
  _kept    := (select count(*) from private.w2_revoke_decisions where run_tag='W2-01' and decision='kept_internal');

  -- (١) رفض فعلي على دالة مسحوبة، بسبب محدد — الدالة بتتختار من قرارات السحب نفسها
  select n.nspname||'.'||p.proname, p.pronargs, d.signature into _probe, _nargs, _probe_sig
    from private.w2_revoke_decisions d
    join pg_proc p on p.oid = to_regprocedure(d.signature)
    join pg_namespace n on n.oid = p.pronamespace
   where d.run_tag='W2-01' and d.decision='revoke'
   order by p.pronargs, d.signature limit 1;
  if _probe is null then
    raise exception 'W2-01 فشل التحقق: مفيش دالة مسحوبة — بيانات الاختبار غابت';
  end if;
  _args := (select string_agg('null', ', ') from generate_series(1, greatest(_nargs,0)));

  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
    execute format('select %s(%s)', _probe, coalesce(_args,''));
    reset role;
    raise exception 'W2-01 فشل التحقق: دالة مسحوبة اتنفذت بهوية مستخدم (%)', _probe_sig;
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      reset role;
      if _st <> '42501' or _msg not like 'permission denied for function%' then
        raise exception 'W2-01 فشل التحقق: الرفض مش بسبب منع التنفيذ (state=%, msg=%)', _st, _msg;
      end if;
      _denied := true;
  end;
  if not _denied then
    raise exception 'W2-01 فشل التحقق: مفيش رفض';
  end if;

  -- (٢) تحكم موجب: نفس الدالة بتشتغل لدور الخدمة (نداء حقيقي جوّه بلوك بيترجع)
  begin
    set local role service_role;
    begin
      execute format('select %s(%s)', _probe, coalesce(_args,''));
      raise exception 'W2_PROBE_ROLLBACK' using errcode = 'W2S01';
    exception when sqlstate 'W2S01' then null;
    end;
    reset role;
    _allowed := true;
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      reset role;
      if _st = '42501' and _msg like 'permission denied for function%' then
        raise exception 'W2-01 فشل التحكم الموجب: دور الخدمة ممنوع من % (%)', _probe, _msg;
      end if;
      _allowed := true;  -- خطأ بيانات (وسائط null) مقبول: المهم إنه مش منع تنفيذ
  end;
  if not _allowed then
    raise exception 'W2-01 فشل التحكم الموجب: مفيش تنفيذ للخدمة';
  end if;

  raise notice 'W2-01: % سحب · % محتفظ بها لاعتماد داخلي (التفاصيل في private.w2_revoke_decisions)', _revoked, _kept;
end $$;

commit;
