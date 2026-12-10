-- 20261210132000_migration_log.sql — جدول public.migration_log (append-only، RLS بلا policy، ختم من الجلسة، environment معلنة، touched_objects) — sha256(الأسطر ٢..N) = 4773fceeca1de91a08d26e8fe12fb6609c6d120dc264aeb2a69dd94c0790db47
-- ============================================================================
--  public.migration_log — سجل تنفيذ ملفات الميجريشن
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  السبب: مفيش سجل تنفيذ على القاعدة المنشورة. supabase_migrations مش موجود
--  أصلًا، فمفيش طريقة تعرف مين نفّذ إيه ولا إمتى.
--
--  التصميم:
--   • الجدول append-only: تريجر بيرفض UPDATE و DELETE و TRUNCATE بـraise.
--     الكتابة والقراءة بس، مفيش تعديل ومفيش مسح.
--   • applied_by و applied_at بيتكتبوا من الجلسة (session_user / now()) في
--     تريجر before insert — لو الملف كتبهم بنفسه بيتقالبوا. مش من نص الملف.
--   • environment لازم تتعلن من بره الملف: set nazra.env = 'published' أو 'copy'.
--     الملف بيرفض ينفّذ من غيرها، عشان مايتسجلش «published» وهو على نسخة.
--   • touched_objects: أسماء الكائنات اللي الملف لمسها، بصيغة
--       table:public.x   function:public.f   constraint:public.t.c
--       trigger:public.t.g   index:public.i   view:public.v   policy:public.t.p
--     عشان نقدر ندوّر بالكائن مش بالملف.
--   • insert الملف نفسه في آخر الملف وجوه نفس المعاملة: لو الملف اترجع،
--     الصف اترجع معاه. سجل بيقول «اتنفّذ» وحاجة ما اتنفّذتش أسوأ من مفيش سجل.
--   • أي DDL يدوي بدون ملف يتسجّل بنفس الطريقة:
--       insert into public.migration_log
--         (filename, file_sha256, file_lines, environment, touched_objects, note)
--       values ('manual', <sha256 نص الـDDL>, <عدد سطوره>, 'published',
--               '{table:public.x}', 'إيه اللي اتعمل');
--     applied_by و applied_at بيتكتبوا لوحدهم.
--
--  الهاش المسجّل للملف ده نفسه بيغطي الأسطر ٢..(السطر اللي قبل علامة
--  «نهاية الملف المسجّل»)، لأن السطر اللي بيسجّل الهاش ما ينفعش يحتوي هاش نفسه.
-- ============================================================================

begin;

-- ---------------------------------------------------------------------------
--  ٠) البيئة المعلنة — من غيرها الملف يرفض
-- ---------------------------------------------------------------------------
do $env$
declare v_env text;
begin
  v_env := current_setting('nazra.env', true);
  if v_env is null or btrim(v_env) = '' then
    raise exception 'مفيش بيئة معلنة: شغّل قبل الملف  set nazra.env = ''published'';  أو  ''copy''';
  end if;
  if v_env not in ('published', 'copy') then
    raise exception 'بيئة غير معروفة: % — المسموح published أو copy', v_env;
  end if;
  raise notice 'البيئة المعلنة: %', v_env;
end
$env$;

select 'قبل' as phase, to_regclass('public.migration_log') as table_exists;

-- ---------------------------------------------------------------------------
--  ١) الجدول
-- ---------------------------------------------------------------------------
create table if not exists public.migration_log (
  id              bigserial   primary key,
  filename        text        not null,
  file_sha256     text        not null,
  file_lines      integer     not null,
  environment     text        not null,
  applied_at      timestamptz not null default now(),
  applied_by      text        not null default session_user,
  touched_objects text[]      not null default '{}',
  note            text,
  constraint migration_log_filename_sha_key unique (filename, file_sha256),
  constraint migration_log_environment_chk check (environment in ('published', 'copy'))
);

-- ---------------------------------------------------------------------------
--  ٢) الوصول: RLS مفعّل بلا أي policy = مفيش وصول لغير المالك
-- ---------------------------------------------------------------------------
alter table public.migration_log enable row level security;
revoke all on public.migration_log from public, anon, authenticated;
grant select on public.migration_log to service_role;
revoke all on sequence public.migration_log_id_seq from public, anon, authenticated;

-- ---------------------------------------------------------------------------
--  ٣) ختم الصف من الجلسة (مش من نص الملف)
-- ---------------------------------------------------------------------------
create or replace function public.migration_log_stamp()
returns trigger
language plpgsql
set search_path to 'public'
as $fn$
begin
  new.applied_by := session_user;
  new.applied_at := now();
  return new;
end;
$fn$;

-- ---------------------------------------------------------------------------
--  ٤) append-only: رفض التعديل والمسح
-- ---------------------------------------------------------------------------
create or replace function public.migration_log_append_only()
returns trigger
language plpgsql
set search_path to 'public'
as $fn$
begin
  raise exception 'migration_log append-only: % مرفوض', tg_op;
end;
$fn$;

drop trigger if exists migration_log_stamp on public.migration_log;
create trigger migration_log_stamp
  before insert on public.migration_log
  for each row execute function public.migration_log_stamp();

drop trigger if exists migration_log_no_update on public.migration_log;
create trigger migration_log_no_update
  before update on public.migration_log
  for each row execute function public.migration_log_append_only();

drop trigger if exists migration_log_no_delete on public.migration_log;
create trigger migration_log_no_delete
  before delete on public.migration_log
  for each row execute function public.migration_log_append_only();

drop trigger if exists migration_log_no_truncate on public.migration_log;
create trigger migration_log_no_truncate
  before truncate on public.migration_log
  for each statement execute function public.migration_log_append_only();

-- ---------------------------------------------------------------------------
--  ٥) تسجيل التلات ملفات اللي اتنفّذت النهاردة (الكائنات من نص الملفات نفسها)
-- ---------------------------------------------------------------------------
insert into public.migration_log
  (filename, file_sha256, file_lines, environment, applied_at, touched_objects, note)
values
  ('fix-20261210-function-grants-exec-only.sql',
   'bc4dc225e6af35ae2948d3ba7aa7a0870c4d4dce265967fbd8e51affb030c51d',
   536, 'published', '2026-12-10 10:10:29+02',
   array['function:public.create_journal_for_goods_receipt',
         'function:public.create_journal_for_delivery_note',
         'function:private.doc_state',
         'function:public.is_tenant_member',
         'function:public.create_journal_for_goods_receipt_unguarded',
         'function:public.create_journal_for_delivery_note_unguarded',
         'function:private.doc_state_unguarded'],
   'حزمة الصلاحيات: revoke/grant + rename التلات دوال لنسخ _unguarded + استبدال is_tenant_member'),
  ('20261210123000_ensure_logistics_accounts_keys_and_code_index.sql',
   '78c577dcb03dea921a096425d117384909df83c82789256709de53632c97710d',
   394, 'published', '2026-12-10 10:19:57+02',
   array['function:public.ensure_logistics_posting_accounts',
         'table:public.chart_of_accounts',
         'constraint:public.chart_of_accounts.chart_of_accounts_code_key'],
   'ensure_logistics_posting_accounts (balance_type + GR_IR) + chart_of_accounts_code_key → unique (tenant_id, code)'),
  ('20261210121000_tenant_guard_in_function_body.sql',
   '71232da7c1a1fd79a902af862d23d3bfa7391d7c9f0bbe199730f6e7dc70a0cd',
   313, 'published', '2026-12-10 10:21:03+02',
   array['function:public.create_journal_for_goods_receipt',
         'function:public.create_journal_for_delivery_note',
         'function:private.doc_state',
         'function:public.create_journal_for_goods_receipt_unguarded',
         'function:public.create_journal_for_delivery_note_unguarded',
         'function:private.doc_state_unguarded'],
   'فحص المستأجر جوّه جسم التلات دوال + إسقاط النسخ _unguarded التلاتة')
on conflict (filename, file_sha256) do nothing;

-- ---------------------------------------------------------------------------
--  ٦) تحقق: الجدول، RLS، التريجرات، الصلاحيات، الختم
-- ---------------------------------------------------------------------------
do $verify$
declare
  v_rls boolean; v_pol int; v_rows int; v_trg int; v_bad int;
begin
  select c.relrowsecurity into v_rls
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'migration_log';
  if v_rls is not true then raise exception 'تحقق فشل: RLS مش مفعّل'; end if;

  select count(*) into v_pol from pg_policies
   where schemaname = 'public' and tablename = 'migration_log';
  if v_pol <> 0 then raise exception 'تحقق فشل: فيه % policy على الجدول', v_pol; end if;

  select count(*) into v_trg
    from pg_trigger t join pg_class c on c.oid = t.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'migration_log' and not t.tgisinternal;
  if v_trg < 4 then raise exception 'تحقق فشل: عدد التريجرات % مش ٤', v_trg; end if;

  select count(*) into v_rows from public.migration_log;
  raise notice 'صفوف migration_log بعد التسجيل: %', v_rows;
  if v_rows < 3 then raise exception 'تحقق فشل: الصفوف % أقل من ٣', v_rows; end if;

  select count(*) into v_bad from public.migration_log where applied_by <> session_user;
  if v_bad > 0 then raise exception 'تحقق فشل: % صف applied_by مش من الجلسة', v_bad; end if;

  select count(*) into v_bad from public.migration_log where environment not in ('published','copy');
  if v_bad > 0 then raise exception 'تحقق فشل: % صف بيئة غير معروفة', v_bad; end if;

  if has_table_privilege('authenticated','public.migration_log','SELECT') then
    raise exception 'تحقق فشل: authenticated عنده SELECT'; end if;
  if has_table_privilege('anon','public.migration_log','SELECT') then
    raise exception 'تحقق فشل: anon عنده SELECT'; end if;
  if has_table_privilege('authenticated','public.migration_log','INSERT') then
    raise exception 'تحقق فشل: authenticated عنده INSERT'; end if;
  if not has_table_privilege('service_role','public.migration_log','SELECT') then
    raise exception 'تحقق فشل: service_role مش عنده SELECT'; end if;

  raise notice 'كل التحققات عدّت';
end
$verify$;

-- ---------------------------------------------------------------------------
--  ٧) إثبات إن applied_by و applied_at مش من نص الملف (جوّه savepoint)
-- ---------------------------------------------------------------------------
savepoint s_forge;
insert into public.migration_log
  (filename, file_sha256, file_lines, environment, applied_at, applied_by, touched_objects, note)
values
  ('__forge_test__', 'forge', 1, 'copy',
   '2000-01-01 00:00:00+00', 'forged_user', array[]::text[],
   'اختبار: القيم دي المفروض تتقالب');
do $forge$
declare v_by text; v_at timestamptz;
begin
  select applied_by, applied_at into v_by, v_at
    from public.migration_log where filename = '__forge_test__';
  if v_by is distinct from session_user then
    raise exception 'فشل: applied_by اتاخد من نص الملف (%)', v_by;
  end if;
  if v_at < now() - interval '1 minute' then
    raise exception 'فشل: applied_at اتاخد من نص الملف (%)', v_at;
  end if;
  raise notice 'الختم: applied_by = % (من الجلسة) و applied_at من الساعة', v_by;
end
$forge$;
rollback to savepoint s_forge;

-- ---------------------------------------------------------------------------
--  ٨) إثبات append-only: update / delete / truncate كلهم مرفوضين
-- ---------------------------------------------------------------------------
savepoint s_append_only;
do $ao$
declare v_id bigint;
begin
  select min(id) into v_id from public.migration_log;
  begin
    update public.migration_log set note = 'x' where id = v_id;
    raise exception 'فشل: التحديث عدّى';
  exception when others then
    if sqlerrm like 'migration_log append-only%' then
      raise notice 'UPDATE مرفوض: %', sqlerrm;
    else raise; end if;
  end;
  begin
    delete from public.migration_log where id = v_id;
    raise exception 'فشل: الحذف عدّى';
  exception when others then
    if sqlerrm like 'migration_log append-only%' then
      raise notice 'DELETE مرفوض: %', sqlerrm;
    else raise; end if;
  end;
  begin
    truncate public.migration_log;
    raise exception 'فشل: التفريغ عدّى';
  exception when others then
    if sqlerrm like 'migration_log append-only%' then
      raise notice 'TRUNCATE مرفوض: %', sqlerrm;
    else raise; end if;
  end;
end
$ao$;
rollback to savepoint s_append_only;

-- === نهاية الملف المسجّل (الهاش فوق بيغطي لحد هنا) ===
insert into public.migration_log
  (filename, file_sha256, file_lines, environment, touched_objects, note)
values
  ('20261210132000_migration_log.sql',
   'de7a44e611105e522cf4c87fb33f36779291e167e972cb8a9ee3fde7097f6137',
   289, current_setting('nazra.env'),
   array['table:public.migration_log',
         'function:public.migration_log_stamp',
         'function:public.migration_log_append_only',
         'trigger:public.migration_log.migration_log_stamp',
         'trigger:public.migration_log.migration_log_no_update',
         'trigger:public.migration_log.migration_log_no_delete',
         'trigger:public.migration_log.migration_log_no_truncate',
         'constraint:public.migration_log.migration_log_filename_sha_key',
         'constraint:public.migration_log.migration_log_environment_chk'],
   'سجل migration_log نفسه — الهاش بيغطي الأسطر ٢..(ما قبل علامة نهاية الملف المسجّل)')
on conflict (filename, file_sha256) do nothing;

commit;
