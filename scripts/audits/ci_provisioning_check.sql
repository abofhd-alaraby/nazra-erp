-- =====================================================================
-- CI — بوابة التجهيز: «هل شركة جديدة بتتجهّز؟»
-- ٢٩ ديسمبر ٢٠٢٦
--
-- **السؤال اللي `supabase db reset` ما بيسألهوش.** الـreset بيثبت إن الملفات
-- بتتطبّق؛ الملف ده بيثبت إن المنتج بيشتغل بعد التطبيق: مستخدم جديد → شركة
-- كاملة (فترة محاسبية · دليل حسابات بشركة صح · عضوية واحدة).
--
-- التشغيل (بعد `db reset`، على قاعدة الـCI بس):
--   psql "$DB_URL" -X -q -v ON_ERROR_STOP=1 -f ci_provisioning_check.sql
--
-- **شرط إيجابي مش «صفر فشل»:** كل بند بيتأكد من وجود الشيء الصح، مش من غياب خطأ.
-- الأربعة اللي بيتأكدوا:
--   A — المستخدم اتعمل (تريجر `on_auth_user_created` ما فشلش)
--   B — الفترة المحاسبية اتعملت وواحدة منها مفتوحة على الأقل
--   C — دليل الحسابات اتعمل وكل حساب ليه `tenant_id` (صفر NULL)
--   D — عضوية واحدة بالظبط، والشركة واحدة، والاشتراك = 'trial' (والغياب فشل، مش نجاح)
--
-- **الفحص بيسأل عن النتيجة مش عن الكائن:** وجود تريجر `on_auth_user_created`
-- نفسه مش شرط — الشرط إن المستخدم اتعمل والتجهيز مشي. تريجر موجود ومش بيعمل
-- حاجة بيفشل، وتريجر غايب والنتيجة بتحصل بطريق تاني بيعدّي. ده مقصود.
--
-- كله في معاملة واحدة بتترجع في الآخر (`rollback`)، فالقاعدة بتفضل زي ما هي
-- لباقي خطوات الـCI. الفحص بيقيس داخل المعاملة، والقيم متسقة.
--
-- مفيش أوامر psql خاصة جوه الملف (`\set`/`\pset`): ON_ERROR_STOP على سطر الأمر.
-- =====================================================================

begin;

create temp table _ci_prov on commit drop as
  select gen_random_uuid() as uid,
         'ci' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8) as slug;

-- (١) مستخدم جديد — المسار الحقيقي: `auth.users` بتريجرها
insert into auth.users (
  id, instance_id, email, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, aud, role
)
select uid,
       '00000000-0000-0000-0000-000000000000'::uuid,
       slug || '@ci.example',
       now(),
       '{}'::jsonb,
       jsonb_build_object('full_name', 'CI Owner'),
       now(), now(),
       'authenticated', 'authenticated'
  from _ci_prov;

-- (٢) التجهيز الذرّي — بصلاحية المستخدم نفسه، زي التسجيل الحقيقي
-- القيم بتتقرا من `current_setting` مش من الجدول المؤقت: بعد `set local role`
-- الدور الجديد مش بيشوف الجداول المؤقتة اللي عملها المالك.
do $prep$
begin
  perform set_config('ci.uid',  (select uid::text from _ci_prov), true);
  perform set_config('ci.slug', (select slug      from _ci_prov), true);
  perform set_config('request.jwt.claim.sub', (select uid::text from _ci_prov), true);
  perform set_config('request.jwt.claims',
                     jsonb_build_object('sub', (select uid::text from _ci_prov))::text, true);
end
$prep$;

set local role authenticated;
do $prov$
begin
  perform public.provision_tenant('CI Company', 'CI Owner', current_setting('ci.slug'), 14);
end
$prov$;
reset role;

-- (٣) الشروط الأربعة
do $ci$
declare
  _uid      uuid := (select uid from _ci_prov);
  _slug     text := (select slug from _ci_prov);
  _tenant   uuid;
  _users    int;
  _periods  int;
  _open     int;
  _accounts int;
  _nulls    int;
  _members  int;
  _sub      text;
begin
  -- A — المستخدم
  select count(*) into _users from auth.users where id = _uid;
  if _users <> 1 then
    raise exception 'CI PROVISION FAILED [A]: المستخدم ما اتعملش (auth.users = %)', _users;
  end if;

  -- D — الشركة واحدة والعضوية واحدة
  select count(*), (array_agg(t.id order by t.id))[1] into _members, _tenant
    from public.user_tenants ut join public.tenants t on t.id = ut.tenant_id
   where ut.user_id = _uid;
  if _members <> 1 then
    raise exception 'CI PROVISION FAILED [D]: عضوية المستخدم = % (المتوقع ١)', _members;
  end if;
  if (select count(*) from public.tenants where slug = _slug) <> 1 then
    raise exception 'CI PROVISION FAILED [D]: عدد الشركات بالـslug = % (المتوقع ١)',
      (select count(*) from public.tenants where slug = _slug);
  end if;

  -- B — الفترة المحاسبية
  select count(*), count(*) filter (where coalesce(fp.is_closed, false) = false)
    into _periods, _open
    from public.fiscal_periods fp where fp.tenant_id = _tenant;
  if _periods = 0 then
    raise exception 'CI PROVISION FAILED [B]: مفيش فترة محاسبية للشركة %', _tenant;
  end if;
  if _open = 0 then
    raise exception 'CI PROVISION FAILED [B]: % فترة بس كلهم مقفولين — مفيش فترة مفتوحة', _periods;
  end if;

  -- C — دليل الحسابات
  select count(*), count(*) filter (where coa.tenant_id is null)
    into _accounts, _nulls
    from public.chart_of_accounts coa where coa.tenant_id = _tenant;
  if _accounts = 0 then
    raise exception 'CI PROVISION FAILED [C]: مفيش دليل حسابات للشركة %', _tenant;
  end if;
  if _nulls > 0 then
    raise exception 'CI PROVISION FAILED [C]: % حساب بـtenant_id = NULL', _nulls;
  end if;

  -- D — الاشتراك: الشرط إيجابي — لازم تكون 'trial'. القيمة الغايبة (NULL) برضه
  -- فشل: شركة بلا اشتراك مش «مفيش مشكلة»، دي شركة ناقصة.
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'public' and p.proname = 'tenant_subscription_state') then
    raise exception 'CI PROVISION FAILED [D]: الدالة public.tenant_subscription_state مش موجودة — H01 ناقص';
  end if;
  select public.tenant_subscription_state(_tenant) into _sub;
  if _sub is distinct from 'trial' then
    raise exception 'CI PROVISION FAILED [D]: حالة الاشتراك = % (المتوقع trial)', coalesce(_sub, 'NULL');
  end if;

  raise notice 'CI PROVISION OK: مستخدم ✓ · فترة % (مفتوحة %) · دليل % (NULL %) · عضوية % · اشتراك %',
    _periods, _open, _accounts, _nulls, _members, coalesce(_sub, 'n/a');
end
$ci$;

rollback;
