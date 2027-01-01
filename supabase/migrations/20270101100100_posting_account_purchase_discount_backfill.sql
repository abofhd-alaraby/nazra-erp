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
--       · posting_map_backfill_log — صف واحد لكل (شركة · مفتاح) بيسجّل آخر كتابة
--         للحزمة (الحساب اللي اتربط). ده اللي بيخلّي التراجع يمسح كتابة الحزمة بس.
--         إعادة التطبيق بتحدّث الصف مش بتكرره.
--       · posting_map_failure_log — التفصيل التقني لأي فشل غير متوقع (SQLSTATE
--         والرسالة والمفاتيح). مفيش أي صلاحية ليه لأي دور عميل.
--   (٢) private.ensure_logistics_posting_accounts_for(_tenant): نفس تعريفات
--       المفاتيح في الدالة القديمة (الكود والاسم والنوع والطبيعة)، بس من الكتالوج،
--       وكل مفتاح في بلوكه، والأخطاء بتتجمّع بمفاتيحها. الهيكل نفسه مختلف عن
--       الدالة القديمة (بلوك لكل مفتاح بدل EXCEPTION واحد).
--   (٣) **كل أو لا شيء (D2) — بالتراجع اليدوي، مش بالاستثناء**: لو أي مفتاح فشل،
--       الدالة بتمسح بإيدها كل اللي كتبته في النداء ده (روابط + حسابات أنشأتها)
--       وبترجّع نتيجة فشل. مفيش حالة جزئية مثبتة، ومفيش استثناء بيوصل للمستدعي —
--       وده اللي بيخلّي صف سجل التشخيص يعيش بعد النداء بدل ما يروح مع التراجع.
--       **ولو التعويض نفسه فشل**: الدالة بتمسك الاستثناء (errcode P0002) بدل ما
--       ترفعه، والقاعدة بترجّع كل كتابات النداء (بلوك فيه معالج استثناء = نقطة
--       حفظ)، وبترجّع نتيجة فشل فيها نص مفهوم + مرجع حقيقي. مش استثناء بيقطع
--       معاملة المستدعي ويسيبه بخطأ قاعدة خام أو بلا رسالة.
--   (٤) **الرد عند الفشل (D5 + ملاحظات المراجع ٥)**: الشاشة بتشوف نص عام قصير
--       و«رقم مرجعي» (ref) وقايمة المفاتيح اللي فشلت مع رمز SQLSTATE — **مفيش
--       رسالة قاعدة بيانات خام على الشاشة**. الرسالة الخام ورمز الخطأ
--       والسياق بيتكتبوا في private.posting_map_failure_log تحت نفس الـref.
--       الصف بيفضل موجود بعد النداء لأن مسار الفشل مابيرميش استثناء: النداء
--       بينتهي بـreturn، فالمعاملة اللي المستدعي بيكمّلها بتشيل الصف معاها.
--       نطاق الضمان ده **مسار الزر** (نداء مستخدم في معاملة بتكمّل).
--       **مسار التعبئة/التجهيز مختلف عن قصد**: الدالة الداخلية بترجّع نتيجة
--       فشل، لكن private.ensure_posting_map_for_tenant بترفع بعدها، فالميجريشن
--       كله بيتراجع — وصف السجل بيروح معاه لأنه اتكتب في نفس المعاملة. والصح
--       فيه إن مفيش شركة تتصلّح والتانية لأ.
--       **وعشان كده مسار التعبئة مابيطبعش رقم مرجعي خالص**: الرسالة فيها اسم
--       الخطأ + الشركة + المفاتيح اللي فشلت ورموزها. مفيش رقم بيوعد بحاجة مش
--       موجودة.
--   (٥) الواجهة العامة public.ensure_logistics_posting_accounts() غلاف رفيع بنفس
--       العقد القديم. فشل التحقق من الجلسة/الشركة بيرجّع نتيجة فشل، مش استثناء.
--   (٦) private.ensure_posting_map_for_tenant(_tenant): الأربعة + SALES_RETURNS
--       (4100)، وترفع لو أي مفتاح فشل — لأن ده مسار التعبئة بس، وفشله لازم
--       يوقف الملف كله.
--   (٧) التعبئة الرجعية لكل شركة قائمة من نفس الدالة، وبتسجّل اللي أنشأته.
--       أي شركة تفشل بتوقف الملف كله.
--   **نطاق البلوك الواحد — صريح:** البلوك بيغطي **صفوف الربط اللي الحزمة
--   سجّلتها في التشغيل ده** بس. مابيغطيش:
--    · الحسابات اللي الحزمة أنشأتها في chart_of_accounts — دي بتفضل بعد الفشل
--      كمان (مسار الفشل هنا بيمسح الروابط، مش الحسابات).
--    · ذرّية الملف/الملفين: كل ميجريشن معاملة لوحدها. لو الملف التاني فشل،
--      الملف الأول بيفضل مطبّق — الحزمة مش معاملة واحدة على الملفين.
--    · التزامن: مفيش قياس تزامن ولا اختبار تزامن. الضمان الوحيد هو قيد UNIQUE
--      على (شركة، مفتاح) وعلى كود الحساب.
--
--   (٨) فحص بعدي سلوكي (D3 + ملاحظات المراجع ٣ و٤ و٦) — **في نفس بلوك التعبئة**:
--       معرّف التشغيل وعدّاد الصفوف متغيّرات في البلوك، مش إعداد جلسة. الفحص
--       مابيعتمدش على شكل المعاملة ولا على الرانر: البلوك بيكتب ويفحص في نفس
--       التنفيذ، ولو مفيش صفوف العدد صفر وده مطابق. (قبل كده كان
--       `set_config(..., true)` — قيمة محلية بتضيع مع نهاية البلوك، والفحص كان
--       بيقراها من برّه. اتقاس إنها بتضيع فعلاً: مع تشغيل الملف من غير معاملة
--       واحدة، الفحص القديم وقع على `invalid input syntax for type uuid: ""`.)
--       وبيتحقق كمان إن عدد صفوف السجل بـ`run_id` بتاع التشغيل = العدد اللي
--       التعبئة كتبته، وإن صفوف التشغيل ده على الحساب المقصود:
--       · القيد الحيّ بيتقيّم على كل مفتاح في الكتالوج، ومفتاح تحكم بره الكتالوج
--         لازم يترفض.
--       · كل صف كتبته الحزمة **في التشغيل ده**: لازم يكون **الحساب المقصود** —
--         بكوده ونوعه وطبيعته في الكتالوج، ملك الشركة أو مشترك، وشغّال.
--         (مش أي حساب مؤهل، ومش قراءة من الخريطة اللي بيتحرس عليها.)
--         صفوف تشغيلات قديمة مش بتتحرس هنا: ممكن تكون اتغيّرت بعدها بفعل إداري.
--       · كل مفتاح تجهيز لكل شركة: لازم يتحل لحساب موجود وشغّال (ملك الشركة أو
--         حساب مشترك على مستوى المنصة) — للصفوف اللي كانت موجودة قبل الحزمة
--         ومش من حق الحزمة تعيد توجيهها.
--       · حارس انحراف: القايمة المكتوبة جوّه جسم private.provision_tenant_core
--         بتتقارن بالكتالوج، وأي اختلاف بيفشل الملف.
--
--  قاعدة اختيار الحساب (ملاحظات المراجع ١ و٢ و٦) — قاعدة واحدة في كل المسارات:
--   ٠) **الكود + النوع + الطبيعة فلتر في الاستعلام نفسه**، مش اختيار وبعده فحص:
--      `c.code = الكتالوج and c.account_type = ... and c.normal_balance = ...`
--      وحساب مش مطابق (نوع/طبيعة/مقفول) **مش مرشّح**، ومابيتحوّلش لحساب تاني.
--   ١) حساب الشركة (tenant_id = الشركة) الأول — بند صريح: `order by (tenant_id is null)`
--      عشان NULL في DESC بيتقدّم في Postgres، وده كان بيقلب الترتيب قبل كده.
--   ٢) ولو مفيش، حساب مشترك على مستوى المنصة (tenant_id IS NULL).
--   ٣) ولو مفيش، إنشاء حساب جديد بكود الكتالوج ونوعه وطبيعته.
--   ٤) ولو الكود موجود بحساب مش مطابق: **المفتاح بيفشل بالاسم** (ACCOUNT_CONFLICT)
--      بالحساب الموجود — مفيش إعادة توجيه ومفيش حساب تاني بنفس الكود.
--  نفس القاعدة (كود · نوع · طبيعة · ملكية · تشغيل) في الفحص البعدي: صف الحزمة
--  بيتقبل على حساب الشركة أو المشترك بنفس الشروط — يعني الاختيار والفحص
--  مابيتعارضوش أبدًا.
--
--  **الأثر الفعلي — بالحرف:** التعريف النافذ لترحيل فاتورة المشتريات (بترتيب
--  ملفات المستودع: `20261204114000`، آخر ملف بيعرّف
--  `create_journal_for_purchase_invoice`) **مابيقراش PURCHASE_DISCOUNT** ⇒
--  **مفيش تغيير مثبت في المعالجة المحاسبية**. اللي الحزمة بتعمله فعليًا:
--  (١) بتضمن وجود حساب بكود 4.2.2 — رصيده صفر ما لم يُستخدم؛
--  (٢) بتربط المفتاح بحساب — **مفتاح بلا قارئ نافذ**.
--  التعريف القديم الوحيد اللي بيقرا المفتاح هو `20260506051935`، ومتروك.
--  يعني: ده **استكمال تجهيز**، مش تغيير محاسبي.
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
--  **حدود الإفادة**: كل الأرقام هنا (٣٣٤/٣٣٤ ميجريشن · ٦ صفوف في حالة الشركتين ·
--  أرقام المقارنة) **محلية وغير مستقلة**: بناء من ملفات المستودع على Postgres 16،
--  مش قراءة للقاعدة المنشورة، ومش قياس على بيانات شركات فعلية. ومفيش قياس تزامن
--  ولا اختبار تزامن — الضمان الوحيد قيد UNIQUE.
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
  run_id      uuid not null,
  created_at  timestamptz not null default now(),
  -- صف واحد لكل (شركة، مفتاح): بيمثل آخر كتابة للحزمة. إعادة التطبيق بتحدّثه
  -- بدل ما تكرره، والتراجع بيتعامل مع آخر كتابة بس.
  unique (tenant_id, posting_key)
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
  _ref      uuid := gen_random_uuid();
  _created  jsonb := '[]'::jsonb;
  _linked   jsonb := '[]'::jsonb;
  _errors   jsonb := '[]'::jsonb;   -- اللي بيروح للشاشة: مفتاح + رمز
  _detail   jsonb := '[]'::jsonb;   -- اللي بيروح للسجل: زائد الرسالة الخام
  _new_acct uuid[] := '{}';         -- الحسابات اللي أنشأها النداء ده (للتراجع اليدوي)
  _new_link text[] := '{}';         -- المفاتيح اللي اتربطت في النداء ده
  _id       uuid;
  _row      record;
  _conflict text;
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
      -- `tenant_id is null` بيرتّب تصاعديًا: false (حساب الشركة) قبل true (المشترك).
      -- (الترتيب القديم بـ `(tenant_id = _tenant) desc` كان بيقدّم المشترك لأن NULL
      -- في DESC بيتقدّم — ده العيب اللي اتصلح.)
      -- الفلتر على النوع والطبيعة **في الاختيار نفسه** (ملاحظات المراجع ١):
      -- حساب بكود صح ونوع أو طبيعة غلط مش مرشّح من الأول، مش بيُختار وبعدين
      -- الفحص يرفضه ويوقف الملف.
      select c.id into _id
        from public.chart_of_accounts c
       where c.code = _row.account_code
         and c.account_type = _row.account_type::public.account_type
         and c.normal_balance = _row.normal_balance::public.balance_type
         and (c.tenant_id = _tenant or c.tenant_id is null)
         and coalesce(c.is_active, true)
       order by (c.tenant_id is null), c.id
       limit 1;

      if _id is null then
        -- الكود موجود، بس مش مطابق للكتالوج (نوع/طبيعة/مقفول): بنرفض المفتاح
        -- برسالة بتسمّي السبب. البدائل أسوأ: نربط حساب غلط (الفحص البعدي هيرفض
        -- الملف كله)، أو نعمل حساب تاني بنفس الكود (الفهرس الفريد هيرفضه برسالة
        -- غامضة).
        select string_agg(format('%s · %s/%s · نشط=%s',
                                 case when c.tenant_id is null then 'مشترك' else 'ملك الشركة' end,
                                 c.account_type, c.normal_balance, coalesce(c.is_active, true)), ' | ')
          into _conflict
          from public.chart_of_accounts c
         where c.code = _row.account_code
           and (c.tenant_id = _tenant or c.tenant_id is null);

        if _conflict is not null then
          raise exception 'ACCOUNT_CONFLICT: الكود % مستخدم بحساب مش مطابق للكتالوج (%). المطلوب %/% — الحزمة مابتعيدش توجيه حساب موجود ومابتعملش حساب تاني بنفس الكود.',
            _row.account_code, _conflict, _row.account_type, _row.normal_balance;
        end if;

        insert into public.chart_of_accounts (tenant_id, code, name, account_type, normal_balance, is_active)
        values (_tenant, _row.account_code, _row.account_name,
                _row.account_type::public.account_type, _row.normal_balance::public.balance_type, true)
        returning id into _id;

        _created := _created || jsonb_build_object(
          'key', _row.posting_key, 'code', _row.account_code, 'account_id', _id);
        _new_acct := _new_acct || _id;
      end if;

      insert into public.posting_account_map (tenant_id, posting_key, account_id, description)
      values (_tenant, _row.posting_key, _id, _row.account_name)
      on conflict do nothing;

      if found then
        _new_link := _new_link || _row.posting_key;
      end if;

      _linked := _linked || jsonb_build_object('key', _row.posting_key, 'account_id', _id);
    exception when others then
      -- مفتاح واحد بيفشل مابيلفّش رجوع اللي قبله.
      _errors := _errors || jsonb_build_object('key', _row.posting_key, 'sqlstate', SQLSTATE);
      _detail := _detail || jsonb_build_object('key', _row.posting_key, 'sqlstate', SQLSTATE, 'message', SQLERRM);
    end;
  end loop;

  if jsonb_array_length(_errors) > 0 then
    -- D2: مفيش حالة جزئية مثبتة — بالتراجع اليدوي مش بالاستثناء.
    -- السبب: الاستثناء كان بيتراجع معاه صف سجل التشخيص، فالمرجع اللي بيرجع
    -- للمستخدم ماكانش بيبقى تحته حاجة. دلوقتي النداء بينتهي بـreturn عادي.
    --
    -- ضمان التراجع (ردًا على سؤال «عكس الكتابات مش ضمان»):
    --  · كل اللي بنعكسه هو اللي النداء ده كتبه بالظبط: `_new_link` (مفاتيح
    --    اتضافت فعلاً — بنعرفها من `found` بعد INSERT، مش من نيّة الكتابة)،
    --    و`_new_acct` (حسابات أنشأها النداء ده). مفيش DELETE بشرط عام، فمفيش
    --    خطر على صفوف سبقت النداء أو كتبها مستدعي تاني.
    --  · الحذف بشرطين: الحساب مالوش أي ربط متبقّي ولا أي قيد يومية، فمستحيل
    --    نكسر مرجعًا قائمًا.
    --  · الخريطة عليها UNIQUE(tenant_id, posting_key): نداان متزامنان على نفس
    --    الشركة مايقدروش يربطوا نفس المفتاح مرتين؛ اللي بيخسر الـinsert بيرجّع
    --    found=false فمابيحسبش المفتاح من ضمن كتابته ومايمسحوش.
    --  · الدليل الحسابات عليه UNIQUE(COALESCE(tenant_id,'000…'), code): نداان
    --    متزامنان مايقدروش ينشئوا نفس الكود مرتين؛ الخسران بياخد خطأ على مفتاحه
    --    ويدخل مسار التعويض ده.
    --  · لو التعويض نفسه فشل (خطأ في الحذف، قفل، أي حاجة): **المعاملة بترجع كل
    --    حاجة** — بنرفع P0002 من البلوك ده، والمعالج الخارجي بيمسكه، والقاعدة
    --    بترجّع لـsavepoint البلوك كل اللي النداء كتبه. مفيش اعتماد على نجاح
    --    العكس اليدوي، ومفيش استثناء بيوصل للمستدعي (المعالج بيرجّع نتيجة فشل
    --    فيها مرجع حقيقي).
    begin
      delete from public.posting_account_map m
       where m.tenant_id = _tenant
         and m.posting_key = any(_new_link);

      if coalesce(array_length(_new_acct, 1), 0) > 0 then
        delete from public.chart_of_accounts c
         where c.tenant_id = _tenant
           and c.id = any(_new_acct)
           and not exists (select 1 from public.posting_account_map m where m.account_id = c.id)
           and not exists (select 1 from public.journal_entries je where je.account_id = c.id);
      end if;
    exception when others then
      raise exception 'POSTING_MAP_ROLLBACK_FAILED: % (%). التعويض فشل — المعاملة بتتراجع بالكامل.',
        SQLERRM, SQLSTATE
        using errcode = 'P0002';
    end;

    begin
      insert into private.posting_map_failure_log (ref, tenant_id, sqlstate, message, detail)
      values (_ref, _tenant, 'POSTING_MAP_PARTIAL', 'POSTING_MAP_PARTIAL',
              jsonb_build_object('rolled_back', true, 'keys', _detail));
    exception when others then
      null;
    end;

    return jsonb_build_object(
      'success', false,
      'error', 'تعذر تجهيز حسابات الترحيل — مفيش أي حساب أو ربط اتثبت. ابعت الرقم المرجعي للدعم.',
      'ref', _ref,
      'errors', _errors,
      -- التفصيل الخام للمستدعي الداخلي بس (مسار التعبئة بيحطه في DETAIL).
      -- الواجهة العامة بتشيله قبل ما ترجّع (شوف public.ensure_logistics_posting_accounts).
      'detail', _detail);
  end if;

  return jsonb_build_object(
    'success', true,
    'created', _created,
    'linked',  _linked,
    'errors',  _errors);
exception
  when sqlstate 'P0002' then
    -- التعويض نفسه فشل. القاعدة رجّعت كل اللي النداء ده كتبه (أي بلوك فيه معالج
    -- استثناء = نقطة حفظ)، فمفيش حالة جزئية — وبناخد الضمان ده من القاعدة نفسها
    -- مش من نجاح العكس اليدوي.
    --
    -- (ملاحظات المراجع) قبل كده كنا بنعيد رفع الاستثناء، وده كان بيقطع معاملة
    -- مستدعي الزر: المستخدم كان بياخد خطأ قاعدة خام أو مفيش رسالة، ومن غير مرجع.
    -- دلوقتي بنمسك الاستثناء هنا، وبنسجّل الرسالة الخام في السجل المقيّد (الصف
    -- بيفضل لأن الكتابة بتحصل بعد الرجوع للـsavepoint)، والمستخدم بياخد نص مفهوم
    -- + رقم مرجعي حقيقي.
    begin
      insert into private.posting_map_failure_log (ref, tenant_id, sqlstate, message, detail)
      values (_ref, _tenant, 'P0002', SQLERRM,
              jsonb_build_object('rolled_back', true, 'keys', _detail));
    exception when others then
      null;  -- السجل نفسه فشل: مابنمنعش الرد، بس بنرجّع مرجع من غير تفصيل
    end;

    return jsonb_build_object(
      'success', false,
      'rolled_back', true,
      'error', 'تعذر تجهيز حسابات الترحيل — العملية اتلغت بالكامل ومفيش أي تغيير اتثبت. جرّب تاني؛ ولو تكرر ابعت الرقم المرجعي للدعم.',
      'ref', _ref,
      'errors', _errors,
      'detail', _detail);
  when others then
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

  -- الشاشة مابتشوفش نص قاعدة بيانات خام: التفصيل بيروح للسجل المقيّد بس،
  -- والمسار الداخلي (التعبئة) هو اللي بيستخدمه.
  return private.ensure_logistics_posting_accounts_for(_tenant) - 'detail';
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
  _res      jsonb;
  _id       uuid;
  _code     text;
  _name     text;
  _type     text;
  _normal   text;
  _conflict text;
  _n        int;
begin
  if _tenant is null then
    raise exception 'NO_TENANT: الشركة وسيط إجباري' using errcode = '22023';
  end if;

  _res := private.ensure_logistics_posting_accounts_for(_tenant);
  if not coalesce((_res->>'success')::boolean, false) then
    -- المسار ده بيستخدمه الملف ده بس (تعبئة رجعية). فشله لازم يوقف الملف كله،
    -- عشان مايفضلش نص الشركات متصلّح والنص لأ.
    -- **ومفيش رقم مرجعي هنا**: صف سجل التشخيص بيتكتب في نفس المعاملة اللي
    -- هتتراجع، فالمرجع هيفضل بيشاور على لا شيء. الرسالة هنا اسم الخطأ + الشركة
    -- + المفاتيح اللي فشلت ورموزها (SQLSTATE) — كلها معلومات مالهاش صف.
    raise exception 'POSTING_MAP_FAILED: الشركة % — المفاتيح: %', _tenant,
      coalesce((select string_agg(format('%s(%s)', e->>'key', coalesce(e->>'sqlstate', '-')), ', ')
                  from jsonb_array_elements(coalesce(_res->'errors', '[]'::jsonb)) as e),
               'بدون تفصيل مفاتيح')
      -- السبب الخام في DETAIL (بيطلع في لوج التشغيل)، مش في نص الرسالة:
      -- الرسالة اسمها واسم الشركة والرموز بس، ومفيش رقم مرجعي هنا.
      using detail = coalesce((select string_agg(format('%s: %s', d->>'key', coalesce(d->>'message', '-')), ' | ')
                                 from jsonb_array_elements(coalesce(_res->'detail', '[]'::jsonb)) as d),
                              'بدون تفصيل');
  end if;

  -- SALES_RETURNS → حساب 4100 «إيرادات المبيعات»، من الكتالوج مش مكتوب هنا.
  -- نفس قاعدة الحساب المشترك: الشركة أولًا، وبعدها حساب مشترك، وبعدهم رفع.
  if not exists (select 1 from public.posting_account_map m
                  where m.tenant_id = _tenant and m.posting_key = 'SALES_RETURNS') then
    select k.account_code, k.account_name, k.account_type, k.normal_balance
      into _code, _name, _type, _normal
      from private.posting_keys() k
     where k.posting_key = 'SALES_RETURNS';

    -- نفس قاعدة الاختيار في الدالة اللي فوق: النوع والطبيعة في الفلتر نفسه،
    -- والشركة قبل المشترك. مفيش اختيار وبعده رفض.
    select c.id into _id
      from public.chart_of_accounts c
     where c.code = _code
       and c.account_type = _type::public.account_type
       and c.normal_balance = _normal::public.balance_type
       and (c.tenant_id = _tenant or c.tenant_id is null)
       and coalesce(c.is_active, true)
     order by (c.tenant_id is null), c.id
     limit 1;

    if _id is null then
      select string_agg(format('%s · %s/%s · نشط=%s',
                               case when c.tenant_id is null then 'مشترك' else 'ملك الشركة' end,
                               c.account_type, c.normal_balance, coalesce(c.is_active, true)), ' | ')
        into _conflict
        from public.chart_of_accounts c
       where c.code = _code
         and (c.tenant_id = _tenant or c.tenant_id is null);

      if _conflict is not null then
        raise exception 'POSTING_MAP_FAILED: الشركة % — الكود % مستخدم بحساب مش مطابق (%، المطلوب %/%)، SALES_RETURNS مش هيتزرع',
          _tenant, _code, _conflict, _type, _normal;
      end if;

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
  _run     uuid := gen_random_uuid();
  _ok      int := 0;
  _logged  int := 0;
  -- متغيّرات الفحص البعدي (نفس البلوك عشان مفيش حالة مشتركة عبر المعاملة)
  _expr    text;
  _vkey    text;
  _vok     boolean;
  _n       int := 0;
  _bad     int;
  _detail  text;
  _tenants int;
  _pairs   jsonb;
  _cat     jsonb;
  _fn      text;
  _logged_act int;
begin
  -- `_run` متغيّر في البلوك ده، والفحص البعدي في نفس البلوك — مفيش إعداد جلسة
  -- ولا اعتماد على شكل المعاملة. (قبل كده كانت القيمة محلية في الجلسة وبتضيع
  -- مع نهاية البلوك، والفحص كان بيتعامل معاها كأنها موجودة.)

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

        insert into private.posting_map_backfill_log (tenant_id, posting_key, account_id, run_id)
        values (_t.id, _key, _acct, _run)
        on conflict (tenant_id, posting_key) do update
           set account_id = excluded.account_id,
               package    = excluded.package,
               run_id     = excluded.run_id,
               created_at = now();

        -- إثبات إن الكتابة وصلت للمكان المقصود: الخريطة عند (شركة، مفتاح) لازم
        -- تكون هي نفس الحساب اللي الحزمة كتبته. ده الفحص الوحيد اللي بيقرا
        -- الخريطة، وبيتعمل لحظة الكتابة نفسها — مش بعدها في فحص منفصل.
        if public.resolve_posting_account(_t.id, _key) is distinct from _acct then
          raise exception 'BACKFILL_FAILED: الشركة % — المفتاح % اتسجل على % والخريطة بتشاور على %',
            _t.id, _key, _acct, public.resolve_posting_account(_t.id, _key);
        end if;

        _logged := _logged + 1;
      end if;
    end loop;

    _ok := _ok + 1;
  end loop;

  -- (٨) الفحص البعدي — نفس البلوك
  -- صفوف التشغيل ده بالظبط: `_run` متغيّر في نفس البلوك اللي كتب الصفوف، مش
  -- إعداد جلسة. مفيش أي حالة بتعتمد على شكل المعاملة.
  select count(*) into _logged_act from private.posting_map_backfill_log l where l.run_id = _run;

  if _logged_act <> _logged then
    raise exception 'VERIFY_FAILED: عدّاد صفوف التشغيل مش مطابق — التعبئة كتبت % صف والسجل فيه % صف بنفس run_id.',
      _logged, _logged_act;
  end if;
  -- (أ) القيد الحيّ: بيقبل كل مفتاح في الكتالوج، وبيرفض مفتاح بره الكتالوج
  select pg_get_expr(c.conbin, c.conrelid) into _expr
    from pg_constraint c
   where c.conrelid = 'public.posting_account_map'::regclass
     and c.conname = 'posting_account_map_key_chk';

  if _expr is null then
    raise exception 'VERIFY_FAILED: posting_account_map_key_chk مش موجود';
  end if;

  for _vkey in select k.posting_key from private.posting_keys() k order by 1 loop
    execute format('select (%s) from (select %L::text as posting_key) s', _expr, _vkey) into _vok;
    if _vok is not true then
      raise exception 'VERIFY_FAILED: القيد الحيّ بيرفض المفتاح %', _vkey;
    end if;
    _n := _n + 1;
  end loop;

  execute format('select (%s) from (select %L::text as posting_key) s', _expr, '__PROBE_NOT_A_POSTING_KEY__')
    into _vok;
  if _vok is not false then
    raise exception 'VERIFY_FAILED: القيد الحيّ بيقبل مفتاح مش في الكتالوج';
  end if;

  -- (ب١) صفوف الحزمة على الحساب المقصود — **من غير قراءة خريطة الترحيل**:
  --      الكود والنوع والطبيعة لازم يطابقوا الكتالوج، والحساب شغّال، وملك الشركة
  --      أو مشترك على مستوى المنصة. دي نفس شروط الاختيار (كود · نوع · طبيعة ·
  --      ملكية · تشغيل).
  select count(*), string_agg(format('%s/%s', l.tenant_id, l.posting_key), ', ')
    into _bad, _detail
    from private.posting_map_backfill_log l
    join private.posting_keys() k on k.posting_key = l.posting_key
   where l.run_id = _run
     and not coalesce((
           select c.code = k.account_code
              and c.account_type = k.account_type::public.account_type
              and c.normal_balance = k.normal_balance::public.balance_type
              and coalesce(c.is_active, true)
              and (c.tenant_id = l.tenant_id or c.tenant_id is null)
             from public.chart_of_accounts c
            where c.id = l.account_id), false);

  if _bad > 0 then
    raise exception 'VERIFY_FAILED: % صف من صفوف الحزمة مش على الحساب المقصود (كود/نوع/طبيعة/ملكية/تشغيل): %',
      _bad, _detail;
  end if;

  -- ملاحظة: التحقق إن الكتابة وصلت للخريطة بيتعمل لحظة الكتابة نفسها جوّه
  -- التعبئة (مقارنة resolve_posting_account بالحساب المسجّل)، مش هنا — عشان
  -- الفحص ده مايقراش نفس المصدر اللي بيحرسه.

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

  raise notice 'VERIFY OK: القيد بيقبل % مفتاح · % صف من تشغيل % على الحساب المقصود · % شركة × % مفتاح تجهيز بيتحلّوا · قايمة دالة التجهيز مطابقة للكتالوج',
    _n, _logged_act, _run, _tenants, _bad;

  -- إعلان النجاح **بعد** الفحص، مش قبله: مفيش «نجح» بيطلع قبل ما الفحص يتم.
  raise notice 'BACKFILL OK: % شركة اتجهزت · % صف اتسجل في private.posting_map_backfill_log (عدّاد داخلي: صفوف التشغيل ده بس)', _ok, _logged;
end
$bf$;

