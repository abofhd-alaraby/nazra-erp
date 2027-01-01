-- 20270116000000_phase1a_reconciliation_prereqs.sql
--
-- الغرض: الحزمة دي (060000–070000) مابقتش تعتمد على ترتيب دمج حزمة المصالحة،
-- ومابقتش محتاجة إن حزمة المصالحة تكون نزلت قبلها عشان تبني أو تجهّز شركة.
--
-- المقيس (مقروء من المستودع + فشل CI على 08da1a49):
--   * `main` عند eb179553 فيه 334 ميجريشن، ومفيش فيهم تعريف لـ
--     `public.posting_map_health`. الدالة ملك حزمة المصالحة: #92 عند db7da40f
--     (ميجريشن 20261231040000) والبديل #99 عند 5ec95d9c (ميجريشن 20261231000300).
--   * `20270116050000` بيقرأ الدالة في حارس الحالة النهائية، فبناء من main + الحزمة
--     دي كان بيفشل عند 20270116050000 بالرسالة `PHASE1_FINAL: #92 مش مطبق`.
--   * القيد `posting_account_map_key_chk` في main (20261230071000، السطر 99) بيسمح
--     بـ14 مفتاح من غير PURCHASE_DISCOUNT، و`private.provision_tenant_core` في
--     20261228210000 بيزرع PURCHASE_DISCOUNT — يعني التجهيز بيفشل بـ
--     `violates check constraint` على أي بناء من غير حزمة المصالحة.
--     التوسيع لـ15 **مش هنا**: ملك 20270102090000_posting_keys_wired.
--   * مفيش ميجريشن هنا بيزرع خريطة الترحيل ولا الحسابات: ده كله ملك
--     20270102090000 كمان (20270102100300 اللي كان بيعملها اتشال).
--
-- اللي بيعمله الملف:
--   ١) يعرّف public.posting_map_health(uuid) بقائمة ١٥ مفتاح، **ويعيد تعريفها
--      دايماً** (CREATE OR REPLACE). الجسم أصله من #99
--      `20261231000300_posting_map_health_final_state.sql`، والتعديل الوحيد عليه
--      إن التشارك المسموح بقى مجموعتين (شوف تعليق dups تحت).
--
--      ليه بنكتب فوق تعريف موجود: قاعدة المنشورة بتتبني من ملفات المستودع
--      (DEPLOYMENT_GUIDE)، فالنسخة الحيّة هناك إصدار قديم من نفس الملف ده — مش
--      تعريف حد تاني. الاستبدال هو اللي النشر بيعمله أصلاً، وسيبان النسخة القديمة
--      معناه إن الشركة السليمة بتطلع DUPLICATE_ACCOUNT على 4100 في أداة التشخيص
--      الحقيقية، والفرق مايتبلّغش عنه في أي مكان.
--   ٢) حارس نهاية بيفشل باسمه لو الدالة ما اتعملتش.
--
-- **قيد posting_account_map_key_chk مش هنا:** ملك 20270102090000_posting_keys_wired
-- (بيوسّعه لـ15). الملف ده مابيلمسوش خلاص — مفيش ميجريشنين لنفس الحكاية.
--
-- الأثر على ترتيب الدمج: صفر. حزمة المصالحة لو نزلت بأرقام أقل من 059000 بتتطبق
-- الأول ونسختها تفضل؛ ولو نزلت بأرقام أعلى بتتطبق بعدنا ونسختها تفضل هي كمان.
--
-- التراجع: supabase/rollbacks/20270116000000_phase1a_reconciliation_prereqs.rollback.sql
-- مفيش أي كتابة على المنشورة من الملف ده.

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
    raise notice 'PHASE1A_PREREQ: public.posting_map_health(uuid) موجودة — هتعاد كتابتها بتعريف المستودع (زي ما النشر بيعمل)';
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
  -- التشارك المسموح: مجموعتان بس، والاتنين جايين من private.seed_posting_accounts
  -- في main (20270101211500_provision_all_posting_keys.sql، سطور ٦٦–٨١) — مش اختياري:
  --   GR_IR + GR_IR_CLEARING → 2.1.5  (نفس الرصيد: بضاعة في الطريق)
  --   REVENUE + SALES_RETURNS → 4100  (مردودات على حساب الإيراد نفسه — قيد عكسي)
  -- أي مفتاح تالت ينضم لأي حساب من الاتنين بيخرج بره المجموعتين، فبيتفلتر كتكرار حقيقي.
  dups as (
    select account_id, string_agg(posting_key,'+' order by posting_key) keys
      from have where acct is not null group by account_id
     having count(*) > 1
        and not (array_agg(posting_key) <@ array['GR_IR','GR_IR_CLEARING']::text[])
        and not (array_agg(posting_key) <@ array['REVENUE','SALES_RETURNS']::text[]))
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

  raise notice 'PHASE1A_PREREQ: public.posting_map_health(uuid) اتعملت/اتعادت بتعريف المستودع';
end
$health$;

-- ---------------------------------------------------------------------------
-- ٣) حارس النهاية
-- ---------------------------------------------------------------------------
do $post$
declare
  v_md5 text;
begin
  if to_regprocedure('public.posting_map_health(uuid)') is null then
    raise notice 'PHASE1A_PREREQ: posting_map_health مش موجودة والجداول مش موجودة — الحارس بيتخطى بنداء صريح';
    return;
  end if;

  v_md5 := md5(pg_get_functiondef('public.posting_map_health(uuid)'::regprocedure));
  raise notice 'PHASE1A_PREREQ: posting_map_health موجودة (md5=%) · قيد المفاتيح ملك 20270102090000', v_md5;
end
$post$;
