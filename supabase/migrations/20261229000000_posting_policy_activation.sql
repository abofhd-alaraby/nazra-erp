-- 20261229000000_posting_policy_activation.sql
-- ============================================================================
-- سبب الملف: الجدول موجود على المنشورة ومش في الريبو، وهو مش سجل تاريخي —
-- nz_assert_invoice_totals بتقرا منه:
--     select policy_version into _ver from posting_policy_activation
--      where policy_key='invoice_totals' order by activated_at desc limit 1;
--     if _ver is null then raise 'INVOICE_TOTALS_POLICY_NOT_ACTIVE';
-- يعني قاعدة مبنية من الصفر بلا صف = كل عملية فاتورة بترمي استثناء.
--
-- ملاحظة على activated_at/evidence: صف المنشورة بيسجل لحظة قرار إنتاج
-- (backup sha256 30828a6d… · partner review v3 · 2026-12-28 04:09). ده مش مرجع
-- للنسخة الحالية، وهو مش منسوخ هنا: صف التأسيس ده بيقول الحقيقة عن نفسه.
--
-- لا begin ولا commit: الرانر بيملك المعاملة.
-- ============================================================================

create table if not exists public.posting_policy_activation (
  id             uuid primary key default gen_random_uuid(),
  policy_key     text not null,
  policy_version text not null,
  activated_at   timestamptz not null default now(),
  activated_by   text not null,
  evidence       text not null
);

-- نفس فحص الأعمدة الإلزامية اللي في migration_log وbackup_runs: الجدول موجود
-- على المنشورة، فـcreate table if not exists مش بتعمل حاجة. لو عمود ناقص هناك،
-- الخطأ كان هيطلع خام عند الـinsert في نص الحزمة؛ البلوك ده بيوقّفها في أولها
-- برسالة بتسمّي العمود.
do $chk$
declare _missing text;
begin
  select string_agg(c, ', ' order by c) into _missing
    from unnest(array['id','policy_key','policy_version','activated_at',
                      'activated_by','evidence']) as c
   where not exists (select 1 from information_schema.columns
                      where table_schema = 'public'
                        and table_name = 'posting_policy_activation'
                        and column_name = c);
  if _missing is not null then
    raise exception 'POSTING_POLICY_ABORTED: الجدول موجود وناقصه أعمدة: %', _missing;
  end if;
end $chk$;

alter table public.posting_policy_activation enable row level security;
revoke all on public.posting_policy_activation from anon, authenticated;
grant select, insert on public.posting_policy_activation to service_role;

-- صف التأسيس: موجود بس لو مفيش أي صف للسياسة دي.
-- evidence بيقول إنه تأسيس لبناء من الصفر — مش إقرار قرار إنتاج على القاعدة دي.
insert into public.posting_policy_activation (policy_key, policy_version, activated_by, evidence)
select 'invoice_totals', 'v1', 'baseline seed (repo migration 20261229000000)',
       'baseline seed — مفيش قياس على القاعدة دي. الصف ده بيوجد السياسة لبناء من الصفر؛ '
       || 'قرار التفعيل على المنشورة مسجّل في صف منفصل بمصدر نسخته ومراجعته.'
where not exists (
  select 1 from public.posting_policy_activation where policy_key = 'invoice_totals'
);

-- append-only: سياسة ترحيل بتتغيّر بإصدار جديد، مش بتعديل صف قديم.
create or replace function public.posting_policy_activation_append_only()
returns trigger language plpgsql set search_path to 'public'
as $fn$
begin
  raise exception 'posting_policy_activation append-only: % مرفوض', tg_op
    using errcode = '42501',
          hint = 'لتفعيل إصدار جديد، أدرج صفًا جديدًا بـpolicy_version أحدث.';
end
$fn$;

drop trigger if exists posting_policy_activation_no_update on public.posting_policy_activation;
create trigger posting_policy_activation_no_update
  before update on public.posting_policy_activation
  for each row execute function public.posting_policy_activation_append_only();

drop trigger if exists posting_policy_activation_no_delete on public.posting_policy_activation;
create trigger posting_policy_activation_no_delete
  before delete on public.posting_policy_activation
  for each row execute function public.posting_policy_activation_append_only();

drop trigger if exists posting_policy_activation_no_truncate on public.posting_policy_activation;
create trigger posting_policy_activation_no_truncate
  before truncate on public.posting_policy_activation
  for each statement execute function public.posting_policy_activation_append_only();
