-- ============================================================================
-- migration_log — سجل الميجريشنز نفسه، جوّه الريبو
--
-- المشكلة: الجدول ده ما كانش في الريبو. الرانر (run_package.sh) هو اللي بيدخل
-- فيه بعد ما ينفّذ حزمة على المنشورة، والبوابة بتتعامل مع غيابه بـ
-- cond2: skipped. فقاعدة مبنية من الصفر كانت بتشتغل بنظام نصّه مش موجود، وأي
-- صف ledger في ميجريشن كان بيقع بـ42P01.
--
-- التعريف مسحوب من المنشورة بالحرف (2026-12-28): ٩ أعمدة · مفتاح أساسي ·
-- فريد على (filename, file_sha256) · check على environment · RLS مفعّلة بصفر
-- سياسات · أربع تريجرات — تلاتة بتمنع التعديل والحذف والتفريغ، وواحدة بتختم
-- applied_by وapplied_at.
--
-- التريجرات مش رفاهية: سجل بيتعدّل مش سجل. وهي اللي بتخلي صفوف الـledger
-- معناها.
--
-- المنح بالحرف من المنشورة: postgres وservice_role بس. مفيش authenticated
-- ومفيش anon: قراءة السجل لأي مستخدم مسجّل معناها أسماء ملفات وبصمات وملاحظات
-- تنفيذ المنصة كلها — نفس عيب backup_runs في جدول تاني. أي لوحة محتاجة قراءة
-- تاخدها من دالة service_role أو SECURITY DEFINER، مش من الجدول مباشرة.
--
-- مفيش تحكم معاملة: الرانر بيملك المعاملة.
-- ============================================================================

create table if not exists public.migration_log (
  id              bigserial primary key,
  filename        text        not null,
  file_sha256     text        not null,
  file_lines      integer     not null,
  environment     text        not null,
  applied_at      timestamptz not null default now(),
  applied_by      text        not null default session_user,
  touched_objects text[]      not null default '{}'::text[],
  note            text,
  constraint migration_log_filename_sha_key unique (filename, file_sha256),
  constraint migration_log_environment_chk check (environment in ('published','copy'))
);

-- نفس فحص الأعمدة الإلزامية اللي في backup_runs: create table if not exists مش
-- بتلمس جدول موجود، فجدول بنفس الاسم وناقصه عمود كان هيقع في نص الحزمة.
do $chk$
declare _missing text;
begin
  select string_agg(c, ', ' order by c) into _missing
    from unnest(array['id','filename','file_sha256','file_lines','environment',
                      'applied_at','applied_by','touched_objects','note']) as c
   where not exists (select 1 from information_schema.columns
                      where table_schema = 'public' and table_name = 'migration_log'
                        and column_name = c);
  if _missing is not null then
    raise exception 'MIGRATION_LOG_ABORTED: الجدول موجود وناقصه أعمدة: %', _missing;
  end if;
end $chk$;

alter table public.migration_log enable row level security;

create or replace function public.migration_log_append_only()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  raise exception 'migration_log append-only: % مرفوض', tg_op;
end;
$function$;

create or replace function public.migration_log_stamp()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  new.applied_by := session_user;
  new.applied_at := now();
  return new;
end;
$function$;

drop trigger if exists migration_log_no_update on public.migration_log;
create trigger migration_log_no_update before update on public.migration_log
  for each row execute function public.migration_log_append_only();

drop trigger if exists migration_log_no_delete on public.migration_log;
create trigger migration_log_no_delete before delete on public.migration_log
  for each row execute function public.migration_log_append_only();

drop trigger if exists migration_log_no_truncate on public.migration_log;
create trigger migration_log_no_truncate before truncate on public.migration_log
  for each statement execute function public.migration_log_append_only();

drop trigger if exists migration_log_stamp on public.migration_log;
create trigger migration_log_stamp before insert on public.migration_log
  for each row execute function public.migration_log_stamp();

revoke all on public.migration_log from anon, authenticated;
-- service_role كان ممنوح له delete/truncate/update — بالظبط اللي التريجرات بترفضه.
-- النهاردة التريجرات بتمنع، بس ده دفاع بيلغي نفسه: disable trigger للصيانة ونسي
-- يرجعها، وservice_role يبقى عنده وصول كامل لسجل المفروض إنه append-only.
-- المنح يبقى قد اللي التريجرات بتسمحه: قراءة وإضافة وبس.
revoke all on public.migration_log from service_role;
grant select, insert on public.migration_log to service_role;
grant all on public.migration_log to postgres;

-- فحص سلوكي: الإضافة مسموحة، والتعديل والحذف والتفريغ مرفوضين.
-- البلوك بيترجع في الآخر (PROBE_ROLLBACK) فمفيش صف بيفضل.
do $probe$
declare _n int;
begin
  insert into public.migration_log (filename, file_sha256, file_lines, environment, touched_objects, note)
  values ('__probe_migration_log__', repeat('0', 64), 1, 'copy', '{}', 'probe');

  begin
    update public.migration_log set note = 'x' where filename = '__probe_migration_log__';
    raise exception 'MIGRATION_LOG_MUTABLE: التعديل عدّى — وقف';
  exception when others then
    if sqlerrm like 'MIGRATION_LOG_MUTABLE%' then raise; end if;
  end;

  begin
    delete from public.migration_log where filename = '__probe_migration_log__';
    raise exception 'MIGRATION_LOG_MUTABLE: الحذف عدّى — وقف';
  exception when others then
    if sqlerrm like 'MIGRATION_LOG_MUTABLE%' then raise; end if;
  end;

  select count(*) into _n from public.migration_log where filename = '__probe_migration_log__';
  if _n <> 1 then
    raise exception 'MIGRATION_LOG_PROBE: الصف اختفى (%)', _n;
  end if;

  raise notice 'migration_log: جدول + RLS + ٤ تريجرات · التعديل والحذف مرفوضين · الصف التجريبي هيرجع';
  raise exception 'PROBE_ROLLBACK';
exception when others then
  if sqlerrm = 'PROBE_ROLLBACK' then
    raise notice 'migration_log probe rolled back';
  else
    raise;
  end if;
end $probe$;
