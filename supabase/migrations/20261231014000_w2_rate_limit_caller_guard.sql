-- ============================================================================
-- W2-05 · check_rate_limit: المستدعي بيحدد مستخدم تاني فيستهلك حدّه
-- ----------------------------------------------------------------------------
-- القياس: الدالة definer، مناحة للمستخدم، وجسمها فيه صفر إشارة لـ auth.uid()،
--   وبتاخد _user_id كوسيط ⇒ أي مستخدم بيناديها بمعرّف زميل فيستهلك حدّه
--   (تعطيل خدمة موجّه). مسار وظايف الحافة بيستخدم service_role فمش بيتأثر.
-- مراجعة #93 (الدورة الثانية) اعتراض ٢: الملف ده كان الملف الوحيد اللي بيعتمد على
-- المشغّل في المعاملة. دلوقتي بيفتح معاملته بنفسه زي الخمسة التانيين، والبوابة
-- قبل الـcommit، وحالة الخروج واحدة: نجاح = كل التغييرات ثابتة، فشل = ولا تغيير.
-- تراجع: supabase/rollbacks/20261231014000_w2_rate_limit_caller_guard_rollback.sql
-- ============================================================================
begin;

-- ٠) لقطة تعريف الكائن قبل استبداله
create schema if not exists private;
create table if not exists private.w2_definition_snapshot (
  run_tag text not null, object_name text not null, signature text, definition text,
  primary key (run_tag, object_name)
);
-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_definition_snapshot where run_tag = 'W2-05') then
    raise exception 'W2-05: اللقطة موجودة بالفعل في private.w2_definition_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;
insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition)
select 'W2-05', p.oid::regprocedure::text, p.oid::regprocedure::text, pg_get_functiondef(p.oid)
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.oid::regprocedure::text = 'check_rate_limit(uuid,text)';

-- (مراجعة #93، البند ٢) التفريق بين «الكائن ما كانش موجود» و«مفيش سجل وجود»:
-- هدف مش موجود بيتسجل صف صريح بـ`existed = false` بدل ما يختفي من اللقطة، فالتراجع
-- يعرف إنه يتشال بدل ما يفشل أو يسيب أثر.
alter table private.w2_definition_snapshot add column if not exists existed boolean not null default true;

insert into private.w2_definition_snapshot (run_tag, object_name, signature, definition, existed)
select 'W2-05', v.sig, v.sig, null, false
from (values ('check_rate_limit(uuid,text)')) v(sig)
where to_regprocedure('public.' || v.sig) is null;

-- تحقق إلزامي من اكتمال السجل: كل هدف في الحزمة له صف واحد بالظبط.
do $$
declare _n int;
begin
  select count(*) into _n from private.w2_definition_snapshot
   where run_tag = 'W2-05' and object_name = 'check_rate_limit(uuid,text)';
  if _n <> 1 then
    raise exception 'W2-05: سجل ناقص — % صف بدل ١ لهدف الحزمة', _n;
  end if;
end $$;

CREATE OR REPLACE FUNCTION public.check_rate_limit(_user_id uuid, _endpoint text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    _config RECORD;
    _current RECORD;
    _now TIMESTAMPTZ := clock_timestamp();
    _tokens_to_add INTEGER;
    _new_tokens INTEGER;
    _tenant uuid;
BEGIN
  -- W2-05: المستدعي البشري ما بيقدرش يستهلك حد مستخدم تاني؛ مسار الخدمة (service_role) مسموح
  if auth.uid() is not null and _user_id is distinct from auth.uid() then
    raise exception 'W2_FORBIDDEN: حد المعدّل بيتحسب على المستخدم نفسه فقط' using errcode = '42501';
  end if;

    IF _user_id IS NULL THEN RAISE EXCEPTION 'RATE_LIMIT_NO_USER' USING ERRCODE = 'P0001'; END IF;

    SELECT * INTO _config FROM rate_limit_config
     WHERE endpoint = _endpoint AND is_active = true
     ORDER BY tier = 'default' ASC LIMIT 1;
    -- Fail closed: an endpoint with no active config, or a config with a zero/negative limit or window, is a setup error (edge functions answer 503).
    IF NOT FOUND THEN RAISE EXCEPTION 'RATE_LIMIT_ENDPOINT_NOT_CONFIGURED: %', _endpoint USING ERRCODE = 'P0001'; END IF;
    IF COALESCE(_config.max_requests, 0) <= 0 OR COALESCE(_config.window_seconds, 0) <= 0 THEN
        RAISE EXCEPTION 'RATE_LIMIT_CONFIG_INVALID: %', _endpoint USING ERRCODE = 'P0001';
    END IF;

    -- Concurrency: unique index rate_limits_user_id_endpoint_key (user_id, endpoint) exists (measured). Two first requests: one inserts, the other
    -- does nothing, then both lock the single row with FOR UPDATE and consume in turn.
    SELECT ut.tenant_id INTO _tenant FROM public.user_tenants ut
     WHERE ut.user_id = _user_id AND ut.is_default = true LIMIT 1;
    INSERT INTO rate_limits (user_id, tenant_id, endpoint, tokens_remaining, last_refill)
    VALUES (_user_id, _tenant, _endpoint, _config.max_requests, _now)
    ON CONFLICT (user_id, endpoint) DO NOTHING;

    SELECT * INTO _current FROM rate_limits WHERE user_id = _user_id AND endpoint = _endpoint FOR UPDATE;

    _tokens_to_add := FLOOR(EXTRACT(EPOCH FROM (_now - _current.last_refill)) / _config.window_seconds * _config.max_requests);
    _new_tokens := LEAST(_config.max_requests, _current.tokens_remaining + GREATEST(_tokens_to_add, 0));
    IF _new_tokens <= 0 THEN RETURN false; END IF;

    UPDATE rate_limits
       SET tokens_remaining = _new_tokens - 1,
           last_refill = CASE WHEN _tokens_to_add > 0 THEN _now ELSE last_refill END
     WHERE user_id = _user_id AND endpoint = _endpoint;
    RETURN true;
END $function$

;

do $$
declare
  _st text; _msg text; _denied boolean := false; _allowed boolean := false;
  _u_self uuid := '00000000-0000-0000-0000-0000000000cc';
  _u_other uuid := '00000000-0000-0000-0000-0000000000dd';
begin
  -- (١) رفض فعلي: مستخدم بيستهلك حد مستخدم تاني ⇒ 42501 + W2_FORBIDDEN
  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', _u_self::text, true);
    perform public.check_rate_limit(_u_other, 'w2-gate-probe');
    reset role;
    raise exception 'W2-05 فشل التحقق: استهلاك حد مستخدم تاني ما اترفضش';
  exception
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      reset role;
      if _st <> '42501' or _msg not like 'W2_FORBIDDEN%' then
        raise exception 'W2-05 فشل التحقق: الرفض مش بسبب الحارس المقصود (state=%, msg=%)', _st, _msg;
      end if;
      _denied := true;
  end;
  if not _denied then
    raise exception 'W2-05 فشل التحقق: مفيش رفض';
  end if;

  -- (٢) تحكم موجب **بمدخل صالح ونتيجة مقصودة** (مراجعة #93، اعتراض ١٢):
  --     الإعداد بيتعمل جوه بلوك بيترجع (self-rolled-back)، فالحد موجود فعلاً،
  --     والمطلوب `true` من الدالة — مش «أي خطأ غير W2_FORBIDDEN».
  begin
    -- كائنات الاختبار جوه البلوك: عضو نشط حقيقي + شركة + حدّ معدّل صالح
    insert into public.tenants (id, name, slug, is_active)
      values ('55555555-0000-0000-0000-0000000000c5', 'W2 probe', 'w2-gate-probe', true)
      on conflict (id) do nothing;
    insert into auth.users (id, email, email_confirmed_at)
      values (_u_self, 'w2-probe@local', now()) on conflict (id) do nothing;
    insert into public.profiles (id, full_name, is_active) values (_u_self, 'W2 probe', true)
      on conflict (id) do update set is_active = true;
    insert into public.user_tenants (user_id, tenant_id, role, is_default)
      values (_u_self, '55555555-0000-0000-0000-0000000000c5', 'admin', true)
      on conflict do nothing;
    insert into public.user_roles (user_id, tenant_id, role)
      values (_u_self, '55555555-0000-0000-0000-0000000000c5', 'admin')
      on conflict do nothing;
    insert into public.rate_limit_config (endpoint, tier, max_requests, window_seconds, is_active)
    values ('w2-gate-probe', 'default', 5, 60, true)
    on conflict do nothing;

    set local role authenticated;
    perform set_config('request.jwt.claim.sub', _u_self::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    _allowed := public.check_rate_limit(_u_self, 'w2-gate-probe');
    reset role;

    if _allowed is not true then
      raise exception 'W2-05 فشل التحكم الموجب: الاستهلاك على الحد الشخصي رجّع % بدل true', _allowed;
    end if;
    raise exception 'W2_05_FIXTURE_ROLLBACK' using errcode = 'W2P05';
  exception
    when sqlstate 'W2P05' then
      reset role;
      _allowed := true;      -- الإعداد اترجع، والنتيجة المقصودة اتقاست
    when others then
      get stacked diagnostics _st = returned_sqlstate, _msg = message_text;
      reset role;
      raise exception 'W2-05 فشل التحكم الموجب (state=%, msg=%)', _st, _msg;
  end;
  if not _allowed then
    raise exception 'W2-05 فشل التحكم الموجب: الحالة السليمة ما اتقاستش';
  end if;

  raise notice 'W2-05: رفض الغير بسبب الحارس · الحالة السليمة عدّت';
end $$;

commit;
