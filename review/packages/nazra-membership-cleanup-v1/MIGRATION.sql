-- nazra-membership-cleanup-v1
-- ============================================================================
-- التغيير الوحيد: الحساب التجريبي reviewer@nazra-test.local يتشال من «شركة أولاد الشيخ»
-- (a0000000-0000-0000-0000-000000000001) ويفضل في «شركة النيل للدواجن»
-- (b0000000-0000-0000-0000-000000000002)، والعضوية الباقية تبقى الافتراضية.
--
-- كل حاجة جوّه بلوك واحد: البوابة، تسجيل «قبل» في ledger، المسح، التحديث، وفحص بعد.
-- السبب: الأربع أوامر المنفصلة تحت أداة بلا معاملة واحدة بتسيب الحساب بعضوية واحدة وis_default=false
-- (بلا شركة افتراضية) — وهي بالظبط الحالة اللي الترتيب موجود عشان يمنعها.
--
-- أرقام الكتالوج مقاسة الساعة 12:39 و12:56 (Africa/Cairo) — 2026-12-29:
--   a000…0001: id=61a4464e-35c8-4d29-b947-a98963dea6d7 · role=member · is_default=true  · joined_at=2026-12-04T02:30:31.088221Z
--   b000…0002: id=7fe9c2b7-45a1-4ae8-9465-acd084ee656a · role=member · is_default=false · joined_at=2026-12-26T07:53:27.682638Z
--   العضوية على a000…0001 هي is_default=true، والباقية false ⇒ المسح لازم يتلوه تعيين الافتراضية.
--   فهرس فريد جزئي user_tenants_one_default_per_user UNIQUE (user_id) WHERE is_default ⇒ مستحيل افتراضيتان في نفس اللحظة.
--
-- لا تحكم معاملات في الملف: الأداة بتنفّذه جوه معاملتها، والبلوك الواحد بيمنع أي حالة وسطية.
-- ============================================================================

do $mig$
declare
  _uid    uuid;
  _n      int;
  _r_a    public.user_tenants;
  _r_b    public.user_tenants;
  _after_n   int;
  _after_def int;
begin
  select id into _uid from auth.users where email = 'reviewer@nazra-test.local';
  if _uid is null then
    raise exception 'ABORTED: الحساب reviewer@nazra-test.local مش موجود — مفيش تغيير اتعمل';
  end if;

  select count(*) into _n from public.user_tenants where user_id = _uid;
  if _n <> 2 then
    raise exception 'ABORTED: الحساب عنده % عضوية مش 2 — الحالة اتغيّرت من وقت القياس، مفيش تغيير اتعمل', _n;
  end if;

  select * into _r_a from public.user_tenants
   where user_id = _uid and tenant_id = 'a0000000-0000-0000-0000-000000000001';
  if not found then
    raise exception 'ABORTED: مفيش عضوية على a0000000-0000-0000-0000-000000000001 — مفيش تغيير اتعمل';
  end if;

  select * into _r_b from public.user_tenants
   where user_id = _uid and tenant_id = 'b0000000-0000-0000-0000-000000000002';
  if not found then
    raise exception 'ABORTED: مفيش عضوية على b0000000-0000-0000-0000-000000000002 — مفيش تغيير اتعمل';
  end if;

  -- البوابة: الحالة لازم تطابق المقاس بالحرف، وإلا نقف
  if _r_a.role <> 'member' or _r_a.is_default is not true then
    raise exception 'ABORTED: عضوية a000…0001 اتغيّرت (role=%, is_default=%) — مفيش تغيير اتعمل', _r_a.role, _r_a.is_default;
  end if;
  if _r_b.role <> 'member' or _r_b.is_default is not false then
    raise exception 'ABORTED: عضوية b000…0002 اتغيّرت (role=%, is_default=%) — مفيش تغيير اتعمل', _r_b.role, _r_b.is_default;
  end if;
  if _r_a.joined_at <> '2026-12-04T02:30:31.088221+00:00'::timestamptz then
    raise exception 'ABORTED: joined_at على a000…0001 بقى % — أعد القياس قبل التنفيذ، مفيش تغيير اتعمل', _r_a.joined_at;
  end if;
  if _r_b.joined_at <> '2026-12-26T07:53:27.682638+00:00'::timestamptz then
    raise exception 'ABORTED: joined_at على b000…0002 بقى % — أعد القياس قبل التنفيذ، مفيش تغيير اتعمل', _r_b.joined_at;
  end if;

  -- تسجيل «قبل»: الصف كامل (to_jsonb) مش أعمدة مختارة — الرجوع بياخد منه، مش من ثابت مكتوب
  create schema if not exists private;
  create table if not exists private.membership_cleanup_before (
    row_id      uuid primary key,
    snapshot    jsonb not null,
    captured_at timestamptz not null default now()
  );

  insert into private.membership_cleanup_before (row_id, snapshot)
  values (_r_a.id, to_jsonb(_r_a))
  on conflict (row_id) do nothing;

  -- المسح
  execute format('delete from public.user_tenants where id = %L', _r_a.id);

  -- العضوية الباقية تبقى الافتراضية
  execute format('update public.user_tenants set is_default = true where id = %L', _r_b.id);

  -- فحص بعد
  select count(*), count(*) filter (where is_default)
    into _after_n, _after_def
  from public.user_tenants where user_id = _uid;

  raise notice 'AFTER: memberships=% default_rows=%', _after_n, _after_def;

  if _after_n <> 1 or _after_def <> 1 then
    raise exception 'CHECK FAILED: memberships=% (expected 1), default_rows=% (expected 1)', _after_n, _after_def;
  end if;
end
$mig$;
