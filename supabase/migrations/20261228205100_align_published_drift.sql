-- =====================================================================
-- runner     : apply_package.sh  (ذرّية الملف: الملف بيملك المعاملة — begin/commit جواه)
-- محاذاة الريبو مع المنشورة — الدفعة الأولى
-- measured on : duturldzxmligtqhnzwx · ٢٩ ديسمبر ٢٠٢٦ · ١٣:١٣–١٤:١٤ EET · قراءة كتالوج بس
--
-- السبب: الريبو متأخر عن المنشورة في تلات كائنات. القاعدة من دلوقتي: **المنشورة
-- هي الحقيقة، والريبو بيتقى عليها** — بنضيف للريبو، مش بنشيل من الشغال.
--
-- ALSO REPLACES:
--   · public.create_invite(text, app_role, uuid, integer) — نسخة H04 الحرفية
--     + بوابة EMAIL_NOT_CONFIRMED للمُرسِل (الدعوة بتطلّع بريد من النظام).
--   · public.switch_user_tenant(uuid, uuid) — النسخة المنشورة (بفحص auth.uid()).
--     H01 كانت بتكتب نسختها؛ من هنا النسخة دي هي المرجع.
-- ALSO ADDS:
--   · public.payments: status · cancelled_at · cancelled_by · cancellation_reason
--   · public.has_role(uuid, app_role, uuid) — التوقيع التلاتي (زيادة، مش استبدال:
--     التوقيع الثنائي بيفضل زي ما هو والنداءات القديمة شغالة).
--
-- اللي مش بيلمس: التوقيع الثنائي لـhas_role · أي عمود تاني في payments · أي دالة تانية.
-- المعاملة ملك الملف: apply_package.sh بيشتغل بـON_ERROR_STOP=0، فملف بيقف في
-- النص بيسيب أثر. begin; في الأول وcommit; في الآخر، وكل الفحوص جوه المعاملة.
-- =====================================================================

-- مفيش أوامر psql في الملف: مسار بناء القاعدة في الـCI مش psql، و`\set` بتوصل
-- لبارسر SQL (اتقاست في الـCI: syntax error at or near "\" · 42601). الذرّية من
-- الملف نفسه: begin; هنا وcommit; آخر سطر، وON_ERROR_STOP مسؤولية الرانر.
-- مع ON_ERROR_STOP=off الـraise بيوقف العبارة بس وcommit; بيبقى رولباك — الحالة آمنة،
-- والرانر هو اللي بيحوّل الخطأ لكود خروج.
begin;

-- ---------------------------------------------------------------------
-- 0) فحص مسبق: لو الأعمدة موجودة بتعريف مختلف، بنقف قبل ما نغيّر حاجة
-- ---------------------------------------------------------------------
do $pre$
declare
  _bad text;
begin
  select string_agg(x.col || ' (' || coalesce(c.data_type, 'مش موجود') || ' / default=' || coalesce(c.column_default, '-') || ' / null=' || coalesce(c.is_nullable, '-') || ')', ' · ')
    into _bad
    from (values ('status'), ('cancelled_at'), ('cancelled_by'), ('cancellation_reason')) x(col)
    left join information_schema.columns c
      on c.table_schema = 'public' and c.table_name = 'payments' and c.column_name = x.col
   where c.column_name is not null
     and not (
       (x.col = 'status' and c.data_type = 'text' and c.is_nullable = 'NO' and c.column_default = '''active''::text')
       or (x.col = 'cancelled_at' and c.data_type = 'timestamp with time zone' and c.is_nullable = 'YES' and c.column_default is null)
       or (x.col = 'cancelled_by' and c.data_type = 'uuid' and c.is_nullable = 'YES' and c.column_default is null)
       or (x.col = 'cancellation_reason' and c.data_type = 'text' and c.is_nullable = 'YES' and c.column_default is null)
     );

  if _bad is not null then
    raise exception 'DRIFT ABORTED: أعمدة payments موجودة بتعريف مختلف عن المنشورة — %. مش هعدّي وأنا مش متأكد.', _bad;
  end if;
  raise notice 'DRIFT preflight: أعمدة payments إما مطابقة أو مش موجودة — آمن.';
end
$pre$;

-- ---------------------------------------------------------------------
-- 1) أعمدة دورة حياة الدفعة — نفس تعريف المنشورة بالحرف
-- ---------------------------------------------------------------------
alter table public.payments
  add column if not exists status              text not null default 'active'::text,
  add column if not exists cancelled_at        timestamptz,
  add column if not exists cancelled_by        uuid,
  add column if not exists cancellation_reason text;

comment on column public.payments.status is
  'DRIFT: active | cancelled — دورة حياة الدفعة على المنشورة. الحزمة اللي بتشيل الفلتر بتقرأ ده.';

-- ---------------------------------------------------------------------
-- 2) has_role التلاتي — زيادة، مش استبدال
--    التعريف منقول حرفيًا من المنشورة.
-- ---------------------------------------------------------------------
create or replace function public.has_role(_user_id uuid, _role app_role, _tenant_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = _user_id
      AND role = _role
      AND tenant_id = _tenant_id
  );
$function$;

revoke all on function public.has_role(uuid, app_role, uuid) from public, anon;
grant execute on function public.has_role(uuid, app_role, uuid) to authenticated;


-- ---------------------------------------------------------------------
-- 2ب) create_invite — نسخة H04 الحرفية + بوابة تأكيد بريد المُرسِل
--     (التوقيع التلاتي لـhas_role بقى موجود من §2، فالنداء الأصلي شغال.)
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

  -- بوابة تأكيد البريد (قرار محمد ٢٩ ديسمبر): الدعوة فعل مستخدم بيطلّع بريد من
  -- النظام لبريد حد تاني. الحساب اللي لسه ما أكّدش بريده مش هيبعت دعوات باسم
  -- الشركة. البوابة على الدعوات بس — **مش على الدخول**، والتسجيل مفتوح.
  if not exists (select 1 from auth.users u
                  where u.id = auth.uid() and u.email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_CONFIRMED: فعّل بريدك قبل ما تدعو حد — الدعوة بتطلّع بريد من النظام باسم شركتك.'
      using errcode = '42501';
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

comment on function public.create_invite(text, public.app_role, uuid, integer) is
  'DRIFT: H04 + بوابة تأكيد بريد المُرسِل (EMAIL_NOT_CONFIRMED).';

-- ---------------------------------------------------------------------
-- 3) switch_user_tenant — النسخة المنشورة (بفحص auth.uid())
-- ---------------------------------------------------------------------
create or replace function public.switch_user_tenant(_user_id uuid, _tenant_id uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if auth.uid() is null or auth.uid() <> _user_id then
    raise exception 'Cannot switch tenant for another user' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.user_tenants
    where user_id = _user_id and tenant_id = _tenant_id
  ) then
    raise exception 'User does not belong to target tenant' using errcode = '42501';
  end if;

  update public.user_tenants
     set is_default = false
   where user_id = _user_id and is_default = true and tenant_id <> _tenant_id;

  update public.user_tenants
     set is_default = true
   where user_id = _user_id and tenant_id = _tenant_id;

  return true;
end
$function$;

-- ---------------------------------------------------------------------
-- 4) التحقق: جدول عمود بعمود، والدالتين موجودين
-- ---------------------------------------------------------------------
do $chk$
declare
  _bad text;
begin
  select string_agg(x.col || ' (' || coalesce(c.data_type,'مفقود') || ' / default=' || coalesce(c.column_default,'-') || ' / null=' || coalesce(c.is_nullable,'-') || ')', ' · ')
    into _bad
    from (values ('status','text','''active''::text','NO'),
                 ('cancelled_at','timestamp with time zone',null,'YES'),
                 ('cancelled_by','uuid',null,'YES'),
                 ('cancellation_reason','text',null,'YES')) x(col, typ, dflt, nul)
    left join information_schema.columns c
      on c.table_schema='public' and c.table_name='payments' and c.column_name=x.col
   where c.column_name is null
      or c.data_type is distinct from x.typ
      or c.is_nullable is distinct from x.nul
      or c.column_default is distinct from x.dflt;

  if _bad is not null then
    raise exception 'DRIFT CHECK FAILED: أعمدة payments مش مطابقة للمنشورة — %', _bad;
  end if;

  if to_regprocedure('public.has_role(uuid,app_role,uuid)') is null then
    raise exception 'DRIFT CHECK FAILED: has_role التلاتي مش موجود بعد الإنشاء.';
  end if;
  if to_regprocedure('public.has_role(uuid,app_role)') is null then
    raise exception 'DRIFT CHECK FAILED: has_role الثنائي اختفى — كان المفروض يتساب زي ما هو.';
  end if;
  if not has_function_privilege('authenticated', 'public.has_role(uuid,app_role,uuid)', 'EXECUTE') then
    raise exception 'DRIFT CHECK FAILED: authenticated مش قادر ينفّذ has_role التلاتي.';
  end if;
  if has_function_privilege('anon', 'public.has_role(uuid,app_role,uuid)', 'EXECUTE') then
    raise exception 'DRIFT CHECK FAILED: anon بيقدر ينفّذ has_role التلاتي.';
  end if;

  -- مطابقة **نصية**، مش إثبات سلوك: بنشوف اسم النداء `auth.uid()` في الجسم. ده بيثبت
  -- إن الفحص مكتوب، مش إنه بيحكم التصرف — ممكن يكون بعد `return` أو جوه فرع مش بيتنفذ.
  -- الإثبات السلوكي محتاج جلسة `authenticated` بـclaims مضبوطة، ومكانه اختبار قبول،
  -- مش ميجريشن. الاسم هنا مقصود عشان ما يتقريش كإثبات.
  if (select prosrc from pg_proc where oid = 'public.switch_user_tenant(uuid,uuid)'::regprocedure) not like '%auth.uid()%' then
    raise exception 'DRIFT CHECK FAILED: switch_user_tenant بلا ذكر لـauth.uid() في الجسم بعد التطبيق (مطابقة نصية).';
  end if;

  raise notice 'DRIFT CHECK OK: ٤ أعمدة مطابقة للمنشورة · has_role التلاتي اتعمل والثنائي سليم · switch_user_tenant فيها ذكر auth.uid() (مطابقة نصية، مش إثبات سلوك — السلوك في اختبار القبول).';
end
$chk$;

commit;
