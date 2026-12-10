-- 20261210131000_chart_of_accounts_code_index_per_tenant.sql — chart_of_accounts_code_key → UNIQUE (tenant_id, code) — خطوة تعدد، مش متنفّذة — sha256(الأسطر ٢..N) = f445b266f75cc77718cb07ee2be6e3da059b3fa4d27dc25df8e0d154a7075e73
-- ============================================================================
--  chart_of_accounts_code_key: فهرس الكود لكل شركة
--  نظرة (Nazra ERP) — ١٠ ديسمبر ٢٠٢٦
--
--  خطوة تعدد مستأجرين، **مش** إصلاح عطل. القيد الحالي UNIQUE (code) بيمنع أي
--  شركة تانية من إنها تعمل نفس أكواد دليل الحسابات، فبيخلّي التعدد مستحيل
--  على مستوى الدليل.
--
--  اللي بيتغير: chart_of_accounts_code_key من UNIQUE (code) لـ
--  UNIQUE (tenant_id, code) — بنفس الاسم، كقيد (constraint) مش فهرس مستقل.
--  مفيش أي تغيير تاني.
--
--  مقيس قبل الكتابة على المنشورة: صفر تكرار في (tenant_id, code) · مفيش FK
--  على chart_of_accounts(code) (الأربعة على id) · مفيش ON CONFLICT (code)
--  في الحي · مفيش كائن بينادي القيد القديم بالاسم.
--
--  **مش بيتنفّذ قبل قرار مالك المشروع في بند التعدد.** الملف ده جاهز ومقاس
--  ومستني القرار، مش داخل حزمة تنفيذ.
-- ============================================================================

begin;

select 'قبل' as phase,
       (select pg_get_constraintdef(c.oid) from pg_constraint c
         where c.conrelid = 'public.chart_of_accounts'::regclass
           and c.conname = 'chart_of_accounts_code_key') as code_key;

select 'تكرار (tenant_id, code)' as check, count(*) as n
  from (select tenant_id, code from public.chart_of_accounts
         group by 1, 2 having count(*) > 1) d;

--  قبل: نفس الكود في شركة تانية — المفروض يترفض 23505
savepoint s_before_idx;
do $before_idx$
declare v_tenant_b uuid; v_code text;
begin
  select t.tenant_id into v_tenant_b
    from (select tt.id as tenant_id from public.tenants tt) t
   where t.tenant_id <> (select t2.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t2
                          order by t2.tenant_id limit 1)
   order by t.tenant_id limit 1;
  select ca.code into v_code
    from public.chart_of_accounts ca
   where ca.tenant_id = (select t.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t
                          order by t.tenant_id limit 1)
   order by ca.code limit 1;
  if v_tenant_b is null or v_code is null then
    raise notice 'قبل: مفيش شركة تانية أو مفيش أكواد — متخطّى';
    return;
  end if;
  begin
    insert into public.chart_of_accounts
      (tenant_id, code, name, account_type, normal_balance, is_active)
    values (v_tenant_b, v_code, 'probe', 'asset', 'debit', true);
    raise notice 'قبل: الإدخال عدّى والمتوقع كان رفض — كود %', v_code;
  exception when unique_violation then
    raise notice 'قبل: اترفض 23505 زي المتوقع — كود %', v_code;
  end;
end
$before_idx$;
rollback to savepoint s_before_idx;

alter table public.chart_of_accounts
  drop constraint if exists chart_of_accounts_code_key;
alter table public.chart_of_accounts
  add constraint chart_of_accounts_code_key unique (tenant_id, code);

--  بعد: نفس الإدخال — المفروض يعدّي
savepoint s_after_idx;
do $after_idx$
declare v_tenant_b uuid; v_code text; v_ok boolean := false;
begin
  select t.tenant_id into v_tenant_b
    from (select tt.id as tenant_id from public.tenants tt) t
   where t.tenant_id <> (select t2.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t2
                          order by t2.tenant_id limit 1)
   order by t.tenant_id limit 1;
  select ca.code into v_code
    from public.chart_of_accounts ca
   where ca.tenant_id = (select t.tenant_id
                           from (select distinct ut.tenant_id from public.user_tenants ut
                                  where exists (select 1 from public.user_roles ur
                                                 where ur.user_id = ut.user_id
                                                   and ur.tenant_id = ut.tenant_id
                                                   and ur.role = 'admin')) t
                          order by t.tenant_id limit 1)
   order by ca.code limit 1;
  if v_tenant_b is null or v_code is null then
    raise notice 'بعد: مفيش شركة تانية أو مفيش أكواد — متخطّى';
    return;
  end if;
  begin
    insert into public.chart_of_accounts
      (tenant_id, code, name, account_type, normal_balance, is_active)
    values (v_tenant_b, v_code, 'probe', 'asset', 'debit', true);
    v_ok := true;
  exception when unique_violation then
    v_ok := false;
  end;
  raise notice 'بعد: نفس الكود % في شركة تانية — عدّى=%', v_code, v_ok;
  if not v_ok then
    raise exception 'بعد فشل: الكود % لسه مرفوض عبر الشركات', v_code;
  end if;
end
$after_idx$;
rollback to savepoint s_after_idx;

select 'بعد' as phase,
       (select pg_get_constraintdef(c.oid) from pg_constraint c
         where c.conrelid = 'public.chart_of_accounts'::regclass
           and c.conname = 'chart_of_accounts_code_key') as code_key;

do $verify$
declare v_def text;
begin
  select pg_get_constraintdef(c.oid) into v_def from pg_constraint c
   where c.conrelid = 'public.chart_of_accounts'::regclass
     and c.conname = 'chart_of_accounts_code_key';
  if v_def is null or v_def not like '%(tenant_id, code)%' then
    raise exception 'تحقق فشل: القيد مش (tenant_id, code) — %', coalesce(v_def, 'NULL');
  end if;
  if exists (select 1 from pg_index i join pg_attribute a
               on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
              where i.indrelid = 'public.chart_of_accounts'::regclass
                and i.indisunique and i.indnatts = 1 and a.attname = 'code') then
    raise exception 'تحقق فشل: لسه فيه فهرس فريد عالمي على code لوحده';
  end if;
  raise notice 'كل التحققات عدّت';
end
$verify$;

commit;
