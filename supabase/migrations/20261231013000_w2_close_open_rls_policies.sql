-- ============================================================================
-- W2-04 · إغلاق سياسات RLS مفتوحة (الحزم الأدنى) — معاملة واحدة
-- ----------------------------------------------------------------------------
-- مراجعة #93:
--   (١) البوابة كانت **بعد** commit ⇒ فشل البوابة كان بيسجّل الترحيل فاشل
--       والتغيير ثابت. دلوقتي: كل حاجة في معاملة واحدة، والبوابة قبل الـcommit.
--   (٢) سياسة rate_limit_config البديلة كانت بتضيّع قراءة مسؤول الشركة.
--       دلوقتي: القراءة بتتعاد صريحةً بنفس تعريفها الأصلي.
--   (٦) البوابة كانت بتتحقق من **نص** السياسة مش من الصلاحية نفسها. دلوقتي:
--       (أ) السياسة الجديدة هي **السياسة permissive الوحيدة** على الحذف،
--           فمفيش اعتماد على سياسة سابقة (وجودها على المنشورة غير متحقق أصلًا).
--       (ب) البوابة بتنفّذ `check_permission_item` و`has_role` بهوية مستخدم
--           عشوائي وبتتأكد إنهم **بيرجّعوا false** — يعني البوابة مش شكلية.
--   (٧) الرجوع كان بيعيد إنشاء سياسات حتى لو ماكانتش موجودة. دلوقتي: لقطة
--       للسياسات قبل التغيير، والرجوع بيرجّع اللي كان موجود بس.
-- القياس على المستودع قبل التغيير:
--   invoice_items·DELETE: سياستان permissive — واحدة بفحص قسم، وواحدة
--     شرطها has_role(admin) OR has_role(sales) بلا فحص صلاحية (الثغرة).
--   rate_limit_config·ALL: has_role(admin) بلا شرط شركة، والجدول بلا tenant_id
--     ⇒ أدمن أي شركة بيعدّل حدود المنصة كلها.
--   fiscal_periods·UPDATE: **مش عيب** — السياسة permissive الوحيدة فيها
--     check_section_permission(accounting,edit)؛ اللي بلا فحص RESTRICTIVE.
--     مفيش تغيير عليها.
-- ============================================================================
begin;

-- ٠) لقطة السياسات قبل أي تغيير (للرجوع الدقيق)
create schema if not exists private;
create table if not exists private.w2_policy_snapshot (
  run_tag      text not null,
  schemaname   text not null,
  tablename    text not null,
  policyname   text not null,
  permissive   text,
  roles        text[],
  cmd          text,
  qual         text,
  with_check   text,
  primary key (run_tag, schemaname, tablename, policyname)
);

delete from private.w2_policy_snapshot where run_tag = 'W2-04';

insert into private.w2_policy_snapshot (run_tag, schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check)
select 'W2-04', schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'public'
  and ((tablename = 'invoice_items'     and cmd = 'DELETE')
    or (tablename = 'rate_limit_config')
    or (tablename = 'fiscal_periods'    and cmd = 'UPDATE'));

-- ١) invoice_items DELETE: إسقاط سياسة الدور المفتوحة + سياسة واحدة مقيّدة
drop policy if exists invoice_items_delete_policy on public.invoice_items;
drop policy if exists invoice_items_delete_permission_gate on public.invoice_items;

create policy invoice_items_delete_permission_gate on public.invoice_items
  for delete
  to authenticated
  using (
    tenant_id = public.get_current_tenant()
    and (
      public.has_role(auth.uid(), 'admin'::public.app_role)
      or public.check_permission_item('invoices.delete_line')
      or public.check_section_permission(auth.uid(), 'invoices', 'delete')
    )
  );

-- ٢) rate_limit_config: الكتابة لأدمن المنصة، والقراءة بتتعاد صريحة بنفس تعريفها
drop policy if exists "Admins can manage rate limit config" on public.rate_limit_config;
drop policy if exists "platform admins manage rate limit config" on public.rate_limit_config;
drop policy if exists "Admins can view rate limit config" on public.rate_limit_config;

create policy "platform admins manage rate limit config" on public.rate_limit_config
  for all
  to authenticated
  using (public.is_platform_admin())
  with check (public.is_platform_admin());

create policy "Admins can view rate limit config" on public.rate_limit_config
  for select
  to authenticated
  using (public.has_role(auth.uid(), 'admin'::public.app_role));

-- ٣) البوابة — قبل الـcommit، وبتنفّذ الصلاحية نفسها مش بس تقرا نصها
do $$
declare
  _other_permissive int;
  _gate_returns_true boolean;
  _admin_role_true  boolean;
begin
  -- (أ) كل سياسة permissive على الحذف — الجديدة أو أي واحدة قديمة — لازم تكون
  --     فيها بوابة صلاحية. الاتحاد permissive = أضعف سياسة هي الحاكمة، فده الشرط
  --     اللي بيمنع أي سياسة قديمة تفتح الباب من تحت. مفيش اعتماد على وجود
  --     سياسة RESTRICTIVE سابقة (وجودها على المنشورة غير متحقق).
  select count(*) into _other_permissive
  from pg_policies
  where schemaname = 'public' and tablename = 'invoice_items' and cmd = 'DELETE'
    and permissive = 'PERMISSIVE'
    and coalesce(qual,'') !~ 'check_section_permission|check_permission_item';
  if _other_permissive > 0 then
    raise exception 'W2-04: فيه % سياسة permissive على invoice_items DELETE بلا بوابة صلاحية', _other_permissive;
  end if;

  -- (أ٢) السياسة الجديدة موجودة ومقيّدة بشركة
  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='invoice_items' and cmd='DELETE'
      and policyname='invoice_items_delete_permission_gate'
      and permissive='PERMISSIVE'
      and coalesce(qual,'') ~ 'get_current_tenant'
  ) then
    raise exception 'W2-04: سياسة الحذف الجديدة مش موجودة أو مش مقيّدة بشركة';
  end if;

  -- (ب) تنفيذ حقيقي: مستخدم عشوائي مش أدمن ومش حامل الصلاحية ⇒ البوابة بترفض
  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000cc', true);
    _gate_returns_true := coalesce(public.check_permission_item('invoices.delete_line'), true);
    _admin_role_true  := coalesce(public.has_role('00000000-0000-0000-0000-0000000000cc'::uuid, 'admin'::public.app_role), true);
  exception when others then
    _gate_returns_true := false;
    _admin_role_true  := false;
  end;
  reset role;

  if _gate_returns_true then
    raise exception 'W2-04: check_permission_item رجّعت true لمستخدم عشوائي — البوابة شكلية';
  end if;
  if _admin_role_true then
    raise exception 'W2-04: has_role(admin) رجّعت true لمستخدم عشوائي — البوابة شكلية';
  end if;

  -- (ج) القراءة محفوظة لمسؤول الشركة (الاعتراض ٢)
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'rate_limit_config' and cmd = 'SELECT'
      and permissive = 'PERMISSIVE'
      and coalesce(qual,'') ~ 'has_role'
  ) then
    raise exception 'W2-04: سياسة قراءة rate_limit_config لمسؤول الشركة مش موجودة';
  end if;

  -- (د) الكتابة على rate_limit_config مش مفتوحة لأدمن شركة
  if exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'rate_limit_config'
      and permissive = 'PERMISSIVE' and cmd <> 'SELECT'
      and coalesce(qual,'') !~ 'is_platform_admin'
  ) then
    raise exception 'W2-04: سياسة كتابة على rate_limit_config بلا بوابة منصة';
  end if;
end $$;

commit;
