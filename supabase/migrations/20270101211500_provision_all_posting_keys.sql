-- 20270101211500_provision_all_posting_keys.sql
--
-- A freshly provisioned company could post a receipt, a purchase invoice and a credit note, and
-- could not post a sales invoice, a payment, an expense or a delivery. The provisioning reported
-- success and the posting failed afterwards, because the posting map had five keys and the code
-- calls fifteen.
--
-- Where the five came from: 20260424185140 seeded nine keys but only for tenants that existed
-- when it ran, and private.provision_tenant_core seeded five (INVENTORY, VAT_RECEIVABLE,
-- GR_IR_CLEARING, PURCHASE_DISCOUNT, SALES_RETURNS) and then checked only that the count was >= 5.
--
-- THIS FILE DOES NOT REPLACE private.provision_tenant_core. There are live definitions on the
-- published database that have no migration, so replacing the body from the repository would
-- roll back whatever the live one says, while reporting itself as a fix. The two functions here
-- are additive and change no existing behaviour; the call site waits for a live-versus-repo
-- comparison of that function, which needs a read of the published database.
--
-- Account codes, and why these:
--   * INVENTORY maps to 1140, the standard chart's inventory account, which is also what
--     20261209170000 uses when it seeds the map. It deliberately does not create 1.1.4.
--     ensure_logistics_posting_accounts() looks that code up literally, but it returns before
--     creating anything when the key is already mapped ("IF EXISTS (SELECT 1 FROM
--     posting_account_map WHERE tenant_id = _tenant AND posting_key = _key) THEN CONTINUE"), so
--     on a company seeded here it leaves INVENTORY on 1140 and creates no second account. The
--     duplicate only exists where that helper ran first: it then created 1.1.4 and mapped
--     INVENTORY to it, and this seed's ON CONFLICT DO NOTHING leaves that mapping alone.
--     Unifying the two codes is its own change and must land before any call-site change.
--   * SALES_RETURNS maps to 4100 exactly as 20260424185140 seeds it and as
--     ensure_credit_note_posting_accounts() uses it (it looks up code = '4100'). Copied, not
--     invented: a contra-revenue account would be an accounting decision.
--   * GR_IR shares the clearing account 2.1.5 with GR_IR_CLEARING: the code treats them as one
--     balance.
--
-- Not applied to any database.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Seed every key the code calls, for one tenant
-- ---------------------------------------------------------------------------

create or replace function private.seed_posting_accounts(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _mapped integer;
begin
  if _tid is null then
    raise exception 'NO_TENANT: مفيش شركة' using errcode = '42501';
  end if;

  -- The four accounts the standard chart does not carry. 1140 (inventory) already exists there.
  insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
  select _tid, v.code, v.name, v.atype::public.account_type, v.nbal::public.balance_type, true
    from (values
      ('1.1.6', 'ضريبة قيمة مضافة (مدخلات)', 'asset',     'debit'),
      ('2.1.5', 'بضاعة في الطريق (وسيط)',    'liability', 'credit'),
      ('4.2.2', 'خصم المشتريات المكتسب',     'revenue',   'credit'),
      ('4110',  'خصم مبيعات مسموح به',       'revenue',   'credit')
    ) as v(code, name, atype, nbal)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id = _tid and c.code = v.code);

  insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
  select _tid, m.pkey, c.id, m.descr
    from (values
      ('CASH',             '1110',  'النقدية في الصندوق'),
      ('BANK',             '1120',  'الحسابات البنكية'),
      ('AR',               '1130',  'ذمم العملاء (مدينون)'),
      ('AP',               '2110',  'ذمم الموردين (دائنون)'),
      ('REVENUE',          '4100',  'إيرادات المبيعات'),
      ('VAT_PAYABLE',      '2120',  'ضريبة القيمة المضافة'),
      ('SALES_RETURNS',    '4100',  'مردودات المبيعات'),
      ('COGS',             '5100',  'تكلفة البضاعة المباعة'),
      ('EXPENSE_DEFAULT',  '5900',  'مصروفات أخرى — افتراضي'),
      ('SALES_DISCOUNT',   '4110',  'خصم مبيعات مسموح به'),
      ('INVENTORY',        '1140',  'المخزون'),
      ('VAT_RECEIVABLE',   '1.1.6', 'ضريبة قيمة مضافة (مدخلات)'),
      ('GR_IR_CLEARING',   '2.1.5', 'بضاعة في الطريق (وسيط)'),
      ('PURCHASE_DISCOUNT','4.2.2', 'خصم المشتريات المكتسب'),
      ('GR_IR',            '2.1.5', 'بضاعة في الطريق (وسيط)')
    ) as m(pkey, code, descr)
    join public.chart_of_accounts c on c.tenant_id = _tid and c.code = m.code
  on conflict (tenant_id, posting_key) do nothing;

  select count(*) into _mapped
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
   where m.tenant_id = _tid;

  return _mapped;
end;
$fn$;

comment on function private.seed_posting_accounts(uuid) is
  'Seeds every posting key the code calls for one tenant, idempotently, and returns how many keys resolve to an account of that tenant.';

-- ---------------------------------------------------------------------------
-- 2. Verify per key, not by counting rows
-- ---------------------------------------------------------------------------

create or replace function private.assert_posting_keys_complete(_tid uuid)
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _missing text;
begin
  select string_agg(k.pkey, ', ') into _missing
    from (values ('CASH'),('BANK'),('AR'),('AP'),('REVENUE'),('VAT_PAYABLE'),('SALES_RETURNS'),
                 ('COGS'),('EXPENSE_DEFAULT'),('SALES_DISCOUNT'),('INVENTORY'),('VAT_RECEIVABLE'),
                 ('GR_IR_CLEARING'),('PURCHASE_DISCOUNT'),('GR_IR')) as k(pkey)
   where not exists (
     select 1 from public.posting_account_map m
       join public.chart_of_accounts c on c.id = m.account_id and c.tenant_id = _tid
      where m.tenant_id = _tid and m.posting_key = k.pkey);

  if _missing is not null then
    raise exception 'POSTING_KEYS_MISSING: الشركة % بلا حساب للمفاتيح: %', _tid, _missing
      using errcode = '23514';
  end if;

  return 15;
end;
$fn$;

comment on function private.assert_posting_keys_complete(uuid) is
  'Raises with the names of the missing keys unless every posting key the code calls resolves to an account of this tenant.';

-- Private helpers, reachable only through a SECURITY DEFINER chain. No grant to any role, which
-- is how private.provision_tenant_core is already set up.
revoke all on function private.seed_posting_accounts(uuid) from public, anon, authenticated, service_role;
revoke all on function private.assert_posting_keys_complete(uuid) from public, anon, authenticated, service_role;

COMMIT;
