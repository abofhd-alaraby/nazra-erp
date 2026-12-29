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
-- السبب: الدالة SECURITY DEFINER بمالك postgres، وتنفيذها ممنوح لـauthenticated. أي عميل مسجّل يقدر يناديها
-- ويضيف صف دور لأي مستخدم مالوش صف دور، على أي شركة يسميها، بصلاحية المالك ومتجاوزًا RLS على user_roles.
--
-- الحدود المقاسة (مش استنتاج):
--   1. المستهدف لازم يكون بلا أي صف في user_roles (الدالة بترجع null لو فيه صف) — الـ11 مستخدم الحاليين كلهم عندهم صفوف.
--   2. مفيش تصعيد للنفس: الدالة بتضيف صف، ومش بتغيّر دور المستخدم الحالي.
--   3. فيه منح غير مصرّح به على جدول التفويض نفسه من أي عميل مسجّل — وده بيوسّع حدود البند 1.
--   4. البحث عن الدور المخصص بـ`where name = v_name` بدون فلتر مستأجر — بند منفصل، مش بيتصلح هنا.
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
-- الشكل: كل حاجة في do واحد — تسجيل ACL «قبل»، السحب، المنحة، وفحوص بترمي.
-- لا تحكم معاملات في الملف: الأداة بتنفّذه جوه معاملتها.
-- ============================================================================

do $mig$
declare
  _fn         regprocedure;
  _owner      oid;
  _proacl     aclitem[];
  _left       text;
  _exec_auth  boolean;
  _exec_anon  boolean;
  _exec_svc   boolean;
  _exec_owner boolean;
  _hnu_src    text;
begin
  select p.oid, p.proowner, p.proacl
    into _fn, _owner, _proacl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'assign_new_user_role';

  if _fn is null then
    raise exception 'ABORTED: public.assign_new_user_role مش موجودة — مفيش تغيير اتعمل';
  end if;

  if _fn::text <> 'assign_new_user_role(uuid,uuid,boolean)' then
    raise exception 'ABORTED: التوقيع اتغيّر (%) — أعد القياس، مفيش تغيير اتعمل', _fn::text;
  end if;

  -- دفتر الحالة السابقة: الـACL الفعّال (لو proacl فاضي، الفعّال = افتراضي المالك + PUBLIC EXECUTE)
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

  insert into private.fn_exec_acl_before (signature, grantee, grantee_oid, privilege, is_grantable, captured_at)
  select _fn::text, a.grantee::regrole::text, a.grantee, a.privilege_type, a.is_grantable, now()
  from aclexplode(coalesce(_proacl, acldefault('f', _owner))) a
  where a.privilege_type = 'EXECUTE'
  on conflict (signature, grantee_oid, privilege) do nothing;
  -- do nothing مقصود: اللقطة اللي بتتكتب فوق نفسها مش لقطة. لو الحزمة اتنفّذت تاني والصلاحية مسحوبة بالفعل،
  -- السطر ده بيسيب اللقطة الأصلية زي ما هي، فالـROLLBACK بيرجّع الحالة الحقيقية مش الحالة المسحوبة.

  -- السحب
  execute 'revoke execute on function public.assign_new_user_role(uuid, uuid, boolean) from public, anon, authenticated';

  -- تثبيت منحة service_role (كانت موجودة قبل التغيير: service_role=X/postgres)
  execute 'grant execute on function public.assign_new_user_role(uuid, uuid, boolean) to service_role';

  -- فحص 1: مفيش EXECUTE لـPUBLIC ولا anon ولا authenticated
  select p.proacl into _proacl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'assign_new_user_role';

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

  -- فحص 3ب: handle_new_user موجودة (حالة منفصلة — الغياب بيرمي مش بيعدّي)
  select p.prosrc into _hnu_src
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'handle_new_user';

  if _hnu_src is null then
    raise exception 'CHECK FAILED: public.handle_new_user مش موجودة — مسار التجهيز اتغيّر، أعد القياس';
  end if;

  -- فحص 3ج: وهي فعلاً بتنده الدالة
  if position('assign_new_user_role' in _hnu_src) = 0 then
    raise exception 'CHECK FAILED: handle_new_user موجودة بس مش بتنادي assign_new_user_role — أعد القياس';
  end if;

  raise notice 'OK: EXECUTE اتسحب من public/anon/authenticated، وservice_role والمالك سليمين، والتريجر لسه بينده الدالة';
end
$mig$;
