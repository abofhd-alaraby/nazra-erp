-- =====================================================================
-- runner     : apply_package.sh  (ذرّية الملف: الملف بيملك المعاملة — begin; أول عبارة وcommit; آخر سطر)
-- رجوع محاذاة المنشورة — 20261228205100_align_published_drift.sql
--
-- بيرجّع: الأربعة أعمدة على payments · التوقيع التلاتي لـhas_role ·
--         create_invite لنسخة H04 الحرفية (البوابة بتتشال مع الرجوع).
--
-- NOT REVERTED (معلن، مش ناقص):
--   · public.switch_user_tenant — **مش بيرجع لنسخة H04 القديمة.** النسخة القديمة
--     مفيهاش فحص `auth.uid()`، يعني الرجوع كان بيفتح ثقب: أي مستخدم مسجّل يغيّر
--     مستأجر مستخدم تاني. الرجوع اللي بيفتح ثقب أسوأ من مفيش رجوع، فالدالة بتفضل
--     على النسخة المحمية. الحزمة دي هي اللي حطّت النسخة دي في الريبو أصلًا،
--     والرجوع بيسيبها.
--   · الأعمدة اللي بتتشال: البيانات اللي فيها بتضيع معاها (status/cancelled_*).
--     مفيش استرجاع — القرار يتاخد قبل التنفيذ.
--
-- المعاملة ملك الملف: begin; في الأول وcommit; في الآخر.
-- =====================================================================

-- مفيش أوامر psql في الملف: مسار بناء القاعدة في الـCI مش psql، و`\set` بتوصل
-- لبارسر SQL (اتقاست في الـCI: syntax error at or near "\" · 42601). الذرّية من
-- الملف نفسه: begin; هنا وcommit; آخر سطر، وON_ERROR_STOP مسؤولية الرانر.
begin;

-- ---------------------------------------------------------------------
-- 1) create_invite ترجع لنسخة H04 الحرفية
-- ---------------------------------------------------------------------
create or replace function public.create_invite(
  _email text,
  _role public.app_role,
  _custom_role_id uuid default null,
  _expires_in_hours integer default 168
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
declare
  _tenant uuid;
  _norm   text;
  _token  text;
  _id     uuid;
  _exp    timestamptz;
begin
  _tenant := public.get_current_tenant();
  if _tenant is null then
    raise exception 'NO_TENANT' using errcode = '42501';
  end if;
  if not public.has_role(auth.uid(), 'admin'::public.app_role, _tenant) then
    raise exception 'NOT_ADMIN' using errcode = '42501';
  end if;

  _norm := lower(btrim(coalesce(_email, '')));
  if _norm !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise exception 'INVALID_EMAIL' using errcode = '22023';
  end if;
  if _expires_in_hours is null or _expires_in_hours < 1 or _expires_in_hours > 720 then
    raise exception 'INVALID_EXPIRY' using errcode = '22023';
  end if;
  -- الدور المخصص: لو الأدمن ما اختارش، ناخد الدور المخصص النظامي للشركة اللي أساسه نفس الدور.
  -- القاعدة في القاعدة (guard_user_roles_custom_role) بترفض أي دور غير admin بلا دور مخصص،
  -- فالمسار الشائع (أدمن بيدعو موظف sales) لازم يمشي من غير أي خطوة زيادة.
  if _custom_role_id is null and _role <> 'admin' then
    select cr.id into _custom_role_id
      from public.custom_roles cr
     where cr.tenant_id = _tenant and cr.base_role = _role and cr.is_system
     order by cr.created_at
     limit 1;
  end if;

  if _custom_role_id is not null then
    if not exists (
         select 1 from public.custom_roles cr
          where cr.id = _custom_role_id and (cr.tenant_id = _tenant or cr.tenant_id is null)
       ) then
      raise exception 'INVALID_CUSTOM_ROLE' using errcode = '22023';
    end if;
    if exists (
         select 1 from public.custom_roles cr
          where cr.id = _custom_role_id and cr.base_role is not null and cr.base_role <> _role
       ) then
      raise exception 'CUSTOM_ROLE_BASE_ROLE_MISMATCH' using errcode = '22023';
    end if;
  elsif _role <> 'admin' then
    raise exception 'CUSTOM_ROLE_REQUIRED' using errcode = '22023';
  end if;

  -- already a member of this tenant?
  if exists (
       select 1 from auth.users u
         join public.user_tenants ut on ut.user_id = u.id
        where lower(u.email) = _norm and ut.tenant_id = _tenant
     ) then
    raise exception 'ALREADY_MEMBER' using errcode = '23505';
  end if;

  -- replace any stale pending invite for the same address in this tenant
  update public.invites i
     set revoked_at = now()
   where i.tenant_id = _tenant and i.email = _norm
     and i.accepted_at is null and i.revoked_at is null;

  _token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  _exp   := now() + make_interval(hours => _expires_in_hours);

  insert into public.invites (tenant_id, email, role, custom_role_id, token_hash, invited_by, expires_at)
  values (_tenant, _norm, _role, _custom_role_id,
          encode(sha256(convert_to(_token, 'UTF8')), 'hex'), auth.uid(), _exp)
  returning id into _id;

  return jsonb_build_object(
    'invite_id', _id,
    'email', _norm,
    'role', _role,
    'expires_at', _exp,
    'token', _token          -- raw token returned exactly once, never stored
  );
end;
$fn$;

revoke all on function public.create_invite(text, public.app_role, uuid, integer) from public, anon;
grant execute on function public.create_invite(text, public.app_role, uuid, integer) to authenticated;
comment on function public.create_invite(text, public.app_role, uuid, integer) is null;

-- ---------------------------------------------------------------------
-- 2) التوقيع التلاتي لـhas_role بيتشال (الثنائي مش ملموس)
-- ---------------------------------------------------------------------
drop function if exists public.has_role(uuid, app_role, uuid);

-- ---------------------------------------------------------------------
-- 3) بوابة قبل السحب: مفيش سحب لبيانات مش افتراضية
--    `drop column` بلا قياس = تعليمات لإنسان. السيناريو اللي بيفرق: الحزمة تنزل
--    ⇒ الدفعات تاخد status='active' ⇒ حد يلغي دفعة ⇒ حد يعمل رجوع ⇒ سجل الإلغاء
--    يروح والملف يطبع OK. البوابة دي بتقيس قبل السحب وبترمي بالأرقام.
-- ---------------------------------------------------------------------
do $gate$
declare
  _n_cols      int;
  _have        text;
  _non_default int := 0;
  _cancelled   int := 0;
  _sample      text;
begin
  -- القفل قبل القياس، مش بعده: الملف بيملك المعاملة، والقفل بيفضل لحد `commit;`.
  -- من غير كده فيه نافذة بين `select` و`drop column` حد يقدر يكتب فيها قيمة،
  -- والسحب بيمسحها من غير ما البوابة تشوفها. `exclusive` بيمنع كل كتابة
  -- (row_exclusive وأخواتها) وبيسيب القراءة.
  lock table public.payments in exclusive mode;

  select count(*), string_agg(column_name, ', ' order by column_name)
    into _n_cols, _have
    from information_schema.columns
   where table_schema = 'public' and table_name = 'payments'
     and column_name in ('status','cancelled_at','cancelled_by','cancellation_reason');

  -- صفر ≠ جزئي. الصفر: مفيش حاجة تتسحب. الجزئي: فيه أعمدة هتتشال ومفيش قياس
  -- لبياناتها في الحالة دي، فبنقف قبل أي تغيير بدل ما نعلن «مفيش حاجة» ونسحب.
  if _n_cols = 0 then
    raise notice 'DRIFT ROLLBACK gate: صفر عمود من الأربعة موجود — مفيش حاجة تتسحب.';
    return;
  end if;

  if _n_cols < 4 then
    raise exception 'DRIFT ROLLBACK REFUSED: حالة جزئية — % من ٤ أعمدة موجودة (%). السحب بيشيل الموجود فعلاً، وبياناته مش مقيسة في الحالة دي. مفيش تغيير اتعمل: يا تتشال الناقصة الأول بقرار، يا السحب يتنفّذ بعلم صريح بالحالة.', _n_cols, _have;
  end if;

  select count(*), string_agg(payment_number, ', ' order by payment_number)
    into _non_default, _sample
    from public.payments where status is distinct from 'active';

  select count(*) into _cancelled
    from public.payments
   where cancelled_at is not null
      or cancelled_by is not null
      or coalesce(btrim(cancellation_reason), '') <> '';

  if _non_default > 0 or _cancelled > 0 then
    raise exception 'DRIFT ROLLBACK REFUSED: السحب بيمسح بيانات مش افتراضية — دفعات بحالة غير active: % (%) · دفعات عليها بيانات إلغاء: %. مفيش استرجاع بعد السحب؛ لو ده مطلوب، اتصدير البيانات الأول وارجع بقرار.',
      _non_default, coalesce(_sample, '-'), _cancelled;
  end if;

  raise notice 'DRIFT ROLLBACK gate (مقيس): صفر دفعة بحالة غير active · صفر دفعة عليها بيانات إلغاء — السحب آمن.';
end
$gate$;

-- ---------------------------------------------------------------------
-- 4) الأربعة أعمدة بتتشال (بعد البوابة)
-- ---------------------------------------------------------------------
alter table public.payments
  drop column if exists cancellation_reason,
  drop column if exists cancelled_by,
  drop column if exists cancelled_at,
  drop column if exists status;

-- ---------------------------------------------------------------------
-- 5) التحقق
-- ---------------------------------------------------------------------
do $chk$
declare _bad text;
begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.create_invite(text,public.app_role,uuid,integer)'))
     is distinct from 'ba8132184498a87a3e7da145c55064d5' then
    raise exception 'DRIFT ROLLBACK FAILED: create_invite مش رجعت لجسم H04.';
  end if;
  if obj_description('public.create_invite(text,public.app_role,uuid,integer)'::regprocedure,'pg_proc') is not null then
    raise exception 'DRIFT ROLLBACK FAILED: تعليق create_invite لسه موجود.';
  end if;
  if to_regprocedure('public.has_role(uuid,app_role,uuid)') is not null then
    raise exception 'DRIFT ROLLBACK FAILED: has_role التلاتي لسه موجود.';
  end if;
  if to_regprocedure('public.has_role(uuid,app_role)') is null then
    raise exception 'DRIFT ROLLBACK FAILED: has_role الثنائي اختفى.';
  end if;
  select string_agg(column_name, ', ') into _bad
    from information_schema.columns
   where table_schema='public' and table_name='payments'
     and column_name in ('status','cancelled_at','cancelled_by','cancellation_reason');
  if _bad is not null then
    raise exception 'DRIFT ROLLBACK FAILED: أعمدة لسه موجودة: %', _bad;
  end if;
  if (select prosrc from pg_proc where oid='public.switch_user_tenant(uuid,uuid)'::regprocedure) not like '%auth.uid()%' then
    raise exception 'DRIFT ROLLBACK FAILED: switch_user_tenant بقى بلا فحص auth.uid() — الرجوع كان المفروض ما يلمسهاش.';
  end if;
  raise notice 'DRIFT ROLLBACK OK (مقيس): create_invite رجعت H04 (md5 مطابق) · has_role التلاتي اتشال والثنائي سليم · ٤ أعمدة اتشالوا · switch_user_tenant فضلت محمية (NOT REVERTED).';
end
$chk$;

commit;
