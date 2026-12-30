-- 20261229021000_revoke_truncate_public.sql
-- ============================================================================
-- سبب الملف: `authenticated` معاه `TRUNCATE` على 107 جدول من 125 في `public`،
-- منهم 89 من الـ100 اللي فيهم `tenant_id` — `invoices`, `payments`,
-- `journal_entries`, `customers`, `credit_notes` كلهم فيهم.
--
-- وRLS مش بتغطي `TRUNCATE` أبدًا: مالوش `polcmd`، ومفيش سياسة بتوقفه. الصلاحية
-- هي الحماية الوحيدة، وهي ممنوحة للجميع.
--
-- **الحد:** `TRUNCATE` مش أمر بيوصل من PostgREST، فمفيش مسار HTTP بيفضّي جدول
-- النهاردة. الخطر في اتصال SQL مباشر بدور `authenticated`، وفي أي RPC مستقبلي
-- بالدور ده.
--
-- **و`revoke … on all tables` مش ذرّي:** الجداول اللي `postgres` مش مالكها ومش
-- مانحها بترمي `WARNING: no privileges could be revoked` وتكمّل — مش خطأ.
-- يعني الجملة تقدر «تنجح» وتسيب جداول. اللي بيمنع ده الفحص في الآخر: بيرمي
-- وبيسمّي الجداول. من غيره الحزمة كانت هتطبع نجاح و١٥ جدول لسه مفتوحين.
--
-- الـ18 جدول اللي كانوا مقفولين أصلًا (`migration_log`, `repair_log`,
-- `backup_runs`, `invites`, …) الـ`revoke` عليهم no-op.
--
-- **مدى الفحص = مدى السحب بالحرف:** الاتنين على `relkind in ('r','p','v','m','f')`.
-- النسخة الأولى كانت بتسحب من الخمسة وتتحقق من `r` بس — يعني view أو matview
-- يفضل مفتوح والفحص يعدّي. ده اتصلح قبل أي تطبيق.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create schema if not exists private;

-- ١) تسجيل «قبل» — منح (جدول × دور)، مش جدول بس. التراجع بيعتمد عليه، ولو
--    الدور مش في القايمة التراجع مش هيعرف يرجّعه لمين.
--    وبيتحفظ معاها **هوية الكائن** (سكيما + اسم + relkind + oid) ونص الـACL
--    قبل السحب: كائن اتعمل من جديد بنفس الاسم مش نفس الكائن، والرجوع لازم
--    يقارن الهوية ما يطابقش بالاسم. والـACL نصه هو مرجع «مطابق» في فحص الرجوع.
create table if not exists private.truncate_revoke_before (
  nspname     text not null,
  relname     text not null,
  relkind     "char" not null,
  obj_oid     oid not null,
  role_name   text not null,
  acl_before  text,
  captured_at timestamptz not null default now(),
  primary key (obj_oid, role_name)
);

insert into private.truncate_revoke_before (nspname, relname, relkind, obj_oid, role_name, acl_before)
select n.nspname, c.relname, c.relkind, c.oid, r.role_name,
       array_to_string(c.relacl, ' ')
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  cross join unnest(array['authenticated','anon']) r(role_name)
 where n.nspname = 'public'
   -- نفس مدى السحب بالحرف: `revoke ... on all tables in schema public`
   -- بيغطي الجداول والـviews والـmatviews والـforeign tables، مش الجداول
   -- الأساسية بس. أي مدى أضيق هنا بيخلّي الرجوع ناقص، والفحص بيطمّن على
   -- حاجة تانية غير اللي اتسحبت.
   and c.relkind in ('r','p','v','m','f')
   and to_regrole(r.role_name) is not null
   and has_table_privilege(r.role_name, c.oid, 'TRUNCATE')
on conflict (obj_oid, role_name) do nothing;

-- ١ب) وتسجيل حالة الـdefault قبل التغيير — لكل (دور مانح × دور مستفيد).
--     من غير ده، تراجع على default ماكانش فيه D بيدّي D.
create table if not exists private.truncate_default_before (
  defacl_role text not null,
  role_name   text not null,
  has_truncate boolean not null,
  captured_at timestamptz not null default now(),
  primary key (defacl_role, role_name)
);

insert into private.truncate_default_before (defacl_role, role_name, has_truncate)
select g.defacl_role, r.role_name,
       exists (
         select 1
           from pg_default_acl d
           join pg_namespace n on n.oid = d.defaclnamespace
          where n.nspname = 'public'
            and d.defaclobjtype = 'r'
            and pg_get_userbyid(d.defaclrole) = g.defacl_role
            and array_to_string(d.defaclacl, ' ') ~ (r.role_name || '=[a-z]*D')
       )
  from unnest(array['postgres','supabase_admin']) g(defacl_role)
  cross join unnest(array['authenticated','anon']) r(role_name)
on conflict (defacl_role, role_name) do nothing;

-- ٢) السحب على الموجود.
revoke truncate on all tables in schema public from authenticated, anon;

-- ٣) ومنع الرجوع التلقائي للجداول الجديدة.
alter default privileges for role postgres in schema public
  revoke truncate on tables from authenticated, anon;

-- ٣ب) وsupabase_admin عنده default ACL تاني في نفس المخطط بيمنح arwdDxtm
--     لـanon وauthenticated. postgres مش عضو فيه:
--       alter default privileges for role supabase_admin …
--       → ERROR: permission denied to change default privileges
--     أثره محصور في جدول يعمله supabase_admin. بيفضل مفتوح، ومسجّل هنا عشان
--     ما يتقالش إنه اتقفل. والبوابة بتقيس TRUNCATE لكل جدول، فأي جدول يطلع
--     بصلاحية تفضية بيبان في التقرير.
do $adm$
begin
  if exists (
    select 1 from pg_default_acl d
      join pg_namespace n on n.oid = d.defaclnamespace
     where n.nspname = 'public' and d.defaclobjtype = 'r'
       and pg_get_userbyid(d.defaclrole) = 'supabase_admin'
       and array_to_string(d.defaclacl, ' ') ~ '(authenticated|anon)=[a-z]*D'
  ) then
    raise notice 'supabase_admin default ACL في public لسه بيمنح TRUNCATE — postgres مش عضو فيه، فمش قادر يعدّله';
  end if;
end
$adm$;

-- ٤) الفحص: بيرمي لو أي جدول في public لسه بيسمح بالتفريغ.
do $probe$
declare
  _open text;
  _n int;
begin
  select count(*), string_agg(c.relname, ', ' order by c.relname) into _n, _open
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relkind in ('r','p','v','m','f')
     and (has_table_privilege('authenticated', c.oid, 'TRUNCATE')
       or has_table_privilege('anon',          c.oid, 'TRUNCATE'));

  if _n > 0 then
    raise exception 'TRUNCATE_PROBE_FAILED: % جدول لسه بيسمح بالتفريغ — %', _n, _open;
  end if;

  if exists (
    select 1 from pg_default_acl d
      join pg_namespace n on n.oid = d.defaclnamespace
     where n.nspname = 'public' and d.defaclobjtype = 'r'
       and pg_get_userbyid(d.defaclrole) = 'postgres'
       and array_to_string(d.defaclacl, ' ') ~ '(authenticated|anon)=[a-z]*D'
  ) then
    raise exception 'TRUNCATE_PROBE_FAILED: default privileges لـpostgres لسه بتمنح TRUNCATE لدور عميل';
  end if;

  raise notice 'revoke truncate: صفر جدول في public بيسمح بالتفريغ لauthenticated/anon · وdefault postgres مقفول';
end
$probe$;
