-- 20261226200000_posting_account_defaults.sql
--
-- الغرض: شجرة حسابات خاصة بكل شركة، وربط مفاتيح الترحيل بحسابات الشركة نفسها،
-- وضابط ملكية الحساب جوه الحل نفسه مش في التزويد بس.
--
-- الحالة المقيسة قبل الترحيل:
--   · public.posting_account_map قائم (tenant_id NOT NULL) وفيه ١٠ صفوف لمستأجر واحد، كلها بتشاور على حسابات عامة.
--   · public.resolve_posting_account(uuid,text) قائم، لكن بحثه صف المستأجر وحده — بلا احتياطي وبلا ضابط ملكية.
--   · الشجرة العامة ٢٧ حسابًا بـtenant_id = NULL: ٥ جذور و٢٢ لها أب، والتسلسل من ثلاث درجات (1000 ← 1100 ← 1110).
--     والمستأجر المزروع عنده حسابان خاصان به (1250 و1290). الإجمالي ٢٩.
--   · chart_of_accounts_code_key = UNIQUE (code) على مستوى الجدول ⇒ شركة تانية ما تقدرش تعمل حساب بنفس الكود.
--   · دوال على main تستخدم أكوادًا حرفية (AR · REVENUE · BANK · CASH · AP · VAT_PAYABLE · COGS ·
--     EXPENSE_DEFAULT · SALES_DISCOUNT · SALES_RETURNS) لا وجود لها في الشجرة.
--   · مستأجر جديد لا يحصل على صفوف خريطة ⇒ الترحيل يفشل بـ«لم يتم العثور على الحساب».
--
-- الأثر:
--   ١) chart_of_accounts: UNIQUE (code) يتحوّل إلى قيدين جزئيين —
--      UNIQUE (code) WHERE tenant_id IS NULL (الشجرة العامة تفضل بلا تكرار)،
--      و UNIQUE (tenant_id, code) WHERE tenant_id IS NOT NULL (كل شركة تعمل حسابها بنفس الكود).
--   ٢) resolve_posting_account: استعلام واحد بترتيب أولوية (خريطة المستأجر ← شجرة المستأجر بالكود ←
--      الشجرة العامة بالكود)، وكل مسار فيه **ضابط ملكية**: الحساب لازم يكون ملك المستأجر، أو حسابًا عامًا
--      مسموحًا بقاعدتين — تثبيت فيه مستأجر واحد، أو حساب غير مربوط بمستأجر تاني.
--   ٣) provision_posting_accounts(_tenant_id): بيتحقق من اكتمال القالب أولًا (TEMPLATE_INCOMPLETE)،
--      بينسخ الشجرة العامة للمستأجر بحسابات ملكه، بيستعيد التسلسل الأبوي **للصفوف اللي أنشأها هو بس**،
--      وبيربط المفاتيح بحسابات المستأجر. عمره ما بيربط مستأجرًا بحساب عام.
--   ٤) تريجر AFTER INSERT على public.tenants ينادي التزويد — على نمط trg_tenants_seed_fiscal_periods القائم.
--   ٥) المستأجرون الموجودون قبل الترحيل: مسار التوافق — الترحيل بيضيف صفوف خريطة للموجودين فقط
--      (idempotent، on conflict do nothing، والصفوف القائمة ما بتتغيّرش)، وما بينسخش لهم شجرة جديدة.
--      وبيستبدل تريجر trg_tenants_seed_posting_accounts بالاسم.
--
-- «الشركة» = صف المستأجر: مفيش جدول companies/organizations/branches في السكيما (مقيس)،
-- وcompany_settings نفسه مربوط بـtenant_id. أي شركة تانية = مستأجر تاني، والتزويد بيدي شجرة لكل مستأجر.
--
-- حالة التثبيت صريحة: public.installation_settings صف واحد (id boolean PK + check) وmode = 'existing' | 'fresh'.
-- mode بيتقيّم وقت الترحيل ده، ومش بيتعيد تقييمه تلقائيًا بعد كده؛ تغييره قرار منفِّذ.
-- وجود أي صف مالي (journals / invoices / payments) إشارة للتصنيف عند الترحيل، مش قاعدة إن
-- «أي بيانات مالية = تثبيت قديم».
-- الشرط الكامل لسماح الحساب العام مكتوب في دالة واحدة public.compat_global_allowed(uuid,uuid):
-- الوضع existing، و(تثبيت فيه مستأجر واحد، أو الحساب مربوط بالمستأجر ده **ومش مربوط بأي مستأجر تاني**).
-- «غير مربوط بأحد» مش إذن، والربط المزدوج (A وB على نفس الحساب) مش إذن للاتنين — الاتنين false.
-- وresolve وrecalc_account_balance الاتنين بينادوها — مش مكرر في مكانين.
-- 'fresh' ⇒ مفيش رجوع للحساب العام إطلاقًا.
--
-- Engineering decisions taken under delegated technical authority. Not Mohamed's decisions,
-- and not a launch-scope decision.
--
-- أداة الإصلاح public.repair_posting_accounts(uuid) أداة إدارية مش جزء من التزويد التلقائي،
-- وبتحوّل مسار الترحيل المستقبلي بس: مش بتنقل ومش بتطابق الأرصدة ولا القيود التاريخية.
-- أي مستأجر عنده قيود قديمة على حسابات عامة يفضل محتاج قرار منفصل.
-- تكمّل مفاتيح ناقصة لمستأجر ما بيملكش أي حساب، وترمي PARTIAL_MAP_NEEDS_MANUAL_REVIEW لو عنده حسابات.
-- والتشخيص private.account_tree_diagnostics تقرير للقراءة بس (دورة أو أب لمستأجر تاني) — بلا تعديل تلقائي.
--
-- عقد الأكواد الحرفية: AR · REVENUE · BANK · CASH · AP · VAT_PAYABLE · COGS · EXPENSE_DEFAULT هي
-- **مفاتيح خريطة**، مش أكواد شجرة. أي دالة بتمرّر واحد منها بتتحل من posting_account_map.
-- التوسيع في القائمة دي لازم يتثبت قبل الاستخدام (مفتاح جديد ⇒ صف خريطة جديد لكل مستأجر).
--
-- تعريف الرصيد — نص واحد: الرصيد مرتبط بصف الحساب. الحساب العام مسموح كمسار توافق في تثبيت فيه شركة
-- واحدة، فرصيده صف واحد بطبيعته. الرصيد المفصول لكل شركة بيتحقق بحسابات ملك الشركة (بند التعدد)،
-- ومش بيتحقق بصف مشترك.
--
-- ترتيب الترحيلين: ده الأول (الحل والتزويد)، و20261226203000 بعده (حارس recalc).
-- تطبيق التاني لوحده بيسيب البحث القديم شغّال.
--
-- Rollback: out of scope for this review.

BEGIN;

CREATE TABLE IF NOT EXISTS public.installation_settings (
  id boolean PRIMARY KEY DEFAULT true,
  mode text NOT NULL DEFAULT 'existing' CHECK (mode IN ('existing', 'fresh')),
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  updated_at timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT installation_settings_single_row CHECK (id)
);

-- الوضع من الدليل مش من الافتراضي: أي صف مالي موجود ⇒ existing، وإلا ⇒ fresh (الأحفظ).
-- وغياب الصف يتعامل fresh في compat_global_allowed. المنفِّذ يقدر يغيّره صريح بعد كده.
INSERT INTO public.installation_settings (id, mode)
SELECT true,
       CASE WHEN EXISTS (SELECT 1 FROM public.journals)
              OR EXISTS (SELECT 1 FROM public.invoices)
              OR EXISTS (SELECT 1 FROM public.payments)
            THEN 'existing' ELSE 'fresh' END
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.installation_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.installation_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.installation_settings TO service_role;

CREATE OR REPLACE FUNCTION public.compat_global_allowed(_tenant_id uuid, _account_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  select coalesce((select mode from public.installation_settings where id), 'fresh') = 'existing'
     and (  (select count(*) from public.tenants) = 1
         or (  _tenant_id is not null
               and exists (select 1 from public.posting_account_map x
                            where x.account_id = _account_id and x.tenant_id = _tenant_id)
               and not exists (select 1 from public.posting_account_map y
                                where y.account_id = _account_id and y.tenant_id <> _tenant_id)));
$function$;

REVOKE ALL ON FUNCTION public.compat_global_allowed(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.compat_global_allowed(uuid, uuid) TO postgres;
GRANT EXECUTE ON FUNCTION public.compat_global_allowed(uuid, uuid) TO service_role;

ALTER TABLE public.chart_of_accounts DROP CONSTRAINT chart_of_accounts_code_key;
CREATE UNIQUE INDEX chart_of_accounts_global_code_uk
  ON public.chart_of_accounts (code) WHERE tenant_id IS NULL;
CREATE UNIQUE INDEX chart_of_accounts_tenant_code_uk
  ON public.chart_of_accounts (tenant_id, code) WHERE tenant_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.resolve_posting_account(_tenant_id uuid, _posting_key text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
  select a.id
    from (
      -- ١) خريطة المستأجر — بضابط ملكية: حساب ملكه، أو حساب عام مسموح
      select m.account_id as id, 1 as pri
        from public.posting_account_map m
        join public.chart_of_accounts c on c.id = m.account_id
       where m.tenant_id = _tenant_id
         and m.posting_key = _posting_key
         and (c.tenant_id = _tenant_id
              or (c.tenant_id is null and public.compat_global_allowed(_tenant_id, c.id)))
      union all
      -- ٢) شجرة المستأجر بالكود — ملكه بحكم التعريف
      select c.id, 2
        from public.chart_of_accounts c
       where c.tenant_id = _tenant_id and c.code = _posting_key
      union all
      -- ٣) الشجرة العامة بالكود — للمستأجر اللي مالوش أي صفوف خريطة بس، وبنفس شرط الإذن
      select c.id, 3
        from public.chart_of_accounts c
       where c.tenant_id is null
         and c.code = _posting_key
         and not exists (select 1 from public.posting_account_map m where m.tenant_id = _tenant_id)
         and public.compat_global_allowed(_tenant_id, c.id)
    ) a
   order by a.pri
   limit 1;
$function$;

REVOKE ALL ON FUNCTION public.resolve_posting_account(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_posting_account(uuid, text) TO postgres;
GRANT EXECUTE ON FUNCTION public.resolve_posting_account(uuid, text) TO service_role;

-- اكتمال القالب: الأكواد الثمانية موجودة في الشجرة العامة، وكل أب موجود، ومفيش دورة.
CREATE OR REPLACE FUNCTION private.assert_posting_template_complete()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_missing text;
  v_cycle integer;
begin
  select string_agg(k.code, ',' order by k.code) into v_missing
    from (values ('1130'),('4100'),('1120'),('1110'),('2110'),('2120'),('5100'),('5900')) as k(code)
   where not exists (select 1 from public.chart_of_accounts c
                      where c.tenant_id is null and c.code = k.code);
  if v_missing is not null then
    raise exception 'TEMPLATE_INCOMPLETE: الشجرة العامة ناقصة الأكواد % — التزويد بيتوقف لحد ما تكتمل', v_missing
      using errcode = 'check_violation';
  end if;

  with recursive walk(id, parent_id, depth) as (
    select c.id, c.parent_id, 1 from public.chart_of_accounts c where c.tenant_id is null
    union all
    select w.id, p.parent_id, w.depth + 1
      from walk w join public.chart_of_accounts p on p.id = w.parent_id
     where w.depth < 32
  )
  select count(*) into v_cycle from walk where depth > 31;
  if v_cycle > 0 then
    raise exception 'TEMPLATE_INCOMPLETE: تسلسل أبوي دائري في الشجرة العامة (%)', v_cycle
      using errcode = 'check_violation';
  end if;
end
$function$;

REVOKE ALL ON FUNCTION private.assert_posting_template_complete() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.provision_posting_accounts(_tenant_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_n integer := 0;
  v_ins integer;
  v_acct uuid;
  v_codes text[];
  r record;
begin
  -- مستأجر مربوط بحساب عام: مرفوض بصوت عالي — التزويد ما بيشرّعش مشاركة حساب
  if exists (
    select 1 from public.posting_account_map m
      join public.chart_of_accounts c on c.id = m.account_id
     where m.tenant_id = _tenant_id and c.tenant_id is null
  ) then
    raise exception 'GLOBAL_ACCOUNT_BINDING_REFUSED: المستأجر % مربوط بحساب عام — الحساب لازم يكون ملك المستأجر', _tenant_id
      using errcode = 'check_violation';
  end if;

  -- مستأجر عنده صفوف خريطة سليمة: ما بيتلمسش
  if exists (select 1 from public.posting_account_map where tenant_id = _tenant_id) then
    return 0;
  end if;

  -- ٠) القالب لازم يكون كامل قبل أي نسخ
  perform private.assert_posting_template_complete();

  -- ١) نسخ الشجرة العامة لهذا المستأجر — بنسجّل أكواد اللي أنشأناه في التشغيل ده بس
  with ins as (
    insert into public.chart_of_accounts
      (tenant_id, code, name, name_en, account_type, normal_balance, is_active, description, parent_id)
    select _tenant_id, g.code, g.name, g.name_en, g.account_type, g.normal_balance,
           coalesce(g.is_active, true), g.description, null
      from public.chart_of_accounts g
     where g.tenant_id is null
       and not exists (select 1 from public.chart_of_accounts t
                        where t.tenant_id = _tenant_id and t.code = g.code)
    returning code
  )
  select coalesce(array_agg(code), '{}'), count(*) into v_codes, v_ins from ins;
  v_n := v_n + v_ins;

  -- ٢) التسلسل الأبوي للصفوف اللي أنشأها التشغيل ده بس — أي حساب موجود ما بيتغيّرش
  update public.chart_of_accounts c
     set parent_id = tp.id
    from public.chart_of_accounts gp
    join public.chart_of_accounts pp on pp.id = gp.parent_id
    join public.chart_of_accounts tp on tp.tenant_id = _tenant_id and tp.code = pp.code
   where c.tenant_id = _tenant_id
     and c.code = gp.code
     and gp.tenant_id is null
     and c.code = any(v_codes)
     and c.parent_id is null;

  -- ٣) ربط المفاتيح بحسابات المستأجر نفسه
  for r in
    select k.posting_key, k.code
      from (values ('AR','1130'), ('REVENUE','4100'), ('BANK','1120'), ('CASH','1110'),
                   ('AP','2110'), ('VAT_PAYABLE','2120'), ('COGS','5100'), ('EXPENSE_DEFAULT','5900')
           ) as k(posting_key, code)
  loop
    select id into v_acct from public.chart_of_accounts
      where tenant_id = _tenant_id and code = r.code limit 1;
    if v_acct is null then
      raise exception 'POSTING_ACCOUNT_TEMPLATE_MISSING: مفيش حساب بكود % لإنشائه للمستأجر % — مفيش ربط بحساب مشترك', r.code, _tenant_id
        using errcode = 'check_violation';
    end if;

    if exists (select 1 from public.chart_of_accounts where id = v_acct and tenant_id is null) then
      raise exception 'GLOBAL_ACCOUNT_BINDING_REFUSED: مفتاح % كان هيربط بحساب عام', r.posting_key
        using errcode = 'check_violation';
    end if;

    insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
    values (_tenant_id, r.posting_key, v_acct, 'tenant-owned account ' || r.code)
    on conflict (tenant_id, posting_key) do nothing;
    get diagnostics v_ins = row_count;
    v_n := v_n + v_ins;
  end loop;

  return v_n;
end
$function$;

REVOKE ALL ON FUNCTION public.provision_posting_accounts(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.provision_posting_accounts(uuid) TO postgres;
GRANT EXECUTE ON FUNCTION public.provision_posting_accounts(uuid) TO service_role;

CREATE OR REPLACE FUNCTION private.tenants_seed_posting_accounts()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  perform public.provision_posting_accounts(NEW.id);
  return NEW;
end
$function$;

DROP TRIGGER IF EXISTS trg_tenants_seed_posting_accounts ON public.tenants;
CREATE TRIGGER trg_tenants_seed_posting_accounts
  AFTER INSERT ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION private.tenants_seed_posting_accounts();

-- أداة إدارية (مش جزء من التزويد التلقائي): تكمّل مفاتيح ناقصة لمستأجر.
-- تصلح بس لمستأجر ما بيملكش أي حساب؛ لو عنده حسابات وخريطة جزئية ⇒ PARTIAL_MAP_NEEDS_MANUAL_REVIEW.
CREATE OR REPLACE FUNCTION public.repair_posting_accounts(_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_owns integer;
  v_map integer;
  v_missing integer;
  v_created integer := 0;
  v_rebound integer := 0;
  v_inserted integer := 0;
  v_ins integer;
  v_codes text[];
  v_foreign jsonb;
  v_acct uuid;
  r record;
begin
  select count(*) into v_owns from public.chart_of_accounts where tenant_id = _tenant_id;
  select count(*) into v_map from public.posting_account_map where tenant_id = _tenant_id;

  select count(*) into v_missing
    from (values ('AR'),('REVENUE'),('BANK'),('CASH'),('AP'),('VAT_PAYABLE'),('COGS'),('EXPENSE_DEFAULT')) as k(posting_key)
   where not exists (select 1 from public.posting_account_map m
                      where m.tenant_id = _tenant_id and m.posting_key = k.posting_key);

  select coalesce(jsonb_agg(DISTINCT c.code), '[]'::jsonb)
    into v_foreign
    from public.posting_account_map m
    join public.chart_of_accounts c on c.id = m.account_id
   where m.tenant_id = _tenant_id and c.tenant_id is distinct from _tenant_id;

  if v_missing = 0 then
    if jsonb_array_length(v_foreign) > 0 then
      return jsonb_build_object('success', true, 'changed', false, 'missing_keys', 0,
                                'warning', 'FOREIGN_BINDINGS', 'accounts', v_foreign);
    end if;
    return jsonb_build_object('success', true, 'changed', false, 'missing_keys', 0);
  end if;

  if v_owns > 0 then
    raise exception 'PARTIAL_MAP_NEEDS_MANUAL_REVIEW: المستأجر % عنده % حساب و% صف خريطة و% مفتاح ناقص — مراجعة يدوية', _tenant_id, v_owns, v_map, v_missing
      using errcode = 'check_violation';
  end if;

  perform private.assert_posting_template_complete();

  with ins as (
    insert into public.chart_of_accounts
      (tenant_id, code, name, name_en, account_type, normal_balance, is_active, description, parent_id)
    select _tenant_id, g.code, g.name, g.name_en, g.account_type, g.normal_balance,
           coalesce(g.is_active, true), g.description, null
      from public.chart_of_accounts g
     where g.tenant_id is null
    returning code
  )
  select coalesce(array_agg(code), '{}'), count(*) into v_codes, v_created from ins;

  update public.chart_of_accounts c
     set parent_id = tp.id
    from public.chart_of_accounts gp
    join public.chart_of_accounts pp on pp.id = gp.parent_id
    join public.chart_of_accounts tp on tp.tenant_id = _tenant_id and tp.code = pp.code
   where c.tenant_id = _tenant_id
     and c.code = gp.code
     and gp.tenant_id is null
     and c.code = any(v_codes)
     and c.parent_id is null;

  for r in
    select k.posting_key, k.code
      from (values ('AR','1130'), ('REVENUE','4100'), ('BANK','1120'), ('CASH','1110'),
                   ('AP','2110'), ('VAT_PAYABLE','2120'), ('COGS','5100'), ('EXPENSE_DEFAULT','5900')
           ) as k(posting_key, code)
  loop
    select id into v_acct from public.chart_of_accounts
      where tenant_id = _tenant_id and code = r.code limit 1;
    continue when v_acct is null;

    if exists (select 1 from public.posting_account_map
                where tenant_id = _tenant_id and posting_key = r.posting_key) then
      update public.posting_account_map
         set account_id = v_acct,
             description = 'repaired: tenant-owned account ' || r.code,
             updated_at = now()
       where tenant_id = _tenant_id and posting_key = r.posting_key and account_id <> v_acct;
      get diagnostics v_ins = row_count;
      v_rebound := v_rebound + v_ins;
    else
      insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
      values (_tenant_id, r.posting_key, v_acct, 'repaired: tenant-owned account ' || r.code)
      on conflict (tenant_id, posting_key) do nothing;
      get diagnostics v_ins = row_count;
      v_inserted := v_inserted + v_ins;
    end if;
  end loop;

  return jsonb_build_object('success', true, 'changed', true,
                            'created_accounts', v_created, 'rebound', v_rebound, 'inserted', v_inserted);
end
$function$;

REVOKE ALL ON FUNCTION public.repair_posting_accounts(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.repair_posting_accounts(uuid) TO postgres;
GRANT EXECUTE ON FUNCTION public.repair_posting_accounts(uuid) TO service_role;

-- تقرير للقراءة بس: حسابات سلسلة أبيها فيها دورة، أو أبوها تابع لمستأجر تاني. مفيش تعديل تلقائي.
CREATE OR REPLACE VIEW private.account_tree_diagnostics AS
with recursive up as (
  select c.id as root, c.parent_id as node, 1 as depth
    from public.chart_of_accounts c
   where c.parent_id is not null
  union all
  select u.root, p.parent_id, u.depth + 1
    from up u
    join public.chart_of_accounts p on p.id = u.node
   where u.depth < 32 and p.parent_id is not null
),
cycles as (
  select distinct root as account_id from up where node = root
),
cross_tenant as (
  select c.id as account_id
    from public.chart_of_accounts c
    join public.chart_of_accounts p on p.id = c.parent_id
   where c.tenant_id is distinct from p.tenant_id
)
select a.id as account_id, a.tenant_id, a.code, a.parent_id,
       case when cy.account_id is not null then 'cycle'
            when cr.account_id is not null then 'parent_other_tenant'
       end as problem
  from public.chart_of_accounts a
  left join cycles cy on cy.account_id = a.id
  left join cross_tenant cr on cr.account_id = a.id
 where cy.account_id is not null or cr.account_id is not null;

REVOKE ALL ON private.account_tree_diagnostics FROM PUBLIC, anon, authenticated;

-- المستأجرون الموجودون قبل الترحيل: مسار التوافق — صفوف خريطة على الشجرة العامة كما هي،
-- للمستأجرين اللي خريطتهم فاضية تمامًا بس، وبلا مساس بأي صف قائم (idempotent).
CREATE OR REPLACE FUNCTION private.backfill_posting_accounts()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  t record;
  r record;
  v_acct uuid;
  v_n integer := 0;
  v_ins integer;
begin
  for t in select id from public.tenants loop
    continue when exists (select 1 from public.posting_account_map m where m.tenant_id = t.id);

    for r in
      select k.posting_key, k.code
        from (values ('AR','1130'), ('REVENUE','4100'), ('BANK','1120'), ('CASH','1110'),
                     ('AP','2110'), ('VAT_PAYABLE','2120'), ('COGS','5100'), ('EXPENSE_DEFAULT','5900')
             ) as k(posting_key, code)
    loop
      continue when exists (
        select 1 from public.posting_account_map m
         where m.tenant_id = t.id and m.posting_key = r.posting_key
      );

      select coalesce(
        (select id from public.chart_of_accounts where tenant_id = t.id and code = r.posting_key limit 1),
        (select id from public.chart_of_accounts where tenant_id = t.id and code = r.code limit 1),
        (select id from public.chart_of_accounts where tenant_id is null and code = r.code limit 1)
      ) into v_acct;

      continue when v_acct is null;

      if exists (select 1 from public.posting_account_map m
                  where m.tenant_id <> t.id and m.account_id = v_acct) then
        raise notice 'POSTING_BACKFILL_SKIPPED tenant=% key=% account=% reason=account_bound_to_another_tenant', t.id, r.posting_key, v_acct;
        continue;
      end if;

      insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
      values (t.id, r.posting_key, v_acct, 'compat: existing installation')
      on conflict (tenant_id, posting_key) do nothing;
      get diagnostics v_ins = row_count;
      v_n := v_n + v_ins;
    end loop;
  end loop;
  return v_n;
end
$function$;

REVOKE ALL ON FUNCTION private.backfill_posting_accounts() FROM PUBLIC, anon, authenticated;

SELECT private.backfill_posting_accounts();

COMMIT;
