-- ============================================================================
--  تعبئة رجعية لمفاتيح الترحيل PURCHASE_DISCOUNT للشركات القائمة
--  (ومعها إصلاح الفشل الصامت في ensure_logistics_posting_accounts)
--  نظرة (Nazra ERP) — ١ يناير ٢٠٢٧
--
--  الملف ده بيفترض إن 20270101100000 اتطبّق قبله: الكتالوج private.posting_keys()
--  موجود والقيد بيسمح بـ١٥ مفتاح. لو الكتالوج مش موجود الملف بيرمي عند أول سطر.
--
--  اللي بيقفله:
--   · الشركات اللي اتعملت قبل 2026-12-30 مالهاش صف PURCHASE_DISCOUNT في
--     posting_account_map، وprevision_tenant_core مابيشتغلش على شركة موجودة.
--   · ensure_logistics_posting_accounts بيكتب المفاتيح الأربعة جوه
--     EXCEPTION WHEN OTHERS واحد: مفتاح بيفشل بيلفّ رجوع اللي قبله ويرجّع
--     {success:false} بلا تفصيل — يعني فشل صامت على مستوى الشركة.
--
--  اللي الملف بيعمله، كله في معاملة واحدة:
--   (١) سجل private.posting_map_backfill_log: بيسجّل بالظبط الصفوف اللي الحزمة
--       كتبتها (شركة · مفتاح · حساب). ده اللي بيخلّي التراجع يمسح كتابة الحزمة
--       بس، ويرفض بدل ما يمسح كتابة حد تاني.
--   (٢) private.ensure_logistics_posting_accounts_for(_tenant): نفس تعريفات
--       الدالة القديمة بالحرف، بس من الكتالوج، وكل مفتاح في بلوكه (خطأ مفتاح
--       مابيلفّش رجوع اللي قبله)، والأخطاء بتتجمّع بأسماء المفاتيح.
--   (٣) **كل أو لا شيء (D2)**: لو أي مفتاح فشل، الدالة بترفع استثناء داخلي
--       فبيرجع كل اللي اتكتب، وبترجّع النتيجة القديمة {success:false} ومعاها
--       'error' نص مختصر و'errors' القايمة المفصلة (D5). مفيش حالة جزئية مثبتة.
--   (٤) الواجهة العامة public.ensure_logistics_posting_accounts() بقت غلاف رفيع
--       بنفس العقد القديم. فشل التحقق من الجلسة/الشركة بيرجّع نتيجة فشل، مش
--       استثناء — زي السلوك القديم.
--   (٥) private.ensure_posting_map_for_tenant(_tenant): الأربعة + SALES_RETURNS
--       (4100)، وترفع لو أي مفتاح فشل. الاستثناء الوحيد المقصود: المسار ده
--       بيستخدمه التراجع/التعبئة بس، وفشله لازم يوقف الملف كله.
--   (٦) التعبئة الرجعية لكل شركة قائمة من نفس الدالة، وبتسجّل اللي أنشأته.
--       أي شركة تفشل بتوقف الملف كله — مفيش شركة بتتصلّح ونص اللي بعدها لأ.
--   (٧) فحص بعدي سلوكي (D3): القيد الحيّ بيتقيّم على كل مفتاح في الكتالوج،
--       وكل مفتاح من مفاتيح التجهيز بيتحلّ فعليًا بـresolve_posting_account لكل
--       شركة، والحساب اللي بيرجع لازم يكون موجود في دليل حسابات نفس الشركة.
--
--  القرار المحاسبي (D6): PURCHASE_DISCOUNT بيروح **حساب مستقل** (4.2.2 «خصم
--  المشتريات المكتسب»)، مش مخصوم من تكلفة الشراء: الخصم يفضل ظاهر ومصنّف،
--  وإعادة تصنيفه لاحقًا أسهل من استخراجه من تكلفة مدموجة.
--  **حدود الأثر**: ده ربط في خريطة الترحيل بس. تعريف ترحيل فاتورة المشتريات
--  النافذ في المستودع (20261204114000 سطور ٥-١٠٣) بيحسب _net = subtotal - discount
--  ويخصمه من مدين GR/IR (سطر ٧٤) — يعني مابيقراش PURCHASE_DISCOUNT أصلاً، والمفتاح
--  مش موجود في src/ ولا supabase/functions/ على الرأس ده. الحزمة دي بتضمن إن
--  المفتاح بيتجهّز ويتربط بحساب حقيقي عشان التجهيز مايفشلش؛ تغيير المعالجة
--  المحاسبية للخصم موضوع منفصل.
--
--  التراجع: supabase/rollbacks/20270101100100_posting_account_purchase_discount_backfill_rollback.sql
--  (بيشتغل قبل تراجع 20270101100000).
-- ============================================================================

-- (١) سجل الصفوف اللي الحزمة كتبتها
create table if not exists private.posting_map_backfill_log (
  id          bigserial primary key,
  tenant_id   uuid not null,
  posting_key text not null,
  account_id  uuid not null,
  package     text not null default '20270101100100',
  created_at  timestamptz not null default now()
);

create index if not exists idx_posting_map_backfill_log_key
  on private.posting_map_backfill_log (tenant_id, posting_key);

revoke all on private.posting_map_backfill_log from public, anon, authenticated, service_role;
revoke all on sequence private.posting_map_backfill_log_id_seq from public, anon, authenticated, service_role;

-- (٢)+(٣) الدالة الداخلية: من الكتالوج، كل مفتاح في بلوكه، وكل أو لا شيء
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
  _id      uuid;
  _row     record;
begin
  -- (٤) فشل التحقق نتيجة فشل، مش استثناء
  if _tenant is null then
    return jsonb_build_object(
      'success', false,
      'error', 'NO_TENANT: الشركة وسيط إجباري',
      'errors', _errors);
  end if;

  if not exists (select 1 from public.tenants t where t.id = _tenant) then
    return jsonb_build_object(
      'success', false,
      'error', format('TENANT_NOT_FOUND: %s', _tenant),
      'errors', _errors);
  end if;

  for _row in
    select k.* from private.posting_keys() k
     where k.seeded_by_logistics
     order by k.posting_key
  loop
    begin
      if exists (select 1 from public.posting_account_map m
                  where m.tenant_id = _tenant and m.posting_key = _row.posting_key) then
        continue;
      end if;

      select c.id into _id
        from public.chart_of_accounts c
       where c.tenant_id = _tenant
         and c.code = _row.account_code
       limit 1;

      if _id is null then
        insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
        values (_tenant, _row.account_code, _row.account_name,
                _row.account_type::public.account_type, _row.normal_balance::public.balance_type, true)
        returning id into _id;

        _created := _created || jsonb_build_object(
          'key', _row.posting_key, 'code', _row.account_code, 'account_id', _id);
      end if;

      insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
      values (_tenant, _row.posting_key, _id, _row.account_name)
      on conflict do nothing;

      _linked := _linked || jsonb_build_object('key', _row.posting_key, 'account_id', _id);
    exception when others then
      -- مفتاح واحد بيفشل مابيلفّش رجوع اللي قبله، والخطأ بيتسمّى بمفتاحه.
      _errors := _errors || jsonb_build_object(
        'key', _row.posting_key, 'sqlstate', SQLSTATE, 'error', SQLERRM);
    end;
  end loop;

  if jsonb_array_length(_errors) > 0 then
    -- D2: مفيش حالة جزئية مثبتة. الرفع هنا بيرجّع كل المفاتيح اللي اتكتبت فوق،
    -- والمعالج تحت بيرجّعه نتيجة فشل بنفس شكل العقد القديم.
    raise exception using errcode = 'P0001', message = 'POSTING_MAP_PARTIAL';
  end if;

  return jsonb_build_object(
    'success', true,
    'created', _created,
    'linked',  _linked,
    'errors',  _errors);
exception when others then
  -- (٥) النص المختصر جنب القايمة المفصلة — مش بدلها
  return jsonb_build_object(
    'success', false,
    'error', 'تعذر تجهيز حسابات الترحيل — مفيش أي حساب أو ربط اتثبت',
    'errors', _errors);
end
$fn$;

revoke all on function private.ensure_logistics_posting_accounts_for(uuid)
  from public, anon, authenticated, service_role;

-- (٤) الواجهة العامة: نفس العقد القديم {success, created, linked} + errors
create or replace function public.ensure_logistics_posting_accounts()
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  _tenant uuid := public.get_current_tenant();
begin
  if auth.uid() is null then
    return jsonb_build_object('success', false, 'error', 'Not authenticated', 'errors', '[]'::jsonb);
  end if;
  if _tenant is null then
    return jsonb_build_object('success', false, 'error', 'No tenant context', 'errors', '[]'::jsonb);
  end if;

  return private.ensure_logistics_posting_accounts_for(_tenant);
end
$fn$;

revoke execute on function public.ensure_logistics_posting_accounts() from public, anon;
grant execute on function public.ensure_logistics_posting_accounts() to authenticated;

-- (٥) مسار التعبئة/التجهيز: الأربعة + SALES_RETURNS، وترفع لو أي مفتاح فشل
create or replace function private.ensure_posting_map_for_tenant(_tenant uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _res     jsonb;
  _id      uuid;
  _code    text;
  _name    text;
  _n       int;
begin
  if _tenant is null then
    raise exception 'NO_TENANT: الشركة وسيط إجباري' using errcode = '22023';
  end if;

  _res := private.ensure_logistics_posting_accounts_for(_tenant);
  if not coalesce((_res->>'success')::boolean, false) then
    -- المسار ده بيستخدمه الملف ده بس (تعبئة رجعية). فشله لازم يوقف الملف كله،
    -- عشان مايفضلش نص الشركات متصلّح والنص لأ.
    raise exception 'POSTING_MAP_FAILED: الشركة % — %', _tenant, _res->'errors';
  end if;

  -- SALES_RETURNS → حساب 4100 «إيرادات المبيعات»، من الكتالوج مش مكتوب هنا.
  if not exists (select 1 from public.posting_account_map m
                  where m.tenant_id = _tenant and m.posting_key = 'SALES_RETURNS') then
    select k.account_code, k.account_name into _code, _name
      from private.posting_keys() k
     where k.posting_key = 'SALES_RETURNS';

    select c.id into _id
      from public.chart_of_accounts c
     where c.tenant_id = _tenant
       and c.code = _code
     limit 1;

    if _id is null then
      raise exception 'POSTING_MAP_FAILED: الشركة % — حساب % مش موجود، SALES_RETURNS مش هيتزرع',
        _tenant, _code;
    end if;

    insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
    values (_tenant, 'SALES_RETURNS', _id, _name)
    on conflict do nothing;
  end if;

  select count(*) into _n from public.posting_account_map m where m.tenant_id = _tenant;

  return jsonb_build_object(
    'tenant_id', _tenant,
    'posting_keys', _n,
    'accounts_created', jsonb_array_length(_res->'created'),
    'linked', _res->'linked',
    'errors', _res->'errors');
end
$fn$;

revoke all on function private.ensure_posting_map_for_tenant(uuid)
  from public, anon, authenticated, service_role;

-- (٦) التعبئة الرجعية: كل شركة قائمة، وكل صف الحزمة كتبته بيتسجّل
do $bf$
declare
  _t       record;
  _key     text;
  _before  jsonb;
  _after   jsonb;
  _acct    uuid;
  _ok      int := 0;
  _logged  int := 0;
begin
  for _t in select t.id from public.tenants t order by t.id loop
    select coalesce(jsonb_object_agg(m.posting_key, m.account_id), '{}'::jsonb)
      into _before
      from public.posting_account_map m
     where m.tenant_id = _t.id;

    perform private.ensure_posting_map_for_tenant(_t.id);

    select coalesce(jsonb_object_agg(m.posting_key, m.account_id), '{}'::jsonb)
      into _after
      from public.posting_account_map m
     where m.tenant_id = _t.id;

    for _key in select jsonb_object_keys(_after) loop
      if not (_before ? _key) then
        _acct := (_after ->> _key)::uuid;
        insert into private.posting_map_backfill_log (tenant_id, posting_key, account_id)
        values (_t.id, _key, _acct);
        _logged := _logged + 1;
      end if;
    end loop;

    _ok := _ok + 1;
  end loop;

  raise notice 'BACKFILL OK: % شركة اتجهزت · % صف اتسجل في private.posting_map_backfill_log', _ok, _logged;
end
$bf$;

-- (٧) فحص بعدي سلوكي
do $v$
declare
  _expr    text;
  _key     text;
  _ok      boolean;
  _n       int := 0;
  _bad     int;
  _detail  text;
  _tenants int;
begin
  -- (أ) القيد الحيّ: بيقبل كل مفتاح في الكتالوج، وبيرفض مفتاح بره الكتالوج
  select pg_get_expr(c.conbin, c.conrelid) into _expr
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if _expr is null then
    raise exception 'VERIFY_FAILED: posting_account_map_key_chk مش موجود';
  end if;

  for _key in select k.posting_key from private.posting_keys() k order by 1 loop
    execute format('select (%s) from (select %L::text as posting_key) s', _expr, _key) into _ok;
    if _ok is not true then
      raise exception 'VERIFY_FAILED: القيد الحيّ بيرفض المفتاح %', _key;
    end if;
    _n := _n + 1;
  end loop;

  execute format('select (%s) from (select %L::text as posting_key) s', _expr, '__PROBE_NOT_A_POSTING_KEY__')
    into _ok;
  if _ok is not false then
    raise exception 'VERIFY_FAILED: القيد الحيّ بيقبل مفتاح مش في الكتالوج';
  end if;

  -- (ب) كل مفتاح من مفاتيح التجهيز بيتحلّ فعليًا لكل شركة، والحساب حقيقي:
  --     موجود في دليل الحسابات، شغّال، وملك الشركة أو حساب مشترك على مستوى
  --     المنصة (tenant_id IS NULL) — الشركة الافتراضية في المستودع مربوطة بحسابات
  --     مشتركة بالشكل ده، وده نمط موجود مش عيب في الحزمة.
  select count(*), string_agg(format('%s/%s', t.id, k.posting_key), ', ')
    into _bad, _detail
    from public.tenants t
    cross join private.posting_keys() k
   where k.seeded_on_provision
     and not exists (
       select 1 from public.chart_of_accounts c
        where c.id = public.resolve_posting_account(t.id, k.posting_key)
          and (c.tenant_id = t.id or c.tenant_id is null)
          and coalesce(c.is_active, true));

  if _bad > 0 then
    raise exception 'VERIFY_FAILED: % (شركة/مفتاح) من مفاتيح التجهيز مش بتتحل لحساب حقيقي: %', _bad, _detail;
  end if;

  select count(*) into _tenants from public.tenants t;
  select count(*) into _bad from private.posting_keys() k where k.seeded_on_provision;

  raise notice 'VERIFY OK: القيد بيقبل % مفتاح · % شركة × % مفتاح تجهيز كلهم بيتحلّوا لحساب حقيقي في دليل نفس الشركة',
    _n, _tenants, _bad;
end
$v$;
