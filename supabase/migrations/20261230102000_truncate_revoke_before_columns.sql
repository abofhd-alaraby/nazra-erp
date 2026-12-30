-- 20261230102000_truncate_revoke_before_columns
-- الجدول private.truncate_revoke_before اتعمل في 20261229021000 بتلات أعمدة،
-- والشغّالة عندها سبعة. create table if not exists مش بيوسّع، فالبناء بيعمل جدول
-- تاني بنفس الاسم. الأربعة الناقصة (تعريفهم من كتالوج الشغّالة حرفيًا):
--   nspname    text    NOT NULL
--   relkind    "char"  NOT NULL
--   obj_oid    oid     NOT NULL
--   acl_before text    NULL
--
-- ملاحظة: الشغّالة الـpkey عندها (obj_oid, role_name)، والريبو (relname, role_name).
-- مش بنلمس الـpkey هنا: 20261229021000 بتعمل insert ... on conflict (relname, role_name)
-- وتغيير الـpkey بيكسرها. محتاج قرار منفصل.

alter table private.truncate_revoke_before
  add column if not exists nspname    text,
  add column if not exists relkind    "char",
  add column if not exists obj_oid    oid,
  add column if not exists acl_before text;

-- backfill للصفوف اللي اتكتبت قبل الأعمدة دي
update private.truncate_revoke_before t
   set nspname = n.nspname,
       relkind = c.relkind,
       obj_oid = c.oid
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
 where c.relname = t.relname
   and n.nspname = 'public'
   and (t.nspname is null or t.relkind is null or t.obj_oid is null);

-- لو فضل صف مالوش جدول مطابق، نفشل بصوت عالي بدل ما نخزّن قيمة غلط
do $chk$
begin
  if exists (
    select 1 from private.truncate_revoke_before
     where nspname is null or relkind is null or obj_oid is null
  ) then
    raise exception 'truncate_revoke_before: صفوف مالهاش جدول مطابق في public — مش هنحط NOT NULL على قيم غلط';
  end if;
end
$chk$;

alter table private.truncate_revoke_before
  alter column nspname set not null,
  alter column relkind set not null,
  alter column obj_oid set not null;
