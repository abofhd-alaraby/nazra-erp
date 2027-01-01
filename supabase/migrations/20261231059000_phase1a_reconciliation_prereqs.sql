-- 20261231059000_phase1a_reconciliation_prereqs.sql
--
-- الغرض: الحزمة دي (060000–070000) مابقتش تعتمد على ترتيب دمج حزمة المصالحة،
-- ومابقتش محتاجة إن حزمة المصالحة تكون نزلت قبلها عشان تبني أو تجهّز شركة.
--
-- المقيس (مقروء من المستودع + فشل CI على 08da1a49):
--   * `main` عند eb179553 فيه 334 ميجريشن، ومفيش فيهم تعريف لـ
--     `public.posting_map_health`. الدالة ملك حزمة المصالحة: #92 عند db7da40f
--     (ميجريشن 20261231040000) والبديل #99 عند 5ec95d9c (ميجريشن 20261231000300).
--   * `20261231060400` بيقرأ الدالة في حارس الحالة النهائية، فبناء من main + الحزمة
--     دي كان بيفشل عند 20261231060400 بالرسالة `PHASE1_FINAL: #92 مش مطبق`.
--   * `20261231060200` بيزرع PURCHASE_DISCOUNT في posting_account_map، والقيد
--     `posting_account_map_key_chk` في main (20261230071000، السطر 99) بيسمح بـ14
--     مفتاح من غير PURCHASE_DISCOUNT. يعني التجهيز بيفشل بـ
--     `violates check constraint` على أي بناء من غير حزمة المصالحة.
--     ده عيب موجود في main مش أثر الحزمة دي: `private.provision_tenant_core`
--     في 20261228210000 بيزرع PURCHASE_DISCOUNT هو كمان.
--
-- اللي بيعمله الملف:
--   ١) يوسّع posting_account_map_key_chk لـ15 مفتاح لو كان 14 — idempotent.
--   ٢) ينشئ public.posting_map_health(uuid) بقائمة ١٥ مفتاح **لو مش موجودة**.
--      مش CREATE OR REPLACE بقصد: لو حزمة المصالحة موجودة (بأي ترقيم)، نسختها هي
--      اللي تفضل، والملف ده مابيكتبش فوق تعريف أحدث منه. الجسم هنا منسوخ حرفيًا
--      من #99 `20261231000300_posting_map_health_final_state.sql`.
--   ٣) حارس نهاية بيفشل باسمه لو أي من الاتنين ما اتمّش.
--
-- الأثر على ترتيب الدمج: صفر. حزمة المصالحة لو نزلت بأرقام أقل من 059000 بتتطبق
-- الأول ونسختها تفضل؛ ولو نزلت بأرقام أعلى بتتطبق بعدنا ونسختها تفضل هي كمان.
--
-- التراجع: supabase/rollbacks/20261231059000_phase1a_reconciliation_prereqs.rollback.sql
-- مفيش أي كتابة على المنشورة من الملف ده.

-- ---------------------------------------------------------------------------
-- ١) القيد: 14 → 15 مفتاح (نفس تعريف حزمة المصالحة بالحرف)
-- ---------------------------------------------------------------------------
do $chk$
declare
  v_def text;
begin
  if to_regclass('public.posting_account_map') is null then
    raise notice 'PHASE1A_PREREQ: public.posting_account_map مش موجود — مفيش قيد يتوسع ولا دالة تتعمل';
    return;
  end if;

  select pg_get_constraintdef(c.oid) into v_def
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if v_def is null then
    raise notice 'PHASE1A_PREREQ: posting_account_map_key_chk مش موجود — مفيش قيد يتوسع';
    return;
  end if;

  if position('PURCHASE_DISCOUNT' in v_def) > 0 then
    raise notice 'PHASE1A_PREREQ: posting_account_map_key_chk فيه PURCHASE_DISCOUNT بالفعل — مفيش تغيير';
    return;
  end if;

  alter table public.posting_account_map drop constraint posting_account_map_key_chk;
  alter table public.posting_account_map
    add constraint posting_account_map_key_chk check (posting_key = any (array[
      'AP','AR','BANK','CASH','COGS','EXPENSE_DEFAULT','GR_IR','GR_IR_CLEARING',
      'INVENTORY','PURCHASE_DISCOUNT','REVENUE','SALES_DISCOUNT','SALES_RETURNS',
      'VAT_PAYABLE','VAT_RECEIVABLE'
    ]));
  raise notice 'PHASE1A_PREREQ: posting_account_map_key_chk اتوسع لـ15 مفتاح';
end
$chk$;

-- ---------------------------------------------------------------------------
-- ٢) الدالة: إنشاء بحت لو مش موجودة — مابنكتبش فوق تعريف موجود
-- ---------------------------------------------------------------------------
do $health$
begin
  if to_regclass('public.posting_account_map') is null
     or to_regclass('public.chart_of_accounts') is null then
    raise notice 'PHASE1A_PREREQ: جداول الخريطة مش موجودة — الدالة مش هتتعمل هنا';
    return;
  end if;

  if to_regprocedure('public.posting_map_health(uuid)') is not null then
    raise notice 'PHASE1A_PREREQ: public.posting_map_health(uuid) موجودة — مالمستهاش';
    return;
  end if;

  execute $ddl$
CREATE OR REPLACE FUNCTION public.posting_map_health(_tenant_id uuid)
 RETURNS TABLE(problem text, posting_key text, detail text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with expected(k, want) as (values
      ('AP','liability'),('AR','asset'),('BANK','asset'),('CASH','asset'),
      ('COGS','expense'),('EXPENSE_DEFAULT','expense'),('GR_IR','asset'),
      ('GR_IR_CLEARING','asset'),('INVENTORY','asset'),('PURCHASE_DISCOUNT','revenue'),
      ('REVENUE','revenue'),('SALES_DISCOUNT','revenue'),('SALES_RETURNS','revenue'),
      ('VAT_PAYABLE','liability'),('VAT_RECEIVABLE','asset')),
  have as (
    select m.posting_key, m.account_id, a.id as acct, a.is_active, a.account_type::text as atype, a.tenant_id as acct_tenant
      from public.posting_account_map m
      left join public.chart_of_accounts a on a.id = m.account_id
     where m.tenant_id = _tenant_id),
  dups as (
    select account_id, string_agg(posting_key,'+' order by posting_key) keys
      from have where acct is not null group by account_id
     having count(*) > 1 and string_agg(posting_key,'+' order by posting_key) <> 'GR_IR+GR_IR_CLEARING')
  select 'MISSING_KEY', e.k, null::text from expected e
   where not exists (select 1 from have h where h.posting_key = e.k)
  union all select 'BROKEN_REF', h.posting_key, h.account_id::text from have h where h.acct is null
  union all select 'INACTIVE_ACCOUNT', h.posting_key, h.acct::text from have h where h.acct is not null and h.is_active is false
  union all select 'WRONG_TENANT_ACCOUNT', h.posting_key, h.acct_tenant::text from have h
   where h.acct is not null and h.acct_tenant <> _tenant_id
  union all select 'INELIGIBLE_ACCOUNT', h.posting_key, h.atype from have h join expected e on e.k = h.posting_key
   where h.acct is not null and h.atype <> e.want
     and h.posting_key not in ('GR_IR','GR_IR_CLEARING','SALES_DISCOUNT','SALES_RETURNS')
  union all select 'DUPLICATE_ACCOUNT', d.keys, d.account_id::text from dups d;
$function$;
$ddl$;

  raise notice 'PHASE1A_PREREQ: public.posting_map_health(uuid) اتعملت هنا (حزمة المصالحة مش في البناء)';
end
$health$;

-- ---------------------------------------------------------------------------
-- ٣) حارس النهاية
-- ---------------------------------------------------------------------------
do $post$
declare
  v_def text;
  v_md5 text;
begin
  if to_regclass('public.posting_account_map') is null then
    raise notice 'PHASE1A_PREREQ: public.posting_account_map مش موجود — الحارس بيتخطى بنداء صريح';
    return;
  end if;

  select pg_get_constraintdef(c.oid) into v_def
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if v_def is not null and position('PURCHASE_DISCOUNT' in v_def) = 0 then
    raise exception 'PHASE1A_PREREQ: posting_account_map_key_chk لسه 14 مفتاح (def=%) — التجهيز بيزرع PURCHASE_DISCOUNT', v_def;
  end if;

  if to_regprocedure('public.posting_map_health(uuid)') is null then
    raise exception 'PHASE1A_PREREQ: public.posting_map_health(uuid) مش موجودة بعد الإنشاء';
  end if;

  v_md5 := md5(pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure));
  raise notice 'PHASE1A_PREREQ: 15 مفتاح على القيد · posting_map_health md5=%', v_md5;
end
$post$;
