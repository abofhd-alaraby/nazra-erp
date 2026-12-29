-- =====================================================================
-- runner     : أي رانر (الملف بيملك المعاملة — begin; أول عبارة وcommit; آخر سطر)
-- H01 — البريفلايت: خط أساس سياسات RLS قبل التركيب
-- الترتيب: اسم الملف قبل 20261228210000 عشان مسار البناء يشغّله قبل H01.
--
-- السبب: رجوع H01 بيشيل منح الكتابة، وسياسات RLS اللي الحزمة §2 بتشيلها مش بترجع
-- (نصّها مش في الحزمة). فمن غير خط أساس، الرجوع بيعلن حالة ومش بيثبت إنها الأصل.
-- الملف ده بيسجّل الحالة قبل التركيب: صف لكل سياسة على `tenants` و`user_tenants`
-- (الاسم والـcmd والـpermissive والأدوار وqual وwith_check) + بصمة واحدة للسجل كله.
--
-- نفس نمط `private.fn_exec_acl_before` في حزمة سحب الإسناد: تسجيل قبل، ومقارنة بعد.
--
-- مش بيكتب فوق خط أساس موجود: لو الجدولين فيهم سجل، بيطبع البصمة وبيقف. إعادة
-- التسجيل بعد H01 بتخلّي «الأصل» هو حالة ما بعد الحزمة، وده بيبطّل الغرض.
--
-- مفيش أوامر psql في الملف. الذرّية: begin; هنا وcommit; آخر سطر.
-- =====================================================================

begin;

create schema if not exists private;

create table if not exists private.policy_baseline (
  table_name  text        not null,
  policy_name text        not null,
  cmd         text        not null,
  permissive  text,
  roles       name[],
  qual        text,
  with_check  text,
  primary key (table_name, policy_name)
);

create table if not exists private.policy_baseline_meta (
  id          int         primary key,
  fingerprint text        not null,
  row_count   int         not null,
  captured_at timestamptz not null default now(),
  captured_by text        not null default current_user,
  constraint policy_baseline_meta_single check (id = 1)
);

revoke all on private.policy_baseline      from public, anon, authenticated;
revoke all on private.policy_baseline_meta from public, anon, authenticated;

do $pf$
declare
  _have   text;
  _n      int;
  _fp     text;
  _inv    text;
begin
  select m.fingerprint into _have from private.policy_baseline_meta m where m.id = 1;

  if _have is not null then
    select count(*), string_agg(b.table_name || ':' || b.policy_name || '[' || b.cmd || ']', ' · ' order by b.table_name, b.policy_name)
      into _n, _inv
      from private.policy_baseline b;
    raise notice 'PREFLIGHT: خط الأساس موجود من قبل (بصمة % · % صف) — مفيش إعادة كتابة. الحالة المسجّلة: %', _have, _n, coalesce(_inv, 'مفيش أي سياسة');
    return;
  end if;

  insert into private.policy_baseline (table_name, policy_name, cmd, permissive, roles, qual, with_check)
  select p.tablename, p.policyname, p.cmd, p.permissive, p.roles, p.qual, p.with_check
    from pg_policies p
   where p.schemaname = 'public'
     and p.tablename in ('tenants','user_tenants');

  select count(*), string_agg(b.table_name || ':' || b.policy_name || '[' || b.cmd || ']', ' · ' order by b.table_name, b.policy_name)
    into _n, _inv
    from private.policy_baseline b;

  select md5(string_agg(x, '|' order by x)) into _fp
    from (select b.table_name || ':' || b.policy_name || ':' || b.cmd || ':' ||
                 coalesce(b.permissive, '') || ':' || coalesce(array_to_string(b.roles, ','), '') || ':' ||
                 coalesce(b.qual, '') || ':' || coalesce(b.with_check, '') as x
            from private.policy_baseline b) t;

  insert into private.policy_baseline_meta (id, fingerprint, row_count)
  values (1, coalesce(_fp, '<فاضي>'), _n);

  raise notice 'PREFLIGHT: خط أساس السياسات اتسجّل — % صف · بصمة % · الحالة: %', _n, coalesce(_fp, '<فاضي>'), coalesce(_inv, 'مفيش أي سياسة');
end
$pf$;

commit;
