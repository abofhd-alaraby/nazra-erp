-- nazra-membership-cleanup-v1 — ROLLBACK
-- ============================================================================
-- بيرجّع العضوية من السجل اللي اتكتب وقت التنفيذ (private.membership_cleanup_before).
-- الإرجاع بيستخدم اللقطة كاملة: jsonb_populate_record على نوع الجدول — يعني اللي اتحفظ هو اللي بيترجع،
-- بأي عدد أعمدة، مش ستة أعمدة مكتوبة بالإيد.
--
-- اللقطة بتتختار بفلتر الحساب والشركة، مش «آخر لقطة» — الجدول بيفضل موجود بعد الحزمة.
--
-- الترتيب إلزامي: الافتراضية على الشركة التانية ترجع false **قبل** الإدخال،
-- لأن user_tenants_one_default_per_user UNIQUE (user_id) WHERE is_default بيمنع افتراضيتين في نفس اللحظة.
--
-- الفحص بعد بيقارن الصف كامل (to_jsonb) باللقطة، مش حقول مختارة.
-- لا تحكم معاملات في الملف: الأداة بتنفّذه جوه معاملتها.
-- أرقام الكتالوج مقاسة الساعة 12:39 و12:56 (Africa/Cairo) — 2026-12-29.
-- ============================================================================

do $rb$
declare
  _snap     jsonb;
  _uid      uuid;
  _tenant   uuid;
  _after    jsonb;
begin
  if to_regclass('private.membership_cleanup_before') is null then
    raise exception 'ROLLBACK_NO_BASELINE: private.membership_cleanup_before مش موجودة — مفيش «قبل» مسجّل، فالرجوع مش هيفترض';
  end if;

  _uid    := (select id from auth.users where email = 'reviewer@nazra-test.local');
  _tenant := 'a0000000-0000-0000-0000-000000000001';

  select snapshot into _snap
    from private.membership_cleanup_before
   where snapshot->>'user_id' = _uid::text
     and snapshot->>'tenant_id' = _tenant::text
   order by captured_at desc
   limit 1;

  if _snap is null then
    raise exception 'ROLLBACK_NO_BASELINE: مفيش لقطة للحساب على % — مفيش «قبل» مسجّل', _tenant;
  end if;

  -- 1) الافتراضية على العضوية الباقية ترجع false
  execute format(
    'update public.user_tenants set is_default = false where user_id = %L and tenant_id <> %L',
    _uid, _tenant);

  -- 2) إرجاع الصف من اللقطة كاملة — كل الأعمدة اللي في تعريف الجدول
  execute format(
    'insert into public.user_tenants
     select * from jsonb_populate_record(null::public.user_tenants, %L::jsonb)
     on conflict (user_id, tenant_id) do update
       set role      = excluded.role,
           is_default = excluded.is_default,
           joined_at  = excluded.joined_at',
    _snap);

  -- 3) فحص بعد: الصف الحالي لازم يطابق اللقطة
  select to_jsonb(ut) into _after
    from public.user_tenants ut
   where ut.user_id = _uid and ut.tenant_id = _tenant;

  raise notice 'AFTER ROLLBACK: %', _after;

  if _after is distinct from _snap then
    raise exception 'ROLLBACK_MISMATCH: الصف بعد الرجوع مش مطابق للقطة. بعد=% قبل=%', _after, _snap;
  end if;
end
$rb$;
