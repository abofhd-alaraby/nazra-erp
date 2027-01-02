-- =====================================================================
-- قياس: مسار تجهيز شركة كاملة من سطح العميل — قبل وبعد الإغلاق
--
-- بيشتغل على بناء نضيف من ميجريشنات المستودع كمان: بيعيد بناء الحالة المنشورة
-- بتراجعات الحزمة الأول (قسم أ)، وبعدها بيكمّل منشورة ← #91 ← الإغلاق ← التراجع.
--
-- الاستخدام (على نسخة من المنشورة، أو على بناء نضيف — مش على المنشورة):
--   psql "$DB" -f supabase/tests/measure_phase1a_client_provisioning.sql
--
-- السكربت كله في معاملة واحدة وبينتهي بـ ROLLBACK: القاعدة بتفضل زي ما هي.
-- بيرفض يشتغل لو اسم القاعدة postgres (اسم قاعدة المنشورة).
--
-- المتطلب الاختياري: ميجريشن قيد PURCHASE_DISCOUNT (ملك #92/#99،
-- 20261231000200). مسار التجهيز بيعتمد عليه: من غيره أي تجهيز بيفشل بـ23514.
-- لو الملف موجود في الشجرة بيتطبق هنا؛ ولو مش موجود، خطوات التجهيز بتتسجل
-- SKIP (مش FAIL) مع السبب.
--
-- اللي بيقيسه:
--   أ) حالة المنشورة: المنح مفتوح للمتصفح، والتسجيل بيعمل شركة فاضية، والنداء
--      من جلسة عميل مابيعملش شركة (بيفشل بـNO_TENANT_CONTEXT).
--   ب) بعد #91: التسجيل بروفايل بس — ونفس النداء بيعدّي العقبة الأولى، وبيقف
--      عند قيد #92. يعني الباب بقى جاهز يتفتح.
--   ج) بعد الإغلاق: النداء بيترفض بصلاحية، ومسار الموافقة (مالك المنصة) لسه
--      بيجهّز شركة كاملة.
--   د) بعد التراجع: الباب بيرجع يتفتح — يعني التراجع كامل.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on

begin;

do $head$
begin
  raise notice 'MEASURE db=% · server=%', current_database(), current_setting('server_version');
  if current_database() = 'postgres' then
    raise exception 'MEASURE ABORTED: القاعدة دي اسمها postgres — دي المنشورة، والقياس بيتعمل على نسخة.';
  end if;
end
$head$;

create temp table m_res (step text, status text, detail text);
grant all on m_res to public;

-- =====================================================================
-- أ) حالة المنشورة — بتبني نفسها، مش مفترضة
--
-- بناء من الصفر (زي قاعدة الـCI) بيطبّق كل الميجريشنات فبيوصل للحالة النهائية
-- على طول، ومفيش لحظة تكون فيها الحزمة غير مطبقة. والحالة المنشورة مش موجودة في
-- أي ميجريشن في المستودع، هي موجودة في تراجعات الحزمة نفسها.
--
-- فبنعيد بناءها هنا بتراجعات الحزمة (idempotent)، وبعدها السكربت بيكمّل تسلسله
-- الطبيعي: منشورة ← #91 (ب) ← الإغلاق (ج) ← تراجع الإغلاق (د).
-- وده كمان بيقيس التراجع: لو التراجع ناقص، A1/A2/A3 هتفشل وتقول كده.
--
-- مقيس على بناء من الصفر (PG 16.2): بعد التلات تراجعات handle_new_user =
-- 672dc9c5 (len 1192)، وprovision_tenant ممنوحة لauthenticated، والكتابة
-- المباشرة على tenants مفتوحة.
-- =====================================================================
\ir ../rollbacks/20270102213000_phase1a_client_provisioning_close.rollback.sql
\ir ../rollbacks/20270102183000_provisioning_tenant_context.rollback.sql
\ir ../rollbacks/20270102173000_phase1_signup_lockdown.rollback.sql

-- =====================================================================
-- أ) حالة المنشورة
-- =====================================================================
insert into m_res
select 'A1 handle_new_user = نص المنشورة',
       case when md5(pg_get_functiondef('public.handle_new_user()'::regprocedure)) = '672dc9c51f15e54770de0a4b42e91b7e' then 'OK' else 'FAIL' end,
       md5(pg_get_functiondef('public.handle_new_user()'::regprocedure));

insert into m_res
select 'A2 المنشورة: provision_tenant ممنوحة لauthenticated',
       case when has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE') then 'OK' else 'FAIL' end,
       'authenticated_execute=' || has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE') ||
       ' · anon_execute=' || has_function_privilege('anon', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE');

do $a3$
declare
  u1 uuid := gen_random_uuid();
  v_tid uuid;
  v_acc int;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u1, 'measure-a1@example.test', '{"full_name":"Measure A1"}'::jsonb, now(), now());

  select ut.tenant_id into v_tid from public.user_tenants ut where ut.user_id = u1 limit 1;
  select count(*) into v_acc from public.chart_of_accounts c where c.tenant_id = v_tid;

  insert into m_res values ('A3 المنشورة: التسجيل بيعمل شركة (تريجر)',
    case when v_tid is not null then 'OK' else 'FAIL' end,
    'tenant=' || coalesce(v_tid::text, '(null)'));
  insert into m_res values ('A4 المنشورة: الشركة اللي بتتولد فاضية',
    case when coalesce(v_acc,0) = 0 then 'OK' else 'FAIL' end,
    'chart_of_accounts=' || coalesce(v_acc,0));
end
$a3$;

do $a5$
declare
  u2 uuid := gen_random_uuid();
  v_res jsonb;
  v_tid uuid;
  v_acc int;
  v_err text;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u2, 'measure-a2@example.test', '{"full_name":"Measure A2"}'::jsonb, now(), now());
  -- حساب مالوش شركة (زي حساب اتشالت عضويته أو اتعمل من برّه التريجر)
  delete from public.user_tenants where user_id = u2;
  delete from public.user_roles where user_id = u2;

  perform set_config('request.jwt.claim.sub', u2::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح أ', 'مالك أ');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;

  v_tid := nullif(v_res ->> 'tenant_id','')::uuid;
  select count(*) into v_acc from public.chart_of_accounts where tenant_id = v_tid;

  -- المطلوب هنا: النداء من جلسة عميل **ممنوح** على المنشورة (الثقب).
  -- المنشورة كان فيها نتيجتين ممكنتين، والاتنين معناهم «الباب مفتوح»:
  --   * بيفشل بـNO_TENANT_CONTEXT (زي اللي اتقاس على نسخة المنشورة)، أو
  --   * بيعمل شركة كاملة (زي ما بيحصل على إعادة بناء المستودع، لأن التريجرات
  --     اللي كانت بتوقفه اتبدلت في ميجريشنات main نفسها ومفيش تراجع بيرجّعها).
  -- اللي مش مسموح: إنه يترفض بصلاحية — ده معناه إننا مش في الحالة المنشورة.
  insert into m_res values ('A5 المنشورة: النداء من جلسة عميل ممنوح (مش مرفوض بصلاحية)',
    case when v_err is null or v_err not like '%permission denied%' then 'OK' else 'FAIL' end,
    case when v_err is not null then 'error=' || v_err
         else 'accounts=' || coalesce(v_acc,0) || ' (اتعملت شركة)' end);
end
$a5$;

-- =====================================================================
-- المتطلب: قيد PURCHASE_DISCOUNT (ملك #92/#99) — لو موجود في الشجرة
-- =====================================================================
-- لو المشغّل مرّر -v dep_path=<مسار ميجريشن القيد> بيتطبق هنا جوه نفس المعاملة.
-- من غيره، خطوات التجهيز بتتسجل SKIP مع السبب.
\if :{?dep_path}
\echo 'MEASURE: تطبيق ميجريشن القيد (متطلب #92/#99):' :dep_path
\ir :dep_path
\endif

-- ---------------------------------------------------------------------
-- The posting-key guard, in either model.
--
-- Before #139 the rule was the CHECK constraint posting_account_map_key_chk;
-- #139 drops it and replaces it with private.posting_key_account + the trigger
-- trg_posting_key_guard. A measurement that only looks for the constraint reads
-- "missing" on a database where the rule is in place and stronger, and a NULL
-- from a missing constraint used to fall through both counters. This answers the
-- question both ways, and it is a temp function so nothing is left behind.
create or replace function pg_temp.posting_guard_ok() returns boolean
language plpgsql as $guard$
declare
  v_old boolean;
  v_new boolean := false;
begin
  select coalesce(position('PURCHASE_DISCOUNT' in pg_get_constraintdef(c.oid)) > 0, false)
    into v_old
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if to_regclass('private.posting_key_account') is not null then
    execute 'select exists (select 1 from private.posting_key_account where posting_key = ''PURCHASE_DISCOUNT'')'
      into v_new;
    v_new := coalesce(v_new, false)
      and exists (select 1 from pg_trigger
                   where tgrelid = 'public.posting_account_map'::regclass
                     and tgname = 'trg_posting_key_guard');
  end if;

  return coalesce(v_old, false) or coalesce(v_new, false);
end
$guard$;

do $dep$
declare
  v_has boolean;
begin
  v_has := pg_temp.posting_guard_ok();
  perform set_config('m.has_pd', v_has::text, true);
  raise notice 'MEASURE: PURCHASE_DISCOUNT محروس (قيد أو جدول+تريجر) = %', v_has;
end
$dep$;

-- =====================================================================
-- ب) تطبيق #91 (إقفال التسجيل + سياق التجهيز)
-- =====================================================================
\ir ../migrations/20270102173000_phase1_signup_lockdown.sql
\ir ../migrations/20270102183000_provisioning_tenant_context.sql

insert into m_res
select 'B1 بعد #91: handle_new_user بتعمل بروفايل بس (سلوك، مش بصمة)',
       case when position('insert into public.profiles' in lower(pg_get_functiondef('public.handle_new_user()'::regprocedure))) > 0
                 and position('on conflict' in lower(pg_get_functiondef('public.handle_new_user()'::regprocedure))) > 0
                 and position('insert into public.tenants' in lower(pg_get_functiondef('public.handle_new_user()'::regprocedure))) = 0
                 and position('user_tenants' in lower(pg_get_functiondef('public.handle_new_user()'::regprocedure))) = 0
            then 'OK' else 'FAIL' end,
       'len=' || length(pg_get_functiondef('public.handle_new_user()'::regprocedure)) ||
       ' · provider_col=' || (select count(*) from information_schema.columns
                               where table_schema='public' and table_name='profiles' and column_name='provider');

do $b2$
declare
  u3 uuid := gen_random_uuid();
  v_mem int;
  v_res jsonb;
  v_tid uuid;
  v_acc int;
  v_err text;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u3, 'measure-b1@example.test', '{"full_name":"Measure B1"}'::jsonb, now(), now());
  select count(*) into v_mem from public.user_tenants where user_id = u3;
  insert into m_res values ('B2 بعد #91: التسجيل بيعمل بروفايل بس (٠ عضوية)',
    case when v_mem = 0 then 'OK' else 'FAIL' end, 'memberships=' || v_mem);

  perform set_config('request.jwt.claim.sub', u3::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح ب', 'مالك ب');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;

  v_tid := nullif(v_res ->> 'tenant_id','')::uuid;
  select count(*) into v_acc from public.chart_of_accounts where tenant_id = v_tid;

  -- B3 بيفترض إن 070000 لسه ما اتطبقش (ده ترتيب السكربت: الإغلاق في القسم ج).
  -- يعني بيثبت إن الثقب **موجود قبل الإغلاق**. اللي بيثبت إنه اتقفل بعد 070000
  -- هو C2 تحت. لو السكربت اشتغل على قاعدة الإغلاق مطبق عليها أصلًا، B3 هيفشل
  -- لأن الثقب مش موجود — وده مش عيب، ده معناه إن القاعدة مش في الحالة اللي
  -- السكربت بيفترضها في النقطة دي.
  if current_setting('m.has_pd')::boolean then
    insert into m_res values ('B3 قبل الإغلاق: بعد #91 حساب جديد بيعمل شركة متجهزة من المتصفح',
      case when v_err is null and coalesce(v_acc,0) > 0 then 'OK' else 'FAIL' end,
      case when v_err is not null then 'error=' || v_err
           else 'tenant=' || v_tid::text || ' · accounts=' || v_acc end);
  else
    insert into m_res values ('B3 قبل الإغلاق: بعد #91 حساب جديد بيعمل شركة متجهزة من المتصفح',
      'SKIP', 'الحارس مش في مكانه (لا قيد PURCHASE_DISCOUNT ولا جدول+تريجر) — النداء وقف عند 23514' ||
      case when v_err is not null then ' · ' || v_err else '' end);
  end if;
end
$b2$;

-- =====================================================================
-- ج) تطبيق الإغلاق
-- =====================================================================
\ir ../migrations/20270102213000_phase1a_client_provisioning_close.sql

insert into m_res
select 'C1 provision_tenant اتسحبت من authenticated',
       case when not has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE') then 'OK' else 'FAIL' end,
       'authenticated_execute=' || has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE');

do $c2$
declare
  u4 uuid := gen_random_uuid();
  v_res jsonb;
  v_err text;
  v_pa uuid;
  v_acc int;
begin
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u4, 'measure-c1@example.test', '{"full_name":"Measure C1"}'::jsonb, now(), now());

  perform set_config('request.jwt.claim.sub', u4::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح ج', 'مالك ج');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;

  insert into m_res values ('C2 بعد الإغلاق: نفس النداء بيترفض',
    case when v_err is not null then 'OK' else 'FAIL' end,
    case when v_err is not null then 'error=' || v_err else 'نجح! res=' || v_res::text end);

  -- مسار الموافقة: مالك المنصة بيجهّز للحساب نفسه.
  -- تجهيز بيانات: البناء من الصفر مابيزرعش مالك منصة، فـ`select … limit 1` بيرجع
  -- NULL وauth.uid() بيبقى null والنداء بياخد NOT_AUTHENTICATED. بنزرع واحد هنا.
  v_pa := gen_random_uuid();
  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (v_pa, 'measure-platform-admin@example.test', '{"full_name":"Platform Admin"}'::jsonb, now(), now());
  insert into public.platform_admins (user_id) values (v_pa) on conflict (user_id) do nothing;
  perform set_config('request.jwt.claim.sub', v_pa::text, true);
  set local role authenticated;
  v_res := null;
  v_err := null;
  begin
    v_res := public.platform_provision_tenant(u4, 'شركة معتمدة ج', 'مالك ج');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;

  select count(*) into v_acc from public.chart_of_accounts where tenant_id = nullif(v_res ->> 'tenant_id','')::uuid;

  if current_setting('m.has_pd')::boolean then
    insert into m_res values ('C3 مسار الموافقة (مالك المنصة) لسه بجهّز شركة كاملة',
      case when v_err is null and coalesce(v_acc,0) > 0 then 'OK' else 'FAIL' end,
      case when v_err is not null then 'error=' || v_err
           else 'tenant=' || (v_res ->> 'tenant_id') || ' · accounts=' || v_acc end);
  else
    insert into m_res values ('C3 مسار الموافقة (مالك المنصة) لسه بجهّز شركة كاملة',
      'SKIP', 'الحارس مش في مكانه (لا قيد PURCHASE_DISCOUNT ولا جدول+تريجر)' ||
      case when v_err is not null then ' · ' || v_err else '' end);
  end if;
  perform set_config('m.c3_user', u4::text, true);
end
$c2$;

do $c4$
declare
  u5 uuid := current_setting('m.c3_user')::uuid;
  v_err text;
begin
  perform set_config('request.jwt.claim.sub', u5::text, true);
  set local role authenticated;
  begin
    insert into public.tenants (name, slug) values ('شركة بإدخال مباشر', 'direct-insert-' || substr(u5::text,1,6));
    v_err := null;
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  insert into m_res values ('C4 الكتابة المباشرة على tenants من المتصفح مرفوضة',
    case when v_err is not null then 'OK' else 'FAIL' end,
    coalesce(v_err, 'نجح!'));
end
$c4$;

-- =====================================================================
-- د) التراجع — الباب بيرجع يتفتح (يعني التراجع كامل)
-- =====================================================================
\ir ../rollbacks/20270102213000_phase1a_client_provisioning_close.rollback.sql

do $d$
declare
  u6 uuid := gen_random_uuid();
  v_res jsonb;
  v_err text;
  v_acc int;
begin
  insert into m_res
  select 'D1 التراجع رجّع منح provision_tenant لauthenticated',
         case when has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE') then 'OK' else 'FAIL' end,
         'authenticated_execute=' || has_function_privilege('authenticated', 'public.provision_tenant(text,text,text,integer)', 'EXECUTE');

  insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at, created_at)
  values (u6, 'measure-d1@example.test', '{"full_name":"Measure D1"}'::jsonb, now(), now());
  perform set_config('request.jwt.claim.sub', u6::text, true);
  set local role authenticated;
  begin
    v_res := public.provision_tenant('شركة من المتصفح د', 'مالك د');
  exception when others then
    v_err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  select count(*) into v_acc from public.chart_of_accounts where tenant_id = nullif(v_res ->> 'tenant_id','')::uuid;

  if current_setting('m.has_pd')::boolean then
    insert into m_res values ('D2 بعد التراجع: النداء رجع بيعمل شركة كاملة',
      case when v_err is null and coalesce(v_acc,0) > 0 then 'OK' else 'FAIL' end,
      case when v_err is not null then 'error=' || v_err else 'accounts=' || v_acc end);
  else
    insert into m_res values ('D2 بعد التراجع: النداء رجع بيعمل شركة كاملة',
      'SKIP', 'الحارس مش في مكانه (لا قيد PURCHASE_DISCOUNT ولا جدول+تريجر)' ||
      case when v_err is not null then ' · ' || v_err else '' end);
  end if;
end
$d$;

-- =====================================================================
-- النتيجة
-- =====================================================================
\echo '=== نتائج القياس ==='
select step as "الخطوة", status as "الحالة", detail as "التفصيل" from m_res order by step;
select count(*) filter (where status='OK') as ok,
       count(*) filter (where status='FAIL') as failed,
       count(*) filter (where status='SKIP') as skipped,
       count(*) as total
  from m_res;

do $fin$
declare
  v_failed int;
begin
  select count(*) into v_failed from m_res where status = 'FAIL';
  if v_failed > 0 then
    raise exception 'MEASURE: % خطوة فشلت', v_failed;
  end if;
  raise notice 'MEASURE: مفيش فشل — القاعدة بترجع لحالتها (ROLLBACK)';
end
$fin$;

rollback;
