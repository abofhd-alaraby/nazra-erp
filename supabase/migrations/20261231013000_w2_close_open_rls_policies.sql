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
revoke all on private.w2_policy_snapshot from public, anon, authenticated;

-- (مراجعة #93، البند ٢) خط أساس غير قابل للاستبدال: إعادة تطبيق الحزمة على قاعدة
-- فيها لقطة لنفس التشغيل = خطأ صريح، مش مسح وإعادة كتابة فوق الأساس.
do $$
begin
  if exists (select 1 from private.w2_policy_snapshot where run_tag = 'W2-04') then
    raise exception 'W2-04: اللقطة موجودة بالفعل في private.w2_policy_snapshot — مش هكتب فوق الأساس';
  end if;
end $$;

-- اللقطة بتغطي **بالظبط** مجموعة التغيير: كل سياسة بينشأها أو يشيلها الملف.
-- (مراجعة الدورة الثانية — اعتراض ٤: اللي بيتاخد لازم يساوي اللي بيتغيّر.)
create temp table if not exists _w2_policy_change_set on commit drop as
select * from (values
  ('invoice_items',     'invoice_items_delete_policy'),
  ('invoice_items',     'invoice_items_delete_permission_gate'),
  ('rate_limit_config', 'Admins can manage rate limit config'),
  ('rate_limit_config', 'platform admins manage rate limit config'),
  ('rate_limit_config', 'Admins can view rate limit config')
) v(tablename, policyname);

insert into private.w2_policy_snapshot (run_tag, schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check)
select 'W2-04', p.schemaname, p.tablename, p.policyname, p.permissive, p.roles, p.cmd, p.qual, p.with_check
from pg_policies p
join _w2_policy_change_set c on c.tablename = p.tablename and c.policyname = p.policyname
where p.schemaname = 'public';

-- (مراجعة #93، البند ٢) سياسة مش موجودة قبل الحزمة = صف صريح بـexisted=false،
-- فالتراجع يعرف يشيلها بدل ما يفتكر إن مفيش سجل وجود.
alter table private.w2_policy_snapshot add column if not exists existed boolean not null default true;

insert into private.w2_policy_snapshot (run_tag, schemaname, tablename, policyname, existed)
select 'W2-04', 'public', c.tablename, c.policyname, false
from _w2_policy_change_set c
where not exists (select 1 from pg_policies p
                   where p.schemaname = 'public' and p.tablename = c.tablename and p.policyname = c.policyname);

do $$
declare _n int;
begin
  select count(*) into _n from private.w2_policy_snapshot where run_tag = 'W2-04';
  if _n <> 5 then
    raise exception 'W2-04: سجل ناقص — % صف بدل ٥ لسياسات مجموعة التغيير', _n;
  end if;
end $$;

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

  -- (ب) تنفيذ حقيقي: مستخدم عشوائي مش أدمن ومش حامل الصلاحية ⇒ البوابة بترفض.
  --     **رفض الصلاحية ≠ فشل التنفيذ:** أي خطأ غير متوقّع بيفشل الملف،
  --     عشان ما نعدّش «مقدرتش أقيس» على إنه «البوابة شغالة».
  -- شرط مسبق: الدالتين نفسهم قابلين للتنفيذ — عشان ما نخلطش «الدالة مش متاحة»
  -- مع «البوابة رفضت».
  if not has_function_privilege('authenticated', 'public.check_permission_item(text)', 'EXECUTE')
     or not has_function_privilege('authenticated', 'public.has_role(uuid,public.app_role)', 'EXECUTE') then
    raise exception 'W2-04: دالة الفحص نفسها مش متاحة للمستخدم — الفحص مش مقيس';
  end if;

  begin
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000cc', true);
    _gate_returns_true := coalesce(public.check_permission_item('invoices.delete_line'), true);
    _admin_role_true  := coalesce(public.has_role('00000000-0000-0000-0000-0000000000cc'::uuid, 'admin'::public.app_role), true);
  exception
    when insufficient_privilege then
      -- 42501 = النظام رفض العملية (بوابة أو صلاحية). ده **رفض**، مش فشل قياس.
      reset role;
      _gate_returns_true := false;
      _admin_role_true  := false;
    when others then
      reset role;
      raise exception 'W2-04: تعذّر قياس البوابة (%) — الفحص مش مقيس', sqlerrm;
  end;
  reset role;

  -- (ب٢) اللقطة = مجموعة التغيير بالظبط
  if exists (
    select 1 from private.w2_policy_snapshot s
    where s.run_tag = 'W2-04'
      and not exists (select 1 from _w2_policy_change_set c
                       where c.tablename = s.tablename and c.policyname = s.policyname)
  ) then
    raise exception 'W2-04: لقطة السياسات فيها صفوف برّه مجموعة التغيير';
  end if;

  if _gate_returns_true then
    raise exception 'W2-04: check_permission_item رجّعت true لمستخدم عشوائي — البوابة شكلية';
  end if;
  if _admin_role_true then
    raise exception 'W2-04: has_role(admin) رجّعت true لمستخدم عشوائي — البوابة شكلية';
  end if;

  -- (ب٣) تحكم موجب حقيقي ونتيجة مقصودة (مراجعة #93، اعتراض ١١): البوابة هنا
  --      بتقيس **شكل** السياسة فقط. الموجب الحقيقي على بيانات فعلية موجود في
  --      scripts/w2-behaviour-tests.sh — T41a (أدمن شرعي بيحذف بند في شركته ⇒ ١ صف)،
  --      T41b (عضو شركة تانية ⇒ ٠ صف)، T41c (الصف باقي). محاولة بناء الموجب داخل
  --      الترحيل نفسه بتفشل بـACCOUNT_INACTIVE (سياق الجلسة جوه البلوك)، فالمقاس
  --      في مكانه الصحيح: السويت اللي بيشتغل على بيانات الاختبار.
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
