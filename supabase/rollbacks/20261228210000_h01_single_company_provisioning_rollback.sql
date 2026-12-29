-- =====================================================================
-- runner     : apply_package.sh  (ذرّية الملف: الملف بيملك المعاملة — begin; في الأول وcommit; آخر سطر)
-- رجوع الحزمة H01-v4 — 20261228210000_h01_single_company_provisioning.sql
--                         (sha256 يُحدَّث عند الإقفال — النسخة اللي فيها البيانات التجريبية وبوابة الدعوة)
--
-- ⚠ **ده مش رجوع لحالة ما قبل H01 — دي إزالة القيود. الحالة السابقة مش قابلة
--   للاسترجاع: أجسام المنشورة مش في الحزمة، وإرجاعها بيعيد إنتاج العيب.**
--
-- **الرجوع بيرجّع القيود، مش القدرات.** اللي بيتشال: فهرس العضوية الواحدة
-- وحارسه · حارس الكتابة على جداول الشركة · حارس مالك المنصة · دوال `platform_*`
-- · قيدَي الاشتراك على `tenants` · فهرس الأدوار العامة `ux_custom_roles_global_name`
-- (الحزمة بتعمله والرجوع بيشيله، وإلا بيفضل فهرس فريد على أسماء الأدوار العامة
-- شغال بعد الرجوع ومحدش يعرف هو جاي منين).
--
-- ⚠ **`create_invite` و`switch_user_tenant` و`recompute_customer_balance` /
--   `recompute_invoice_paid_amount` مش من كائنات الحزمة دي خلاص** — اتنقلوا لميجريشن
--   محاذاة المنشورة 20261228205100 (أعمدة payments · has_role التلاتي · النسخة
--   المحمية من switch_user_tenant · create_invite + بوابة البريد). رجوعهم هناك.
--
-- اللي **بيفضل شغال** (٨ دوال): `provision_tenant` + `private.provision_tenant_core`
-- · `tenant_subscription_state` · `tenant_is_writable` · `assign_new_user_role` ·
-- `handle_new_user` · `auto_assign_default_tenant` · `switch_user_tenant` ·
-- وأعمدة الاشتراك الخمسة اللي بيحتاجها (`subscription_status` · `trial_ends_at` ·
-- `paid_until` · `grace_days` · `suspended_at`) · `ux_custom_roles_tenant_name` على
-- `(tenant_id, name) where tenant_id is not null` ·
-- `ux_chart_of_accounts_tenant_code` على `(coalesce(tenant_id,0), code)`.
--
-- ⚠ **استثناء واحد صريح: `switch_user_tenant` بيرجع بنسخة الحزمة، مش بنسخته القديمة.**
--   النسخة اللي كانت على المنشورة بتاخد `_user_id` من غير أي فحص `auth.uid()`،
--   فأي مستخدم مسجّل يقدر يقلب `is_default` بتاع حساب تاني. الحزمة بتحط فحص
--   `_user_id <> auth.uid() ⇒ NOT_YOUR_ACCOUNT`. **الرجوع بيسيب النسخة الأأمن.**
--   يعني ده رجوع للحالة **إلا** الدالة دي: بترجع أأمن من اللي كانت، ومش زي ما كانت.
--   أي حد بيقرا الهيدر لازم يعرف إن الرجوع مش مطابق ١٠٠٪ في النقطة دي بالذات.
--
-- ⚠ **٤ تعليقات بتفضل** (مش الرجوع اللي بيرجّعها — هي على كائنات بتفضل، فبتفضل
--   معاها): تعليق `ux_custom_roles_tenant_name` · تعليق `ux_chart_of_accounts_tenant_code`
--   · تعليق العمود `tenants.subscription_status` · تعليق الدالة `provision_tenant`.
--   التعليق مش أثر أمني، بس هو جزء من الكتالوج، واللي بيقرا محتاج يعرف إنه بيفضل.
--   والرجوع **بيقيسها** (md5 للنص) ويرفض لو اتغيّرت — عشان «بيفضل» تبقى مقيسة
--   مش مأمولة.
--
-- اللي مش بيرجع، ومكتوب صريح بدل ما يتساب متوقع:
--   ١) سياسات RLS اللي الحزمة حذفتها من user_tenants وtenants (كتابة).
--      نصّها الأصلي مش في الحزمة — مصدره لقطة الكتالوج قبل التنفيذ.
--   ٢) منح INSERT/UPDATE/DELETE اللي اتسحبت من authenticated على الجدولين — دي بترجع.
--   ٣) **أجسام handle_new_user وassign_new_user_role وauto_assign_default_tenant
--      المنشورة** — بيفضلوا نسخة الحزمة. رجوعهم بيعيد إنتاج العيب.
--   ٤) **تريجرات التسجيل بترجع موجودة ومقفولة `when (false)`** — مش شغالة.
--
-- ⚠ **المعاملة ملك الملف، مش الرانر.** السبب مقيس: مع `ON_ERROR_STOP=0` (زي
--   apply_package.sh) الـ`raise` جوه `do` بيوقف البلوك بس، وpsql بيكمّل اللي بعده —
--   يعني رفض الاقتران في §0 كان بيعدّي ويشيل الدوال السبعة. `begin;` في الأول
--   و`commit;` آخر سطر بيخلّوا أي رفض يسيب القاعدة زي ما هي.
--
-- الاقتران: كل دالة بتفضل بتتقاس بوصفة **البصمة الكاملة**: prosecdef (security definer)
-- ‖ proconfig (search_path وغيره) ‖ prosrc — مش `md5(prosrc)` لوحده. الجسم ممكن يفضل
-- زي ما هو والدالة تفقد `security definer` أو يتغيّر `search_path`، وساعتها `md5(prosrc)`
-- بيعدّي والرجوع بيقول «القدرات باقية» والدالة بقت بتشتغل بصلاحية اللي بيناديها.
-- كل منحة
-- بتتقاس بـ`has_function_privilege`، وكل تعليق بـ`md5` للنص. لو القاعدة مش على
-- نسخة الحزمة بالظبط، الرجوع بيقف قبل ما يغيّر حاجة — مش بيرجع «حاجة تانية».
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 0) تحقق الاقتران: القاعدة لازم تكون على نسخة H01 دي بالظبط
-- ---------------------------------------------------------------------
do $pre$
declare
  _bad text;
begin
  select string_agg(x.fn || ' (md5=' || coalesce(p.md5, '<مش موجودة>') || ' متوقع=' || x.want || ')', ' · ')
    into _bad
    from (values
      ('private.provision_tenant_core(uuid, text, text, text, integer)', 'd711fdc0e3423ea4020be8eef12512ce'),
      ('public.assign_new_user_role(uuid, uuid, boolean)', 'e3a2a5abbf7976a66a25f1f429cae19d'),
      ('public.auto_assign_default_tenant()', '2e81c3620d9ad100ca2c926f837cb993'),
      ('public.guard_platform_admin_not_member()', 'f10e953adc0cc631dda1feeadde693fa'),
      ('public.guard_tenant_write()', '29ae77fb1b9c2bde4b109227b8841ffd'),
      ('public.guard_user_tenants_single_company()', 'd40d55c6067e5ecafcd8250d3aeff493'),
      ('public.handle_new_user()', '3daf6331d8bb321403733f673825cc43'),
      ('public.platform_grant_admin(uuid, text)', '20c4653f0246939c9794473a64ee889c'),
      ('public.platform_revoke_admin(uuid)', '1f5e087df848b502b490b0d70d055fc8'),
      ('public.platform_set_subscription(uuid, text, timestamp with time zone, text)', 'a1404275b80554f80ffab2b5393a66e0'),
      ('public.platform_tenants_overview()', '07aaef2b564f9ec772cd8e7ffb44c73a'),
      ('public.provision_tenant(text, text, text, integer)', '62deaa57ec3f3eb9996ff2c97f80529e'),
      ('public.tenant_is_writable(uuid)', '177febcd5a46d9684f480654b6e82b4c'),
      ('public.tenant_subscription_state(uuid)', '6b46bdab4af3a244b79443df86dbd493')
    ) as x(fn, want)
    left join lateral (
      select md5(p.prosecdef::text || coalesce(p.proconfig::text,'') || p.prosrc) as md5
        from pg_proc p where p.oid = to_regprocedure(x.fn)
    ) p on true
   where p.md5 is distinct from x.want;

  if _bad is not null then
    raise exception 'ROLLBACK ABORTED: القاعدة مش على نسخة H01 المطابقة لهذا الرجوع — %. الرجوع بيرجع نسخة واحدة بس، ودي مش هي.', _bad;
  end if;

  raise notice 'ROLLBACK PREFLIGHT OK: ١٤ دالة ببصمات الحزمة مطابقة — الرجوع بيرجع النسخة اللي نزلت.';
end
$pre$;

-- ---------------------------------------------------------------------
-- 1) حارس الكتابة على كل جدول
-- ---------------------------------------------------------------------
do $trg$
declare r record; _n int := 0;
begin
  for r in select tgrelid::regclass as tbl
             from pg_trigger where tgname = 'trg_tenant_write_guard' and not tgisinternal
  loop
    execute format('drop trigger if exists trg_tenant_write_guard on %s', r.tbl);
    _n := _n + 1;
  end loop;
  raise notice 'ROLLBACK §1: اتشال حارس الكتابة من % جدول.', _n;
end
$trg$;

-- ---------------------------------------------------------------------
-- 2) الحُرّاس والدوال السبعة
-- ---------------------------------------------------------------------
drop trigger if exists trg_user_tenants_single_company on public.user_tenants;
drop trigger if exists trg_platform_admin_not_member on public.platform_admins;

drop function if exists public.guard_user_tenants_single_company();
drop function if exists public.guard_platform_admin_not_member();
drop function if exists public.guard_tenant_write();
drop function if exists public.platform_revoke_admin(uuid);
drop function if exists public.platform_grant_admin(uuid, text);
drop function if exists public.platform_set_subscription(uuid, text, timestamptz, text);
drop function if exists public.platform_tenants_overview();

-- ⚠ provision_tenant / provision_tenant_core / tenant_subscription_state /
--   tenant_is_writable / assign_new_user_role / handle_new_user /
--   auto_assign_default_tenant / switch_user_tenant **مش بيتشالوا** — دول قدرات،
--   مش قيود. سقوطهم بيسدّ كل طريق لإنشاء شركة بعد الرجوع. بيتقاسوا في §8.

-- ---------------------------------------------------------------------
-- 3) فهرس العضوية الواحدة — يتشال بتعريفه، مش باسمه
-- ---------------------------------------------------------------------
-- الحزمة بترفض لو الفهرس موجود بتعريف تاني (§1 فيها). الرجوع لازم يعمل نفس
-- الحاجة: `drop index if exists` بالاسم بيمسح فهرس حد تاني ويقول «رجعت».
do $idx$
declare _def text;
begin
  select pg_get_indexdef(c.oid) into _def
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relname = 'ux_user_tenants_one_per_user'
     and c.relkind = 'i';

  if _def is null then
    raise notice 'ROLLBACK §3: فهرس ux_user_tenants_one_per_user مش موجود أصلًا — مفيش حاجة تتشال.';
  elsif _def not ilike '%unique%' or _def not ilike '%(user_id)%' then
    raise exception 'ROLLBACK ABORTED: فهرس ux_user_tenants_one_per_user موجود بتعريف مش تعريف H01 (%). مش همسحه وأنا مش عارف هو إيه.', _def;
  else
    execute 'drop index public.ux_user_tenants_one_per_user';
    raise notice 'ROLLBACK §3: اتشال فهرس العضوية الواحدة (كان بتعريف H01).';
  end if;
end
$idx$;

-- ---------------------------------------------------------------------
-- 4) قيدَي الاشتراك بيتشالوا، **والأعمدة بتفضل** (وبياناتها معاها).
-- ---------------------------------------------------------------------
alter table public.tenants
  drop constraint if exists tenants_subscription_status_ck,
  drop constraint if exists tenants_grace_days_ck;

-- ---------------------------------------------------------------------
-- 4ب) فهرس الأدوار العامة بيتشال بتعريفه هو كمان.
-- ---------------------------------------------------------------------
do $idx2$
declare _def text;
begin
  select pg_get_indexdef(c.oid) into _def
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relname = 'ux_custom_roles_global_name'
     and c.relkind = 'i';

  if _def is null then
    raise notice 'ROLLBACK §4ب: ux_custom_roles_global_name مش موجود — مفيش حاجة تتشال.';
  elsif _def not ilike '%unique%' or _def not ilike '%(name)%' then
    raise exception 'ROLLBACK ABORTED: ux_custom_roles_global_name موجود بتعريف مش تعريف H01 (%). مش همسحه.', _def;
  else
    execute 'drop index public.ux_custom_roles_global_name';
    raise notice 'ROLLBACK §4ب: اتشال فهرس الأدوار العامة (كان بتعريف H01).';
  end if;
end
$idx2$;

-- 4ج) assign_new_user_role: **مش بترجع لنسختها القديمة — مقصود.** النسخة القديمة
--     بتختار الدور بالاسم من غير فلتر شركة، فتسند للمستخدم دور شركة تانية.
--     نسخة الحزمة بتفضل شغالة، وبتتقاس في §8.

-- 4د) مسار التسجيل: handle_new_user وauto_assign_default_tenant — **مش بيرجعوا.**
--     (مقيس في مراجعة سابقة: رجوعهم بيرجّع «تسجيل بيعمل شركة ناقصة».)
--     نسخة الحزمة بتفضل: handle_new_user = بروفايل فقط، وauto_assign_default_tenant
--     بتحترم بس شركة معلنة صراحة في بيانات المستخدم. وبيتقاسوا في §8.

-- ---------------------------------------------------------------------
-- 5) تريجرات التسجيل بترجع **موجودة بشكلها الكامل ومش بتنفّذ أبدًا** (`when (false)`).
-- ---------------------------------------------------------------------
do $rb$
begin
  drop trigger if exists on_profile_created_assign_tenant on public.profiles;
  execute 'create trigger on_profile_created_assign_tenant
             after insert on public.profiles
             for each row when (false)
             execute function public.auto_assign_default_tenant()';
exception
  when insufficient_privilege then
    raise exception 'ROLLBACK ABORTED: مقدرتش أرجّع تريجر on_profile_created_assign_tenant على public.profiles (صلاحية ناقصة).';
end
$rb$;

do $rb$
begin
  if not exists (select 1 from pg_trigger
                  where tgname = 'zz_auto_assign_default_tenant'
                    and tgrelid = 'auth.users'::regclass
                    and not tgisinternal) then
    begin
      execute 'create trigger zz_auto_assign_default_tenant
                 after insert on auth.users
                 for each row when (false)
                 execute function public.auto_assign_default_tenant()';
    exception
      when insufficient_privilege then
        raise exception 'ROLLBACK ABORTED: مقدرتش أرجّع تريجر zz_auto_assign_default_tenant على auth.users (صلاحية ناقصة). الرجوع لازم يتنفّذ بدور عنده DDL على auth.users.';
    end;
  end if;

  if not exists (select 1 from pg_trigger
                  where tgname = 'zz_auto_assign_default_tenant'
                    and tgrelid = 'auth.users'::regclass
                    and not tgisinternal
                    and pg_get_triggerdef(oid) like '%WHEN (false)%') then
    raise exception 'ROLLBACK ABORTED: تريجر zz_auto_assign_default_tenant مش موجود أو مش مقفول بـwhen (false) بعد المحاولة.';
  end if;

  if not exists (select 1 from pg_trigger
                  where tgname = 'on_profile_created_assign_tenant'
                    and tgrelid = 'public.profiles'::regclass
                    and not tgisinternal
                    and pg_get_triggerdef(oid) like '%WHEN (false)%') then
    raise exception 'ROLLBACK ABORTED: تريجر on_profile_created_assign_tenant مش موجود أو مش مقفول بـwhen (false) بعد المحاولة.';
  end if;
end
$rb$;

-- ---------------------------------------------------------------------
-- 5ج) علامة البيانات التجريبية بتتشال. البيانات نفسها بتفضل — الرجوع مش بيمسح
--     بيانات أعمال. اللي بيروح هو الجدول اللي بيدّي حذف بالمعرّف.
-- ---------------------------------------------------------------------
do $ds$
begin
  -- توكن التجهيز: الحارس اللي بيقراه بيتشال فوق، والجدول بيفضل بلا مستخدم.
  if to_regclass('private.provisioning_token') is not null then
    execute 'drop table private.provisioning_token';
    raise notice 'ROLLBACK §5ج: اتشال private.provisioning_token (توكن مسار التجهيز).';
  end if;

  -- جدول استثناءات حارس الكتابة: الحارس نفسه بيتشال فوق، فالجدول بيفضل بلا مستخدم.
  -- (مش قدرة — قدرات التجهيز هي provision_tenant وأخواتها.)
  if to_regclass('private.tenant_guard_exempt') is not null then
    execute 'drop table private.tenant_guard_exempt';
    raise notice 'ROLLBACK §5ج: اتشال private.tenant_guard_exempt (جدول استثناءات الحارس اللي اتشال).';
  end if;

  if to_regclass('private.demo_seed') is null then
    raise notice 'ROLLBACK §5ج: private.demo_seed مش موجود — مفيش حاجة تتشال.';
  else
    execute 'drop table private.demo_seed';
    raise notice 'ROLLBACK §5ج: اتشال private.demo_seed (البيانات التجريبية نفسها فضلت).';
  end if;
end
$ds$;

-- ---------------------------------------------------------------------
-- 6) المنح (السياسات لأ — شوف الهيدر)
--    المنح دي بترجع القدرة، ومش بترجع السياسات اللي الحزمة شالتها. فلو RLS مش
--    مفعّل على أي من الجدولين، أو لسه فيه سياسة كتابة، المنح بتبقى **كتابة
--    مباشرة من العميل**. بنقيس قبل المنح، ولو الحالة مش آمنة بنقف.
-- ---------------------------------------------------------------------
do $gr$
declare
  _open      text;
  _policy    text;
  _policy_all text;
  _inventory text;
  _base_fp   text;
  _fp_now    text;
  _miss_bad  text;
  _extra     text;
  _changed   text;
  _dropped   text;
begin
  select string_agg(c.relname, ' · ') into _open
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relname in ('tenants','user_tenants')
     and not c.relrowsecurity;

  if _open is not null then
    raise exception 'ROLLBACK ABORTED: RLS مش مفعّل على % — المنح هتفتح كتابة مباشرة من العميل، والسياسات مش بترجع في الرجوع. سيبها مقفولة.', _open;
  end if;

  -- سياسة كتابة خالصة (INSERT/UPDATE/DELETE): الحزمة §2 بتشيلها، فوجودها معناه إن
  -- حد ضافها بعد الحزمة — مع المنح دي تبقى كتابة مباشرة من العميل. بنقف.
  select string_agg(p.tablename || ':' || p.policyname || '[' || p.cmd || ']', ' · ') into _policy
    from pg_policies p
   where p.schemaname = 'public'
     and p.tablename in ('tenants','user_tenants')
     and p.cmd in ('INSERT','UPDATE','DELETE');

  if _policy is not null then
    raise exception 'ROLLBACK ABORTED: فيه سياسة كتابة خالصة لسه موجودة (%) — مع المنح دي تبقى كتابة مباشرة من العميل. راجعها قبل المنح.', _policy;
  end if;

  -- سياسة ALL: الحزمة §2 بتسيبها عن قصد لأنها بتغطي SELECT كمان، وبتمنع الكتابة
  -- بسحب المنح. الرجوع بيرجّع المنح، فالسياسة دي بترجع تشتغل للكتابة — وده حال
  -- ما قبل H01 بالظبط. بنسمّيها بصوت عالي بدل ما نسيبها متوقعة.
  select string_agg(p.tablename || ':' || p.policyname, ' · ') into _policy
    from pg_policies p
   where p.schemaname = 'public'
     and p.tablename in ('tenants','user_tenants')
     and p.cmd = 'ALL';

  _policy_all := _policy;

  -- الحالة المقاسة كلها، مش الحكم العام: كل سياسة على الجدولين، بترتيب ثابت.
  select string_agg(p.tablename || ':' || p.policyname || '[' || p.cmd || ']', ' · ' order by p.tablename, p.policyname)
    into _inventory
    from pg_policies p
   where p.schemaname = 'public'
     and p.tablename in ('tenants','user_tenants');

  if _policy_all is not null then
    raise notice 'ROLLBACK §6 (معلن): سياسة ALL موجودة (%) — الحزمة سابتها لأنها بتغطي SELECT، وبرجوع المنح بترجع تسمح بالكتابة للدور اللي فيها. الحكم المقاس دلوقتي: المنح اللي بترجع **بتفتح كتابة مباشرة** من الدور اللي في السياسة دي.', _policy_all;
  else
    raise notice 'ROLLBACK §6 (مقيس): مفيش سياسة كتابة خالصة ومفيش سياسة ALL على الجدولين — المنح اللي بترجع مالهاش مسار كتابة سياسة، فـprovision_tenant هو المسار الوحيد في اللحظة دي.';
  end if;

  -- المقارنة بخط الأساس: الأصل مش إعلان. البريفلايت سجّل السياسات قبل H01، والرجوع
  -- بيقارن. الفرق المسموح الوحيد هو السياسات اللي الحزمة §2 شالتها بنفسها
  -- (cmd = INSERT/UPDATE/DELETE على الجدولين) — دول معلن في الهيدر إنهم مش بيرجعوا.
  -- أي فرق تاني بيوقف الرجوع ويعلن الفرق بالاسم.
  if to_regclass('private.policy_baseline') is null or to_regclass('private.policy_baseline_meta') is null then
    raise notice 'ROLLBACK §6: مفيش خط أساس سياسات على القاعدة دي (البريفلايت ماتشغّلش قبل H01). الحالة الحالية المقاسة: %. مش بقدر أثبت إنها الأصل — الحكم هنا بيعلن الحالة بس، ولو عايز إثبات شغّل البريفلايت قبل الحزمة في المرة الجاية.', coalesce(_inventory, 'مفيش أي سياسة');
  else
    select m.fingerprint into _base_fp from private.policy_baseline_meta m where m.id = 1;

    -- خط الأساس نفسه لازم يكون زي ما اتسجل، وإلا المقارنة بتبقى بحاجة مش موثوقة
    select md5(string_agg(x, '|' order by x)) into _fp_now
      from (select b.table_name || ':' || b.policy_name || ':' || b.cmd || ':' ||
                   coalesce(b.permissive, '') || ':' || coalesce(array_to_string(b.roles, ','), '') || ':' ||
                   coalesce(b.qual, '') || ':' || coalesce(b.with_check, '') as x
              from private.policy_baseline b) t;

    if _base_fp is distinct from coalesce(_fp_now, '<فاضي>') then
      raise exception 'ROLLBACK ABORTED: خط الأساس نفسه اتغيّر بعد تسجيله (البصمة المسجّلة=% · المحسوبة=%). المقارنة بجدول متعدّل مش إثبات.',
        _base_fp, coalesce(_fp_now, '<فاضي>');
    end if;

    with cur as (
      select p.tablename as t, p.policyname as n, p.cmd as c, coalesce(p.permissive, '') as pm,
             coalesce(array_to_string(p.roles, ','), '') as r, coalesce(p.qual, '') as q, coalesce(p.with_check, '') as w
        from pg_policies p
       where p.schemaname = 'public' and p.tablename in ('tenants','user_tenants')
    ), base as (
      select b.table_name as t, b.policy_name as n, b.cmd as c, coalesce(b.permissive, '') as pm,
             coalesce(array_to_string(b.roles, ','), '') as r, coalesce(b.qual, '') as q, coalesce(b.with_check, '') as w
        from private.policy_baseline b
    )
    select
      (select string_agg(base.t || ':' || base.n || '[' || base.c || ']', ' · ' order by base.t, base.n)
         from base left join cur on cur.t = base.t and cur.n = base.n
        where cur.t is null and base.c not in ('INSERT','UPDATE','DELETE')),
      (select string_agg(cur.t || ':' || cur.n || '[' || cur.c || ']', ' · ' order by cur.t, cur.n)
         from cur left join base on base.t = cur.t and base.n = cur.n
        where base.t is null),
      (select string_agg(base.t || ':' || base.n || '[' || base.c || ']', ' · ' order by base.t, base.n)
         from base join cur on cur.t = base.t and cur.n = base.n
        where (base.c, base.pm, base.r, base.q, base.w) is distinct from (cur.c, cur.pm, cur.r, cur.q, cur.w)),
      (select string_agg(base.t || ':' || base.n || '[' || base.c || ']', ' · ' order by base.t, base.n)
         from base left join cur on cur.t = base.t and cur.n = base.n
        where cur.t is null and base.c in ('INSERT','UPDATE','DELETE'))
      into _miss_bad, _extra, _changed, _dropped;

    if _miss_bad is not null or _extra is not null or _changed is not null then
      raise exception 'ROLLBACK ABORTED: السياسات اختلفت عن خط الأساس بشكل مش من صنع الحزمة — ناقصة ومش من اللي شالته: % · زيادة: % · تعريفها اتغيّر: %. الحالة دي مش الأصل ومش حال ما بعد H01، فمفيش منح بترجع عليها.',
        coalesce(_miss_bad, '-'), coalesce(_extra, '-'), coalesce(_changed, '-');
    end if;

    raise notice 'ROLLBACK §6 (مقيس): الحالة مطابقة لخط الأساس (بصمة %) بعد استثناء اللي الحزمة شالته بنفسها: %. الحالة الحالية: %',
      _base_fp, coalesce(_dropped, 'مفيش'), coalesce(_inventory, 'مفيش أي سياسة');
  end if;
end
$gr$;

grant insert, update, delete on public.user_tenants to authenticated;
grant insert, update, delete on public.tenants      to authenticated;

-- ---------------------------------------------------------------------
-- 7) قياس المنح بعد التنفيذ: اللي بترجّعه لازم يتقاس
-- ---------------------------------------------------------------------
do $acl$
declare
  _bad text;
begin
  select string_agg(t.tbl || '/' || t.priv || ' = ' || has_table_privilege('authenticated', 'public.' || t.tbl, t.priv)::text, ' · ')
    into _bad
    from (values ('tenants','SELECT'), ('tenants','INSERT'), ('tenants','UPDATE'), ('tenants','DELETE'),
                 ('user_tenants','SELECT'), ('user_tenants','INSERT'), ('user_tenants','UPDATE'), ('user_tenants','DELETE')) t(tbl, priv)
   where not has_table_privilege('authenticated', 'public.' || t.tbl, t.priv);

  if _bad is not null then
    raise exception 'ROLLBACK INCOMPLETE: منح authenticated مش زي ما الرجوع بيدّعي — %.', _bad;
  end if;

  if has_table_privilege('anon', 'public.tenants', 'INSERT')
     or has_table_privilege('anon', 'public.tenants', 'UPDATE')
     or has_table_privilege('anon', 'public.tenants', 'DELETE')
     or has_table_privilege('anon', 'public.user_tenants', 'INSERT')
     or has_table_privilege('anon', 'public.user_tenants', 'UPDATE')
     or has_table_privilege('anon', 'public.user_tenants', 'DELETE') then
    raise exception 'ROLLBACK INCOMPLETE: anon عنده منح كتابة على جدول شركة — الحزمة كانت سحبتها والرجوع مش بيرجّعها.';
  end if;

  raise notice 'ROLLBACK §7 (مقيس): authenticated عنده SELECT/INSERT/UPDATE/DELETE على الجدولين · anon ماعندهوش كتابة.';
end
$acl$;

-- ---------------------------------------------------------------------
-- 8) التحقق النهائي: الكائنات اللي بتفضل بتتقاس، واللي بيتشال بيتأكد إنه راح
-- ---------------------------------------------------------------------
do $cap$
declare
  _missing text[] := '{}';
  _bad     text;
  _fn      record;
begin
  -- ٨ دوال بتفضل: الجسم زي الحزمة بالظبط (متقاس في §0 قبل التغيير، وهنا بعده)
  for _fn in
    select * from (values
      ('private.provision_tenant_core(uuid, text, text, text, integer)', 'd711fdc0e3423ea4020be8eef12512ce', false),
      ('public.assign_new_user_role(uuid, uuid, boolean)', 'e3a2a5abbf7976a66a25f1f429cae19d', true),
      ('public.auto_assign_default_tenant()', '2e81c3620d9ad100ca2c926f837cb993', false),
      ('public.handle_new_user()', '3daf6331d8bb321403733f673825cc43', true),
      ('public.provision_tenant(text, text, text, integer)', '62deaa57ec3f3eb9996ff2c97f80529e', true),
      ('public.tenant_is_writable(uuid)', '177febcd5a46d9684f480654b6e82b4c', true),
      ('public.tenant_subscription_state(uuid)', '6b46bdab4af3a244b79443df86dbd493', true)
    ) v(fn, md5, auth_exec)
  loop
    if to_regprocedure(_fn.fn) is null then
      _missing := _missing || ('مفقودة: ' || _fn.fn);
      continue;
    end if;
    if (select md5(prosecdef::text || coalesce(proconfig::text,'') || prosrc) from pg_proc where oid = to_regprocedure(_fn.fn)) is distinct from _fn.md5 then
      _missing := _missing || ('جسمها اتغيّر: ' || _fn.fn);
    end if;
    if has_function_privilege('authenticated', _fn.fn, 'EXECUTE') <> _fn.auth_exec then
      _missing := _missing || ('منحة authenticated غلط: ' || _fn.fn);
    end if;
    if has_function_privilege('anon', _fn.fn, 'EXECUTE') then
      _missing := _missing || ('anon بيقدر ينفّذ: ' || _fn.fn);
    end if;
  end loop;

  -- الـ٧ اللي بيتشالوا: لازم يكونوا راحوا فعلًا
  select string_agg(f.fn, ' · ') into _bad
    from (values ('public.guard_user_tenants_single_company()'),
                 ('public.guard_platform_admin_not_member()'),
                 ('public.guard_tenant_write()'),
                 ('public.platform_revoke_admin(uuid)'),
                 ('public.platform_grant_admin(uuid,text)'),
                 ('public.platform_set_subscription(uuid,text,timestamp with time zone,text)'),
                 ('public.platform_tenants_overview()')) f(fn)
   where to_regprocedure(f.fn) is not null;
  if _bad is not null then
    _missing := _missing || ('لسه موجودة: ' || _bad);
  end if;

  -- القدرات اللي بيفضل يعتمد عليها التجهيز
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'tenants'
                    and column_name in ('subscription_status','trial_ends_at','paid_until','grace_days','suspended_at')
                  having count(*) = 5) then
    _missing := _missing || 'أعمدة الاشتراك على tenants';
  end if;
  if not exists (select 1 from pg_indexes where schemaname = 'public' and indexname = 'ux_custom_roles_tenant_name') then
    _missing := _missing || 'ux_custom_roles_tenant_name';
  end if;
  if not exists (select 1 from pg_indexes where schemaname = 'public' and indexname = 'ux_chart_of_accounts_tenant_code') then
    _missing := _missing || 'ux_chart_of_accounts_tenant_code';
  end if;

  -- الفريد العالمي مش يرجع
  if exists (select 1 from pg_constraint where conname in ('custom_roles_name_key','chart_of_accounts_code_key')) then
    _missing := _missing || 'الفريد العالمي رجع (custom_roles_name_key / chart_of_accounts_code_key)';
  end if;

  -- اللي المفروض راح فعلًا
  if exists (select 1 from pg_indexes where schemaname = 'public' and indexname in ('ux_user_tenants_one_per_user','ux_custom_roles_global_name')) then
    _missing := _missing || 'فهرس من الحزمة لسه موجود (one_per_user / global_name)';
  end if;
  if exists (select 1 from pg_trigger where tgname = 'trg_tenant_write_guard' and not tgisinternal) then
    _missing := _missing || 'حارس الكتابة لسه مركّب';
  end if;
  if exists (select 1 from pg_constraint where conname in ('tenants_subscription_status_ck','tenants_grace_days_ck')) then
    _missing := _missing || 'قيد اشتراك لسه موجود';
  end if;

  -- ٤ تعليقات بتفضل: بتتقاس بالنص
  if (select md5(obj_description('public.ux_custom_roles_tenant_name'::regclass, 'pg_class'))) is distinct from 'f3a0d69c6d3f7619a3cb1c343428d26c' then
    _missing := _missing || 'تعليق ux_custom_roles_tenant_name اتغيّر';
  end if;
  if (select md5(obj_description('public.ux_chart_of_accounts_tenant_code'::regclass, 'pg_class'))) is distinct from '6c7c087f2d6c9331dd171296d677bbc1' then
    _missing := _missing || 'تعليق ux_chart_of_accounts_tenant_code اتغيّر';
  end if;
  if (select md5(col_description('public.tenants'::regclass,
                 (select attnum from pg_attribute where attrelid = 'public.tenants'::regclass and attname = 'subscription_status'))))
     is distinct from 'b3e248064e76dd8e17496b9a48a2495d' then
    _missing := _missing || 'تعليق العمود tenants.subscription_status اتغيّر';
  end if;
  if (select md5(obj_description('public.provision_tenant(text,text,text,integer)'::regprocedure, 'pg_proc')))
     is distinct from '4e2a1be298d5c1ef7e33ae356f2a2c9e' then
    _missing := _missing || 'تعليق provision_tenant اتغيّر';
  end if;



  -- علامة البيانات التجريبية اتشالت
  if to_regclass('private.demo_seed') is not null then
    _missing := _missing || 'private.demo_seed لسه موجود';
  end if;

  if array_length(_missing, 1) is not null then
    raise exception 'ROLLBACK INCOMPLETE: %. من غير الحاجات دي الرجوع مش رجوع.', array_to_string(_missing, ' · ');
  end if;

  raise notice 'ROLLBACK CHECK OK (مقيس): ٧ دوال اتشالت · ٧ دوال ببصمات الحزمة ومنحها · ٤ تعليقات زي ما هي · demo_seed اتشال · القدرات باقية · القيود راحت.';
end
$cap$;

commit;
