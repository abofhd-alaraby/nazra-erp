\set ON_ERROR_STOP on
-- ↑ سطر psql: أي raise بيرجّع rc غير صفري. الملف بيتنفّذ بـpsql فقط (مش SQL Editor)،
--   والمعاملة حواليه مسؤولية الرانر — مفيش begin/commit جوه الملف.
-- nazra-assign-role-revoke-v1 — MIGRATION
-- ============================================================================
-- الهدف: سحب EXECUTE عن public.assign_new_user_role(uuid, uuid, boolean) من public و anon و authenticated،
-- وتثبيت منحة service_role الصريحة.
--
-- لحظة القياس: 2026-12-29 13:16 (Africa/Cairo). المصدر: pg_proc على المنشورة duturldzxmligtqhnzwx.
-- الحالة المقيسة قبل التغيير:
--   prosecdef = true · owner = postgres · proconfig = search_path=public · md5(prosrc) = 76543591c47e7a7f33c9ef6ce9c11d59 · length = 906
--   proacl = {postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres}
--   has_function_privilege: postgres=true · authenticated=true · anon=false · service_role=true
--   (anon=false لأن الدالة مش عليها منحة لـPUBLIC ولا لـanon في اللحظة دي. السحب بيكتب public في الجملة برضه
--    عشان أي `drop function` + `create function` بترجّع الافتراضي اللي فيه PUBLIC EXECUTE.)
--
-- السبب: الدالة SECURITY DEFINER بمالك postgres، وتنفيذها كان ممنوحًا لـauthenticated — أوسع من مسار
-- التجهيز المقصود. الحزمة دي بتضيّق المنحة على مسار التجهيز وservice_role.
--
-- بنود منفصلة مفتوحة، مسجّلة في سجل البنود، ومش بتتصلح في الحزمة دي.
--
-- مسار التجهيز الشرعي (محمي بالتصميم، متقاس):
--   handle_new_user() تريجر على auth.users، SECURITY DEFINER بمالك postgres، بينده
--   public.assign_new_user_role(NEW.id, tid, v_owner) كمالك. السحب مش بيأثر عليه.
--   service_role بياخد منحة صريحة هنا.
--
-- الترتيب: مفيش شرط ترتيب مع h01 §4ج.
--   **مقيس** (PostgreSQL 17.12، على المنشورة، 2026-12-29 13:28، دالة في pg_temp مش في public):
--   create function → revoke from public → grant to authenticated → ACL_BEFORE = {postgres=X/postgres , authenticated=X/postgres}
--   → create or replace → ACL_AFTER = {postgres=X/postgres , authenticated=X/postgres} → متساويان.
--   يعني create or replace بيحافظ على الـACL، وتنفيذ الحزمة قبل h01 أو بعدها بيسيب نفس النتيجة.
--   الخطر الحقيقي: أي `drop function` + `create function` على الدالة بيرجّع الـACL للافتراضي (PUBLIC EXECUTE).
--   النهاردة مفيش حزمة بتعمل كده. لو ظهرت واحدة، الحزمة دي تتنفّذ بعدها.
--
-- مراجعة مساعد الشريك (2026-12-29) — البند ١: فحص الصلاحية قائمة سماح مش قائمة منع.
--   المجموعة المسموحة الوحيدة = {مالك الدالة، service_role}. الفحص بيحسب الأدوار اللي عندها
--   EXECUTE الفعّالة على الدالة بـhas_function_privilege على كل دور في pg_roles (فبيشمل الميراث
--   عن طريق عضوية الأدوار)، وأي دور زيادة — صريح أو موروث — بيرمي. مفيش قائمة منع بأسماء.
--   استثناء واحد مصرّح به: الأدوار الفائقة (rolsuper) مستثناة من المقارنة، لأن السوبر يوزر بيتخطى
--   الـACL أصلاً فمش بيمثل منحة؛ بتتطبع في الـnotice كقائمة منفصلة (supabase_admin موجود على المنشورة).
--   لو دور فائق غير المالك كان المقصود منه منحة، ده مش بيتغطاش هنا — بيتشاف في الـPREFLIGHT.
-- البند ٣: مسار التجهيز: prosecdef ومالك handle_new_user شرطين في نفس البلوك (كانوا افتراض).
--   والفحص النصي بيقوى بشرطين: دالة واحدة بالظبط باسم assign_new_user_role في public، وذكر الاسم
--   كمعرّف مستقل متبوع بـ«(» — فأي نداء نصي مش ممكن يتحول لدالة تانية. لسه إثبات مرجعي مش سلوكي.
-- البند ٤: الدفتر خط أساس (مش لقطة لكل تشغيل)، بيتقفل ويتراجع، وخط الأساس بيتطابق مع الحالة المقاسة.
--   قاعدة المراجع: الرجوع بيرجّع صلاحية الحزمة كانت موجودة عشان تشيلها — مطابقة الدفتر للحالة
--   السابقة مش دليل أمان، فالـROLLBACK بيتحقق إن اللي بيرجّعه هو الحالة المعتمدة مش أي حالة سابقة.
-- البند ٢: اختيار الدالة بالهوية: to_regprocedure بالتوقيع الكامل، والاستدعاءات كلها مبنية من
--   oid الدالة (nspname/proname/pg_get_function_identity_arguments) — مش بالاسم ومش بمقارنة نص مرسوم.
--
-- الشكل: كل حاجة في do واحد — تسجيل ACL «قبل»، السحب، المنحة، وفحوص بترمي.
-- لا تحكم معاملات في الملف: الأداة بتنفّذه جوه معاملتها.
-- ============================================================================

do $mig$
declare
  _fn         regprocedure;
  _owner      oid;
  _qual       text;
  _proacl     aclitem[];
  _left       text;
  _roles      text;
  _expect     text;
  _supers     text;
  _base       text;
  _base_expect text;
  _leaks      text;
  _ledger     oid;
  _priv_owner oid;
  _hnu_def    boolean;
  _hnu_owner  oid;
  _hnu_n      int;
  _exec_auth  boolean;
  _exec_anon  boolean;
  _exec_svc   boolean;
  _exec_owner boolean;
  _hnu_src    text;
begin
  -- البند ٢: الهوية بالتوقيع الكامل. to_regprocedure بيرجّع NULL للغياب وبيفضّل الـoverload
  -- اللي وسائطه مطابقة بالظبط، فمفيش التباس ومفيش اعتماد على نص مرسوم أو على search_path.
  _fn := to_regprocedure('public.assign_new_user_role(uuid,uuid,boolean)');

  if _fn is null then
    raise exception 'ABORTED: public.assign_new_user_role(uuid,uuid,boolean) مش موجودة — مفيش تغيير اتعمل';
  end if;

  select p.proowner,
         format('%I.%I(%s)', n.nspname, p.proname, pg_get_function_identity_arguments(p.oid)),
         p.proacl
    into _owner, _qual, _proacl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.oid = _fn;

  if _qual is null then
    raise exception 'ABORTED: تعذّر بناء الاسم المؤهّل للدالة (oid %) — مفيش تغيير اتعمل', _fn;
  end if;


  -- دفتر الحالة السابقة = خط أساس، مش لقطة لكل تشغيل: بيتكتب مرة واحدة للدالة دي وبس.
  -- لو الدفتر فيه صفوف للتوقيع، التنفيذ التاني مش بيكتب فوقها ولا بيضيف ليها (شرط if مش on conflict):
  -- الكتابة فوق الأساس بتخليه «آخر حالة» مش «الحالة المقاسة».
  create schema if not exists private;
  create table if not exists private.fn_exec_acl_before (
    signature    text not null,
    grantee      text not null,
    grantee_oid  oid  not null,
    privilege    text not null,
    is_grantable boolean not null,
    captured_at  timestamptz not null default now(),
    primary key (signature, grantee_oid, privilege)
  );

  if not exists (
    select 1 from private.fn_exec_acl_before
    where signature = _qual and privilege = 'EXECUTE'
  ) then
    insert into private.fn_exec_acl_before (signature, grantee, grantee_oid, privilege, is_grantable, captured_at)
    select _qual, a.grantee::regrole::text, a.grantee, a.privilege_type, a.is_grantable, now()
    from aclexplode(coalesce(_proacl, acldefault('f', _owner))) a
    where a.privilege_type = 'EXECUTE';
  else
    raise notice 'BASELINE: موجود من قبل — مش هيتكتب فوقه';
  end if;

  -- خط الأساس المعتمد = الحالة المقاسة: {المالك، authenticated، service_role} بلا grant option وبلا PUBLIC.
  -- أي خط أساس غير ده بيرمي: الرجوع منه مش هيرجّع «الحالة اللي كان المفروض تكون».
  select string_agg(b.grantee, ', ' order by b.grantee)
    into _base
  from private.fn_exec_acl_before b
  where b.signature = _qual and b.privilege = 'EXECUTE';

  select string_agg(distinct x.n, ', ' order by x.n)
    into _base_expect
  from (select pg_get_userbyid(_owner)::text as n
        union all select 'authenticated'
        union all select 'service_role') x;

  if _base is distinct from _base_expect
     or exists (select 1 from private.fn_exec_acl_before b
                where b.signature = _qual and b.privilege = 'EXECUTE' and b.is_grantable) then
    raise exception 'ABORTED: خط الأساس (%) مش الحالة المقاسة (%) أو فيه grant option — أعد القياس، مفيش تغيير اتعمل',
      _base, _base_expect;
  end if;

  -- قفل الدفتر + ملكية الـschema: بتتسحب وتتحقق في نفس البلوك، مش مكتوبة ومسكوت عنها.
  execute 'revoke all on table private.fn_exec_acl_before from public, anon, authenticated, service_role';
  execute 'revoke all on schema private from public';

  select c.oid into _ledger from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'private' and c.relname = 'fn_exec_acl_before';

  select n.nspowner into _priv_owner from pg_namespace n where n.nspname = 'private';

  if _priv_owner is distinct from _owner then
    raise exception 'ABORTED: مالك schema private (%) مش مالك الدالة (%) — الدفتر مش تحت سيطرة المالك',
      pg_get_userbyid(_priv_owner), pg_get_userbyid(_owner);
  end if;

  select string_agg(a.grantee::regrole::text || ':' || a.privilege_type, ', ' order by 1)
    into _leaks
  from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
  where c.oid = _ledger
    and a.grantee in (0, 'anon'::regrole, 'authenticated'::regrole, 'service_role'::regrole);

  if _leaks is not null then
    raise exception 'CHECK FAILED: صلاحيات لسه على الدفتر لأدوار التطبيق/PUBLIC: %', _leaks;
  end if;

  if has_table_privilege('anon', _ledger, 'SELECT')
     or has_table_privilege('authenticated', _ledger, 'SELECT')
     or has_table_privilege('service_role', _ledger, 'SELECT') then
    raise exception 'CHECK FAILED: قراءة الدفتر لسه فعّالة لدور تطبيق (تحقق فعّال، مش افتراض)';
  end if;

  if has_schema_privilege('anon', 'private', 'CREATE')
     or has_schema_privilege('authenticated', 'private', 'CREATE') then
    raise exception 'CHECK FAILED: أدوار التطبيق عندها CREATE على schema private';
  end if;

  -- السحب (الاسم المؤهّل مبني من oid الدالة نفسها، مش نص ثابت)
  execute format('revoke execute on function %s from public, anon, authenticated', _qual);

  -- تثبيت منحة service_role (كانت موجودة قبل التغيير: service_role=X/postgres)
  execute format('grant execute on function %s to service_role', _qual);

  -- فحص 1: مفيش EXECUTE لـPUBLIC ولا anon ولا authenticated (القراءة بالـoid)
  select p.proacl into _proacl from pg_proc p where p.oid = _fn;

  select string_agg(a.grantee::regrole::text, ', ' order by a.grantee::regrole::text)
    into _left
  from aclexplode(coalesce(_proacl, acldefault('f', _owner))) a
  where a.privilege_type = 'EXECUTE'
    and (a.grantee = 0
         or a.grantee = 'anon'::regrole
         or a.grantee = 'authenticated'::regrole);

  if _left is not null then
    raise exception 'CHECK FAILED: لسه فيه EXECUTE لـ: %', _left;
  end if;

  -- فحص 1ب (البند ١): قائمة سماح على الحالة الفعّالة، بالميراث.
  -- المسموح = {مالك الدالة، service_role} وبس. أي دور تاني عنده EXECUTE فعّالة (صريح أو عن طريق
  -- عضوية الأدوار) بيمنع التنفيذ. فحص الإلغاء أعلاه بيسأل عن تلات أدوار؛ ده بيسأل عن كل الأدوار.
  select coalesce(string_agg(r.rolname, ', ' order by r.rolname), '(none)')
    into _roles
  from pg_roles r
  where not r.rolsuper
    and has_function_privilege(r.oid, _fn, 'EXECUTE');

  select string_agg(distinct x.n, ', ' order by x.n)
    into _expect
  from (select 'service_role'::text as n
        union all
        select r.rolname from pg_roles r where r.oid = _owner and not r.rolsuper) x;

  select coalesce(string_agg(r.rolname, ', ' order by r.rolname), '(none)')
    into _supers
  from pg_roles r
  where r.rolsuper;

  if _roles is distinct from _expect then
    raise exception 'CHECK FAILED: الأدوار غير الفائقة اللي عندها EXECUTE الفعّالة (بالميراث) = {%} — المسموح {%} وبس',
      _roles, _expect;
  end if;

  -- فحص 2: الحالة الفعّالة لكل دور + المالك
  select has_function_privilege('authenticated', _fn, 'EXECUTE'),
         has_function_privilege('anon', _fn, 'EXECUTE'),
         has_function_privilege('postgres', _fn, 'EXECUTE'),
         has_function_privilege('service_role', _fn, 'EXECUTE')
    into _exec_auth, _exec_anon, _exec_owner, _exec_svc;

  raise notice 'AFTER: authenticated=%, anon=%, owner(postgres)=%, service_role=%',
    _exec_auth, _exec_anon, _exec_owner, _exec_svc;

  if _exec_auth or _exec_anon then
    raise exception 'CHECK FAILED: المنحة لسه شغالة (authenticated=%, anon=%)', _exec_auth, _exec_anon;
  end if;

  if not _exec_owner then
    raise exception 'CHECK FAILED: المالك postgres مش قادر ينفّذ — مسار handle_new_user هيتكسر';
  end if;

  if not _exec_svc then
    raise exception 'CHECK FAILED: service_role مش قادر ينفّذ — مسار التجهيز من السيرفر هيتكسر';
  end if;

  -- فحص 3أ: التريجر لسه موجود على auth.users
  if not exists (
    select 1 from pg_trigger t
    join pg_class c on c.oid = t.tgrelid
    join pg_namespace ns on ns.oid = c.relnamespace
    where ns.nspname = 'auth' and c.relname = 'users' and t.tgname = 'on_auth_user_created'
  ) then
    raise exception 'CHECK FAILED: تريجر on_auth_user_created مش موجود على auth.users';
  end if;

  -- فحص 3ب (البند ٣): handle_new_user — النمط والمالك شرط، والفحص في نفس البلوك.
  -- الاسم لازم يخص دالة واحدة بالظبط، عشان القراءة بالاسم تبقى بلا التباس.
  select count(*) into _hnu_n
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'handle_new_user';

  if _hnu_n <> 1 then
    raise exception 'ABORTED: عدد دوال public.handle_new_user = % — لازم واحدة بالظبط، أعد القياس', _hnu_n;
  end if;

  select p.prosecdef, p.proowner, p.prosrc
    into _hnu_def, _hnu_owner, _hnu_src
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'handle_new_user';

  if not _hnu_def then
    raise exception 'CHECK FAILED: handle_new_user مش SECURITY DEFINER — مش هتشتغل كمالك الدالة، السحب بيكسر التريجر';
  end if;

  if _hnu_owner is distinct from _owner then
    raise exception 'CHECK FAILED: مالك handle_new_user (%) مش مالك assign_new_user_role (%) — مسار التجهيز مش مضمون',
      pg_get_userbyid(_hnu_owner), pg_get_userbyid(_owner);
  end if;

  -- فحص 3ج (البند ٣): النداء. إثبات مرجعي مش سلوكي، لكنه أقوى من «الاسم مذكور»:
  --   (أ) دالة واحدة بس بالاسم في public (تحقق تحت) ⇒ مفيش overload يلتقط النداء؛
  --   (ب) الاسم مذكور كمعرّف مستقل ومتبوع بقوس — مش جزء من اسم أطول ومش في تعليق نصي وحده.
  select count(*) into _hnu_n
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'assign_new_user_role';

  if _hnu_n <> 1 then
    raise exception 'CHECK FAILED: عدد دوال assign_new_user_role في public = % — النداء مش مضمون (H01 الأول لو القاعدة جديدة)، أعد القياس', _hnu_n;
  end if;

  if position('assign_new_user_role' in _hnu_src) = 0
     or _hnu_src !~ '\massign_new_user_role\M\s*\(' then
    raise exception 'CHECK FAILED: handle_new_user مش فيها نداء assign_new_user_role( — لو القاعدة لسه ما جاهاش H01 ده المتوقع (H01 الأول)، وإلا أعد القياس';
  end if;

  raise notice 'OK: EXECUTE اتسحب من public/anon/authenticated، والأدوار غير الفائقة اللي عندها EXECUTE = {%)، وservice_role والمالك سليمين. خط الأساس = {%} (ثابت، مش لقطة لكل تشغيل). أدوار فائقة (خارج الـACL): %',
    _roles, _base, _supers;
end
$mig$;
