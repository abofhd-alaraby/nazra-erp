-- 20261229142000_profiles_client_grants.sql
-- ============================================================================
-- سبب الملف: على بناء نضيف من الريبو (324/324) `authenticated` عنده
-- INSERT وUPDATE وDELETE على `public.profiles` بالكامل. مقاس بـaclexplode على
-- relacl: ست صلاحيات (SELECT/INSERT/UPDATE/DELETE/REFERENCES/TRIGGER).
-- على المنشورة: INSERT مسحوب تمامًا، UPDATE على ١١ عمود بس (من غير id ومن غير
-- is_active)، وDELETE سطر منفصل بلا سياسة DELETE (فالمنحة نايمة).
--
-- ليه ده مهم: `is_active` افتراضيًا true وNOT NULL، فأي إدراج من العميل من غير
-- العمود بيعمل صف مفعّل — أي مستخدم مسجّل يقدر يعمل بروفايل مفعّل. وUPDATE
-- بالكامل معناه إن المستخدم يعدّل `is_active` بتاعه بنفسه، وسياسة
-- «Users can update own profile» بتسمح له.
--
-- الأمان في الكود: `handle_new_user` SECURITY DEFINER مملوك لـpostgres فمش
-- محتاج منحة، والكود مابيستخدمش INSERT على profiles (صفر نداء)، وتعطيل
-- المستخدم بيمشي عبر `set_user_active` (SECURITY DEFINER) مش عبر UPDATE مباشر.
--
-- ده الملف اللي كان اسمه migration-profiles-is-active-v4-20261208.sql بره
-- الميجريشنز، ومقبول كمسودة عند الشريك — اتحوّل هنا لميجريشن بالاسم والترتيب.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

revoke insert, delete, truncate on public.profiles from authenticated;
revoke insert, delete, truncate on public.profiles from anon;

-- UPDATE: الصلاحية العامة تتشال، وبعدها منح على الأعمدة اللي العميل بيعدّلها بس.
revoke update on public.profiles from authenticated;
grant update (
  full_name, avatar_url, phone, phone2, job_title, department, address,
  updated_at, created_at, last_login_at, login_count
) on public.profiles to authenticated;

-- فحص: INSERT مسحوب، is_active مش قابل للتعديل من العميل، والأعمدة السبعة قابلة.
do $probe$
declare
  _ins boolean; _act boolean; _name boolean;
begin
  _ins  := has_table_privilege('authenticated', 'public.profiles', 'INSERT');
  _act  := has_column_privilege('authenticated', 'public.profiles', 'is_active', 'UPDATE');
  _name := has_column_privilege('authenticated', 'public.profiles', 'full_name', 'UPDATE');

  if _ins then
    raise exception 'PROFILES_GRANTS_PROBE: authenticated لسه عنده INSERT على profiles';
  end if;
  if _act then
    raise exception 'PROFILES_GRANTS_PROBE: authenticated لسه يقدر يعدّل is_active';
  end if;
  if not _name then
    raise exception 'PROFILES_GRANTS_PROBE: full_name مش قابل للتعديل — الشاشة هتقع';
  end if;
  raise notice 'profiles: INSERT مسحوب · is_active مش قابل للتعديل · full_name قابل';
end $probe$;
