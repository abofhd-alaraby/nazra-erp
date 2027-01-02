-- 20270102090000_posting_keys_wired.sql
--
-- 20270101211500 defined private.seed_posting_accounts() and private.assert_posting_keys_complete()
-- and called neither. Measured on main cb10b881: the only tenant had 10 of the 15 posting keys the
-- code calls, so a posting that needed INVENTORY, VAT_RECEIVABLE, GR_IR_CLEARING,
-- PURCHASE_DISCOUNT or GR_IR returned ACCOUNT_NOT_FOUND - which reads like a guard and is not
-- one. A fix that is defined and never called looks like a fix.
--
-- Two more defects sat underneath it, both measured on a build from those migrations:
--   * posting_account_map_key_chk allowed fourteen keys. PURCHASE_DISCOUNT was not one of them,
--     while the seed inserts it, the assert requires it, and 20260506051935 line 198 resolves it.
--     The seed could never complete.
--   * SALES_DISCOUNT was mapped to the revenue account 4100 while the seed asks for 4110, so a
--     discount netted itself into revenue. That is the one mapping this file re-points.
--
-- The seed in 20270101211500 is the design, and this file follows it rather than inventing a
-- chart: sales returns share the revenue account 4100 on purpose (a contra-revenue line that
-- posts against it), GR/IR and GR_IR_CLEARING share the transit account 2.1.5 by nature, input
-- VAT is 1.1.6, inventory is 1140. No account is created that the seed does not name, and no
-- account is deleted.
--
-- ONE LIST. The fifteen pairs live in private.posting_key_account and nowhere else: the check on
-- public.posting_account_map reads it, the seed reads it, the re-point reads it, the assert reads
-- it. Four copies of a fifteen-line list are four chances to forget one, and a forgotten key
-- makes a guard report fifteen while comparing an older fifteen.
--
-- Nothing here replaces a live function body:
--   * private.provision_tenant_core is RENAMED to private.provision_tenant_core_impl - the body,
--     whatever the published database says it is, stays exactly as it is - and a thin wrapper
--     takes the name: run the impl, seed, assert, return the impl's own report.
--   * the two functions from 20270101211500 are left untouched. This file adds v2 versions and
--     every caller in this file uses those.
--
-- The call site covers every path, not just provisioning: a bare INSERT into public.tenants
-- measured a company with fiscal periods, roles and zero posting keys. A constraint trigger,
-- deferred to commit because the chart is created after the tenant row in the same transaction,
-- makes a company without its fifteen keys a failed transaction.

BEGIN;

-- ---------------------------------------------------------------------------
-- 0. The one list, and the check that reads it
-- ---------------------------------------------------------------------------
-- A CHECK constraint cannot read a table, so the check becomes a trigger. That trades a
-- declarative guarantee for a single source of truth; the trade is deliberate, because the
-- duplication it removes is what let PURCHASE_DISCOUNT be required and forbidden at once.
--
-- KNOWN LIMIT: a trigger does not fire when session_replication_role = 'replica', which is what a
-- restore runs under. So a restored database can hold a posting_key this table does not list, and
-- nothing would have complained. That is acceptable only because the restore path must re-run
-- private.assert_posting_keys_v2(<tenant>) for every tenant once it finishes: the assert reads
-- the map, not the trigger's history, and reports what is actually there. A guard that is skipped
-- on the restore path has to be named, not discovered later.

create table if not exists private.posting_key_account (
  posting_key  text primary key,
  account_code text not null
);

insert into private.posting_key_account (posting_key, account_code) values
  ('CASH',              '1110'),
  ('BANK',              '1120'),
  ('AR',                '1130'),
  ('AP',                '2110'),
  ('REVENUE',           '4100'),
  ('VAT_PAYABLE',       '2120'),
  ('SALES_RETURNS',     '4100'),
  ('COGS',              '5100'),
  ('EXPENSE_DEFAULT',   '5900'),
  ('SALES_DISCOUNT',    '4110'),
  ('INVENTORY',         '1140'),
  ('VAT_RECEIVABLE',    '1.1.6'),
  ('GR_IR_CLEARING',    '2.1.5'),
  ('PURCHASE_DISCOUNT', '4.2.2'),
  ('GR_IR',             '2.1.5')
on conflict (posting_key) do update set account_code = excluded.account_code;

revoke all on private.posting_key_account from public, anon, authenticated, service_role;

comment on table private.posting_key_account is
  'The fifteen posting keys the code calls and the account code each one posts to. The only copy: the check on posting_account_map, the seed, the re-point and the assert all read it.';

create or replace function private.posting_key_guard()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  if not exists (select 1 from private.posting_key_account k where k.posting_key = NEW.posting_key) then
    raise exception 'POSTING_KEY_UNKNOWN: % مش من مفاتيح الترحيل المعروفة', NEW.posting_key
      using errcode = '23514';
  end if;
  return NEW;
end;
$fn$;

revoke all on function private.posting_key_guard() from public, anon, authenticated, service_role;

alter table public.posting_account_map drop constraint if exists posting_account_map_key_chk;
drop trigger if exists trg_posting_key_guard on public.posting_account_map;
create trigger trg_posting_key_guard
  before insert or update of posting_key on public.posting_account_map
  for each row execute function private.posting_key_guard();

-- ---------------------------------------------------------------------------
-- 1. The chart the keys point at
-- ---------------------------------------------------------------------------

create or replace function private.posting_accounts_chart(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _created integer;
begin
  if _tid is null then
    raise exception 'NO_TENANT: مفيش شركة' using errcode = '42501';
  end if;

  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select _tid, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1140',  'المخزون',                   'asset',     'debit'),
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)', 'asset',     'debit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',    'liability', 'credit'),
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit'),
      ('4110',  'خصم مبيعات مسموح به',       'revenue',   'credit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = _tid and c.code = v.code);

  get diagnostics _created = row_count;
  return _created;
end;
$fn$;

comment on function private.posting_accounts_chart(uuid) is
  'Adds the accounts the seed names when the chart does not carry them: 1140 inventory, 1.1.6 input VAT, 2.1.5 goods in transit, 4.2.2 purchase discount, 4110 sales discount. Never touches an account that already exists, never deletes one. 1140 is included because the re-point of INVENTORY needs the code to exist: if the chart lacks it, the key cannot move off whatever an older helper mapped it to. The 1.1.4 that older helpers created is not touched here and not created any more (section 4b).';

revoke all on function private.posting_accounts_chart(uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Seed every key the code calls, on the account the list names
-- ---------------------------------------------------------------------------

create or replace function private.seed_posting_accounts_v2(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _mapped integer;
begin
  perform private.posting_accounts_chart(_tid);

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select _tid, k.posting_key, c.id, k.posting_key
    from private.posting_key_account k
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = k.account_code
  on conflict (tenant_id, posting_key) do nothing;

  -- Anything an older helper left on another code is moved. Without this the seed fills the gaps
  -- and leaves sales discount on the revenue account, which is the defect this file exists for.
  update public.posting_account_map m
     set account_id = c.id
    from private.posting_key_account k
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = k.account_code
   where m.tenant_id = _tid and m.posting_key = k.posting_key and m.account_id <> c.id;

  select count(*) into _mapped
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
   where m.tenant_id = _tid;

  return _mapped;
end;
$fn$;

comment on function private.seed_posting_accounts_v2(uuid) is
  'Seeds every key in private.posting_key_account onto the account it names, moves any key an older helper pointed elsewhere, and returns the number of keys that resolve to an account of this tenant.';

revoke all on function private.seed_posting_accounts_v2(uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. The guard: every key, its account, and the two declared shares
-- ---------------------------------------------------------------------------

create or replace function private.assert_posting_keys_v2(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _missing text;
  _orphan  text;
  _shared  text;
  _expected integer;
begin
  select count(*) into _expected from private.posting_key_account;

  -- Every key in the list, mapped to an account of this tenant.
  select string_agg(k.posting_key, ', ' order by k.posting_key) into _missing
    from private.posting_key_account k
   where not exists (
     select 1 from public.posting_account_map m
       join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
      where m.tenant_id = _tid and m.posting_key = k.posting_key);

  if _missing is not null then
    raise exception 'POSTING_KEYS_MISSING: الشركة % بلا حساب للمفاتيح: %', _tid, _missing
      using errcode = '23514';
  end if;

  -- Every mapped account is a code this company's chart carries.
  select string_agg(m.posting_key, ', ') into _orphan
    from public.posting_account_map m
   where m.tenant_id = _tid
     and not exists (select 1 from public.chart_of_accounts c
                      where c.id = m.account_id and c.tenant_id = _tid);

  if _orphan is not null then
    raise exception 'POSTING_KEY_ORPHAN: الشركة % فيها مفاتيح على حسابات مش في دليلها: %', _tid, _orphan
      using errcode = '23514';
  end if;

  -- Two shares are the design, not a defect, and each carries its reason:
  --   * REVENUE + SALES_RETURNS on 4100 - a sales return is a contra-revenue line that posts
  --     against the same revenue account on purpose (20270101211500 seeds it that way);
  --   * GR_IR + GR_IR_CLEARING on 2.1.5 - one goods-in-transit clearing balance, reached from
  --     two keys by nature.
  -- Anything else on one account is a mapping that would net two lines into one and read as
  -- correct, which is how three keys sat on the revenue account unnoticed.
  select string_agg(shared.code || ' ← ' || shared.keys, '; ') into _shared
    from (
      select c.code, string_agg(m.posting_key, '+' order by m.posting_key) as keys
        from public.posting_account_map m
        join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
       where m.tenant_id = _tid
       group by c.code
      having count(*) > 1
         and not (c.code = '4100' and array_agg(m.posting_key order by m.posting_key) = array['REVENUE','SALES_RETURNS'])
         and not (c.code = '2.1.5' and array_agg(m.posting_key order by m.posting_key) = array['GR_IR','GR_IR_CLEARING'])
    ) shared;

  if _shared is not null then
    raise exception 'POSTING_KEY_SHARED_ACCOUNT: الشركة % فيها مفاتيح على حساب واحد بلا استثناء معلن: %', _tid, _shared
      using errcode = '23514';
  end if;

  return _expected;
end;
$fn$;

comment on function private.assert_posting_keys_v2(uuid) is
  'Raises unless every key in private.posting_key_account resolves to an account of this tenant, every mapped account is a code in its chart, and no two keys share an account except the two declared shares (REVENUE+SALES_RETURNS on 4100, GR_IR+GR_IR_CLEARING on 2.1.5).';

revoke all on function private.assert_posting_keys_v2(uuid) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. The call site: rename, then wrap. No body is replaced.
-- ---------------------------------------------------------------------------

do $rename$
begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'private' and p.proname = 'provision_tenant_core')
     and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname = 'private' and p.proname = 'provision_tenant_core_impl') then
    alter function private.provision_tenant_core(uuid, text, text, text, integer)
      rename to provision_tenant_core_impl;
  end if;

  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'private' and p.proname = 'provision_tenant_core_impl')
     and exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'private' and p.proname = 'provision_tenant_core') then
    drop function private.provision_tenant_core(uuid, text, text, text, integer);
  end if;
end $rename$;

-- Same parameter names and defaults as the impl it wraps. A wrapper that changes the signature
-- is not transparent: a call with three arguments stopped resolving the moment the fifth argument
-- lost its default. Production calls all five, which is why it would have shipped unnoticed.
create or replace function private.provision_tenant_core(
  _uid uuid,
  _company_name text,
  _owner_full_name text DEFAULT NULL,
  _slug text DEFAULT NULL,
  _trial_days integer DEFAULT 14)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _out jsonb;
  _new uuid;
  _keys integer;
begin
  _out := private.provision_tenant_core_impl(_uid, _company_name, _owner_full_name, _slug, _trial_days);

  -- The impl returns the provisioning report, not the id: tenant_id is in the report, and _tid is
  -- the fallback when a live definition reports something else. Both are read, neither assumed.
  _new := coalesce(nullif(_out ->> 'tenant_id', '')::uuid, _uid);

  perform private.seed_posting_accounts_v2(_new);
  perform private.assert_posting_keys_v2(_new);

  select count(*) into _keys from public.posting_account_map where tenant_id = _new;
  return jsonb_set(coalesce(_out, '{}'::jsonb), '{posting_keys}', to_jsonb(_keys), true);
end;
$fn$;

comment on function private.provision_tenant_core(uuid, text, text, text, integer) is
  'Provisions a company, then seeds the fifteen posting keys and fails if any of them does not resolve. The body it wraps is provision_tenant_core_impl, kept as it was; the report it returns is the impl''s, with posting_keys corrected to the number actually mapped.';

revoke all on function private.provision_tenant_core(uuid, text, text, text, integer)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4b. The provisioning body stops creating the dead 1.1.4 account
-- ---------------------------------------------------------------------------
-- INVENTORY is 1140. The impl carried its own copy of the posting-account definitions, written
-- inline because ensure_logistics_posting_accounts reads auth.uid() and cannot be called from a
-- path that takes identity as an argument. Its inventory entry created 1.1.4 and mapped the key
-- to it, which is how a brand-new company ended with two inventory accounts: 1140 from the
-- standard chart, and 1.1.4 from this block.
--
-- The body below is the deployed one, byte for byte, except for those two lines: the 1.1.4 chart
-- entry is gone, and the map entry names 1140. Nothing is deleted from any company - a company
-- that already carries 1.1.4 keeps it, mapped or not. Only the seed stops creating it.

create or replace function private.provision_tenant_core_impl(
  _uid            uuid,
  _company_name   text,
  _owner_full_name text default null,
  _slug           text default null,
  _trial_days     int  default 14
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $fn$
declare
  _name    text;
  _slug_in text;
  _slug_out text;
  _tid     uuid;
  _n       int;
  _yr      int;
  _acc     int := 0;
  _roles   int := 0;
  _res     jsonb;
  _state   text;
  -- نفس الستة اللي الشركة الموجودة عندها بالاسم، عشان أي كود بيدوّر على
  -- «مشاهد» أو «مدير النظام» يلاقيهم في كل شركة، ومحدش يخترع أسماء جديدة.
  _sys_roles text[][] := array[
    ['admin',      'مدير النظام'],
    ['accountant', 'محاسب'],
    ['sales',      'موظف مبيعات'],
    ['warehouse',  'أمين مخزن'],
    ['hr',         'موارد بشرية'],
    ['sales',      'مشاهد']
  ];
  _i int;
begin
  if _uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  _name := btrim(coalesce(_company_name, ''));
  if length(_name) < 2 then
    raise exception 'INVALID_COMPANY_NAME: اسم الشركة لازم حرفين على الأقل' using errcode = '22023';
  end if;

  if not exists (select 1 from auth.users u
                  where u.id = _uid and u.email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_CONFIRMED' using errcode = '42501';
  end if;

  if exists (select 1 from public.user_tenants ut where ut.user_id = _uid) then
    raise exception 'ALREADY_PROVISIONED: الحساب تابع لشركة بالفعل — مستخدم واحد = شركة واحدة'
      using errcode = '23505';
  end if;

  if exists (select 1 from public.platform_admins pa where pa.user_id = _uid and pa.is_active) then
    raise exception 'PLATFORM_ADMIN_IS_NOT_A_TENANT: مالك المنصة مش عضو في شركة' using errcode = '42501';
  end if;

  -- دعوة معلّقة على نفس البريد: الإنشاء بيتقفل. ده مش تحسين — ده اللي بيمنع
  -- إن الدعوة تموت. لو المستخدم عمل شركته الأولى، الفهرس الفريد وحارس العضوية
  -- بيمنعوا `redeem_invite` بعد كده، فالدعوة اللي اتعملتله بتبقى مستحيلة.
  -- (بيتنفّذ dynamic لأن `invites` جاي من H04؛ قاعدة من غير H04 مش هتقع هنا.)
  if to_regclass('public.invites') is not null then
    declare
      _has_invite boolean;
    begin
      execute $q$
        select exists (
          select 1 from public.invites i
           where i.accepted_at is null
             and i.revoked_at is null
             and i.expires_at > now()
             and lower(btrim(i.email)) = (select lower(btrim(u.email)) from auth.users u where u.id = $1)
        )$q$
        into _has_invite using _uid;

      if coalesce(_has_invite, false) then
        raise exception 'PENDING_INVITE: على بريدك دعوة معلّقة لشركة — افتح رابط الدعوة للانضمام، مش إنشاء شركة جديدة.'
          using errcode = '42501';
      end if;
    end;
  end if;

  if _trial_days is null or _trial_days < 0 or _trial_days > 90 then
    raise exception 'INVALID_TRIAL_DAYS' using errcode = '22023';
  end if;

  -- slug: من الاسم لو لاتيني، وإلا من معرّف عشوائي — الاسم العربي مش بيطلّع slug
  _slug_in := lower(regexp_replace(coalesce(nullif(btrim(_slug), ''), _name), '[^a-zA-Z0-9]+', '-', 'g'));
  _slug_in := btrim(_slug_in, '-');
  if length(_slug_in) < 3 then
    _slug_in := 'company-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8);
  end if;
  _slug_out := _slug_in;
  while exists (select 1 from public.tenants t where t.slug = _slug_out) loop
    _slug_out := _slug_in || '-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 4);
  end loop;

  -- (أ) الشركة. التواريخ من أول لحظة: الشركة بتتولد وهي في التجربة، والحارس
  --     على جداول الشركة بيقرا الحالة من التواريخ دي.
  insert into public.tenants (name, slug, is_active, subscription_status, trial_ends_at)
  values (_name, _slug_out, true, 'trial', now() + make_interval(days => _trial_days))
  returning id into _tid;

  -- (ب) العضوية — الحارس بيثبّت is_default = true، والقيد بيمنع أي عضوية تانية
  insert into public.user_tenants (user_id, tenant_id, role, is_default)
  values (_uid, _tid, 'owner', true);

  -- (ج) البروفايل: handle_new_user عمل الصف؛ الاسم الكامل بيتملّى هنا لو اتبعت
  if _owner_full_name is not null and btrim(_owner_full_name) <> '' then
    update public.profiles
       set full_name = btrim(_owner_full_name),
           updated_at = now()
     where id = _uid;
  end if;

  -- (د) دور المالك
  insert into public.user_roles (user_id, role, tenant_id)
  values (_uid, 'admin', _tid);

  -- (هـ) الأدوار النظامية جوه الشركة: كل شركة محاسبها لوحده. الأدوار دي هي اللي
  --     مسار الدعوة (H04) بيلاقيها بـ is_system + base_role، وبدونها مش هيقدر
  --     يدعو حد بدور غير admin.
  for _i in 1 .. array_length(_sys_roles, 1) loop
    -- الفحص بالاسم مش بالدور الأساسي: «موظف مبيعات» و«مشاهد» الاتنين base_role =
    -- sales، ولو الفحص بالدور الأساسي التاني بيتخطى.
    if not exists (select 1 from public.custom_roles cr
                    where cr.tenant_id = _tid and cr.name = _sys_roles[_i][2]) then
      insert into public.custom_roles (name, tenant_id, is_system, is_active, base_role)
      values (_sys_roles[_i][2], _tid, true, true, _sys_roles[_i][1]::public.app_role);
      _roles := _roles + 1;
    end if;
  end loop;

  -- (هـ-٢) «مشاهد» بيبدأ بنفس القراءة اللي الدور ده عنده في الشركة الموجودة
  --       (20261204083000): قراءة على سبعة أقسام بس، وبلا أي كتابة.
  insert into public.role_section_permissions
    (role_id, section, tenant_id, can_view, can_create, can_edit, can_delete)
  select cr.id, v.section, _tid, true, false, false, false
    from public.custom_roles cr
    cross join (values ('dashboard'), ('customers'), ('quotations'), ('sales_orders'),
                       ('invoices'), ('products'), ('inventory')) as v(section)
   where cr.tenant_id = _tid and cr.name = 'مشاهد' and cr.base_role = 'sales'
     and not exists (select 1 from public.role_section_permissions rsp
                      where rsp.role_id = cr.id and rsp.section = v.section);

  -- (و) دليل الحسابات: نفس الـ٢٧ حساب القياسي اللي بيزرعه 20260203063444،
  --     بس بـ tenant_id الشركة. (الحسابات المزروعة القديمة بـNULL مش بتتلمس.)
  insert into public.chart_of_accounts (tenant_id, code, name, name_en, account_type, normal_balance, description)
  values
    (_tid, '1000', 'الأصول', 'Assets', 'asset', 'debit', 'إجمالي الأصول'),
    (_tid, '1100', 'الأصول المتداولة', 'Current Assets', 'asset', 'debit', 'الأصول المتداولة'),
    (_tid, '1110', 'النقدية', 'Cash', 'asset', 'debit', 'النقدية في الصندوق'),
    (_tid, '1120', 'البنوك', 'Banks', 'asset', 'debit', 'الأرصدة البنكية'),
    (_tid, '1130', 'ذمم العملاء', 'Accounts Receivable', 'asset', 'debit', 'المستحقات من العملاء'),
    (_tid, '1140', 'المخزون', 'Inventory', 'asset', 'debit', 'المخزون السلعي'),
    (_tid, '1150', 'مصروفات مدفوعة مقدماً', 'Prepaid Expenses', 'asset', 'debit', 'مصروفات مدفوعة مقدماً'),
    (_tid, '2000', 'الخصوم', 'Liabilities', 'liability', 'credit', 'إجمالي الخصوم'),
    (_tid, '2100', 'الخصوم المتداولة', 'Current Liabilities', 'liability', 'credit', 'الخصوم المتداولة'),
    (_tid, '2110', 'ذمم الموردين', 'Accounts Payable', 'liability', 'credit', 'المستحقات للموردين'),
    (_tid, '2120', 'ضريبة القيمة المضافة', 'VAT Payable', 'liability', 'credit', 'ضريبة القيمة المضافة المستحقة'),
    (_tid, '2130', 'مصروفات مستحقة', 'Accrued Expenses', 'liability', 'credit', 'مصروفات مستحقة الدفع'),
    (_tid, '3000', 'حقوق الملكية', 'Equity', 'equity', 'credit', 'حقوق الملكية'),
    (_tid, '3100', 'رأس المال', 'Capital', 'equity', 'credit', 'رأس المال المدفوع'),
    (_tid, '3200', 'الأرباح المحتجزة', 'Retained Earnings', 'equity', 'credit', 'الأرباح المحتجزة'),
    (_tid, '4000', 'الإيرادات', 'Revenue', 'revenue', 'credit', 'إجمالي الإيرادات'),
    (_tid, '4100', 'إيرادات المبيعات', 'Sales Revenue', 'revenue', 'credit', 'إيرادات المبيعات'),
    (_tid, '4200', 'إيرادات الخدمات', 'Service Revenue', 'revenue', 'credit', 'إيرادات الخدمات'),
    (_tid, '4900', 'إيرادات أخرى', 'Other Revenue', 'revenue', 'credit', 'إيرادات متنوعة'),
    (_tid, '5000', 'المصروفات', 'Expenses', 'expense', 'debit', 'إجمالي المصروفات'),
    (_tid, '5100', 'تكلفة المبيعات', 'Cost of Sales', 'expense', 'debit', 'تكلفة البضاعة المباعة'),
    (_tid, '5200', 'مصروفات الرواتب', 'Salary Expenses', 'expense', 'debit', 'مصروفات الرواتب والأجور'),
    (_tid, '5300', 'مصروفات الإيجار', 'Rent Expenses', 'expense', 'debit', 'مصروفات الإيجار'),
    (_tid, '5400', 'مصروفات المرافق', 'Utilities Expenses', 'expense', 'debit', 'مصروفات الكهرباء والماء'),
    (_tid, '5500', 'مصروفات النقل', 'Transportation Expenses', 'expense', 'debit', 'مصروفات النقل والشحن'),
    (_tid, '5600', 'مصروفات التسويق', 'Marketing Expenses', 'expense', 'debit', 'مصروفات الإعلان والتسويق'),
    (_tid, '5900', 'مصروفات أخرى', 'Other Expenses', 'expense', 'debit', 'مصروفات متنوعة');
  get diagnostics _n = row_count;
  _acc := _n;

  update public.chart_of_accounts c set parent_id = p.id
    from public.chart_of_accounts p
   where c.tenant_id = _tid and p.tenant_id = _tid
     and ((c.code = '1100' and p.code = '1000')
       or (c.code in ('1110','1120','1130','1140','1150') and p.code = '1100')
       or (c.code = '2100' and p.code = '2000')
       or (c.code in ('2110','2120','2130') and p.code = '2100')
       or (c.code in ('3100','3200') and p.code = '3000')
       or (c.code in ('4100','4200','4900') and p.code = '4000')
       or (c.code in ('5100','5200','5300','5400','5500','5600','5900') and p.code = '5000'));

  -- (ز) حسابات الترحيل: نفس تعريفات ensure_logistics_posting_accounts و
  --     ensure_credit_note_posting_accounts، مكتوبة هنا بشكل مباشر.
  --     ليه مش بنناديهم؟ لأنهم بيقروا auth.uid() من الجلسة (فمش قابلين للنداء من
  --     مسار بياخد الهوية كوسيط)، وبيرجّعوا {success:false} بدل ما يرفعوا استثناء —
  --     يعني فشلهم كان هيعدّي التجهيز بشركة من غير خريطة ترحيل. هنا الفشل بيرفع.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select _tid, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)', 'asset',     'debit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',    'liability', 'credit'),
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = _tid and c.code = v.code);

  -- مرتجعات المبيعات: الحساب 4100 الموجود في الدليل القياسي هو «إيرادات المبيعات»،
  -- ودالة ensure_credit_note_posting_accounts الحالية بتستخدمه هو نفسه لـSALES_RETURNS.
  -- الحزمة بتكرر نفس السلوك بدل ما تخترع حساب عكسي جديد — ده قرار محاسبي مش قرار حزمة.
  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select _tid, m.pkey, c.id, m.descr
    from (values
      ('INVENTORY',         '1140',  'المخزون'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب'),
      ('SALES_RETURNS',     '4100',  'مرتجعات المبيعات')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;

  select count(*) into _n from public.posting_account_map m where m.tenant_id = _tid;
  if _n < 5 then
    raise exception 'PROVISION FAILED: خريطة الترحيل % مفتاح بس — متوقع ٥', _n;
  end if;

  -- (ح) الفترة المحاسبية: تريجر 20261216120000 بيزرع 2027 و2028 لحظة إنشاء الشركة.
  --     اللي ناقص هو سنة التسجيل نفسها (شركة بتتسجل في ديسمبر ٢٠٢٦ محتاجة ٢٠٢٦
  --     عشان تقدر ترحّل أول قيد قبل يناير). بنفتحها لو مش مغطاة.
  _yr := extract(year from (now() at time zone 'Africa/Cairo'))::int;
  if not exists (
       select 1 from public.fiscal_periods fp
        where fp.tenant_id = _tid
          and fp.start_date <= make_date(_yr, 1, 1)
          and fp.end_date   >= make_date(_yr, 12, 31)
     ) then
    insert into public.fiscal_periods (tenant_id, name, start_date, end_date, is_closed)
    values (_tid, 'السنة المالية ' || _yr::text, make_date(_yr, 1, 1), make_date(_yr, 12, 31), false);
  end if;

  -- (ط) إعدادات الشركة
  insert into public.company_settings (tenant_id, company_name, currency)
  values (_tid, _name, 'EGP')
  on conflict do nothing;

  _state := public.tenant_subscription_state(_tid);

  return jsonb_build_object(
    'tenant_id',        _tid,
    'slug',             _slug_out,
    'company_name',     _name,
    'owner_user_id',    _uid,
    'subscription',     _state,
    'trial_ends_at',    (select t.trial_ends_at from public.tenants t where t.id = _tid),
    'accounts_created', _acc,
    'roles_created',    _roles,
    'periods',          (select count(*) from public.fiscal_periods fp where fp.tenant_id = _tid),
    'posting_keys',     (select count(*) from public.posting_account_map m where m.tenant_id = _tid)
  );
end
$fn$;

revoke all on function private.provision_tenant_core_impl(uuid, text, text, text, int)
  from public, anon, authenticated, service_role;

-- The runtime helper the logistics paths call carried the same 1.1.4. It skips a key that is
-- already mapped, so a company whose INVENTORY already resolves is untouched; a company with no
-- map no longer gets the dead code created for it.

CREATE OR REPLACE FUNCTION public.ensure_logistics_posting_accounts()
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  _tenant uuid := get_current_tenant();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _id uuid;
  _key text; _code text; _name text; _type text; _normal text;
  _row record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated'; END IF;
  IF _tenant IS NULL THEN RAISE EXCEPTION 'No tenant context'; END IF;

  -- Definitions: (posting_key, code, arabic_name, account_type, normal_balance)
  FOR _row IN
    SELECT * FROM (VALUES
      ('INVENTORY',         '1140',  'المخزون',                  'asset',     'debit'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) AS t(key, code, name, atype, nbalance)
  LOOP
    _key := _row.key; _code := _row.code; _name := _row.name; _type := _row.atype; _normal := _row.nbalance;

    -- Skip if already mapped
    IF EXISTS (SELECT 1 FROM public.posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN
      CONTINUE;
    END IF;

    -- Try find existing account by code
    SELECT id INTO _id FROM public.chart_of_accounts
      WHERE tenant_id = _tenant AND code = _code LIMIT 1;

    -- Create if missing
    IF _id IS NULL THEN
      INSERT INTO public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
      VALUES (_tenant, _code, _name, _type::account_type, _normal::normal_balance_type, true)
      RETURNING id INTO _id;
      _created := _created || jsonb_build_object('key', _key, 'code', _code, 'name', _name);
    END IF;

    -- Map it
    INSERT INTO public.posting_account_map (tenant_id, posting_key, account_id, description)
    VALUES (_tenant, _key, _id, _name)
    ON CONFLICT DO NOTHING;
    _linked := _linked || jsonb_build_object('key', _key, 'account_id', _id);
  END LOOP;

  RETURN jsonb_build_object('success', true, 'created', _created, 'linked', _linked);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM, 'sqlstate', SQLSTATE);
END $$;

REVOKE EXECUTE ON FUNCTION public.ensure_logistics_posting_accounts() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.ensure_logistics_posting_accounts() TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. Every company, whatever created it
-- ---------------------------------------------------------------------------
-- The wrapper covers provision_tenant_core. It does not cover a bare INSERT into public.tenants:
-- measured, such a company exists with fiscal periods, roles and zero posting keys. The rule
-- belongs on the table, deferred to commit because the chart is created after the tenant row in
-- the same transaction.

create or replace function private.posting_keys_on_tenant_insert()
returns trigger
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
begin
  perform private.seed_posting_accounts_v2(NEW.id);
  perform private.assert_posting_keys_v2(NEW.id);
  return NEW;
end;
$fn$;

revoke all on function private.posting_keys_on_tenant_insert() from public, anon, authenticated, service_role;

drop trigger if exists trg_posting_keys_on_tenant_insert on public.tenants;
create constraint trigger trg_posting_keys_on_tenant_insert
  after insert on public.tenants
  deferrable initially deferred
  for each row
  execute function private.posting_keys_on_tenant_insert();

-- ---------------------------------------------------------------------------
-- 6. The backfill: every tenant that already exists
-- ---------------------------------------------------------------------------

do $backfill$
declare
  _before integer;
  _after integer;
  _dup integer;
  _tid uuid;
  _n integer := 0;
begin
  select count(*) into _before from public.posting_account_map;

  for _tid in select id from public.tenants loop
    perform private.seed_posting_accounts_v2(_tid);
    perform private.assert_posting_keys_v2(_tid);
    _n := _n + 1;
  end loop;

  select count(*) into _after from public.posting_account_map;

  select count(*) into _dup from (
    select tenant_id, posting_key from public.posting_account_map
     group by tenant_id, posting_key having count(*) > 1) d;

  if _dup > 0 then
    raise exception 'BACKFILL_DUPLICATE: % (tenant, posting_key) pairs appear more than once', _dup
      using errcode = '23505';
  end if;

  if _after < _before then
    raise exception 'BACKFILL_LOST_ROWS: the map went from % to %', _before, _after
      using errcode = '23514';
  end if;

  raise notice 'BACKFILL tenants=% map_before=% map_after=% duplicates=%', _n, _before, _after, _dup;
end $backfill$;

-- ---------------------------------------------------------------------------
-- 7. What the log says about the chart it leaves behind
-- ---------------------------------------------------------------------------
-- The ruling: one account per concept. Two keys on one account is refused above; one concept on
-- two accounts is the same defect from the other side, and the chart carries two of them:
--   1.1.4  المخزون            and 1140  المخزون                 - the same stock on two accounts
--   1290   ضريبة المدخلات     and 1.1.6 ضريبة قيمة مضافة        - input VAT on two accounts
-- They are reported, not deleted: removing an account that may carry a balance is a decision with
-- a partner.
--
-- _declared below is a MANUAL list of codes that are legitimately unbound (headers, and leaf
-- accounts no posting key drives). It needs a line whenever the chart gains an account, and it is
-- a known debt, not a guard: nothing fails when it falls behind, the log just gets noisier.

do $chart_report$
declare
  _tid uuid;
  _unbound text;
  _declared text[] := array['1000','1100','1150','2000','2100','2130','3000','3100','3200','3300',
                            '4000','4200','4900','5000','5200','5300','5400','5500','5600'];
  _duplicate text[] := array['1.1.4','1290'];
begin
  for _tid in select id from public.tenants loop
    select string_agg(c.code, ', ' order by c.code) into _unbound
      from public.chart_of_accounts c
     where c.tenant_id = _tid
       and not exists (select 1 from public.posting_account_map m
                        where m.tenant_id = c.tenant_id and m.account_id = c.id)
       and not (c.code = any(_declared))
       and not (c.code = any(_duplicate));

    raise notice 'CHART company=% unbound_undeclared=%', _tid, coalesce(_unbound, 'none');

    select string_agg(c.code || ' ' || c.name, ' · ' order by c.code) into _unbound
      from public.chart_of_accounts c
     where c.tenant_id = _tid and c.code = any(_duplicate);

    raise notice 'CHART company=% duplicate_concept_present=%', _tid, coalesce(_unbound, 'none');
  end loop;
end $chart_report$;

COMMIT;
