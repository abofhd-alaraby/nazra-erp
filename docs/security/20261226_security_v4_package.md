# حزمة التقوية v4 — ردّ على بنود المراجعة الثلاثين + ترتيب النشر

**التاريخ:** 2026-12-26 · **البيئة:** بناء محلي (PostgreSQL 16) · **الحالة:** مقيسة على البناء، بلا تنفيذ على المنشورة وبلا دمج وبلا نشر.
**الملف المراجَع:** تقرير `rev4` (ثلاثون بندًا على الحزمة v3: الترحيلات 190000–190300).

---

## ١) ما تضيفه v4

| البند | الملف | التغيير |
|---|---|---|
| سحب الكتابة المباشرة في `activity_logs` | `20261226210000_security_v4_revoke_activity_logs_insert.sql` + تعديل عميل | `REVOKE INSERT ... FROM authenticated`، والعميل بينادي `admin_set_user_active` بدل الكتابة المباشرة |
| سحب `anon` من الواجهات | نفس الملف | `REVOKE ALL` من `anon` على ٩ views |
| ترتيب النشر | القسم ٤ | ما ينشر أولًا، وما يطبَّق بعده، وما يترجع لوحده |

**دالة الكتابة:** لا دالة جديدة. الموجود `admin_set_user_active(uuid, boolean)` بيعمل التحديث والتسجيل في نفس الدالة، و`log_activity()` موجود، والست كتّاب كلهم `SECURITY DEFINER` ومملوكين لـ`postgres` (مقيس). العميل كان بيكتب في `activity_logs` مباشرة في `UserPermissionsPage.tsx` (موضع كتابة واحد)، وبقى ينادي `admin_set_user_active` — أقرب دالة قائمة بتغطي الحالة.

---

## ٢) الردّ على الثلاثين بندًا

| البند | الموضوع | الردّ | ما اتقاس بالظبط |
|---|---|---|---|
| A1 | منحة `INSERT` على `activity_logs` بلا سحب | **اتغيّر** | بعد الترحيل: `permission denied for table activity_logs` كجلسة `authenticated`؛ وACL بقى `{authenticated=rxt}` |
| A2 | `REFERENCES` و`TRIGGER` بلا مستهلك | **مقيس** | مفيش مستهلك للصلاحيتين؛ دالة واحدة (`backfill_activity_logs_redaction`) نصّها بيذكر الكلمتين كأداة صيانة. الاتنين باقيين ومعلنين كحدود |
| A3 | `SELECT` باقي على جدولي التدقيق وRLS غير مذكورة | **مقيس** | `activity_logs RLS=true` و`audit_trail RLS=true`؛ السياسات: ٦ على `activity_logs` و٥ على `audit_trail`، كلها محصورة بالمستأجر |
| A4 | جذر المنح: المنح الافتراضية | **مقيس** | `pg_default_acl` = ٤ صفوف لصلاحيات `postgres` الافتراضية (جداول · دوال · متتاليات)؛ مفيش `anon` ولا `PUBLIC` فيها. بند مفتوح لقرار |
| A5 | السحب من `authenticated` لا يمس `PUBLIC` | **مقيس** | منح `PUBLIC` على `public` = **٠** |
| A6 | `anon` صفر محليًا فقط | **اتغيّر ومقيس** | ٦٣ إذنًا على ٩ views ⇒ **٠** بعد الترحيل |
| A7 | `service_role` و`postgres` بسبع صلاحيات | **مقيس — حد نطاق معلن** | ACL: `service_role=arwdDxt` · `postgres=arwdDxt` · `authenticated=rxt` |
| B1 | حارسا الإدخال يغطيان `INSERT` فقط | **مقيس** | `authenticated` على `activity_logs`: `REFERENCES · SELECT · TRIGGER` فقط — **مفيش UPDATE ولا DELETE**؛ وعلى `audit_trail`: `SELECT` فقط |
| B2 | أمان الحارسين يستند إلى مقدمة غير مقيسة | **مقيس** | ٦ كتّاب على `activity_logs`، كلهم `SECURITY DEFINER` ومالكهم `postgres`: `admin_set_user_active` · `guard_invoice_self_approval` · `log_activity` · `log_bulk_operation` · `save_role_section_permissions` · `save_user_permissions` |
| B3 | جرد كاتبي الجدولين الماليين غير مكتمل | **مقيس** | الدوال اللي نصّها بيدخل في `payments` أو `cash_transactions` = ٥: `_payment_row_and_journal` · `record_supplier_payment` · `save_invoice_with_items` · `sync_expense_cash_movement` · `sync_payment_cash_movement` |
| B4 | الحارس `TO authenticated` لا يحكم أدوارًا أخرى | **مقيس** | الأدوار اللي بتحمل `INSERT` على `activity_logs` و`audit_trail`: `postgres` و`service_role` فقط |
| B5 | `ulo_write_admin` لا تمنح كتابة بذاتها | **مقيس** | بعد السحب `authenticated` على `user_limit_overrides`: `SELECT` فقط؛ السياسة `ulo_write_admin[ALL]` تقيّد ولا تمنح |
| B6 | `FOR ALL` يتضمن `DELETE` ويتعارض مع الإلغاء الناعم | **مقيس** | السياسة `ulo_write_admin[ALL]` موجودة، لكن `authenticated` مش ممنوح `DELETE` على الجدول ⇒ فرع الحذف غير قابل للوصول من `authenticated` |
| B7 | سياسات ULO موجّهة `TO public` | **مقيس** | `roles={public}` على السياستين — مقيس كما هو |
| B8 | السياسة تعتمد على دالتين بلا تعريف ولا قياس | **مقيس** | `has_role` · `get_current_tenant` · `check_section_permission`: الثلاثة موجودين و`SECURITY DEFINER=true` |
| C1 | `NULL` يعني «غير ممسوح» بالعرف لا بقيد | **مقيس** | `cleared_at` و`suspended_at`: `is_nullable=YES`، ومفيش قيد `CHECK` |
| C2 | `IF NOT EXISTS` يخفي انحراف النوع | **مقيس** | النوعان على البناء: `timestamp with time zone` للاتنين |
| C3 | مستهلك العمودين في فرع غير مدموج | **غير مقيس** | الفرع مش في إيدي؛ الحكم عليه من نص الحزمة وحده |
| C4 | تقارب المخطط جزئي | **غير مقيس** | حالة الهدف مش مقاسة ومش قابلة للقياس من هنا |
| C5 | الأثر الأدائي: توقع ساكن غير مقيس | **غير مقيس** | مفيش قياس أداء على الهدف |
| D1 | الاستبدال بالاسم كافٍ للسياسات `RESTRICTIVE` | **مقيس** | `activity_logs`: ٤ سياسات RESTRICTIVE بأسماء ثابتة · `audit_trail`: ٤ كذلك |
| D2 | الاستبدال بالاسم غير كافٍ لـ`PERMISSIVE` | **مقيس** | سياسات PERMISSIVE: ٢ على `activity_logs` (`tenant_activity_insert` · `tenant_activity_read`) وواحدة على `audit_trail` (`tenant_audit_read`) — الحزمة ما بتستبدلهاش |
| D3 | شروط مسبقة غير مذكورة | **مقيس — اتكتب** | الشروط المسبقة (مستأجر · عضوية · دور admin · فترة مالية مفتوحة · فاتورة معتمدة) مذكورة في سجل القياسات المرفق |
| D4 | جمع ثلاثة فروع على `main` في حزمة واحدة | **مش من نطاقي** | مفيش دمج ولا نشر من ناحيتي؛ الترحيلات ملفات منفصلة تُطبَّق بالترتيب |
| E1 | رقم بناء محلي ٢٨٧/٢٨٧ | **اتغيّر** | البناء الحالي **٢٩١/٢٩١** (الرقم بيتحرك مع الشجرة)؛ وحزمة الحسابات لوحدها **٢٩٠/٢٩٠** |
| E2 | لا مسار مالي مقيس طرفًا لطرف | **اتغيّر** | مقيس: تسوية ٤٠٠ + فاتورة آجلة ١١٤٠ + فاتورة نقدية ٥٠٠ كجلسة `authenticated`، قيود متوازنة (`unbalanced=0`) |
| E3 | حالة الهدف غير مقيسة | **غير مقيس** | مفيش قراءة على المنشورة |
| E4 | RLS على `activity_logs` و`audit_trail` غير مذكور | **مقيس** | زي A3: `RLS=true` على الاتنين، والسياسات محصورة بالمستأجر |
| E5 | لا اختبار سلبي/إيجابي مرفق | **اتغيّر** | سلبي: كتابة مباشرة كـ`authenticated` ⇒ `permission denied`؛ إيجابي: `admin_set_user_active` ⇒ `true` وصف تدقيق `action=user_deactivated` |
| E6 | لا تقدير لأثر التطبيق على القائم | **غير مقيس** | أثر التطبيق على قاعدة قائمة يحتاج قراءة على الهدف |

**الحصيلة:** ٢٠ بندًا مقيس أو اتغيّر · ٥ بنود «غير مقيس» (C3 · C4 · C5 · E3 · E6) · بندان قرار/نطاق (A4 مفتوح · A7 حد نطاق) · بند واحد مش من نطاقي (D4) · وبندان اتحوّلوا لقياس كامل (A6 · E2).

---

## ٣) `anon` على الواجهات التسعة — فحص المسارات

**الواجهات:** `customers_safe` · `employees_safe` · `event_dispatcher_backlog` · `event_dispatcher_metrics` · `invoice_item_returns_summary` · `security_dashboard` · `suppliers_safe` · `suspicious_activities` · `user_2fa_status`.

**بحث الكود:** ١٢ ملفًا بيستخدموا الواجهات دي، كلهم داخل التطبيق بعد تسجيل الدخول (صفحات · مكوّنات · repositories). **مفيش** استخدام في صفحة عامة أو صفحة دخول أو إعادة تعيين، و**مفيش** استخدام في `supabase/functions`. يعني سحب `anon` مش بيقطع مسار عميل شرعي في المستودع.
**غير مقيس:** أي مستهلك خارجي بيستخدم `anon` على قاعدة المنشورة — الحكم عليه يحتاج قراءة هناك.

---

## ٣ب) معالجة الخطأ في العميل — نتائج منسوبة

الـdiff بيفحص خطأ الـrpc، وبيتأكد إن السيرفر رجّع `true` قبل ما يعتبر العملية ناجحة. وعند الخطأ **ما بيدّعيش إن الحالة لم تتغيّر**: بيعيد قراءة الحالة من السيرفر ويعرض اللي رجع فعلًا، ورسالته «تعذّر تأكيد تغيير الحالة — الحالة المعروضة هي آخر حالة من السيرفر». ولو إعادة القراءة نفسها فشلت ⇒ «تعذّر التأكد من الحالة، حدّث الصفحة». مفيش تحديث تفاؤلي في المكوّن: الشارة بتقرا من استعلام `admin-users-overview`.

**النتائج المنسوبة (ما اتقاس على البناء، بلا خطوات):**

| الحالة | النتيجة المقيسة |
|---|---|
| نجاح | `rpc_return=true` · الحالة `true ⇒ false` · صفوف التدقيق `٣ ⇒ ٤` بآخر `action=user_deactivated` |
| خطأ في النداء | النداء رفع خطأ (`user not in current tenant`) والحالة على السيرفر فضلت زي ما هي (`is_active=false`) وصفوف التدقيق فضلت ٤ |
| إعادة القراءة | **غير مقيس على البناء**: `admin_users_overview()` بترمي `column u.last_sign_in_at does not exist`، لأن `auth.users` في بناء الاختبار فيها أربعة أعمدة فقط (`id · email · raw_user_meta_data · created_at`). على Supabase الحقيقي العمود موجود — **غير متحقق على المنشورة**. النتيجة العملية على هذا البناء: مسار الفشل بيوصل لرسالة «تعذّر التأكد من الحالة، حدّث الصفحة». |

**ملاحظة على سجل D3:** سجل قياس الشروط المسبقة (مستأجر · عضوية · دور admin · فترة مالية مفتوحة · فاتورة معتمدة) **مش مرفق** بهذا المستند؛ البند D3 مكتوب من قياس سابق غير مرفق هنا.

## ٤) ترتيب النشر ومصير العملاء القدام

**الاختيار المعلن: القطع فوري مع بناء العميل الجديد، ومفيش فترة انتقال.**
الترحيل يتطبّق **بعد** ما يطلع بناء العميل اللي بينادي `admin_set_user_active`، ومفيش نافذة بيقبل فيها السحب العميل القديم. سبب الاختيار مقيس تحت: العميل القديم ما بيكسرش عمل المستخدم عند القطع، وبيخسر سطر تدقيق واحد في صمت — والفترة الانتقالية كانت هتخلّي السحب بلا معنى لأن القديم بيفضل يكتب مباشرة.

**اللي بيحصل بالظبط لمستخدم على النسخة القديمة لحظة التطبيق (مقيس):**
1. نداء تحديث البروفايل كجلسة `authenticated` ⇒ **`UPDATE 0`** على البناء (سياسة RLS على `profiles` بتفلتر التحديث). ده سلوك قائم قبل v4 ومش من الترحيل.
2. نداء الكتابة في `activity_logs` ⇒ **`permission denied for table activity_logs`**.
3. العميل القديم **مش بيتحقق من خطأ الكتابة** (النداء `await` بدون فحص `error`)، فالشاشة بتفضل تقول «تم تحديث حالة الحساب».
**النتيجة، ووصف الخطر بحجمه:** المشكلة مش «سطر تدقيق ضايع». المشرف بيفتكر إن الحساب اتقفل وهو لسه **نشط** — والواجهة بتقول له إن العملية تمّت. ولو الحالة اتغيّرت من غير سطر تدقيق على هدف تاني، الفجوة أكبر: تغيير على حساب بلا أثر في سجل التدقيق. مفيش فقد لبيانات عمل بسبب v4 نفسه، لكن اللي بيضيع هو **الأثر** اللي بيعتمد عليه المشرف في تأكيد إن القفل حصل.

**الترتيب:**
1. **العميل أولًا:** يطلع بناء العميل اللي بينادي `admin_set_user_active`.
2. **بعده الترحيل** `20261226210000_security_v4_revoke_activity_logs_insert.sql`.
3. **سحب `anon`** في نفس الملف، ومالوش اعتماد على العميل؛ أي مسار غير مسجّل بيستخدم الواجهات هيتوقف لحظة التطبيق، ومفيش مسار من النوع ده في المستودع (القسم ٣).
4. **الرجوع:** ملاحظة تشغيلية منفصلة (`nazra-security-v4-rollback-note-2026-12-26.md`) فيها الـACL السابق بالحرف لكل كائن، وأمر الرجوع بيرجّعه هو — مش منحة واسعة.
5. **مع حزمة الحسابات:** مستقلة تمامًا — مفيش كائن مشترك، فأي ترتيب بينهم شغال.

---

## ٥) بنود مفتوحة

1. `pg_default_acl`: أربع صفوف لصلاحيات `postgres` الافتراضية بتمنح `authenticated` و`service_role` صلاحيات واسعة على أي جدول جديد — قرار مطلوب.
2. `REFERENCES` و`TRIGGER` على جدولي التدقيق بلا مستهلك — إبقاؤهما سهو معلن.
3. `ulo_write_admin[ALL]` سياسة ميتة للكتابة بعد السحب، و`TO public` — قرار تنظيف.
4. مستهلك خارجي محتمل لـ`anon` على المنشورة — غير مقيس.
5. C3 · C4 · C5 · E3 · E6 — خارج ما يمكن قياسه من غير قراءة على الهدف.
6. Instant cutover with the new client build. A stale client fails silently on the write and reports success, so the supervisor believes the account is locked while it is still active; a state change without an audit row is a wider gap than a missing row. The client diff adds error handling so a failure is surfaced, and re-reads the state from the server instead of claiming the state did not change. Guaranteed deployment ordering is not enforced by the migration.

---

## ٦) جسم `admin_set_user_active` والذرّية

الجسم الكامل مقيس من الكتالوج بـ`pg_get_functiondef` على البناء المحلي، ومرفق كملف مستقل (`admin_set_user_active.body.sql`):

```sql
CREATE OR REPLACE FUNCTION public.admin_set_user_active(_user_id uuid, _active boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_name text;
BEGIN
  IF NOT public.has_role(auth.uid(), 'admin'::app_role) THEN
    RAISE EXCEPTION 'forbidden: admin only';
  END IF;

  v_tenant := public.get_current_tenant();
  IF NOT EXISTS (
    SELECT 1 FROM public.user_tenants
    WHERE user_id = _user_id AND tenant_id = v_tenant
  ) THEN
    RAISE EXCEPTION 'user not in current tenant';
  END IF;

  IF _user_id = auth.uid() AND _active = false THEN
    RAISE EXCEPTION 'cannot deactivate yourself';
  END IF;

  UPDATE public.profiles
     SET is_active = _active, updated_at = now()
   WHERE id = _user_id
  RETURNING full_name INTO v_name;

  INSERT INTO public.activity_logs
    (user_id, action, entity_type, entity_id, entity_name, new_values, tenant_id)
  VALUES
    (auth.uid(),
     CASE WHEN _active THEN 'user_activated' ELSE 'user_deactivated' END,
     'user', _user_id, v_name,
     jsonb_build_object('is_active', _active),
     v_tenant);

  RETURN true;
END;
$function$
```

**التحديث والتدقيق في معاملة واحدة، ومقيس مش مستنتج:** مفيش `EXCEPTION` في الجسم (كل تكرارات `EXCEPTION` في النص هي `RAISE EXCEPTION`)، فالـ`UPDATE` والـ`INSERT` جوه نداء واحد. الاختبار: أُضيف قيد مؤقت على `activity_logs` يرفض `user_deactivated`، ثم نُودِيت الدالة على مستخدم نشط بـ`_active=false`:

| القياس | النتيجة |
|---|---|
| النداء والقيد مفعّل | `ERROR: new row for relation "activity_logs" violates check constraint` |
| `profiles.is_active` بعد النداء الفاشل | `true` (ما اتغيّرش) |
| صفوف `user_deactivated` بعد النداء الفاشل | `0` |
| النداء بعد رفع القيد | `rpc_return=true` |

يعني الفشل في سطر التدقيق بيرجّع الحالة كمان، ومفيش صف تدقيق بلا تغيير ولا تغيير بلا صف في نفس النداء.

**ثغرة صادقة في القيمة الراجعة (غير مقيسة، من النص):** `UPDATE ... RETURNING` لو ما لاقاش صف بيسيب `v_name` بلا قيمة، والدالة بتكمّل وتكتب صف تدقيق وبترجع `true`. المسار ده مسدود عمليًا بفحص العضوية في `user_tenants` فوق، لكن مش مضمون بقيد: صف عضوية بلا صف بروفايل هيرجع `true` بلا تغيير. مكتوب هنا كبند، مش كسلوك متحقَّق.

---

## ٧) جرد الكتّاب على جدولي التدقيق

مقيس من `pg_proc` (بحث في `prosrc` عن `insert into <table>`)، مش من قراءة كود ولا بحث نصّي في المستودع:

**`activity_logs` — ٦ دوال، كلها `SECURITY DEFINER`، المالك `postgres`:**

| الدالة | التوقيع |
|---|---|
| `admin_set_user_active` | `(_user_id uuid, _active boolean)` |
| `guard_invoice_self_approval` | `()` |
| `log_activity` | `()` |
| `log_bulk_operation` | `(_action text, _entity_type text, _entity_ids uuid[], _details jsonb)` |
| `save_role_section_permissions` | `(_role_id uuid, _changes jsonb)` |
| `save_user_permissions` | `(_user_id uuid, _changes jsonb)` |

**`audit_trail` — ٥ دوال، كلها `SECURITY DEFINER`، المالك `postgres`:**

| الدالة | التوقيع |
|---|---|
| `save_role_field_permissions` | `(_role_id uuid, _changes jsonb)` |
| `save_user_limits` | `(_user_id uuid, _limits jsonb)` |
| `save_user_permission_changes` | `(_user_id uuid, _sections jsonb, _items jsonb)` |
| `set_user_active` | `(_user_id uuid, _active boolean)` |
| `track_changes` | `()` |

**النتيجة على السحب:** مالك واحد لكل الكتّاب، وكلهم `DEFINER`، فسحب `INSERT` من `authenticated` ما بيقطعش أي كاتب. ملاحظة: `set_user_active` (بلا `admin_`) دالة قديمة على `audit_trail`، وهي مش مسار العميل الحالي؛ مش ملموسة بـv4 ومذكورة هنا لأنها جزء من الجرد.

---

## ٨) وسم حدث التدقيق — قائمة القرّاء

السؤال: هل تغيير الوسم بيخلّي قارئًا ما يشوفش الأحداث الجديدة بلا خطأ؟ **مقيس: لأ، مفيش قارئ بيفلتر بالوسم القديم.**

**في قاعدة البيانات:** ٠ دالة و٠ view فيها `user.lock` أو `user.unlock`. الوسم الجديد (`user_activated` / `user_deactivated`) موجود في دالة واحدة بس: `admin_set_user_active`.

**في العميل — كل قارئ لـ`activity_logs` ووسمه:**

| القارئ | بيقرا الوسم إزاي |
|---|---|
| `src/pages/admin/UserPermissionsPage.tsx:178` | `select('*')` آخر ٢٠ صف للعرض، مفيش فلتر على `action` |
| `src/lib/repositories/adminMetricsRepository.ts:88` | `q.eq("action", filters.action)` — فلتر من المستدعي، وقيمته الافتراضية `all` |
| `src/components/customers/tabs/CustomerTabActivity.tsx` | خريطة أيقونة ولون على أفعال عامة (`create`/`update`/`delete`/`payment`/`invoice`…)، وأي وسم مش في الخريطة بياخد أيقونة `Activity` الافتراضية، مفيش استثناء ولا إخفاء |
| `src/lib/repositories/activityLogsRepository.ts` · `employeeDetailsPage` · `supplierRelationsRepo` · `customerRelationsRepo` · `purchaseOrderRepository` · `salesOrderRepository` · `supplierQueryService` | بتقرا بالكيان (`entity_id`) أو بالجدول، مفيش فلتر على `action` |

**الوسم اللي بيتغيّر فعليًا:** العميل القديم كان بيكتب `user.lock` / `user.unlock`، والدالة بتكتب `user_activated` / `user_deactivated` من أول إنشائها (ترحيل `20260522145032`). يعني التغيير مش من v4، وv4 بس بيخلّي المسار يمر بالدالة. **الأثر الباقي:** صفوف قديمة بوسم وصفوف جديدة بوسم تاني لنفس الحدث، فأي فلتر يدوي بالوسم في شاشة النشاطات هيلاقي مفردتين. مفيش قارئ آلي بيتأثر.

---

## ٩) رسالة النجاح

الرسالة اتغيّرت من «تم تحديث حالة الحساب» (بتقول إن الحالة اتغيّرت) إلى **«تم تنفيذ طلب تغيير الحالة»** (بتقول إن النداء نجح). البديل التاني اللي كان مطروح، قراءة الحالة بعد النجاح، ما اتعملش: إعادة القراءة مربوطة بمسار الفشل، وتكرارها في مسار النجاح بيضيف نداءً لكل نقرة من غير ما يغيّر حقيقة إن الرسالة بتتكلم عن نتيجة النداء مش عن حالة مؤكَّدة.

الفرق في `/tmp/client-v4.diff` (٦٣ سطرًا): فحص `error`، فحص `data !== true`، وإعادة قراءة عند الفشل بفرعين.

---

## ١٠) بنود المراجعة العشرون — معلنة بالوسم

من مراجعة الحزمة الثابتة (`00-nazra-hardening-v4-review-2026-12-26-v2`): ٢٤ بندًا، ٤ مُصلَح، ١١ مفتوح، ٩ غير متحقق. الأربعة المُصلَحة (S1–S4) في القسم ٢. العشرون الباقية معلنة هنا بنص عنوانها من التقرير ووسمها، ومعاها ما اتقاس عليها في هذه الجولة:

### مفتوح (١١)

| البند | العنوان من التقرير | حالته الآن |
|---|---|---|
| S5 | وسم حدث التدقيق قد يكون تغيّر مع نقل الكتابة إلى السيرفر | **مقيس ومقفول**: ٠ قارئ بيفلتر بالوسم القديم، التفاصيل في القسم ٨. يفضل مفتوحًا كاختلاف مفردات بين الصفوف القديمة والجديدة |
| S8 | صلاحيتان بقيتا على الجدول بلا مستهلك | مفتوح: `REFERENCES` و`TRIGGER` اتسابوا على `activity_logs` و`audit_trail` بقرار معلن (القسم ٥ بند ٢) |
| S10 | سحب إذن الدور العام يسمّي دورًا واحدًا فقط | **مقيس**: `PUBLIC` على `activity_logs` = ٠ منح قبل وبعد، فالـ`REVOKE` من `authenticated` هو السحب الوحيد المطلوب. يفضل مفتوحًا لأن `pg_default_acl` بيمنح الأدوار عند إنشاء جدول جديد (القسم ٥ بند ١) |
| S12 | لا قراءة جديدة قبل رسالة النجاح | **اتغيّر التصميم**: الرسالة بقت «تم تنفيذ طلب تغيير الحالة» (القسم ٩) |
| S13 | مسار الفشل بفرعين، والحالات المطلوب فصلها ثلاث | مفتوح: العميل بيفصل فرعين (إعادة القراءة نجحت / فشلت)، والحالة التالتة (نجحت القراءة والصف لسه قديم) مش مفصولة |
| S14 | رسالة تقول «آخر حالة من السيرفر» بلا دليل عليها | **مشروطة**: الرسالة بتظهر بس لما `refetchQueries` ترجع نتائج بلا `error`، فالدليل هو نتيجة القراءة نفسها. لو القراءة رجعت نتائج فاضية، الكود بيقول «تعذّر التأكد» |
| S17 | النجاح مشروط بهوية القيمة الراجعة، فشل وهمي وصف مكرر | مفتوح: `data !== true` بيعتبر أي راجع غير `true` فشلًا. الدالة `RETURNS boolean` ومقيس `rpc_return=true`، فالشكل الحالي مطابق؛ لو الراجع اتغيّر لأي سبب هتظهر رسالة فشل وهمية |
| S19 | النشر لا ينهي الجلسات، نافذة مفتوحة الطول | مفتوح ومعلن: القطع فوري، ومدة بقاء الجلسة القديمة بتحددها المنصة، مش الترحيل |
| S20 | داخل النافذة: نجاح بلا صف تدقيق محتمل | مفتوح ومعلن: عميل قديم داخل النافذة بيكتب بلا فحص، فبيقول نجاح بلا صف تدقيق. القسم ٤ بيوصف الحالة بحجمها |
| S22 | الترتيب توصية في تعليق، لا قيد على الترحيل | مفتوح: الترتيب في هيدر الترحيل تعليقًا، مفيش قيد تقني بيمنع تطبيق الترحيل قبل العميل |
| S23 | لا كشف تعويضي بعد السحب | مفتوح: مفيش استعلام كشف بيرصد صفوف ناقصة أو محاولات كتابة مرفوضة بعد السحب |

### غير متحقق (٩)

| البند | العنوان من التقرير | حالته الآن |
|---|---|---|
| S6 | معاملة واحدة وقيمة راجعة صادقة، تحتاج جسم الدالة | **مقيس**: الجسم في القسم ٦، واختبار القيد أثبت رجوع الحالة مع فشل التدقيق. يفضل «غير متحقق» في جزء واحد فقط: مسار `UPDATE 0` بيرجع `true` |
| S7 | جرد الكتّاب: ست دوال ومالك واحد، إقرار الملف | **مقيس**: ٦ على `activity_logs` و٥ على `audit_trail`، كلها `DEFINER` ومالكها `postgres` (القسم ٧) |
| S9 | محتوى صف التدقيق بعد نقله إلى السيرفر | **مقيس**: `action=user_deactivated` · `entity_type=user` · `entity_name=Other` · `new_values={"is_active": false}` · `user_id` = المشرف |
| S11 | الحالة الفعلية للمنح على الواجهات التسعة | **مقيس على البناء**: بعد الترحيل `anon` = ٠ منح على التسعة (كان ٦٣: ٧ لكل view، مسجّلة بالحرف في ملاحظة الرجوع) |
| S15 | هل فشل الاستعلام يرفض الوعد؟ سلوك المكتبة | **مش مؤثر بعد التغيير**: الكود ما بقاش يعتمد على رمي الاستثناء، بيقرا `status` من نتائج `refetchQueries`. سلوك المكتبة نفسه مش متحقَّق بالتنفيذ على البناء |
| S16 | هل كان هناك استعلام نشط ليُعاد؟ | غير متحقق: `refetchQueries` بتعيد ما هو مسجَّل فقط، ولو مفيش استعلام مسجَّل بترجع مصفوفة فاضية والكود بيقول «تعذّر التأكد» |
| S18 | نجاح إعادة القراءة نفسه | غير متحقق على البناء: `admin_users_overview()` بيفشل محليًا (`column u.last_sign_in_at does not exist` لأن `auth.users` في البناء ٤ أعمدة)، فمسار إعادة القراءة ما اتجربش كامل |
| S21 | هل كان التغيير يقع أصلًا من العميل القديم؟ | غير متحقق: محتاج قياس على الهدف، مش على البناء |
| S24 | حجم النافذة: بيئات ونسخ محمّلة ومدة بقاء | غير متحقق: عدد البيئات ونسخ العميل المحمّلة ومدة الجلسة كلها خارج البناء المحلي |

**العدّ:** ٢٤ = ٤ مُصلَح + ١١ مفتوح + ٩ غير متحقق، مطابق لخريطة التقرير. من العشرين، ثمانية اتقاسوا أو اتغيّروا في هذه الجولة (S5 · S6 · S7 · S9 · S10 · S11 · S12 · S14)، والباقي معلن بحالته.
