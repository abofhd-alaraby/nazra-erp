-- =====================================================================
-- رجوع الحزمة H01-v1 — 20261228210000_h01_single_company_provisioning.sql
--
-- ⚠ **ده مش رجوع لحالة ما قبل H01 — دي إزالة القيود. الحالة السابقة مش قابلة
--   للاسترجاع: أجسام المنشورة مش في الحزمة، وإرجاعها بيعيد إنتاج العيب.**
--
-- **الرجوع بيرجّع القيود، مش القدرات.** اللي بيتشال: فهرس العضوية الواحدة
-- وحارسه · حارس الكتابة على جداول الشركة · حارس مالك المنصة · دوال `platform_*`
-- · قيدَي الاشتراك على `tenants` · **فهرس الأدوار العامة
-- `ux_custom_roles_global_name`** (الحزمة بتعمله والرجوع بيشيله، وإلا بيفضل فهرس
-- فريد على أسماء الأدوار العامة شغال بعد الرجوع ومحدش يعرف هو جاي منين).
-- اللي **بيفضل شغال**: `provision_tenant` + `private.provision_tenant_core` ·
-- أعمدة الاشتراك اللي بيحتاجها · `ux_custom_roles_tenant_name` على
-- `(tenant_id, name) where tenant_id is not null` ·
-- `ux_chart_of_accounts_tenant_code` على `(coalesce(tenant_id,0), code)` · دالتا الحالة.
--
-- السبب: لو القدرات سقطت مع القيود، مفيش أي طريقة لإنشاء شركة — `provision_tenant`
-- مسقوطة، و`handle_new_user` بروفايل فقط، والتريجران مقفولين، والفريد العالمي
-- بيرفض أول دور لشركة تانية. يعني تحويل عطل جزئي لعطل كامل في اللحظة اللي الناس
-- فيها مستعجلة. **الاختبار:** بعد الرجوع، مستخدم جديد → `provision_tenant` →
-- شركة كاملة (٣١ حساب · ٦ أدوار · فترة · مفاتيح ترحيل).
--
-- اللي مش بيرجع، ومكتوب صريح بدل ما يتساب متوقع:
--   ١) سياسات RLS اللي الحزمة حذفتها من user_tenants وtenants (كتابة).
--      نصّها الأصلي مش في الحزمة — مصدره لقطة الكتالوج قبل التنفيذ.
--   ٢) منح INSERT/UPDATE/DELETE اللي اتسحبت من authenticated على الجدولين —
--      دي بترجع (تحت).
--   ٣) نص switch_user_tenant الأصلي: بيرجع لسلوك «قلب is_default بين العضويات
--      الموجودة» — السلوك القديم المعروف — مش لنصه الحرفي.
--   ٤) **أجسام handle_new_user وassign_new_user_role وauto_assign_default_tenant
--      المنشورة** — بيفضلوا نسخة الحزمة. رجوعهم بيعيد إنتاج العيب: تسجيل بيعمل
--      شركة ناقصة، وإسناد دور من شركة تانية (القياس في ٦ و٧ تحت).
--   ٥) **تريجرات التسجيل بترجع موجودة ومقفولة `when (false)`** — مش شغالة.
-- =====================================================================


-- 1) حارس الكتابة على كل جدول
do $trg$
declare r record;
begin
  for r in select tgname, tgrelid::regclass as tbl
             from pg_trigger where tgname = 'trg_tenant_write_guard' and not tgisinternal
  loop
    execute format('drop trigger if exists trg_tenant_write_guard on %s', r.tbl);
  end loop;
end
$trg$;

-- 2) الحُرّاس والدوال الجديدة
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
--   tenant_is_writable **مش بيتشالوا** — دول قدرات، مش قيود. سقوطهم بيسدّ كل
--   طريق لإنشاء شركة بعد الرجوع. شوف الهيدر والفحص في آخر الملف.

-- 3) القيد
drop index if exists public.ux_user_tenants_one_per_user;

-- 4) قيدَي الاشتراك بيتشالوا، **والأعمدة بتفضل** (وبياناتها معاها).
--    الأعمدة مش قيد — `provision_tenant` بيكتب `subscription_status` و
--    `trial_ends_at` وقت التجهيز. لو شيلناها، الشركة الجديدة مش هتتجهّز،
--    والقيد اللي كان بيمنع قيمة غلط مش موجود أصلًا بعد الرجوع.
alter table public.tenants
  drop constraint if exists tenants_subscription_status_ck,
  drop constraint if exists tenants_grace_days_ck;

-- 4ب-٠) فهرس الأدوار العامة **بيتشال** مع الرجوع. الحزمة بتعمل فهرسين
--       (ux_custom_roles_global_name للعام وux_custom_roles_tenant_name للشركة)،
--       والرجوع اللي بيسيب واحد بس بيسيب الحزمة مرجوعة نص رجوع: فهرس فريد على
--       أسماء الأدوار العامة يفضل شغال بعد الرجوع، ومحدش يعرف هو جاي منين.
drop index if exists public.ux_custom_roles_global_name;

-- 4ب) الفريدان المقيّدان بالشركة **بيفضلوا** — مش بيرجعوا عالميين، وشكلهم مختلف
--     لأن الحاجة اللي بيحموها مختلفة:
--       · `ux_custom_roles_tenant_name` فهرس جزئي على
--         `(tenant_id, name) where tenant_id is not null`. **الأدوار العامة
--         (tenant_id is null) مش عليها أي تفرد بعد الرجوع** — لأن الرجوع هو نفسه
--         اللي بيشيل `ux_custom_roles_global_name`. يعني اسمان عامان متطابقان
--         مسموحين بعد الرجوع. وده **فقد دائم مش عودة لحالة سابقة**: قبل الحزمة
--         كان `custom_roles_name_key` = `unique(name)` عالمي، وكان بيمنع تكرار
--         اسم الدور العام كمان. إرجاع `unique(name)` العالمي مستحيل بعد أول
--         شركة — بيمنعها من أول دور. فالرجوع بيسيب العام بلا تفرد، وده فقد دائم
--         مش عودة.
--       · `ux_chart_of_accounts_tenant_code` على
--         `(coalesce(tenant_id,0), code)` — دليل الحسابات مفيهوش حسابات عامة،
--         فالقيمة البديلة مكافئة هنا.
--     إرجاع `unique(name)` العالمي على الأدوار بيمنع الشركة التانية من أول دور،
--     وإرجاع `unique(code)` على الحسابات بيمنع أول تجهيز تاني — يعني الرجوع كان
--     هيسدّ التجهيز مرتين من مسارين مستقلين.

-- 4ج) assign_new_user_role: **مش بترجع لنسختها القديمة — مقصود.**
--     النسخة القديمة بتختار الدور بالاسم من غير فلتر شركة. بعد ما فهرس الشركة
--     بقى `(tenant_id, name) where tenant_id is not null` فيه صفوف بنفس الاسم
--     لكل شركة، والنسخة
--     القديمة هتاخد صف عشوائي (ومن غير `desc nulls last` بتاخد الصف العالمي
--     `tenant_id is null`) — يعني تسند للمستخدم دور شركة تانية. ده عيب اتصلح،
--     والرجوع مش بيفتحه. نسخة الحزمة بتفضل شغالة.
--
--     لو محتاج ترجيع حرفي يومًا ما: خد الجسم من الكتالوج قبل تنفيذ H01 وسجّله،
--     واعرف إنك بترجّع العيب معه.

-- 4د) مسار التسجيل: handle_new_user وauto_assign_default_tenant — **مش بيرجعوا.**
--
--     ⚠ **مقيس، مش تقدير:** رجّعت الجسمين لنسخة بناء الريبو، وقست على قاعدة
--     حقيقية: مستخدم جديد بـ`raw_user_meta_data = {}` طلع بـ**عضوية واحدة**
--     وشركة اتعملتله لحظة التسجيل — بلا فترة وبلا دليل حسابات. ده بالظبط العيب
--     اللي H01 اتعملت عشان تشيله، و`provision_tenant` بعد كده بيرفضه
--     `ALREADY_PROVISIONED`، يعني المستخدم اتحبس في شركة ناقصة ومش قادر يعمل
--     شركته. رجوع الحزمة مش مبرر لإعادة إنتاج أسوأ عيب اتلاقى.
--
--     فنسخة الحزمة هي اللي بتفضل: `handle_new_user` = بروفايل فقط،
--     و`auto_assign_default_tenant` = بتحترم شركة معلنة صراحة في بيانات المستخدم.
--     (والأجسام المنشورة قبل H01 مش موجودة في الحزمة أصلًا — لو محتاج ترجيع
--     حرفي، خدها من الكتالوج قبل التنفيذ وسجّلها، واعرف إنك بترجّع العيب.)

-- تريجرات التسجيل بترجع **موجودة بشكلها الكامل ومش بتنفّذ أبدًا** (`when (false)`).
-- السبب: الرجوع بيتشغّل في لحظة ضغط، واللي بينفّذه بيقرا الملف مش بيقيس نتيجته.
-- التريجر الأصلي بيحبس كل مستخدم جديد في شركة مش بتاعته، و`provision_tenant` بعدها
-- بيرفضه `ALREADY_PROVISIONED` — يعني رجوع H01 لأي سبب تاني مش مبرر لإعادة إنتاج
-- أسوأ عيب اتلاقى. الكائن موجود في الكتالوج لأي حاجة بتفتش على وجوده، والتنفيذ مقفول.
--
-- و`create trigger` على `auth.users` معرّض لنفس مشكلة صلاحية الحزمة، فالتلاتة
-- (drop + create + التحقق) جوه `do` محروس بيقف ويقول لو الصلاحية ناقصة.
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

  -- تحقق: موجود ومقفول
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

-- 5) switch_user_tenant لسلوكه القديم (قلب is_default بين عضويات موجودة)
create or replace function public.switch_user_tenant(_user_id uuid, _tenant_id uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not exists (select 1 from public.user_tenants ut
                  where ut.user_id = _user_id and ut.tenant_id = _tenant_id) then
    return false;
  end if;
  update public.user_tenants set is_default = false where user_id = _user_id;
  update public.user_tenants set is_default = true
   where user_id = _user_id and tenant_id = _tenant_id;
  return true;
end
$fn$;

-- 6) المنح (السياسات لأ — شوف الهيدر)
--    المنح دي بترجع القدرة، ومش بترجع السياسات اللي الحزمة شالتها. فلو RLS مش
--    مفعّل على أي من الجدولين، أو لسه فيه سياسة كتابة، المنح بتبقى **كتابة
--    مباشرة من العميل** — يعني `provision_tenant` مش المسار الوحيد. بنقيس قبل
--    المنح، ولو الحالة مش آمنة بنقف من غير ما نمنح.
do $gr$
declare
  _open   text;
  _policy text;
begin
  select string_agg(c.relname, ' · ') into _open
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relname in ('tenants','user_tenants')
     and not c.relrowsecurity;

  if _open is not null then
    raise exception 'ROLLBACK ABORTED: RLS مش مفعّل على % — المنح هتفتح كتابة مباشرة من العميل، والسياسات مش بترجع في الرجوع. سيبها مقفولة.', _open;
  end if;

  select string_agg(p.tablename || ':' || p.policyname || '[' || p.cmd || ']', ' · ') into _policy
    from pg_policies p
   where p.schemaname = 'public'
     and p.tablename in ('tenants','user_tenants')
     and p.cmd in ('INSERT','UPDATE','DELETE','ALL');

  if _policy is not null then
    raise exception 'ROLLBACK ABORTED: فيه سياسة كتابة لسه موجودة (%) — مع المنح دي تبقى كتابة مباشرة من العميل. راجعها قبل المنح.', _policy;
  end if;

  raise notice 'ROLLBACK RLS OK: RLS مفعّل على tenants وuser_tenants، ومفيش سياسة كتابة — المنح خاملة وprovision_tenant المسار الوحيد.';
end
$gr$;

grant insert, update, delete on public.user_tenants to authenticated;
grant insert, update, delete on public.tenants      to authenticated;

-- 8) الفحص: القيود اتشالت، والقدرات باقية. لو حاجة من القدرات سقطت، الرجوع
--    بيسدّ كل طريق لإنشاء شركة — وده أسوأ من إنه ما يتنفذش.
do $cap$
declare
  _missing text[] := '{}';
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'provision_tenant') then
    _missing := _missing || 'public.provision_tenant';
  end if;
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'private' and p.proname = 'provision_tenant_core') then
    _missing := _missing || 'private.provision_tenant_core';
  end if;
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'tenants'
                    and column_name in ('subscription_status','trial_ends_at','paid_until','grace_days')
                  having count(*) = 4) then
    _missing := _missing || 'أعمدة الاشتراك على tenants';
  end if;
  if not exists (select 1 from pg_indexes where schemaname = 'public' and indexname = 'ux_custom_roles_tenant_name') then
    _missing := _missing || 'ux_custom_roles_tenant_name';
  end if;
  if not exists (select 1 from pg_indexes where schemaname = 'public' and indexname = 'ux_chart_of_accounts_tenant_code') then
    _missing := _missing || 'ux_chart_of_accounts_tenant_code';
  end if;

  if array_length(_missing, 1) is not null then
    raise exception 'ROLLBACK INCOMPLETE: قدرات ناقصة بعد الرجوع (%). من غيرها مفيش طريق لإنشاء شركة.', array_to_string(_missing, ' · ');
  end if;

  if exists (select 1 from pg_constraint where conname in ('custom_roles_name_key','chart_of_accounts_code_key')) then
    raise exception 'ROLLBACK INCOMPLETE: الفريد العالمي رجع — الشركة التانية هتفشل عند أول دور.';
  end if;

  -- لو الـdrop فوق عمل no-op (اسم غلط، أو الفهرس اتعمل باسم تاني)، الرجوع بيطبع
  -- نجاح وهو نص رجوع. الفحص ده بيسأل الكتالوج، مش بيثق في السطر اللي فوق.
  if exists (select 1 from pg_indexes where schemaname = 'public' and indexname = 'ux_custom_roles_global_name') then
    raise exception 'ROLLBACK INCOMPLETE: ux_custom_roles_global_name لسه موجود — فهرس فريد على أسماء الأدوار العامة شغال بعد الرجوع.';
  end if;

  -- اسم التريجر مش اسم الدالة: trg_tenant_write_guard. لو حلقة الـdrop فوق فاتتها
  -- جدول، ده السطر الوحيد اللي هيمسكها.
  if exists (select 1 from pg_trigger where tgname = 'trg_tenant_write_guard' and not tgisinternal) then
    raise exception 'ROLLBACK INCOMPLETE: حارس الكتابة لسه مركّب على % جدول.',
      (select count(*) from pg_trigger where tgname = 'trg_tenant_write_guard' and not tgisinternal);
  end if;

  raise notice 'ROLLBACK CHECK OK: القيود اتشالت · القدرات باقية (provision_tenant + الفريدان المقيّدان + أعمدة الاشتراك).';
end
$cap$;
