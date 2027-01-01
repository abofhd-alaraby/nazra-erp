-- ============================================================================
--  تراجع عن 20270101100100_posting_account_purchase_discount_backfill
--  **الخطوة ١ من ٢** — دي أول خطوة في تراجع الحزمة.
--
--  **مسار التنفيذ المعتمد (اقرأه قبل أي حاجة):** الملف ده مش ميجريشن. رانر
--  الميجريشنز بيطبّق `supabase/migrations/` بس، ومابيشوفش `supabase/rollbacks/`.
--  ولو حطيته في مسار الميجريشنز، الـ`BEGIN;`/`COMMIT;` بتاعه بيلغي معاملة
--  الرانر: اتقاس فعلاً — تشغيل الملف داخل معاملة رانر بيطبع
--  `WARNING: there is already a transaction in progress` وبعدها
--  `there is no transaction in progress`، يعني الملف قفل معاملة الرانر بدري
--  (ونفس الحادثة اللي قاعدة self-check رقم ٥ موجودة عشانها).
--  **المسار المعتمد: سكربت مشغّل بينفّذه المشغّل بـ`psql -v ON_ERROR_STOP=1 -f`،
--  ملف ورا ملف، بالترتيب ١ من ٢ ثم ٢ من ٢.** كل ملف بيفتح معاملته ويقفلها بنفسه.
--  **الدورة كاملة مقيسة** على بناء محلي: خطوة ١ ثم خطوة ٢ ⇒ القيد رجع ١٤ مفتاح،
--  `private.posting_keys()` اتشالت، جدولا السجل اتشالوا، صفر صف PURCHASE_DISCOUNT؛
--  وبعدها إعادة تطبيق الحزمتين ⇒ القيد ١٥ مفتاح، وشركة جديدة بتتجهّز بـ٥ مفاتيح.

--  ترتيب التنفيذ (اقرأه من هنا مش من ترتيب الأسماء):
--    الخطوة ١ من ٢ ← الملف ده: يشيل صفوف الحزمة ويرجّع دالة الزر القديمة.
--    الخطوة ٢ من ٢ ← تراجع 20270101100000: يرجّع القيد ١٤ مفتاح ويشيل الكتالوج.
--  الترتيب الأبجدي لأسماء الملفات **مش** ترتيب التنفيذ: رقم الميجريشن بيربط كل
--  تراجع بملفه، وعلامة «١ من ٢ / ٢ من ٢» هي اللي بتحدد الترتيب.
--  السبب: القيد بيرجع ١٤ مفتاح في الخطوة ٢، والقيد بيرفض صفوف PURCHASE_DISCOUNT
--  — فلو الصفوف لسه موجودة الخطوة ٢ هتفشل.
--
--  **الرجوع الكامل مش حالة سليمة**: بعد الخطوتين، تجهيز أي شركة جديدة بيرجع
--  يفشل على posting_account_map_key_chk (نفس العيب اللي الحزمة بتقفله) لحد ما
--  الحزمة تتطبق تاني. الرجوع مقصود بيه إلغاء الحزمة، مش حالة تشغيل.
--
--  اللي بيترجع:
--   ١) صفوف posting_account_map اللي **الحزمة كتبتها بس** — المسجّلة في
--      private.posting_map_backfill_log (شركة · مفتاح · حساب). مش كل صف بالمفتاح.
--   ٢) ensure_logistics_posting_accounts ترجع تعريف main **مطابقًا إلا سطرًا
--      واحدًا مقصودًا**: `_normal::balance_type` بدل `_normal::normal_balance_type`
--      — الاسم التاني مش نوع موجود (نص main نفسه بيرجّع 42704 عليه:
--      type "normal_balance_type" does not exist). المرجع: نص main في
--      20260506052159:1-56، ومعاه نفس REVOKE/GRANT. القياس: **مدى المقارنة** ٤٣
--      سطر غير فاضي من جسم الدالة في الاتنين (بعد تطبيع المسافات)، والفرق سطر
--      واحد بس (اسم النوع) — يعني ٤٣ هو عدد الأسطر اللي اتقارنت، مش «التعريف كله
--      ٤٣ سطر». والفحص (٢ب) بعد الإنشاء بيمنع رجوع الاسم الغلط.
--   ٣) private.ensure_logistics_posting_accounts_for وprivate.ensure_posting_map_for_tenant
--      بيتشالوا.
--   ٤) جدولا السجل private.posting_map_backfill_log وprivate.posting_map_failure_log
--      بيتشالوا.
--
--  الرفض (مش العدّ والمتابعة) — تلات شروط، ونطاقهم نفس نطاق الصفوف اللي الرجوع
--  بيمسّها، مش أضيق منه:
--   (أ) أي صف سجّلته الحزمة واتغيّر بعدها (الخريطة عند نفس الشركة/المفتاح بقت
--       على حساب تاني) ⇒ الصف بقى كتابة مصدر تاني ⇒ رفض بالاسم.
--   (ب) أي صف PURCHASE_DISCOUNT مش مسجّل في السجل ⇒ رفض بالاسم.
--   (ج) أي صف من صفوف الحزمة **اتعمل عليه ترحيل بعد ما الحزمة كتبته** (قيد مرحّل
--       أو سطر في document_posting_log على نفس الحساب بعد `created_at` للسجل) ⇒
--       رفض بالاسم. السبب: الرجوع بيشيل الربط، والمستند بيفضل قائم ومعتمد على
--       الربط اللي اترحّل عليه — زي إشعار دائن اتعمل على SALES_RETURNS بعد
--       الحزمة. الرجوع مابيكسرش سلسلة مستند؛ بيرفض ويقول المستند إيه.
--  وده نتيجة عملية مقصودة: **وجود رابط بالمفتاح غير مسجّل وقت تشغيل التراجع
--  بيمنع الرجوع** لحد ما يتراجع عن الصف ده أو يتسجل مصدره — مش افتراض مهلة.
--
--  الحالة الوسيطة (موثّقة صريح): لو الملف ده نجح والخطوة ٢ رفضت — لأي صف
--  PURCHASE_DISCOUNT ظهر بين الخطوتين من مصدر تاني — تبقى القاعدة في حالة:
--  دالة الزر رجعت لنسخة main، وجداول السجل اتشالت، والقيد لسه ١٥ مفتاح،
--  والكتالوج لسه موجود ومش بيستخدمه حد. دي حالة قابلة للإصلاح: إما تشيل/تسجّل
--  الصف الغريب وتكمّل الخطوة ٢، أو تعيد تطبيق الحزمة (الميجريشنين idempotent
--  وبيرجعوا يزرعوا السجل والتعبئة). التجهيز شغّال في الحالتين لأن القيد لسه ١٥.
--
--  اللي مابيرجعش — مكتوب صريح: الحسابات اللي الحزمة أنشأتها في chart_of_accounts
--  (1.1.4 · 1.1.6 · 2.1.5 · 4.2.2) بتفضل. حساب مش مستخدم مالوش أثر محاسبي، وحذفه
--  بيسحب مرجع من أي قيد اتعمل عليه بعد كده. رجوع بيانات كامل قرار منفصل.
-- ============================================================================

BEGIN;

do $g$
declare
  _foreign int;
  _changed int;
  _detail  text;
  _detail2 text;
  _detail3 text;
  _logged  int := 0;
  _target  int;
  _used    int;
begin
  if to_regclass('public.posting_account_map') is null then
    raise exception 'ROLLBACK_FAILED: public.posting_account_map مش موجود';
  end if;

  if to_regclass('private.posting_map_backfill_log') is null then
    raise exception 'ROLLBACK_FAILED: private.posting_map_backfill_log مش موجود — الحزمة مش مطبقة أو اتشال سجلها. مفيش طريقة أعرف بيها اللي الحزمة كتبته.';
  end if;

  select count(*) into _logged from private.posting_map_backfill_log;

  -- (أ) صفوف الحزمة اللي اتغيّرت بعدها — نطاقها كل صف مسجّل، مش المفتاح الجديد بس
  select count(*), string_agg(format('%s/%s', l.tenant_id, l.posting_key), ', ')
    into _changed, _detail2
    from private.posting_map_backfill_log l
    join public.posting_account_map m
      on m.tenant_id = l.tenant_id
     and m.posting_key = l.posting_key
   where m.account_id <> l.account_id;

  if _changed > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف سجّلته الحزمة اتغيّر بعدها (%). الحزمة مابتمسحش كتابة مصدر تاني — راجع الصفوف دي الأول.', _changed, _detail2;
  end if;

  -- (ب) أي صف PURCHASE_DISCOUNT مش مسجّل = مصدر تاني
  select count(*), string_agg(format('%s/%s', m.tenant_id, m.posting_key), ', ')
    into _foreign, _detail
    from public.posting_account_map m
   where m.posting_key = 'PURCHASE_DISCOUNT'
     and not exists (
       select 1 from private.posting_map_backfill_log l
        where l.tenant_id = m.tenant_id
          and l.posting_key = m.posting_key
          and l.account_id = m.account_id);

  if _foreign > 0 then
    raise exception 'ROLLBACK_REFUSED: % صف PURCHASE_DISCOUNT مش من الحزمة (%). الحزمة مابتمسحش كتابة مصدر تاني — راجع الصفوف دي الأول.', _foreign, _detail;
  end if;

  -- (ج) مستند اترحّل على ربط الحزمة بعد ما الحزمة كتبته (ملاحظات المراجع ٢).
  --     الرجوع بيشيل الربط، والمستند بيفضل قائم ومعتمد على الربط ده (مثال:
  --     إشعار دائن اتعمل بعد الحزمة على SALES_RETURNS). بنرفض بالاسم، مش بنكسر
  --     سلسلة مستند.
  --     النطاق: نفس صفوف السجل اللي الرجوع بيمسحها — مش أوسع ولا أضيق.
  --     الدليل: قيد مرحّل (أو سطر في document_posting_log) بعد `l.created_at`،
  --     وفيه سطر على نفس الحساب.
  select count(*),
         string_agg(format('%s/%s ← %s', l.tenant_id, l.posting_key, d.doc), ', ')
    into _used, _detail3
    from private.posting_map_backfill_log l
    join public.journal_entries je on je.account_id = l.account_id
    join public.journals j on j.id = je.journal_id
    left join lateral (
      select coalesce(
        (select dp.document_type || ':' || dp.document_id::text
           from public.document_posting_log dp
          where dp.journal_id = j.id
          limit 1),
        coalesce(j.source_type, 'journal') || ':' || j.id::text) as doc
    ) d on true
   where (j.is_posted or d.doc is not null)
     -- قيد بلا شركة (صفوف قديمة) بيتحسب كذلك: الرفض في اتجاه الأمان.
     and (j.tenant_id = l.tenant_id or j.tenant_id is null)
     and coalesce(j.created_at, j.journal_date::timestamptz) >= l.created_at;

  if _used > 0 then
    raise exception 'ROLLBACK_REFUSED: % ربط من الحزمة اتعمل عليه ترحيل بعد ما الحزمة كتبته (%). الرجوع بيشيل الربط والمستند بيفضل معتمد عليه — راجع المستندات دي الأول.', _used, _detail3;
  end if;

  select count(*) into _target
    from public.posting_account_map m
    join private.posting_map_backfill_log l
      on l.tenant_id = m.tenant_id
     and l.posting_key = m.posting_key
     and l.account_id = m.account_id;

  raise notice 'ROLLBACK (خطوة ١ من ٢): % صف مسجّل في السجل · % صف هيتشال من posting_account_map', _logged, _target;
end
$g$;

-- (١) صفوف الحزمة بس
delete from public.posting_account_map m
 using private.posting_map_backfill_log l
 where m.tenant_id = l.tenant_id
   and m.posting_key = l.posting_key
   and m.account_id = l.account_id;

-- (٢) تعريف main — إلا سطرًا واحدًا مقصودًا (اسم النوع؛ شوف بند ٢ في الرأس)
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
      ('INVENTORY',         '1.1.4', 'المخزون',                  'asset',     'debit'),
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
      VALUES (_tenant, _code, _name, _type::account_type, _normal::balance_type, true)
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

-- (٢ب) فحص التعريف المستعاد: الدالة دي بتنشئ حسابات جديدة، فاسم النوع اللي
--      بتسقط عليه لازم يكون نوع موجود في السكيما. نسخة main فيها
--      `_normal::normal_balance_type` — و`normal_balance_type` **مش نوع موجود**
--      (النوع `balance_type`، 20260203063444:7؛ والفرق موثّق في
--      manifest 20261228210000 سطر ٦٤: العمود ده موجود في نسخة القياس مش في
--      المنشورة). التعريف المستعاد هنا بيسقط على `balance_type`، والفحص ده بيمنع
--      رجوع الاسم الغلط تاني بأي نسخة قديمة.
do $v$
declare
  _body text;
begin
  _body := pg_get_functiondef('public.ensure_logistics_posting_accounts()'::regprocedure);

  if position('normal_balance_type' in _body) > 0 then
    raise exception 'ROLLBACK_FAILED: التعريف المستعاد فيه اسم نوع مش موجود في السكيما (normal_balance_type) — الصح balance_type';
  end if;
  if position('_normal::balance_type' in _body) = 0 then
    raise exception 'ROLLBACK_FAILED: التعريف المستعاد مش بيسقط طبيعة الحساب على balance_type';
  end if;

  raise notice 'ROLLBACK (خطوة ١ من ٢): التعريف المستعاد بيسقط على balance_type (مش normal_balance_type)';
end
$v$;

-- (٣) الدالتان اللي الحزمة ضافتها
DROP FUNCTION if exists private.ensure_posting_map_for_tenant(uuid);
DROP FUNCTION if exists private.ensure_logistics_posting_accounts_for(uuid);

-- (٤) جدولا السجل
DROP TABLE if exists private.posting_map_backfill_log;
DROP TABLE if exists private.posting_map_failure_log;

COMMIT;
