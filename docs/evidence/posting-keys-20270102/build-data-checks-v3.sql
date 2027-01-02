-- فحوص البيانات على أي بناء من المستودع — v3.
-- كل فحص بيرجّع صف واحد: الاسم، القيمة، المتوقع، الحكم، السبب.
-- الحكم: PASS / FAIL / SKIPPED (مفيش بيانات أقيس عليها — مش نجاح).
-- مفيش فحص واحد بيثبت تنين: المسارات والبيانات وكود الحساب وتفعيل الحارس منفصلين.
\set ON_ERROR_STOP on

-- الحارس: تجربة فعلية. مفتاح مخترع لازم يترفض، ومفتاح شرعي لازم يعدي.
create or replace function pg_temp.guard_behaviour() returns text
language plpgsql as $fn$
declare
  _tenant uuid;
  _account uuid;
  _accepted boolean := false;
  _res text;
begin
  if to_regclass('public.posting_account_map') is null
     or not exists (select 1 from pg_trigger where tgname = 'trg_posting_key_guard') then
    return 'NO_GUARD';                    -- مفيش كتابة لسه
  end if;
  select id into _tenant from public.tenants order by created_at limit 1;
  select id into _account from public.chart_of_accounts where tenant_id = _tenant limit 1;
  if _tenant is null or _account is null then return 'NO_DATA'; end if;

  -- 1. مفتاح مخترع: لازم يترفض. ولو عدا (خلل)، بننضّف اللي اتكتب قبل أي خروج.
  begin
    insert into public.posting_account_map (tenant_id, posting_key, account_id)
      values (_tenant, 'BOGUS_KEY', _account);
    delete from public.posting_account_map
     where tenant_id = _tenant and posting_key = 'BOGUS_KEY';
    _res := case when exists (select 1 from public.posting_account_map
                               where tenant_id = _tenant and posting_key = 'BOGUS_KEY')
                 then 'BOGUS_LEFTOVER' else 'ACCEPTED_BOGUS' end;
    return _res;
  exception when others then
    null;                                  -- اترفض: المطلوب
  end;

  if exists (select 1 from public.posting_account_map
              where tenant_id = _tenant and posting_key = 'BOGUS_KEY') then
    delete from public.posting_account_map
     where tenant_id = _tenant and posting_key = 'BOGUS_KEY';
    return 'BOGUS_WRITTEN';
  end if;

  -- 2. مفتاح شرعي: لازم يعدي الحارس. لو الحارس رفضه، الخطأ 23514 (check_violation)؛
  --    لو عدّاه، أي خطأ تاني (تكرار المفتاح) معناه إنه عدّى. والصف بيتشال في الحالتين.
  begin
    insert into public.posting_account_map (tenant_id, posting_key, account_id)
      values (_tenant, 'PURCHASE_DISCOUNT', _account);
    delete from public.posting_account_map
     where tenant_id = _tenant and posting_key = 'PURCHASE_DISCOUNT' and account_id = _account;
    _accepted := true;
  exception
    when unique_violation then _accepted := true;
    when others then _accepted := false;
  end;

  if not _accepted then return 'REJECTED_VALID'; end if;

  -- أي صف بخطوة الفحص دي لازم يكون اتشال. لو فضل، الفحص نفسه بيسيب أثر.
  if exists (select 1 from public.posting_account_map
              where tenant_id = _tenant and posting_key = 'PURCHASE_DISCOUNT' and account_id = _account) then
    delete from public.posting_account_map
     where tenant_id = _tenant and posting_key = 'PURCHASE_DISCOUNT' and account_id = _account;
    return 'SENTINEL_LEAKED';
  end if;
  return 'PASS';
end $fn$;

create or replace function pg_temp.undeclared_key_functions() returns text
language plpgsql as $fn$
declare n integer;
begin
  if to_regclass('private.posting_key_account') is null then return 'NO_KEY_LIST'; end if;
  execute $q$
    select count(distinct p.oid) from pg_proc p
      cross join lateral regexp_matches(p.prosrc, '''([A-Z][A-Z_]{2,})''', 'g') m
     where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
       and (p.prosrc ilike '%posting_account_map%' or p.prosrc ilike '%posting_key%')
       and not exists (select 1 from private.posting_key_account k where k.posting_key = m[1])
       and m[1] not in ('EGP','EMAIL_NOT_CONFIRMED','INVALID_TRIAL_DAYS','NOT_AUTHENTICATED',
                        'NULL','PERMISSION_DENIED','YYYYMMDD')
  $q$ into n;
  return n::text;
end $fn$;

create or replace function pg_temp.key_code_mismatches() returns text
language plpgsql as $fn$
declare n integer;
begin
  if to_regclass('private.posting_key_account') is null then return 'NO_KEY_LIST'; end if;
  execute $q$
    select count(*) from public.posting_account_map m
      join public.chart_of_accounts c on c.id = m.account_id
      join private.posting_key_account k on k.posting_key = m.posting_key
     where c.code <> k.account_code
  $q$ into n;
  return n::text;
end $fn$;

with raw as (
  select 1 as n, 'chart_of_accounts بلا مالك' as check_name,
         (select count(*) from public.chart_of_accounts where tenant_id is null)::text as measured,
         '0' as expected, 'كل حساب لازم يكون مملوك لشركة' as why
  union all
  select 2, 'posting_account_map بيشاور على حساب مش بتاع الشركة',
         (select count(*) from public.posting_account_map m
            join public.chart_of_accounts c on c.id = m.account_id
           where c.tenant_id is distinct from m.tenant_id)::text,
         '0', 'مفتاح ترحيل على حساب شركة تانية'
  union all
  select 3, 'posting_account_map بيشاور على حساب مش موجود',
         (select count(*) from public.posting_account_map m
           where not exists (select 1 from public.chart_of_accounts c where c.id = m.account_id))::text,
         '0', 'مفتاح بيشاور على حساب محذوف'
  union all
  select 4, 'دوال بتستخدم مفتاح مش في القائمة المسموحة',
         pg_temp.undeclared_key_functions(),
         '0', 'مفتاح مش في private.posting_key_account'
  union all
  select 5, 'مفاتيح على كود حساب مخالف للقائمة',
         pg_temp.key_code_mismatches(),
         '0', 'وجود المفتاح مش إثبات إن كوده صح — الفحص ده بيقارن الكود بالقائمة'
  union all
  select 6, 'الحارس على posting_account_map',
         pg_temp.guard_behaviour(),
         'PASS', 'مفتاح مخترع لازم يترفض، ومفتاح شرعي لازم يعدي — تجربة فعلية مش قراءة تعريف'
  union all
  select 7, 'أرصدة حسابات مش مساوية لمجموع سطور القيود المرحّلة',
         case when (select count(*) from public.journal_entries je
                      join public.journals j on j.id = je.journal_id where j.is_posted) = 0
              then 'SKIPPED'
              else (select count(*) from public.chart_of_accounts c
                     where abs(coalesce(c.current_balance,0) - coalesce((
                       select sum(case when c.normal_balance::text = 'debit' then je.debit_amount - je.credit_amount
                                       else je.credit_amount - je.debit_amount end)
                         from public.journal_entries je join public.journals j on j.id = je.journal_id
                        where je.account_id = c.id and j.is_posted), 0)) > 0.01)::text
         end,
         '0', 'current_balance مش متساوي مع الدفاتر'
)
select check_name, measured, expected,
       case when measured = 'SKIPPED' then 'SKIPPED'
            when measured = expected then 'PASS'
            else 'FAIL' end as verdict,
       case when measured = 'SKIPPED'
            then why || ' — مفيش قيود مرحّلة على البناء ده، فالفحص ما اتشغّلش (مش نجاح)'
            when measured in ('NO_KEY_LIST','NO_GUARD','NO_DATA')
            then why || ' — ' || measured || ': الشرط المسبق للفحص مش موجود، فمفيش قياس (مش نجاح)'
            else why end as why
  from raw order by n;
