-- ============================================================================
--  PURCHASE_DISCOUNT في قيد خريطة الترحيل + تعبئة رجعية للشركات القائمة
--  نظرة (Nazra ERP) — ١ يناير ٢٠٢٧
--
--  العيب اللي الملف ده بيقفله (مقاس على بناء نظيف من main):
--   · posting_account_map_key_chk (20261230071000:99) بيسمح بـ١٤ مفتاح، ومفيهوش
--     PURCHASE_DISCOUNT.
--   · provision_tenant_core بيكتب PURCHASE_DISCOUNT مباشرة (سطر ٢٠٠) ⇒ القيد بيرفض
--     ⇒ الشركة كلها بترجع، يعني مسار التسجيل مش شغال على أي بناء من المستودع.
--   · ensure_logistics_posting_accounts بيكتب نفس المفتاح جوه EXCEPTION WHEN OTHERS
--     ⇒ المفتاح الغلط بيلفّ رجوع الأربع مفاتيح الصح ويرجّع {success:false} — فشل
--     صامت على مستوى الشركة.
--
--  اللي الملف بيعمله، بالترتيب، كله في معاملة واحدة:
--   (١) بوابات قبل أي تغيير: الجدول والقيد موجودين، والقيد الحالي ١٤ مفتاح فعلاً
--       وناقص PURCHASE_DISCOUNT. لو الحالة مختلفة (قيد ١٥ مفتاح مثلاً) الملف بيثبت
--       الحالة ويعدّي بدل ما يخرب.
--   (٢) إسقاط القيد وإعادة إنشائه بـ١٥ مفتاح، بتراجع في supabase/rollbacks.
--   (٣) استخراج جسم ensure_logistics_posting_accounts في دالة بتاخد الشركة كوسيط
--       (private.ensure_logistics_posting_accounts_for) — نفس التعريفات بالحرف،
--       بس كل مفتاح في بلوكه: مفتاح بيفشل مابيلفّش رجوع اللي قبله، والأخطاء
--       بتتجمّع بأسماء المفاتيح بدل ما تت swallowed.
--   (٤) private.ensure_posting_map_for_tenant: الخمسة مفاتيح اللي بيزرعهم
--       provision_tenant_core (الأربعة + SALES_RETURNS) بترفع استثناء لو فشل أي
--       مفتاح — مفيش نجاح جزئي صامت.
--   (٥) تعبئة رجعية: كل شركة قائمة بتاخد المفاتيح الناقصة والحسابات الناقصة من نفس
--       الدالة، مش بكتابة بإيد. أي شركة تفشل بتوقف الملف كله وترجّعه.
--   (٦) فحص بعدي: القيد ١٥ مفتاح وفيه PURCHASE_DISCOUNT · صفر شركة ناقصها أي مفتاح
--       من الخمسة · resolve_posting_account بيرجّع حساب لـPURCHASE_DISCOUNT.
--
--  حدود الملف: مابيلمسش provision_tenant_core ولا handle_new_user ولا أي بيانات
--  ترحيل. الحسابات اللي بيتعملها إنشاء (1.1.4 · 1.1.6 · 2.1.5 · 4.2.2) هي نفس
--  تعريفات provision_tenant_core بالحرف.
-- ============================================================================

-- (١) بوابات
do $g$
declare
  _def text;
  _keys int;
  _n int;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'GATE_FAILED: public.posting_account_map مش موجود — الملف ده بيفترض بناء المستودع كامل';
  end if;

  select pg_get_constraintdef(c.oid) into _def
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if _def is null then
    raise exception 'GATE_FAILED: posting_account_map_key_chk مش موجود — الحالة مش الحالة اللي الملف بيعالجها';
  end if;

  _keys := (select count(*) from regexp_matches(_def, '''([A-Z_]+)''::text', 'g'));
  if _def like '%PURCHASE_DISCOUNT%' then
    raise notice 'GATE: القيد فيه PURCHASE_DISCOUNT بالفعل (% مفتاح) — القيد مش هيتغيّر', _keys;
  elsif _keys <> 14 then
    raise exception 'GATE_FAILED: القيد فيه % مفتاح ومفيهوش PURCHASE_DISCOUNT — مش الحالة المعروفة (١٤)', _keys;
  else
    raise notice 'GATE OK: القيد ١٤ مفتاح وناقص PURCHASE_DISCOUNT — هيتغيّر';
  end if;

  select count(*) into _n from public.posting_account_map m
   where m.posting_key not in ('AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
                               'INVENTORY','REVENUE','SALES_DISCOUNT','SALES_RETURNS','VAT_PAYABLE',
                               'VAT_RECEIVABLE','PURCHASE_DISCOUNT');
  if _n > 0 then
    raise exception 'GATE_FAILED: % صف بمفتاح بره الـ١٥ — القيد الجديد هيرفضهم', _n;
  end if;
end
$g$;

-- (٢) القيد: ١٥ مفتاح
alter table public.posting_account_map drop constraint if exists posting_account_map_key_chk;
alter table public.posting_account_map
  add constraint posting_account_map_key_chk check (posting_key = any (array[
    'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING','INVENTORY',
    'REVENUE','SALES_DISCOUNT','SALES_RETURNS','VAT_PAYABLE','VAT_RECEIVABLE','PURCHASE_DISCOUNT'
  ]::text[]));

comment on constraint posting_account_map_key_chk on public.posting_account_map is
  'مفاتيح الترحيل المسموحة (١٥). PURCHASE_DISCOUNT اتضاف ٢٠٢٧-٠١-٠١ — provision_tenant_core بيكتبه من ٢٠٢٦-١٢-٣٠.';

-- (٣) نفس جسم ensure_logistics_posting_accounts، بشركة كوسيط وكل مفتاح في بلوكه
create or replace function private.ensure_logistics_posting_accounts_for(_tenant uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _errors  jsonb := '[]'::jsonb;
  _id uuid;
  _row record;
begin
  if _tenant is null then
    raise exception 'NO_TENANT: الشركة وسيط إجباري' using errcode = '22023';
  end if;
  if not exists (select 1 from public.tenants t where t.id = _tenant) then
    raise exception 'TENANT_NOT_FOUND: %', _tenant using errcode = '23503';
  end if;

  for _row in
    select * from (values
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
      ('GR_IR_CLEARING',    '2.1.5', 'بضاعة في الطريق (وسيط)',   'liability', 'credit'),
      ('VAT_RECEIVABLE',    '1.1.6', 'ضريبة قيمة مضافة (مدخلات)','asset',     'debit'),
      ('PURCHASE_DISCOUNT', '4.2.2', 'خصم المشتريات المكتسب',    'revenue',   'credit')
    ) as t(key, code, name, atype, nbalance)
  loop
    begin
      if exists (select 1 from public.posting_account_map
                  where tenant_id = _tenant and posting_key = _row.key) then
        continue;
      end if;

      select id into _id from public.chart_of_accounts
        where tenant_id = _tenant and code = _row.code limit 1;

      if _id is null then
        insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
        values (_tenant, _row.code, _row.name, _row.atype::public.account_type, _row.nbalance::public.balance_type, true)
        returning id into _id;
        _created := _created || jsonb_build_object('key', _row.key, 'code', _row.code, 'account_id', _id);
      end if;

      insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
      values (_tenant, _row.key, _id, _row.name)
      on conflict do nothing;

      _linked := _linked || jsonb_build_object('key', _row.key, 'account_id', _id);
    exception when others then
      -- مفتاح واحد بيفشل مابيلفّش رجوع اللي قبله، والخطأ بيتسمّى بمفتاحه.
      _errors := _errors || jsonb_build_object('key', _row.key, 'sqlstate', SQLSTATE, 'error', SQLERRM);
    end;
  end loop;

  return jsonb_build_object(
    'success', jsonb_array_length(_errors) = 0,
    'created', _created,
    'linked',  _linked,
    'errors',  _errors
  );
end
$fn$;

revoke all on function private.ensure_logistics_posting_accounts_for(uuid)
  from public, anon, authenticated, service_role;

-- (٤) الخمسة مفاتيح بتاعة التجهيز: فشل أي مفتاح بيرفع
create or replace function private.ensure_posting_map_for_tenant(_tenant uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _res jsonb;
  _id  uuid;
  _n   int;
begin
  _res := private.ensure_logistics_posting_accounts_for(_tenant);
  if not coalesce((_res->>'success')::boolean, false) then
    raise exception 'POSTING_MAP_FAILED: الشركة % — %', _tenant, _res->'errors';
  end if;

  -- SALES_RETURNS → 4100 «إيرادات المبيعات»: نفس قرار ensure_credit_note_posting_accounts
  if not exists (select 1 from public.posting_account_map
                  where tenant_id = _tenant and posting_key = 'SALES_RETURNS') then
    select id into _id from public.chart_of_accounts
      where tenant_id = _tenant and code = '4100' limit 1;
    if _id is null then
      raise exception 'POSTING_MAP_FAILED: الشركة % — حساب 4100 مش موجود، SALES_RETURNS مش هيتزرع', _tenant;
    end if;
    insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
    values (_tenant, 'SALES_RETURNS', _id, 'مرتجعات المبيعات')
    on conflict do nothing;
  end if;

  select count(*) into _n from public.posting_account_map where tenant_id = _tenant;

  return jsonb_build_object(
    'tenant_id', _tenant,
    'posting_keys', _n,
    'accounts_created', jsonb_array_length(_res->'created'),
    'linked', _res->'linked'
  );
end
$fn$;

revoke all on function private.ensure_posting_map_for_tenant(uuid)
  from public, anon, authenticated, service_role;

-- الواجهة العامة تفضل بنفس العقد ({success, created, linked}) وبقت غلاف رفيع
create or replace function public.ensure_logistics_posting_accounts()
returns jsonb
language plpgsql
security definer
set search_path = 'public'
as $fn$
declare
  _tenant uuid := public.get_current_tenant();
begin
  if auth.uid() is null then raise exception 'Not authenticated'; end if;
  if _tenant is null then raise exception 'No tenant context'; end if;
  return private.ensure_logistics_posting_accounts_for(_tenant);
end
$fn$;

revoke execute on function public.ensure_logistics_posting_accounts() from public, anon;
grant execute on function public.ensure_logistics_posting_accounts() to authenticated;

-- (٥) تعبئة رجعية للشركات القائمة — بنفس الدالة، مش بكتابة بإيد
do $bf$
declare
  _t record;
  _ok int := 0;
  _fail int := 0;
  _report jsonb := '[]'::jsonb;
begin
  for _t in select id from public.tenants loop
    begin
      _report := _report || jsonb_build_array(private.ensure_posting_map_for_tenant(_t.id));
      _ok := _ok + 1;
    exception when others then
      _fail := _fail + 1;
      raise notice 'BACKFILL_FAILED: شركة % — % (%)', _t.id, SQLERRM, SQLSTATE;
    end;
  end loop;

  raise notice 'BACKFILL: % شركة اتجهزت · % فشلت', _ok, _fail;
  if _fail > 0 then
    raise exception 'BACKFILL_ABORTED: % شركة فشل تجهيزها — مفيش commit', _fail;
  end if;
end
$bf$;

-- (٦) فحص بعدي
do $v$
declare
  _def text;
  _keys int;
  _missing int;
  _acct uuid;
begin
  select pg_get_constraintdef(c.oid) into _def
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  _keys := (select count(*) from regexp_matches(_def, '''([A-Z_]+)''::text', 'g'));
  if _keys <> 15 or _def not like '%PURCHASE_DISCOUNT%' then
    raise exception 'VERIFY_FAILED: القيد % مفتاح / PURCHASE_DISCOUNT %', _keys,
      case when _def like '%PURCHASE_DISCOUNT%' then 'موجود' else 'ناقص' end;
  end if;

  select count(*) into _missing
    from public.tenants t
   where exists (select 1 from unnest(array['INVENTORY','GR_IR_CLEARING','VAT_RECEIVABLE','PURCHASE_DISCOUNT','SALES_RETURNS']) k
                  where not exists (select 1 from public.posting_account_map m
                                     where m.tenant_id = t.id and m.posting_key = k));
  if _missing > 0 then
    raise exception 'VERIFY_FAILED: % شركة لسه ناقصها مفاتيح', _missing;
  end if;

  for _acct in select t.id from public.tenants t loop
    if public.resolve_posting_account(_acct, 'PURCHASE_DISCOUNT') is null then
      raise exception 'VERIFY_FAILED: resolve_posting_account(%, PURCHASE_DISCOUNT) بيرجّع NULL', _acct;
    end if;
  end loop;

  raise notice 'VERIFY OK: القيد ١٥ مفتاح · صفر شركة ناقصة · resolve_posting_account شغال';
end
$v$;
