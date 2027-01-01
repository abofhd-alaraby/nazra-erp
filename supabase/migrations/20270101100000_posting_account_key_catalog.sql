-- ============================================================================
--  كتالوج مفاتيح الترحيل (مصدر واحد) + توسيع posting_account_map_key_chk لـ١٥ مفتاح
--  نظرة (Nazra ERP) — ١ يناير ٢٠٢٧
--
--  العيب اللي الملف ده بيقفله (مقاس على بناء نظيف من main بملفات المستودع فقط):
--   · posting_account_map_key_chk (20261230071000:99) بيسمح بـ١٤ مفتاح، ومفيهوش
--     PURCHASE_DISCOUNT.
--   · provision_tenant_core بيكتب PURCHASE_DISCOUNT وقت التجهيز (20261230021000:760)
--     ⇒ القيد بيرفض الصف ⇒ الشركة كلها بترجع ⇒ مسار التسجيل مش شغال على أي بناء
--     من المستودع.
--
--  اللي الملف ده بيعمله، في معاملة واحدة:
--   (١) بوابات قبل أي تغيير: الجدول والقيد موجودين. بيطبع حالة القيد الحالية.
--   (٢) private.posting_keys(): الكتالوج — قايمة واحدة فيها كل مفتاح مسموح، بكوده
--       واسمه ونوعه وطرف رصيده، وعلمين بيقولوا مين بيزرعه:
--         · seeded_by_logistics — اللي زر «إعداد حسابات الترحيل» بيزرعهم (٤).
--         · seeded_on_provision — اللي التجهيز والتعبئة الرجعية بيضمنوهم (٥،
--           زائد SALES_RETURNS على 4100).
--       كل المسارات في الحزمة بتقرا من هنا: التجهيز (التعبئة الرجعية)، الحارس
--       (القيد)، والفحص البعدي. مفيش قايمة مكتوبة بإيد في أكتر من مكان.
--   (٣) إعادة بناء القيد من الكتالوج نفسه (نص القيد لسه array حرفي — بيتولّد من
--       الكتالوج وقت التطبيق، مش بيتكتب بإيد).
--   (٤) فحص بعدي **سلوكي**: القيد الحيّ بيتقيّم على كل مفتاح في الكتالوج وبيتقبل
--       كلهم، وبيتقبلش مفتاح مش في الكتالوج. مفيش عدّ لعناصر نص التعريف.
--
--  حدود الملف (مقصودة):
--   · مابيلمسش provision_tenant_core: القايمة المكتوبة جوّه جسمه (20261230021000:758-765)
--     بره حدود الحزمة، وتبديلها معناه إعادة كتابة جسم الدالة كلها. الكتالوج هنا
--     والفحص البعدي في الملف اللي بعده بيثبتوا إن المفاتيح اللي التجهيز بيزرعها
--     كلها ليها حساب حقيقي لكل شركة.
--   · مابيعملش أي تعبئة رجعية ومابيلمسش أي دالة تجهيز. التعبئة في
--     20270101100100.
--   · مابيغيّرش أي معالجة محاسبية: ده ملف اكتمال تجهيز، مش ملف ترحيل.
--   · مابيقولش أي حكم على أي تعريف شغّال على القاعدة المنشورة — اللي هنا ترتيب
--     ملفات المستودع.
--
--  التراجع: supabase/rollbacks/20270101100000_posting_account_key_catalog_rollback_2of2.sql
--  **الخطوة ٢ من ٢** — بتشتغل بعد تراجع التعبئة (الخطوة ١ من ٢)، مش قبله.
--  ترتيب أسماء الملفات أبجديًا مش ترتيب التنفيذ: رقم الميجريشن بيربط كل تراجع
--  بملفه، وعلامة «١ من ٢ / ٢ من ٢» في الاسم وفي الرأس هي ترتيب التنفيذ.
--
--  الرجوع الكامل (الخطوتين) مش حالة سليمة: بيرجّع عيب تجهيز الشركة الجديدة
--  (القيد بيرفض PURCHASE_DISCOUNT) لحد ما الحزمة تتطبق تاني.
-- ============================================================================

-- (١) بوابات
do $g$
declare
  _def  text;
  _keys int;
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
  raise notice 'GATE: القيد الحالي % مفتاح · PURCHASE_DISCOUNT %', _keys,
    case when _def like '%PURCHASE_DISCOUNT%' then 'موجود' else 'ناقص' end;
end
$g$;

-- (٢) الكتالوج: مصدر واحد لتعريف المفاتيح
create or replace function private.posting_keys()
returns table (
  posting_key         text,
  account_code        text,
  account_name        text,
  account_type        text,
  normal_balance      text,
  seeded_by_logistics boolean,
  seeded_on_provision boolean
)
language sql
immutable
security definer
set search_path to 'public', 'pg_temp'
as $fn$
  select * from (values
    -- المفاتيح الـ١٤ اللي القيد كان بيسمح بيها
    ('AP',               '2110', 'ذمم الموردين (دائنون)',            'liability', 'credit', false, false),
    ('AR',               '1130', 'ذمم العملاء (مدينون)',             'asset',     'debit',  false, false),
    ('BANK',             '1120', 'الحسابات البنكية',                  'asset',     'debit',  false, false),
    ('CASH',             '1110', 'النقدية في الصندوق',                'asset',     'debit',  false, false),
    ('COGS',             '5100', 'تكلفة البضاعة المباعة',             'expense',   'debit',  false, false),
    ('EXPENSE_DEFAULT',  '5900', 'مصروفات أخرى — افتراضي',           'expense',   'debit',  false, false),
    ('GR_IR',            null,   'بضاعة في الطريق / استحقاق استلام', 'liability', 'credit', false, false),
    ('GR_IR_CLEARING',   '2.1.5','بضاعة في الطريق (وسيط)',           'liability', 'credit', true,  true),
    ('INVENTORY',        '1.1.4','المخزون',                          'asset',     'debit',  true,  true),
    ('REVENUE',          '4100', 'إيرادات المبيعات',                  'revenue',   'credit', false, false),
    ('SALES_DISCOUNT',   '4110', 'خصم مسموح به',                     'revenue',   'debit',  false, false),
    ('SALES_RETURNS',    '4100', 'مرتجعات المبيعات',                  'revenue',   'credit', false, true),
    ('VAT_PAYABLE',      '2120', 'ضريبة القيمة المضافة',              'liability', 'credit', false, false),
    ('VAT_RECEIVABLE',   '1.1.6','ضريبة قيمة مضافة (مدخلات)',         'asset',     'debit',  true,  true),
    -- المفتاح اللي القيد كان ناقصه
    ('PURCHASE_DISCOUNT','4.2.2','خصم المشتريات المكتسب',            'revenue',   'credit', true,  true)
  ) as t(posting_key, account_code, account_name, account_type, normal_balance,
         seeded_by_logistics, seeded_on_provision)
$fn$;

revoke all on function private.posting_keys()
  from public, anon, authenticated, service_role;

-- (٣) القيد: ١٥ مفتاح، متولّد من الكتالوج
do $c$
declare
  _arr text;
begin
  select string_agg(quote_literal(k.posting_key), ', ' order by k.posting_key)
    into _arr
    from private.posting_keys() k;

  if _arr is null then
    raise exception 'GATE_FAILED: الكتالوج فاضي';
  end if;

  alter table public.posting_account_map drop constraint if exists posting_account_map_key_chk;
  execute format(
    'alter table public.posting_account_map add constraint posting_account_map_key_chk check (posting_key = any (array[%s]::text[]))',
    _arr);
end
$c$;

comment on constraint posting_account_map_key_chk on public.posting_account_map is
  'مفاتيح الترحيل المسموحة (١٥، من private.posting_keys()). PURCHASE_DISCOUNT اتضاف ٢٠٢٧-٠١-٠١ لأن provision_tenant_core بيكتبه من ٢٠٢٦-١٢-٣٠ والقيد كان بيرفضه. المفتاح بيتجهّز ويتربط بحساب مستقل (4.2.2)؛ تعريف ترحيل فاتورة المشتريات الحالي (20261204114000) بيخصم الخصم من مدين GR/IR ومابيقراش المفتاح، فأي تغيير في معالجة الخصم محاسبياً موضوع منفصل.';

-- (٤) فحص بعدي سلوكي: القيد الحيّ على كل مفتاح، ومفتاح بره الكتالوج لازم يترفض
do $v$
declare
  _expr text;
  _key  text;
  _ok   boolean;
  _n    int := 0;
begin
  select pg_get_expr(c.conbin, c.conrelid) into _expr
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if _expr is null then
    raise exception 'VERIFY_FAILED: القيد مش موجود بعد إعادة البناء';
  end if;

  for _key in select k.posting_key from private.posting_keys() k order by 1 loop
    execute format('select (%s) from (select %L::text as posting_key) s', _expr, _key) into _ok;
    if _ok is not true then
      raise exception 'VERIFY_FAILED: القيد الحيّ بيرفض المفتاح % من الكتالوج', _key;
    end if;
    _n := _n + 1;
  end loop;

  execute format('select (%s) from (select %L::text as posting_key) s', _expr, '__PROBE_NOT_A_POSTING_KEY__')
    into _ok;
  if _ok is not false then
    raise exception 'VERIFY_FAILED: القيد الحيّ بيقبل مفتاح مش في الكتالوج — القيد مش حاصر';
  end if;

  raise notice 'VERIFY OK: القيد الحيّ بيقبل % مفتاح من الكتالوج وبيرفض أي مفتاح تاني', _n;
end
$v$;
