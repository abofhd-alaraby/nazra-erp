-- ============================================================================
-- 20261231123000_deployment_identity — هوية الوجهة، والوجهة في سجل الميجريشنز.
--
-- المشكلة اللي الملف ده بيقفلها:
--   1. migration_log مكانش فيه project_ref ولا host. الصف كان بيقول «حزمة X اتنفذت
--      في بيئة published» — وpublished دي قيمة ثابتة كتبها السكربت بنفسه (سطر 137
--      في run_package.sh)، يعني الصف ما كانش بيسجل وجهة، كان بيسجل نية السكربت.
--   2. applied_by = session_user = postgres على أي مشروع، فسطرين على مشروعين
--      مختلفين ميتفرقوش.
--
-- الحل: القاعدة بتعلن هي مين (صف واحد في deployment_identity، بيتكتب مرة واحدة
-- بأمر إداري)، والسجل بياخد الوجهة من القاعدة وقت التنفيذ:
--   target_ref  ← deployment_target_ref()  (من صف الهوية، أو UNREGISTERED)
--   target_host ← deployment_target_host() (inet_server_addr:port — من السيرفر)
--   environment ← deployment_environment() (من صف الهوية، مش من السكربت)
-- والتريجر بيغيّر القيم دي فوق أي قيمة يبعتها المتصل، فمفيش متصل يقدر يكتب وجهة.
--
-- اللي الملف ده مش بيمنعه (بصراحة): مفيش حاجة جوه القاعدة تمنع صف هوية مغلوط
-- يتكتب بأمر إداري غلط. اللي بيمنع ده هو البوابة قبل التنفيذ (target_guard.sh)
-- + إن كتابة الصف محتاجة تأكيد صريح (register_target.sh). النسخة الاحتياطية
-- بتحمل صف الهوية معاها، فقاعدة اترجعت من نسخة بتحمل هوية الأصل — host_marker
-- هو اللي بيكشف ده، لأنه بيتسجل من عنوان السيرفر وقت التسجيل.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create table if not exists public.deployment_identity (
  singleton     boolean     primary key default true,
  project_ref   text,
  environment   text        not null default 'copy',
  host_marker   text,
  registered_at timestamptz,
  registered_by text,
  note          text,
  constraint deployment_identity_singleton_chk check (singleton),
  constraint deployment_identity_env_chk check (environment in ('published','copy')),
  -- قاعدة بتعلن نفسها منشورة لازم يكون معاها ref. وإلا "published" تبقى دعوى بلا هوية.
  constraint deployment_identity_published_needs_ref_chk
    check (environment <> 'published' or project_ref is not null),
  constraint deployment_identity_ref_shape_chk
    check (project_ref is null or project_ref ~ '^[a-z0-9][a-z0-9-]{1,40}$')
);

comment on table public.deployment_identity is
  'صف واحد: مين القاعدة دي. project_ref وenvironment بيتكتبوا بأمر إداري (register_target.sh)، وhost_marker بيتسجل من عنوان السيرفر وقت التسجيل.';

alter table public.deployment_identity enable row level security;
revoke all on public.deployment_identity from anon, authenticated;
revoke all on public.deployment_identity from service_role;
grant select on public.deployment_identity to service_role;
grant all on public.deployment_identity to postgres;

-- القيم اللي بتتولد جوه القاعدة. مفيش باراميتر ولا GUC بيدخل فيها.
create or replace function public.deployment_target_host()
returns text
language sql
stable
set search_path to 'public'
as $fn$
  -- host() مش ::text: نص الـinet بيطبع قناع الشبكة (127.0.0.1/32)، والقناع مش جزء
  -- من هوية الوجهة — اتحاد في CI (DB gates #14) لما target_host اتكتب بالقناع.
  select coalesce(host(inet_server_addr()), 'local') || ':' || coalesce(inet_server_port()::text, '-');
$fn$;

create or replace function public.deployment_target_ref()
returns text
language sql
stable
set search_path to 'public'
as $fn$
  -- تلات حالات، مش اتنين: صف مقروء بمرجع · صف موجود بس مش مقروء · مفيش صف.
  -- «مش مقروء» بتتحدد من الكتالوج مش من الرؤية: RLS مفعّلة + المستدعي مش المالك ومش
  -- BYPASSRLS + مفيش سياسة تخصه. الفرق مهم: «مفيش هوية» حالة معروفة، و«مش قادر أقراها»
  -- حالة تحقق، والاتنين مش نفس الرفض.
  select case
    when exists (select 1 from public.deployment_identity where project_ref is not null)
      then (select project_ref from public.deployment_identity where project_ref is not null)
    when exists (select 1 from public.deployment_identity)
      then 'UNREADABLE'
    when coalesce((select c.relrowsecurity from pg_class c
                     join pg_namespace n on n.oid = c.relnamespace
                    where n.nspname = 'public' and c.relname = 'deployment_identity'), false)
         and not coalesce((select pg_has_role(current_user, c.relowner, 'USAGE') from pg_class c
                             join pg_namespace n on n.oid = c.relnamespace
                            where n.nspname = 'public' and c.relname = 'deployment_identity'), false)
         and not exists (select 1 from pg_policies
                          where schemaname = 'public' and tablename = 'deployment_identity')
      then 'UNREADABLE'
    else 'UNREGISTERED'
  end;
$fn$;

create or replace function public.deployment_environment()
returns text
language sql
stable
set search_path to 'public'
as $fn$
  -- قاعدة مش مسجّلة بتتسجل copy، وده أضعف ادعاء مش أقواه.
  select coalesce((select environment from public.deployment_identity where project_ref is not null), 'copy');
$fn$;

-- الدوال التلاتة بتاخد EXECUTE افتراضي لـPUBLIC (ده سلوك Postgres لكل دالة). الدوال دي
-- بتقرا صف الهوية وبتحسب عنوان السيرفر، ومش لازم تكون متاحة لـanon/authenticated: بنسحب
-- التنفيذ منهم وبنمنحه للأدوار اللي محتاجاه بس (postgres + service_role). سحب التنفيذ
-- مابيكسرش التريجر (صلاحية تنفيذ دالة التريجر بتتفحص وقت CREATE TRIGGER)، لكنه بيتفحص
-- للـdefault بتاع الأعمدة — وده بيشتغل بدور الكاتب، فالمنح لازم يشمل دور التنفيذ.
revoke all on function public.deployment_target_host()  from public, anon, authenticated;
revoke all on function public.deployment_target_ref()   from public, anon, authenticated;
revoke all on function public.deployment_environment()  from public, anon, authenticated;
grant execute on function public.deployment_target_host() to postgres, service_role;
grant execute on function public.deployment_target_ref()  to postgres, service_role;
grant execute on function public.deployment_environment() to postgres, service_role;

-- الأعمدة: القيمة الافتراضية للصفوف الجديدة من القاعدة. الصفوف القديمة بتاخد
-- PRE-IDENTITY بصراحة — أحسن من إني أدّيها وجهة النهاردة وأدّعي إنها كانت كده.
alter table public.migration_log add column if not exists target_ref  text not null default 'PRE-IDENTITY';
alter table public.migration_log add column if not exists target_host text not null default 'PRE-IDENTITY';
alter table public.migration_log alter column target_ref  set default public.deployment_target_ref();
alter table public.migration_log alter column target_host set default public.deployment_target_host();

comment on column public.migration_log.target_ref is
  'من القاعدة وقت التنفيذ (deployment_target_ref). المتصل مبيبعتهاش.';
-- attempt_id: كل محاولة تنفيذ ليها معرّفها. محاولتين مش هيتخلطوا في السجل حتى لو
-- نفس الحزمة، وفريد: صف واحد لكل محاولة.
alter table public.migration_log add column if not exists attempt_id text;
create unique index if not exists migration_log_attempt_id_key on public.migration_log (attempt_id);

comment on column public.migration_log.target_host is
  'inet_server_addr:port وقت التنفيذ. مش من PGHOST.';

-- الختم: بيغيّر applied_by/applied_at (زي الأول) وكمان الوجهة، فوق أي قيمة وصلت.
create or replace function public.migration_log_stamp()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  new.applied_by  := session_user;
  new.applied_at  := now();
  new.target_ref  := public.deployment_target_ref();
  new.target_host := public.deployment_target_host();
  new.environment := public.deployment_environment();

  -- إلزام، مش توثيق: لو المعاملة فيها وجهة معتمدة مثبتة (target_assert.sql بيثبتها
  -- بعد ما يقارنها)، سطر السجل لازم يطابقها. الاختلاف — مثلًا حزمة غيّرت صف الهوية في
  -- نص المعاملة — = استثناء = رجوع المعاملة كلها قبل التثبيت، مش سطر بيتكتب وبعدين
  -- نكتشف إنه بيقول حاجة تانية.
  if current_setting('nazra.asserted_target_ref', true) is not null
     and new.target_ref is distinct from current_setting('nazra.asserted_target_ref', true) then
    raise exception 'TARGET_LOG_MISMATCH: الوجهة المعتمدة % وسطر السجل بيقول % — مفيش تثبيت.',
      current_setting('nazra.asserted_target_ref'), new.target_ref;
  end if;
  return new;
end;
$function$;

-- فحص سلوكي: متصل بيبعت وجهة غلط (published + ref ملفّق) والصف لازم يطلع بوجهة
-- القاعدة. الصف بيرجع في الآخر (PROBE_ROLLBACK) فمفيش أثر.
do $probe$
declare r public.migration_log;
begin
  insert into public.migration_log
    (filename, file_sha256, file_lines, environment, target_ref, target_host, touched_objects, note)
  values
    ('__probe_deployment_identity__', repeat('0', 64), 1, 'published', 'caller-lie', 'caller-lie', '{}', 'probe')
  returning * into r;

  if r.target_ref <> public.deployment_target_ref()
     or r.target_host <> public.deployment_target_host()
     or r.environment <> public.deployment_environment() then
    raise exception 'DEPLOYMENT_IDENTITY_PROBE: المتصل قدر يحدد وجهة الصف (ref=% host=% env=%)',
      r.target_ref, r.target_host, r.environment;
  end if;

  raise notice 'deployment_identity: الوجهة اتولدت جوه القاعدة (ref=% host=% env=%)',
    r.target_ref, r.target_host, r.environment;
  raise exception 'PROBE_ROLLBACK';
exception when others then
  if sqlerrm = 'PROBE_ROLLBACK' then
    raise notice 'deployment_identity probe rolled back';
  else
    raise;
  end if;
end $probe$;
