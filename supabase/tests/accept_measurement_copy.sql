-- =====================================================================
-- H01 — قبول على نسخة القياس (بعد تطبيق الحزمة على قاعدة فيها ميجريشنز الريبو)
-- الاستخدام:
--   psql "$DB" -v u1=<uuid1> -v u2=<uuid2> -v u3=<uuid3> -f accept_measurement_copy.sql
--   التلاتة لازم يكونوا موجودين في auth.users بالفعل ومش أعضاء في أي شركة.
-- السكربت كله في معاملة واحدة وبينتهي بـ ROLLBACK: نسخة القياس بتفضل زي ما هي.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on

-- 2027-01-02: الملف كان بيشتغل بـON_ERROR_STOP off، فطبع عشرين خطأ وخرج صفر.
-- بقى بيفشل: ON_ERROR_STOP on فوق، ووقفة صريحة لو التلات هويات مش متحددة.
\if :{?u1}
\else
do $$ begin raise exception 'ACCEPT ABORTED: pass the three existing users -v u1=<uuid> -v u2=<uuid> -v u3=<uuid>'; end $$;
\endif
\if :{?u2}
\else
do $$ begin raise exception 'ACCEPT ABORTED: -v u2=<uuid> is missing'; end $$;
\endif
\if :{?u3}
\else
do $$ begin raise exception 'ACCEPT ABORTED: -v u3=<uuid> is missing'; end $$;
\endif

begin;

-- الهوية متاحة لجوه بلوكات DO عن طريق إعدادات جلسة (psql مش بيستبدل المتغيرات جوّه $$)
select set_config('acc.u1', :'u1', false),
       set_config('acc.u2', :'u2', false),
       set_config('acc.u3', :'u3', false) \gset

do $$
declare
  u1 uuid := current_setting('acc.u1')::uuid;
  u2 uuid := current_setting('acc.u2')::uuid;
  u3 uuid := current_setting('acc.u3')::uuid;
begin
  if (select count(*) from auth.users where id in (u1, u2, u3)) <> 3 then
    raise exception 'ACCEPT ABORTED: واحد من التلاتة مش موجود في auth.users';
  end if;
  if exists (select 1 from public.user_tenants where user_id in (u1, u2, u3)) then
    raise exception 'ACCEPT ABORTED: واحد من التلاتة عضو في شركة بالفعل';
  end if;
end $$;

-- ١) تجهيز شركتين
savepoint s_a;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u1'), true);
select public.provision_tenant('شركة القبول أ', 'مالك أ') as a_json \gset
reset role;
release savepoint s_a;

savepoint s_b;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u2'), true);
select public.provision_tenant('شركة القبول ب', 'مالك ب') as b_json \gset
reset role;
release savepoint s_b;

select set_config('acc.a_tid', (:'a_json'::jsonb ->> 'tenant_id'), false) \gset

-- ٢) التجهيز التاني لنفس المستخدم مرفوض
savepoint s_dup;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u1'), true);
select public.provision_tenant('شركة زيادة');
rollback to s_dup;

-- ٣) العضوية والتجهيز الكامل
select
  (select count(*) from public.user_tenants where user_id = current_setting('acc.u1')::uuid) as a_memberships,
  (select count(*) from public.user_tenants where user_id = current_setting('acc.u2')::uuid) as b_memberships,
  (select count(*) from public.chart_of_accounts c
    where c.tenant_id = (:'a_json'::jsonb ->> 'tenant_id')::uuid) as a_accounts,
  (select count(*) from public.custom_roles r
    where r.tenant_id = (:'a_json'::jsonb ->> 'tenant_id')::uuid and r.is_system) as a_roles,
  (select count(*) from public.role_section_permissions p
     join public.custom_roles r on r.id = p.role_id
    where r.tenant_id = (:'a_json'::jsonb ->> 'tenant_id')::uuid and r.name = 'مشاهد') as a_viewer_perms,
  (select count(*) from public.fiscal_periods p
    where p.tenant_id = (:'a_json'::jsonb ->> 'tenant_id')::uuid) as a_periods,
  (select count(*) from public.posting_account_map m
    where m.tenant_id = (:'a_json'::jsonb ->> 'tenant_id')::uuid) as a_posting_keys;

-- ٣ب) الإسناد بيدوّر على دور الشركة الصح: «مشاهد» بقت موجودة في كل شركة،
--     والدالة القديمة كانت بتاخد صف عشوائي بعد ما الاسم بقى غير فريد عالميًا.
select public.assign_new_user_role(
         current_setting('acc.u3')::uuid,
         (:'b_json'::jsonb ->> 'tenant_id')::uuid,
         false) as assigned_role \gset
select (select tenant_id from public.custom_roles where id = :'assigned_role'::uuid)
       = (:'b_json'::jsonb ->> 'tenant_id')::uuid as assign_picked_right_tenant;

-- ٤) العزل: ب ميشوفش فواتير أ (محتاج RLS مفعّلة على invoices)
savepoint s_inv;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u1'), true);
insert into public.invoices (tenant_id, total_amount)
values (public.get_current_tenant(), 123);
reset role;
release savepoint s_inv;

savepoint s_iso;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u2'), true);
select count(*) as b_sees_a_invoices from public.invoices
 where tenant_id = (:'a_json'::jsonb ->> 'tenant_id')::uuid;
reset role;
release savepoint s_iso;
\echo '^^^ المتوقع 0 — أي رقم تاني معناه إن RLS مش مفعّلة على invoices'

-- ٤ب) فترة السماح: «مكتوبة» — الوعد بـ٧ أيام يبقى حقيقي
update public.tenants
   set subscription_status = 'active', paid_until = now() - interval '1 day'
 where id = (:'b_json'::jsonb ->> 'tenant_id')::uuid;

select public.tenant_subscription_state((:'b_json'::jsonb ->> 'tenant_id')::uuid) as b_state_in_grace,
       public.tenant_is_writable((:'b_json'::jsonb ->> 'tenant_id')::uuid) as b_writable_in_grace;

savepoint s_grace;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u2'), true);
insert into public.invoices (tenant_id, total_amount)
values (public.get_current_tenant(), 111);
\set grace_state :SQLSTATE
rollback to savepoint s_grace;
select set_config('acc.grace_state', :'grace_state', false);
do $$
begin
  if current_setting('acc.grace_state') <> '00000' then
    raise exception 'ACCEPT FAILED: الإدراج في فترة السماح اترفض بـ% — المتوقع 00000', current_setting('acc.grace_state');
  end if;
end $$;
\echo '^^^ grace_state =' :grace_state '(لازم 00000 — الإدراج في فترة السماح مسموح)'

update public.tenants
   set paid_until = now() - interval '30 days'
 where id = (:'b_json'::jsonb ->> 'tenant_id')::uuid;

select public.tenant_subscription_state((:'b_json'::jsonb ->> 'tenant_id')::uuid) as b_state_after_grace;

savepoint s_after_grace;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u2'), true);
insert into public.invoices (tenant_id, total_amount)
values (public.get_current_tenant(), 222);
\set after_grace_state :SQLSTATE
rollback to savepoint s_after_grace;
select set_config('acc.after_grace_state', :'after_grace_state', false);
do $$
begin
  if current_setting('acc.after_grace_state') <> '42501' then
    raise exception 'ACCEPT FAILED: الكتابة بعد السماح عدّت بـ% — المتوقع 42501', current_setting('acc.after_grace_state');
  end if;
end $$;
\echo '^^^ after_grace_state =' :after_grace_state '(لازم 42501 — بعد السماح الكتابة مرفوضة)'

-- ٥) القراءة فقط على مستوى القاعدة
--     «ب» بيرجع للتجربة الأول: صف الفاتورة اللي بعد كده لازم يتحفظ فعلًا،
--     عشان «الصفوف زي ما هي» بعد محاولة الـTRUNCATE تكون مقارنة بصف موجود.
update public.tenants
   set subscription_status = 'trial', trial_ends_at = now() + interval '14 days', paid_until = null
 where id = (:'b_json'::jsonb ->> 'tenant_id')::uuid;

savepoint s_inv_b;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u2'), true);
insert into public.invoices (tenant_id, total_amount)
values (public.get_current_tenant(), 321);
reset role;
release savepoint s_inv_b;

update public.tenants set subscription_status = 'read_only'
 where id = (:'b_json'::jsonb ->> 'tenant_id')::uuid;

savepoint s_ro;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u2'), true);
select count(*) as b_reads_in_read_only from public.invoices
 where tenant_id = public.get_current_tenant();
savepoint s_ro_ins;
insert into public.invoices (tenant_id, total_amount)
values (public.get_current_tenant(), 456);
rollback to s_ro_ins;
reset role;
release savepoint s_ro;

-- ٦) مالك المنصة: برّه الشركات، وشايف الكل
insert into public.platform_admins (user_id, role)
values (current_setting('acc.u3')::uuid, 'super_admin');

do $$
begin
  begin
    insert into public.user_tenants (user_id, tenant_id, role, is_default)
    values (current_setting('acc.u3')::uuid,
            (current_setting('acc.a_tid', true))::uuid, 'member', true);
    raise exception 'ACCEPT FAILED: مالك المنصة اتقبل كعضو شركة';
  exception
    when others then
      if sqlerrm like 'ACCEPT FAILED%' then raise; end if;
      raise notice 'OK: مالك المنصة مرفوض كعضو شركة (%)', split_part(sqlerrm, E'\n', 1);
  end;
end $$;

-- ٥ب) TRUNCATE في وضع القراءة فقط: لازم يترفض. الدليل القاطع هو SQLSTATE
--     (42501 = مرفوض، 00000 = عدّى). عدد الصفوف لوحده مش دليل: التراجع بيرجّع
--     الصفوف حتى لو التفضية نجحت.
savepoint s_tr;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u2'), true);
truncate public.invoices;
\set tr_state :SQLSTATE
rollback to savepoint s_tr;
select set_config('acc.tr_state', :'tr_state', false);
do $$
begin
  if current_setting('acc.tr_state') <> '42501' then
    raise exception 'ACCEPT FAILED: TRUNCATE عدّى بـ% — المتوقع 42501', current_setting('acc.tr_state');
  end if;
end $$;
select :'tr_state' as truncate_sqlstate,
       (select count(*) from public.invoices
         where tenant_id = (:'b_json'::jsonb ->> 'tenant_id')::uuid) as b_rows_after;
\echo '^^^ truncate_sqlstate لازم 42501 — أي 00000 معناه إن TRUNCATE عدّى'

savepoint s_plat;
set local role authenticated;
select set_config('request.jwt.claim.sub', current_setting('acc.u3'), true);
select count(*) as platform_sees_companies from public.platform_tenants_overview();
reset role;
release savepoint s_plat;

rollback;
\echo 'ACCEPT DONE — rolled back'
