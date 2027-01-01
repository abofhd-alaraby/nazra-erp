-- ============================================================================
-- W2-03 · purge_old_audit_records: هوية صيانة مثبّتة صريحة، مش ضابط موروث
-- ----------------------------------------------------------------------------
-- مراجعة #93 — الاعتراض ٤: الفحص الأول كان بيعتمد على `current_user` (ضابط
-- موروث جوّه دالة definer بيتغيّر حسب مالك الدالة) و`auth.uid()`. الاتنين مش
-- إثبات هوية صيانة. الإصلاح: شرطين صريحين معًا:
--   (أ) `session_user` = دور صيانة مسمّى (`postgres` أو عضو `nazra_retention`)،
--       وهو اللي بيتحدد وقت الاتصال ومش بيتغيّر جوّه الدالة.
--   (ب) مفيش جلسة PostgREST: `current_setting('request.jwt.claims', true)` فاضي.
-- أي مستدعٍ بشري (auth.uid غير فاضي) بيترفض صراحةً.
-- القياس على المستودع: الدالة مش ممنوحة لـ authenticated أصلًا (postgres /
-- service_role / nazra_retention) — فده تصليب مسار، مش إغلاق ثغرة حيّة.
-- وفلتر الشركة **مش** صح يتضاف: الاحتفاظ ٥ سنين على مستوى المنصة (قرار محمد)،
-- وفلتر شركة كان هيسيب صفوف باقي الشركات للأبد.
-- تراجع: supabase/rollbacks/20261231012000_w2_audit_purge_platform_only_rollback.sql
-- ============================================================================
begin;

-- ٠) لقطة تعريف الكائن قبل استبداله (مراجعة الدورة الثانية — اعتراض ٦)
create schema if not exists private;
create table if not exists private.w2_definition_snapshot (
  run_tag     text not null,
  object_name text not null,
  signature   text,
  definition  text,
  primary key (run_tag, object_name)
);
-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_definition_snapshot where run_tag = 'W2-03') then
    raise exception 'W2-03: اللقطة موجودة بالفعل في private.w2_definition_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;
insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition)
select 'W2-03', p.oid::regprocedure::text, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.oid::regprocedure::text = 'purge_old_audit_records()';

alter table private.w2_definition_snapshot add column if not exists existed boolean not null default true;

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-03', v.sig, v.sig, null, false
from (values ('purge_old_audit_records()')) v(sig)
where to_regprocedure('public.' || v.sig) is null;

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_definition_snapshot
   where run_tag = 'W2-03' and object_name = 'purge_old_audit_records()';
  if _n <> 1 then raise exception 'W2-03: سجل ناقص — % صف بدل ١ لهدف الحزمة', _n; end if;
end $$;

-- شرط الهوية كدالة قابلة للقياس (البوابة بتقيس الشرط نفسه، مش علامة نصية)
create or replace function private.w2_purge_allowed()
returns boolean
language sql
stable
security definer
set search_path to 'pg_catalog'
as $function$
  select (session_user = 'postgres'
          or pg_has_role(session_user, 'nazra_retention', 'member'))
     and coalesce(current_setting('request.jwt.claims', true), '') = ''
     and coalesce(current_setting('request.jwt.claim.sub', true), '') = '';
$function$;
revoke all on function private.w2_purge_allowed() from public, anon, authenticated;

create or replace function public.purge_old_audit_records()
returns void
language plpgsql
security definer
set search_path to 'pg_catalog'
as $function$
declare
  v_session_user text := session_user;
  v_claims       text := coalesce(current_setting('request.jwt.claims', true), '');
begin
  -- W2-03: الشرط في دالة واحدة، والبوابة بتقيسها بنفسها
  if not private.w2_purge_allowed() then
    raise exception 'W2_PLATFORM_ONLY: مسح سجل التدقيق وظيفة صيانة منصة (session_user=%)', v_session_user
      using errcode = '42501';
  end if;

  perform set_config('nazra.audit_retention', 'on', true);
  delete from public.audit_trail where created_at < now() - interval '1825 days';
  perform set_config('nazra.audit_retention', 'off', true);
end;
$function$;

-- بوابة: منح + نداء فعلي بسبب رفض محدد + تحكم موجب على الشرط نفسه
do $$
declare _denied boolean := false; _msg text; _st text; _allowed boolean;
begin
  if has_function_privilege('authenticated', 'public.purge_old_audit_records()', 'EXECUTE')
     or has_function_privilege('anon', 'public.purge_old_audit_records()', 'EXECUTE') then
    raise exception 'W2-03 فشل التحقق: الدالة لسه متاحة لـ authenticated/anon';
  end if;

  -- (١) رفض فعلي بسبب **الحارس نفسه**، مش بسبب طبقة المنح.
  --     (مراجعة #93، اعتراض ٥) القبول القديم بـ`permission denied for function` كان
  --     بيخلّي الرفض القائم أصلًا (منحة مسحوبة) يعدّي كإثبات للحارس — يعني الحارس
  --     ما اتقاسش. دلوقتي: النداء بيتعمل من **مالك الدالة** (طبقة المنح مفتوحة)،
  --     وبمطالبة مستخدم مضبوطة، فالرفض الوحيد الممكن هو شرط الهوية.
  begin
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000dd', true);
    perform set_config('request.jwt.claims',
      '{"sub":"00000000-0000-0000-0000-0000000000dd","role":"authenticated"}', true);
    perform public.purge_old_audit_records();
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claims', '', true);
    raise exception 'W2-03 فشل التحقق: النداء بمطالبة مستخدم ما اترفضش';
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      perform set_config('request.jwt.claim.sub', '', true);
      perform set_config('request.jwt.claims', '', true);
      if _msg like 'W2-03 فشل التحقق%' then raise; end if;
      -- المطلوب: 42501 من الحارس برسالته. أي رفض تاني (منحة، أو غيره) = مش إثبات.
      if _st <> '42501' or _msg not like 'W2_PLATFORM_ONLY%' then
        raise exception 'W2-03 فشل التحقق: الرفض مش من الحارس (state=%, msg=%)', _st, _msg;
      end if;
      _denied := true;
  end;
  if not _denied then
    raise exception 'W2-03 فشل التحقق: مفيش رفض';
  end if;

  -- (٢) شرط الهوية نفسه، مقيس على الحالتين (مش علامة نصية):
  --     (أ) جلسة عليها مطالبات مستخدم ⇒ لازم false
  begin
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000dd', true);
    perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000dd"}', true);
    if private.w2_purge_allowed() then
      raise exception 'W2-03 فشل التحقق: الشرط سمح لجلسة عليها مطالبات مستخدم';
    end if;
  exception when others then
    get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
    perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('request.jwt.claims', '', true);
    if _msg like 'W2-03 فشل التحقق%' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);

  --     (ب) جلسة الصيانة (الحالية) ⇒ لازم true
  _allowed := private.w2_purge_allowed();
  if _allowed is not true then
    raise exception 'W2-03 فشل التحكم الموجب: الشرط مش بيسمح لجلسة الصيانة (session_user=%)', session_user;
  end if;

  if not exists (select 1 from private.w2_definition_snapshot where run_tag = 'W2-03') then
    raise exception 'W2-03 فشل التحقق: لقطة التعريف مش مكتوبة';
  end if;
  raise notice 'W2-03: الرفض بسبب الشرط المقصود · الشرط بيسمح للصيانة';
end $$;

commit;
