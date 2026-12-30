-- =====================================================================
-- H02 — تجهيز شركة لعميل من المنصة (شاشة الشركات)
--        + قراءة مرشّحي المالك للحوار
-- package id : H02-v1
-- built on   : main = 2a19942 (٣٠ ديسمبر ٢٠٢٦)
-- المرجع    : قرار محمد ٣٠ ديسمبر — «حقل المالك يفضل، وبندخل دالة منصة
--             بتجهّز الشركة للمالك. دي شاشة منصة مش شاشة مالك.»
--             + تصوّر مسار «شركة جديدة» المعتمد.
--
-- المشكلة المقاسة: `public.provision_tenant()` بتنادي
-- `private.provision_tenant_core(auth.uid(), …)` — يعني المالك هو اللي
-- بينادي من جلسته، وفيه حارس صريح بيرمي PLATFORM_ADMIN_IS_NOT_A_TENANT.
-- فمالك المنصة مش قادر يجهّز شركة لعميل من شاشته.
--
-- الحل: غلاف رفيع. بيتحقق إن اللي بينادي مالك منصة، وبياخد المالك باراميتر،
-- وبعدها بينادي **نفس النواة** — مفيش سطر منطق تجهيز مكرر هنا.
-- كل حراسات النواة بتفضل شغالة كما هي: بريد مؤكد، شركة واحدة للمستخدم،
-- مش مالك منصة، مفيش دعوة معلّقة، مدة تجربة 0–90.
--
-- does NOT touch: أي جدول، أي عمود، أي سياسة، أي تريجر، `provision_tenant`
--             نفسها، ولا أي دالة موجودة. إضافة دالتين بس.
-- ملاحظة: مفيش begin/commit — التنفيذ بـ psql -1 أو من داخل معاملة.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) تجهيز شركة لمالك محدد — للمنصة فقط
-- ---------------------------------------------------------------------
create or replace function public.platform_provision_tenant_for_owner(
  _owner_user_id   uuid,
  _company_name    text,
  _owner_full_name text default null,
  _slug            text default null,
  _trial_days      int  default 14
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
begin
  -- الحارس الوحيد هنا: مين بينادي. باقي الحراسات في النواة، ومش بنكرّرها.
  if not public.is_platform_admin(auth.uid()) then
=======
  if not public.is_platform_owner(auth.uid()) then
>>>>>>> theirs
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  if _owner_user_id is null then
    raise exception 'OWNER_REQUIRED: لازم مالك للشركة' using errcode = '22023';
  end if;

  -- السلَج المكرر بيترفض هنا، قبل النواة — عشان الرسالة تبقى واضحة للمستخدم.
  -- النواة وسلوك التسجيل العادي ما اتلمسوش.
  --
  -- قفل على السلَج نفسه: نداءين متزامنين بنفس السلَج بيتسلسلوا، فالتاني بيشوف
  -- صف الأول ويرفضه SLUG_TAKEN. من غير القفل ده النواة بتولّد سلَجًا بديل
  -- (while exists → -xxxx) فالاتنين بينجحوا بسلَجين مختلفين.
  if _slug is not null and btrim(_slug) <> '' then
    perform pg_advisory_xact_lock(hashtext('provision_slug:' || lower(btrim(_slug))));
  end if;

  if _slug is not null and btrim(_slug) <> ''
     and exists (select 1 from public.tenants t where lower(t.slug) = lower(btrim(_slug)))
  then
    raise exception 'SLUG_TAKEN: الاسم المختصر % مستخدم بالفعل لشركة تانية', btrim(_slug)
      using errcode = '23505';
  end if;

  return private.provision_tenant_core(
    _owner_user_id,
    _company_name,
    _owner_full_name,
    _slug,
    _trial_days
  );
end
$fn$;

revoke all on function public.platform_provision_tenant_for_owner(uuid, text, text, text, int)
  from public, anon;
grant execute on function public.platform_provision_tenant_for_owner(uuid, text, text, text, int)
  to authenticated;

comment on function public.platform_provision_tenant_for_owner(uuid, text, text, text, int) is
  'H02: غلاف للمنصة حول provision_tenant_core — المالك باراميتر، والحارس إن اللي بينادي مالك منصة.';

-- ---------------------------------------------------------------------
-- 2) مرشّحو المالك لحوار «شركة جديدة»
--
-- البريد في auth.users، وprofiles مفيهاش عمود بريد، وسياسة «الأدمن يشوف كل
-- الملفات» اتشالت في 20260425 — فمالك المنصة مش قادر يقرا الحسابات من العميل.
-- الدالة دي بتقرا الأسماء والبريد بصلاحية definer، وبترجّع بس اللي ينفع مالك:
-- بريد مؤكد، مش مالك منصة، ومش تابع لشركة (قيد «مستخدم واحد = شركة واحدة»).
-- ---------------------------------------------------------------------
create or replace function public.platform_owner_candidates(
  _q     text default null,
  _limit int  default 8
) returns table (
  id        uuid,
  full_name text,
  phone     text,
  email     text
)
language plpgsql
stable
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
begin
  if not public.is_platform_admin(auth.uid()) then
=======
  if not public.is_platform_owner(auth.uid()) then
>>>>>>> theirs
    raise exception 'Access denied: not a platform admin' using errcode = '42501';
  end if;

  return query
  select u.id,
         coalesce(p.full_name, '') as full_name,
         coalesce(p.phone, '')     as phone,
         u.email::text             as email
    from auth.users u
    left join public.profiles p on p.id = u.id
   where u.email_confirmed_at is not null
     and not exists (select 1 from public.user_tenants ut where ut.user_id = u.id)
     and not exists (select 1 from public.platform_admins pa
                      where pa.user_id = u.id and pa.is_active)
     and (
       coalesce(btrim(_q), '') = ''
       or u.email ilike '%' || btrim(_q) || '%'
       or coalesce(p.full_name, '') ilike '%' || btrim(_q) || '%'
       or coalesce(p.phone, '') like '%' || btrim(_q) || '%'
     )
   order by coalesce(nullif(p.full_name, ''), u.email::text)
   limit least(greatest(coalesce(_limit, 8), 1), 25);
end
$fn$;

revoke all on function public.platform_owner_candidates(text, int) from public, anon;
grant execute on function public.platform_owner_candidates(text, int) to authenticated;

comment on function public.platform_owner_candidates(text, int) is
  'H02: حسابات تنفع مالك لشركة جديدة — بريد مؤكد، مش مالك منصة، ومش تابع لشركة.';
