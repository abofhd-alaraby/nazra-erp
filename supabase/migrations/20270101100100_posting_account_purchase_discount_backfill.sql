-- ============================================================================
--  تعبئة رجعية لمفاتيح الترحيل PURCHASE_DISCOUNT للشركات القائمة
--  (ومعها إصلاح الفشل الصامت في ensure_logistics_posting_accounts)
--  نظرة (Nazra ERP) — ١ يناير ٢٠٢٧
--
--  الملف ده بيفترض إن 20270101100000 اتطبّق قبله: الكتالوج private.posting_keys()
--  موجود والقيد بيسمح بـ١٥ مفتاح.
--
--  اللي بيقفله:
--   · الشركات اللي اتعملت قبل 2026-12-30 مالهاش صف PURCHASE_DISCOUNT في
--     posting_account_map، ودالة التجهيز مابتعيدش تجهيز شركة موجودة.
--   · ensure_logistics_posting_accounts بيكتب المفاتيح الأربعة جوه
--     EXCEPTION WHEN OTHERS واحد: مفتاح بيفشل بيلفّ رجوع اللي قبله ويرجّع
--     {success:false} بلا تفصيل — يعني فشل صامت على مستوى الشركة.
--
--  اللي الملف بيعمله، كله في معاملة واحدة:
--   (١) سجلين مقيّدين في private:
--       · posting_map_backfill_log — بيسجّل بالظبط الصفوف اللي الحزمة كتبتها
--         (شركة · مفتاح · حساب). ده اللي بيخلّي التراجع يمسح كتابة الحزمة بس.
--       · posting_map_failure_log — التفصيل التقني لأي فشل غير متوقع (SQLSTATE
--         والرسالة والمفاتيح). مفيش أي صلاحية ليه لأي دور عميل.
--   (٢) private.ensure_logistics_posting_accounts_for(_tenant): نفس تعريفات
--       الدالة القديمة بالحرف، بس من الكتالوج، وكل مفتاح في بلوكه، والأخطاء
--       بتتجمّع بمفاتيحها.
--   (٣) **كل أو لا شيء (D2)**: لو أي مفتاح فشل، الدالة بترفع استثناء داخلي
--       فبيرجع كل اللي اتكتب. مفيش حالة جزئية مثبتة.
--   (٤) **الرد عند الفشل (D5 + ملاحظة المراجع ٥)**: الشاشة بتشوف نص عام قصير
--       و«رقم مرجعي» (ref) وقايمة المفاتيح اللي فشلت مع رمز SQLSTATE — **مفيش
--       رسالة قاعدة بيانات خام على الشاشة**. الرسالة الخام ورمز الخطأ
--       والسياق بيتكتبوا في private.posting_map_failure_log تحت نفس الـref،
--       والدعم بيقرأ منه.
--   (٥) الواجهة العامة public.ensure_logistics_posting_accounts() غلاف رفيع بنفس
--       العقد القديم. فشل التحقق من الجلسة/الشركة بيرجّع نتيجة فشل، مش استثناء.
--   (٦) private.ensure_posting_map_for_tenant(_tenant): الأربعة + SALES_RETURNS
--       (4100)، وترفع لو أي مفتاح فشل — لأن ده مسار التعبئة بس، وفشله لازم
--       يوقف الملف كله.
--   (٧) التعبئة الرجعية لكل شركة قائمة من نفس الدالة، وبتسجّل اللي أنشأته.
--       أي شركة تفشل بتوقف الملف كله.
--   (٨) فحص بعدي سلوكي (D3 + ملاحظات المراجع ٣ و٤ و٦):
--       · القيد الحيّ بيتقيّم على كل مفتاح في الكتالوج، ومفتاح تحكم بره الكتالوج
--         لازم يترفض.
--       · كل صف الحزمة كتبته: لازم يكون **الحساب المقصود** — الحساب اللي بكوده
--         في الكتالوج وملك نفس الشركة وشغّال — ولازم resolve_posting_account
--         يرجّعه هو نفسه. مش أي حساب مؤهل.
--       · كل مفتاح تجهيز لكل شركة: لازم يتحل لحساب موجود وشغّال (ملك الشركة أو
--         حساب مشترك على مستوى المنصة) — للصفوف اللي كانت موجودة قبل الحزمة
--         ومش من حق الحزمة تعيد توجيهها.
--       · حارس انحراف: القايمة المكتوبة جوّه جسم private.provision_tenant_core
--         بتتقارن بالكتالوج، وأي اختلاف بيفشل الملف.
--
--  قاعدة الحساب المشترك (ملاحظة المراجع ٦) — شرط واحد في كل المسارات:
--  حساب الشركة أولًا (tenant_id = الشركة)، ولو مش موجود يُقبل حساب مشترك على
--  مستوى المنصة (tenant_id IS NULL) قبل إنشاء حساب جديد؛ ولو الاتنين مش موجودين
--  في مسار SALES_RETURNS الملف بيرفع. نفس الشرط بالحرف في الفحص البعدي.
--
--  القرار المحاسبي (D6): PURCHASE_DISCOUNT بيروح **حساب مستقل** (4.2.2 «خصم
--  المشتريات المكتسب»)، مش مخصوم من تكلفة الشراء: الخصم يفضل ظاهر ومصنّف،
--  وإعادة تصنيفه لاحقًا أسهل من استخراجه من تكلفة مدموجة.
--  **حدود الأثر**: ده ربط في خريطة الترحيل بس. تعريف ترحيل فاتورة المشتريات
--  النافذ في المستودع (20261204114000 سطور ٥-١٠٣) بيحسب _net = subtotal - discount
--  ويخصمه من مدين GR/IR (سطر ٧٤) — يعني مابيقراش PURCHASE_DISCOUNT أصلاً، والمفتاح
--  مش موجود في src/ ولا supabase/functions/ على الرأس ده. الحزمة بتضمن إن المفتاح
--  بيتجهّز ويتربط بحساب حقيقي عشان التجهيز مايفشلش؛ تغيير المعالجة المحاسبية
--  للخصم موضوع منفصل.
--
--  التراجع: supabase/rollbacks/20270101100100_posting_account_purchase_discount_backfill_rollback_1of2.sql
--  (الخطوة ١ من ٢ — بتشتغل قبل تراجع 20270101100000).
-- ============================================================================

-- (١أ) سجل الصفوف اللي الحزمة كتبتها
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

-- (١ب) سجل التفصيل التقني — مقفول على كل أدوار العملاء
create table if not exists private.posting_map_failure_log (
  id          bigserial primary key,
  ref         uuid not null,
  occurred_at timestamptz not null default now(),
  tenant_id   uuid,
  sqlstate    text,
  message     text,
  detail      jsonb
);

create index if not exists idx_posting_map_failure_log_ref
  on private.posting_map_failure_log (ref);

revoke all on private.posting_map_failure_log from public, anon, authenticated, service_role;
revoke all on sequence private.posting_map_failure_log_id_seq from public, anon, authenticated, service_role;

-- (٢)+(٣)+(٤) الدالة الداخلية
create or replace function private.ensure_logistics_posting_accounts_for(_tenant uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _ref     uuid := gen_random_uuid();
  _created jsonb := '[]'::jsonb;
  _linked  jsonb := '[]'::jsonb;
  _errors  jsonb := '[]'::jsonb;   -- اللي بيروح للشاشة: مفتاح + رمز
  _detail  jsonb := '[]'::jsonb;   -- اللي بيروح للسجل: زائد الرسالة الخام
  _id      uuid;
  _row     record;
begin
  -- (٥) فشل التحقق نتيجة فشل، مش استثناء، ومفيش تفصيل تقني فيه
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

      -- حساب الشركة أولًا، وبعده حساب مشترك على مستوى المنصة، وبعدهم إنشاء جديد.
      select c.id into _id
        from public.chart_of_accounts c
       where c.code = _row.account_code
         and (c.tenant_id = _tenant or c.tenant_id is null)
         and coalesce(c.is_active, true)
       order by (c.tenant_id = _tenant) desc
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
      -- مفتاح واحد بيفشل مابيلفّش رجوع اللي قبله.
      _errors := _errors || jsonb_build_object('key', _row.posting_key, 'sqlstate', SQLSTATE);
      _detail := _detail || jsonb_build_object('key', _row.posting_key, 'sqlstate', SQLSTATE, 'message', SQLERRM);
    end;
  end loop;

  if jsonb_array_length(_errors) > 0 then
    -- D2: مفيش حالة جزئية مثبتة. الرفع هنا بيرجّع كل المفاتيح اللي اتكتبت فوق،
    -- والمعالج تحت بيكتب التفصيل في السجل ويرجّع نص عام.
    raise exception using errcode = 'P0001', message = 'POSTING_MAP_PARTIAL';
  end if;

  return jsonb_build_object(
    'success', true,
    'created', _created,
    'linked',  _linked,
    'errors',  _errors);
exception when others then
  -- (٤) التفصيل التقني في سجل مقيّد، والشاشة بتاخد نص عام + رقم مرجعي.
  begin
    insert into private.posting_map_failure_log (ref, tenant_id, sqlstate, message, detail)
    values (_ref, _tenant, SQLSTATE,
            case when SQLERRM = 'POSTING_MAP_PARTIAL' then 'POSTING_MAP_PARTIAL' else SQLERRM end,
            jsonb_build_object('keys', _detail));
  exception when others then
    null;  -- السجل نفسه فشل: مابنمنعش الرد، بس بنرجّع مرجع من غير تفصيل
  end;

  return jsonb_build_object(
    'success', false,
    'error', 'تعذر تجهيز حسابات الترحيل — مفيش أي حساب أو ربط اتثبت. ابعت الرقم المرجعي للدعم.',
    'ref', _ref,
    'errors', _errors);
end
$fn$;

revoke all on function private.ensure_logistics_posting_accounts_for(uuid)
  from public, anon, authenticated, service_role;

-- (٥) الواجهة العامة: نفس العقد القديم {success, created, linked} + errors/ref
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

-- (٦) مسار التعبئة/التجهيز: الأربعة + SALES_RETURNS، وترفع لو أي مفتاح فشل
create or replace function private.ensure_posting_map_for_tenant(_tenant uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $fn$
declare
  _res  jsonb;
  _id   uuid;
  _code text;
  _name text;
  _n    int;
begin
  if _tenant is null then
    raise exception 'NO_TENANT: الشركة وسيط إجباري' using errcode = '22023';
  end if;

  _res := private.ensure_logistics_posting_accounts_for(_tenant);
  if not coalesce((_res->>'success')::boolean, false) then
    -- المسار ده بيستخدمه الملف ده بس (تعبئة رجعية). فشله لازم يوقف الملف كله،
    -- عشان مايفضلش نص الشركات متصلّح والنص لأ.
    raise exception 'POSTING_MAP_FAILED: الشركة % — ref %', _tenant, _res->>'ref';
  end if;

  -- SALES_RETURNS → حساب 4100 «إيرادات المبيعات»، من الكتالوج مش مكتوب هنا.
  -- نفس قاعدة الحساب المشترك: الشركة أولًا، وبعدها حساب مشترك، وبعدهم رفع.
  if not exists (select 1 from public.posting_account_map m
                  where m.tenant_id = _tenant and m.posting_key = 'SALES_RETURNS') then
    select k.account_code, k.account_name into _code, _name
      from private.posting_keys() k
     where k.posting_key = 'SALES_RETURNS';

    select c.id into _id
      from public.chart_of_accounts c
     where c.code = _code
       and (c.tenant_id = _tenant or c.tenant_id is null)
       and coalesce(c.is_active, true)
     order by (c.tenant_id = _tenant) desc
     limit 1;

    if _id is null then
      raise exception 'POSTING_MAP_FAILED: الشركة % — حساب % مش موجود (لا ملك الشركة ولا مشترك)، SALES_RETURNS مش هيتزرع',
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

-- (٧) التعبئة الرجعية: كل شركة قائمة، وكل صف الحزمة كتبته بيتسجّل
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

-- (٨) فحص بعدي سلوكي
do $v$
declare
  _expr    text;
  _key     text;
  _ok      boolean;
  _n       int := 0;
  _bad     int;
  _detail  text;
  _tenants int;
  _pairs   jsonb;
  _cat     jsonb;
  _fn      text;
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

  -- (ب) صفوف الحزمة: لازم تكون على الحساب المقصود بكوده، وملك نفس الشركة،
  --     وresolve_posting_account يرجّعه هو نفسه.
  select count(*), string_agg(format('%s/%s', l.tenant_id, l.posting_key), ', ')
    into _bad, _detail
    from private.posting_map_backfill_log l
    join private.posting_keys() k on k.posting_key = l.posting_key
   where not coalesce((
           select c.tenant_id = l.tenant_id
              and c.code = k.account_code
              and coalesce(c.is_active, true)
             from public.chart_of_accounts c
            where c.id = l.account_id), false)
      or public.resolve_posting_account(l.tenant_id, l.posting_key) is distinct from l.account_id;

  if _bad > 0 then
    raise exception 'VERIFY_FAILED: % صف من صفوف الحزمة مش على الحساب المقصود: %', _bad, _detail;
  end if;

  -- (ج) كل مفتاح تجهيز لكل شركة بيتحل لحساب موجود وشغّال (ملك الشركة أو مشترك)
  select count(*), string_agg(format('%s/%s', t.id, k.posting_key), ', ')
    into _bad, _detail
    from public.tenants t
    cross join private.posting_keys() k
   where k.seeded_on_provision
     and exists (select 1 from public.posting_account_map m
                  where m.tenant_id = t.id and m.posting_key = k.posting_key)
     and not exists (
       select 1 from public.chart_of_accounts c
        where c.id = public.resolve_posting_account(t.id, k.posting_key)
          and (c.tenant_id = t.id or c.tenant_id is null)
          and coalesce(c.is_active, true));

  if _bad > 0 then
    raise exception 'VERIFY_FAILED: % (شركة/مفتاح) مش بتتحل لحساب حقيقي: %', _bad, _detail;
  end if;

  -- (د) حارس الانحراف: قايمة دالة التجهيز المكتوبة جوّه جسمها = الكتالوج.
  --     مقارنة نصية مقصودة: القايمة جوّه الجسم مالهاش قراءة سلوكية من غير
  --     تجهيز شركة حقيقية، وده ماينفعش جوه ميجريشن.
  if to_regprocedure('private.provision_tenant_core(uuid,text,text,text,integer)') is null then
    raise exception 'VERIFY_FAILED: private.provision_tenant_core مش موجود — حارس الانحراف محتاج جسمه';
  end if;

  select pg_get_functiondef('private.provision_tenant_core(uuid,text,text,text,integer)'::regprocedure)
    into _fn;

  select coalesce(jsonb_agg(jsonb_build_object('key', m[1], 'code', m[2]) order by m[1]), '[]'::jsonb)
    into _pairs
    from regexp_matches(_fn, '''([A-Z_]{2,})''[[:space:]]*,[[:space:]]*''([0-9][0-9.]*)''', 'g') as m;

  select coalesce(jsonb_agg(jsonb_build_object('key', k.posting_key, 'code', k.account_code) order by k.posting_key), '[]'::jsonb)
    into _cat
    from private.posting_keys() k
   where k.seeded_on_provision;

  if _pairs is distinct from _cat then
    raise exception 'VERIFY_FAILED: قايمة دالة التجهيز انحرفت عن الكتالوج — الجسم % · الكتالوج %', _pairs, _cat;
  end if;

  select count(*) into _tenants from public.tenants t;
  select count(*) into _bad from private.posting_keys() k where k.seeded_on_provision;

  raise notice 'VERIFY OK: القيد بيقبل % مفتاح · صفوف الحزمة على الحساب المقصود · % شركة × % مفتاح تجهيز بيتحلّوا · قايمة دالة التجهيز مطابقة للكتالوج',
    _n, _tenants, _bad;
end
$v$;
