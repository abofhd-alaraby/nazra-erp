# تطبيق قرار المصروف: ترتيب وخطوات تحقق

مرجع: `20270101120000_expense_decision_actor_audit.sql` و`20270101130100_expense_decision_guard_hardening.sql`
و`20270101140000_expense_decision_effect_site.sql` و`20270101150000_expense_decision_eligibility_everywhere.sql` و`20270101160000_expense_decision_import_delete_loud.sql` و`20270101170000_expense_decision_attempt_id.sql` و`20270101180000_expense_decision_single_path.sql` و`20270101190000_expense_decision_column_privileges.sql` و`20270101200000_expense_decision_grants_and_loader.sql`
و`20270101210000_expense_decision_entrypoints_and_effects.sql`
و`20270101230000_expense_decision_paths_and_integrity.sql`
و`supabase/functions/approve-expense/index.ts`.

## الترتيب الإلزامي

1. **الترحيل أولًا، الدالة بعده.** طبّق `20270101120000` ثم `20270101130100` ثم `20270101140000` ثم `20270101150000` ثم `20270101160000` ثم `20270101170000` ثم `20270101180000` ثم `20270101190000` ثم `20270101200000` ثم `20270101210000` ثم `20270101230000`، وبعدها انشر `approve-expense`.
   لو الدالة اتنشرت الأول، هتنادي `decide_expense` و`assert_expense_repair_allowed` مش موجودين → كل قرار بيرجّع فشل.
   الترحيلات آمنة على الدالة القديمة: بتضيف دوال وترجر، ومابتغيّرش سلوك `approve-expense` القديم.
2. **اتأكد إن الترحيلات نزلت فعلًا** قبل النشر:
   `select proname from pg_proc where proname in ('decide_expense','repair_expense_posting','expense_decision_permitted','expense_self_decision_allowed');` → أربعة صفوف، و`assert_expense_repair_allowed` **مش موجودة** (اتشالت في `20270101140000`).
3. **حضور الكائنات الفعلية على القاعدة** (مش افتراض):
   - الترجرات: `trg_expense_decision_guard` و`trg_sync_expense_cash_movement` و`audit_expenses` و`audit_track_changes` على `public.expenses`، وكلها `tgenabled = 'O'`:
     `select tgname, tgenabled from pg_trigger where tgrelid='public.expenses'::regclass and not tgisinternal;`
   - الفهرس `ux_cash_transactions_expense_reference` موجود (حركة واحدة لكل مصروف).
   - السياسات الفعلية على `expenses` (admin/accountant `FOR ALL`) — الترحيل مابيغيّرهاش؛ الحارس بيفرض القاعدة فوقيها.
   - المنح الفعلية على الأعمدة: `select column_name, api_can_update, api_can_insert from public.expense_decision_grant_audit where api_can_update or api_can_insert;` → **مافيش أي عمود قرار في النتيجة**.
   - **مسار الـCI الحالي:** `Build from scratch` → `Migration versions are unique` → `Local Supabase config` → `Start local Supabase` → `Build the database from this commit's migrations` → `Tenant write guard coverage` → **`Expense decision gate`** (بيطبع `STAGE build` من نتيجة خطوة البناء نفسها، وبعدها `STAGE privileges` و`STAGE behavioural`) → `Stop local Supabase` → `No gate may be skipped`. **`STAGE privileges: NOT RUN` مش مخالفة مؤكدة** — معناها إن الفحص ماشتغلش، والخطوة بتفشل بـ`exit 2`.
   - **تشغيلات الـCI الموثقة:** [`53130449517`](https://github.com/abofhd-alaraby/nazra-erp/actions/runs/53130449517) على `08fee3ec` — `tenants.slug` · [`53131705779`](https://github.com/abofhd-alaraby/nazra-erp/actions/runs/53131705779) على `c66e8183` — `user_tenants_user_id_fkey` · [`53132870601`](https://github.com/abofhd-alaraby/nazra-erp/actions/runs/53132870601) على `217d5fbc` — `CUSTOM_ROLE_REQUIRED`. مفيش نسبة لتشغيل مش مثبت بالـID والـSHA.
   - **الـfixture بقى متولّد من السكيما:** `pg_temp.fixture_insert(schema, table, values)` بيقرا `information_schema` وبيملا كل عمود `NOT NULL` بلا default حسب نوعه، وبيطبع `FIXTURE <schema>.<table>: generated <columns>`. أي نوع مش قادر يولّده بيرمي `FIXTURE_UNSUPPORTED` باسم الجدول والعمود. **وأعمدة الـFK مش بتتولّد بالنوع:** لو مفيش قيمة صريحة، المولّد بياخد الجدول الأب لو عنده **صف واحد بس** ويقول ده في `FIXTURE ...: <col> taken from the only row in <parent>`، وإلا بيرمي **`FIXTURE_FK_UNRESOLVED`** باسم العمود والجدول الأب وعدد صفوفه. **مفيش uuid عشوائي في عمود FK.** **التلات أعطال اللي فاتوا كانوا نفس النمط:** هارنس محلي مبني بإيد مقابل سكيما حقيقية بقيود أكتر.
   - **البوابة اللي بتتشغّل:** `psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/expense_decision_gate.sql` — بتقرأ الكتالوج الحقيقي وتفشل لو فيه منحة بتخلي `anon`/`authenticated` يكتبوا قرار. أو الاتنين مع بعض: `DB_URL=... sh supabase/tests/run_expense_decision_checks.sh`. **مربوطة بـCI:** `.github/workflows/db-gates.yml` بيشغّل `run_expense_decision_checks.sh` في خطوة «Expense decision gate»، وخطوة «No gate may be skipped» بتفشل التشغيل لو الخطوة دي مانجحتش. CI أخضر قبل كده مكانش دليل؛ من بعد الخطوة دي بقى فيه خطوة بتفشل.
   - **الكتالوج بيغطي كائنات محددة مش كل حاجة:** الجداول `expenses, cash_transactions, journals, journal_entries, activity_logs, audit_trail` والدوال `decide_expense, import_decided_expense, expense_effect_sync, repair_expense_posting, create_journal_for_expense`. أي كائن تاني خارج القايمة دي **مش مغطى**، و**غياب صف مش نفي صلاحية**، و**تعريف RLS مش قياس نفاذ**.
   - `expense_decision_integrity_audit` **تقرير مش بوابة**: لكل مصروف متقرر — فيه حركة؟ المبلغ والدرج مطابقين؟ فيه قيد؟ اتقرر بلا فاعل أو بلا attempt؟ اتلمس بعد القرار (`updated_at > decision_at` — **إشارة مش دليل**). صفوف فيه متوقعة: القيد في الشجرة دي بيتكتب من خطوة الإصلاح في الـEdge Function ومن `expense_effect_sync`، **مش من `decide_expense` نفسها**.
     **التصنيف:** `violation` لو الأثر موجود ومختلف أو حركة نقدية معتمدة ناقصة · `unknown` لو مفيش تعارض بس المصدر ناقص (مفيش قيد، أو مفيش فاعل مسجّل، أو مفيش attempt) · `ok` غير كده. **`unknown` مش «سليم»**، و**اكتمال صف القرار مش دليل على اكتمال الأثر**. و`touched_after_decision` **إشارة مش دليل**.
   - **وحدة القيد مش صحة القيد.** الفهرس الفريد بيضمن **صف واحد**، مش إن الحسابات صح ولا السطور ولا الرصيد. والكاتبان **بيختاروا الحساب بقواعد مختلفة**: `create_journal_for_expense` بيمشي على `posting_account_map`، ومسار الإصلاح بينشر أكواد حسابات عبر `post_document_atomic`. عشان كده `expense_effect_sync` بقى **يتحقق من القيد الموجود** (الإجمالي مقابل مبلغ الصف) و**يفشل بـ`JOURNAL_MISMATCH`** لو اختلف، بدل ما يرجّعه كأنه صح. توحيد قواعد اختيار الحساب بين الكاتبين **مش معمول** — بند مفتوح.
- **`pin_cash_register_balance` ليه تعريف أقدم بنفس الاسم وبشرط مختلف.** الترحيل الشرطي (`IF NOT EXISTS`) **مش إثبات** إنه استبدل التعريف القديم على قاعدة الهدف، وأثر أي تكرار سابق على الرصيد **غير متحقق**. الاتنين مكتوبين هنا كغير متحققين، مش كمتغطيين.
- **الكاتبان ليهم ضابط مشترك:** فهرس فريد على `journals(source_type, source_id)` للمصروفات، وفهرس فريد على `cash_transactions(reference_type, reference_id)`. التاني بيفشل بدل ما يكتب نسخة تانية، و`repair_expense_posting` بقى idempotent (بيرجّع القيد الموجود). الاختبار ٤٨ بيشغّل الاتنين على نفس الصف **بالتبادل في جلسة واحدة** ويأكد قيد واحد وحركة واحدة. **ده اختبار تعاقب مش تزامن:** مابيشغّلش جلستين في نفس اللحظة، فمابيثبتش إيه اللي بيحصل في سباق حقيقي — اللي بيثبته إن الكاتب التاني بيرجّع قيد الأول بدل ما يكتب واحد تاني. **لو فيه تكرار موجود قبل التطبيق، الميجريشن بيفشل** — والاستعلامات اللي بتكشفه مكتوبة في الملف.
   - `expense_decision_security_audit`: `select * from public.expense_decision_security_audit where role_name in ('anon','authenticated');` → **صفر صفوف**. بيرصد منح الأعمدة، ومنح الجدول (صف بـ`column_name` فاضي)، ومنح الدوال، ومصدر كل منحة (`PUBLIC` / جدول / عمود / موروث).
   - `expense_privilege_audit`: نفس البيانات لكل الأدوار، وفيها `effective` و`granted_to` عشان تشوف المنحة الموروثة.
   - `expense_rls_audit`: سياسات RLS على `expenses` — بتدي صفوف، مش أعمدة.
   - `expense_decision_grant_audit` **view عادية** (مش دالة، مفيش تنفيذ كود)، قراءتها ممنوحة لـ`authenticated` و`service_role` ومسحوبة من `anon`. بتعرض أسماء أعمدة و`true/false` بس — مفيش بيانات.
   - `service_role` فقط على `decide_expense` و`repair_expense_posting` و`import_decided_expense`:
     `select has_function_privilege('authenticated','public.decide_expense(uuid,text,uuid,uuid,text)','EXECUTE');` → false.
4. **شغّل ملف الاختبار** بعد الترحيل وقبل النشر، على قاعدة مبنية من الترحيلات:
   `psql "$DB_URL" -f supabase/tests/test_expense_decision_actor.sql`
   لازم يطلع **47 سطر `PASS`** (٤٧ بلوك `DO` في ملف الاختبار + بلوك واحد في بوابة الصلاحيات = **٤٨ بلوك**، و**٢٥ موضع عدّ** `select count(*)`) وآخره `ALL TESTS PASSED`. الملف بيلف كله في `BEGIN … ROLLBACK` فمايكتبش حاجة.
   تغطيته (47 بلوك + بوابة): نسبة الفعل في الجدولين · منع المُنشئ اعتمادًا ورفضًا · استثناء مدير الشركة ·
   **مدير شركة تانية مرفوض** · الكتابة المباشرة من جلسة عميل · استكمال الترحيل (فحص + ترحيل في معاملة واحدة) ·
   صف `audit_trail` ناقص · **حركة نقدية ناقصة** · **مصروف نقدي بلا صندوق (المسارين)** ·
   **صاحب القرار الأصلي بعد تغيير القرار** · **الإنشاء بحالة قرار مرفوض** · **حقول القرار مش بتتاخد من البيان** ·
   **مطابقة الحركة للصندوق/المبلغ/النوع + موازنة رصيد الصندوق** · **الصفوف القديمة (original_decision_by = NULL)** ·
   **صلاحية الأعمدة على دور الـAPI** · **التحميل من دور السيرفر بس** · **ربط المحاولة بالتدقيق والحركة** ·
   **نسبة صف القيد في مسار الاستكمال**.
   **بوابة `db-gates` مش بتشغّل الملف ده** — تشغيله خطوة يدوية، والبوابة بتغطي بناء القاعدة و`check-tenant-guard.mjs` بس.
   بوابة `db-gates` الحالية بتبني القاعدة وتشغّل `check-tenant-guard.mjs` — **مش بتشغّل ملف الاختبار ده**، فتشغيله خطوة يدوية.
5. **احصر الحالات القديمة قبل النشر**: كل مصروف `status='approved'` ومعاه `register_id` ومالوش صف في `cash_transactions`:
   ```sql
   select e.id, e.expense_number, e.amount, e.register_id, e.approved_by, e.created_at
     from public.expenses e
    where e.status = 'approved'
      and e.register_id is not null
      and not exists (select 1 from public.cash_transactions ct
                       where ct.reference_type = 'expense' and ct.reference_id = e.id)
    order by e.created_at desc;
   ```
   دي حالات اتعمدت قبل وجود المحفز أو وقت كان معطّل. **مش بيتصلحوا تلقائيًا** بالترحيل: القرار يحتاج كتابة حركة
   (`insert into cash_transactions …`) لكل صف، وده تغيير بيانات مش بيتعمل هنا. الحصر الأول، وبعدين قرار.
6. **بعد النشر**: قرار واحد حقيقي (رفض) من الشاشة، وبعده:
   ```sql
   select user_id, action, created_at from public.activity_logs
    where entity_type='expenses' and entity_id = '<expense-id>' order by created_at desc limit 3;
   select user_id, operation, created_at from public.audit_trail
    where table_name='expenses' and record_id = '<expense-id>' order by created_at desc limit 3;
   ```
   لازم الصف الأخير في الاتنين يكون نفس المستخدم اللي ضغط، مش `00000000-0000-0000-0000-000000000000` ولا `NULL`.

## ملاحظات
- `expenses.approve` (مفتاح الصلاحية في `approve_expense_posted`) **بره النطاق**: قرار متاخد إنه يتسيب زي ما هو.
- **المسارين مختلفين، وده الوصف الوحيد المعتمد:** الاعتماد العادي = قرار + حركة نقدية + صفّي تدقيق في **معاملة واحدة**،
  و**GL في طلب ومعاملة تانية** (`post_document_atomic`). الاستكمال = **فحص + ترحيل في معاملة واحدة**
  (`repair_expense_posting`).
- **الحالات القديمة:** الصفوف المعتمدة قبل الترحيل اتملت `decision_by` من `approved_by`، و`original_decision_by`
  **فضل NULL** لأن صاحب القرار الأصلي مش مسجل ومش بيتخمّن.

## ما لا يثبته هذا الملف
**الأعداد من المصدر، بطريقة العدّ:**
| البند | العدد | طريقة العدّ |
|---|---|---|
| كتل `DO` في ملف الاختبار | ٤٧ | `grep -cF 'DO $$'` |
| كتل `DO` في بوابة الصلاحيات | ١ | نفس الأمر على الملف |
| إعلانات `PASS` في ملف الاختبار | ٤٧ | `grep -c "RAISE NOTICE 'PASS"` |
| إعلانات `PASS` في الملفين | ٤٨ | نفس الأمر على الملفين |
| مواضع `select count(*)` في الاختبار | ٢٥ | `grep -c "SELECT count(\*)"` |
| مواضع `select count(*)` في الملفين | ٢٦ | نفس الأمر على الملفين |
| قواعد سلوكية مستقلة (تقدير) | ~٢٢ | تجميع يدوي للتكرار المقصود |

دي **أعداد بنيوية، مش نجاحات مستقلة**، والنجاح المحلي **إفادة فريق** على PG16 محلي — مش قياس مستقل ومش على المنشورة.
- **السبب الجذري لفشل البناء على `d0846f88` مثبت من لوج الـjob (`164503348079`: `schema "private" does not exist`)، لكن اختيار شكل الـcheckout (شجرة ناقصة) وسببها مش مثبتين.**
- **معرّف المحاولة بقى على صفوف التدقيق كمان** (`activity_logs.correlation_id` و`audit_trail.attempt_id`)، و`decide_expense` بيتحقق بيهم مش بالوقت.
- **الاختبار ٢٨ بيثبت إن الصلاحية مسحوبة، مش إن PostgREST بيمرر نفس الدور:** الاختبار بيعمل `SET LOCAL ROLE authenticated` بنفسه؛ إن الـAPI بيوصل بنفس الدور ده مفترض من إعداد Supabase، مش مقاس هنا.
- **الضابط هو منحة `EXECUTE` على `import_decided_expense` لـ`service_role` بس. مفيش فحص claims — القيمة بيعلنها الاتصال، ومش دليل هوية.** نفس المنطق على `app.import`: أي دور يقدر يحطها، فهي **مش ضابط**؛ الضابط إن `authenticated` مش قادر يكتب `status` أصلًا (لا INSERT ولا UPDATE)، فالفرع ده مش بيوصله.
- **`description` و`receipt_url` وصفيين مش ماليين.** الاختبار ٤٤ بيثبت حاجات وبيسيب حاجات، والفرق مكتوب:
  | بيتأكد منه الاختبار ٤٤ (مقيس) | مش بيتأكد منه (مكتوب في الاختبار كتأكيد نصي أو مش موجود) |
  |---|---|
  | نفس `journal id` فضل موجود بعد التعديل | محتوى سطر سجل النشاط |
  | عدد الحركات النقدية ما اتغيّرش | الفاعل المسجّل في السطر |
  | مبلغ الحركة ما اتغيّرش | إجماليات القيد |
  | عدد القيود ما اتغيّرش | سطور القيد |
  | سجل النشاط زاد سطر واحد | صحة أي بند محاسبي |
- **التفويض على المسارات مش مثبت بالتنفيذ على كل مسار:** الاختبارات بتثبت القيد على update/insert/delete/loader/decide، لكن **ربط الفاعل المعلن بجلسة موثوقة مش مثبت على المسارات دي** — `private.audit_actor()` بيقرا `app.actor_id` أو الـJWT، واللي بيثبت إن الفاعل ده من جلسة موثوقة هو الـEdge Function، مش اختبار في القاعدة.
- **كل مسارات الكتابة بتعدّي على نفس القيد على مستوى القاعدة:** update/insert/delete، من العميل أو من المالك أو من الدوال — الاختبار ٤٢ بيمشي على كل واحدة. **الحصر في مدخل واحد مثبت بالصلاحية + الحارس، مش بإن العلامة `app.decision_path` حصرية:** أي دور يقدر يحط GUC، لكن دور الـAPI مايقدرش يوصل للعمود أصلًا (الاختبار ٤٣).
- **غياب صف في عرض الصلاحيات مش إثبات إن المنحة مش موجودة:** superuser بيتخطى كل الفحوص، والملكية مش صف ACL عادي. وتعريف RLS في العرض **مش إثبات إنها نافذة** — ممكن RLS تكون مقفولة، والمالك بيتخطاها.
- **التراجع عن الميجريشن مش بيرجّع الحالة:** بيمسح العروض والفحوص، ومابيرجّعش الدالة المحذوفة ولا المنح ولا الصفوف.
- **مسار التصحيح غير موجود:** الصف المتقرر **متجمّد** (amount, payment_method, register_id, expense_date, supplier_id, category_id, tenant_id, expense_number, created_by). مفيش دالة عكس قرار في الشجرة، فتصحيح مصروف متقرر **مش ممكن غير يدويًا** حاليًا — الرفض صريح، مش صامت، لكن ده **عيب مسجّل** مش حل.
- **`expense_effect_sync` بيمزامن الحركة النقدية والقيد، مش بيتحقق من صحة القيد نفسه:** القيد بيتبني من `create_journal_for_expense` الموجودة، وأي خطأ في حساباتها أو في فترة مالية مقفولة بيظهر كخطأ صريح مش كتصحيح.
- **ضوابط الأهلية/الشركة/النقدي ونسبة صاحب القرار التاريخي مش مكفولة في مسار التحميل:** الدالة بتتحقق من الشركة والفاعل والحالة بس؛ مفيش فحص أهلية قرار ولا حركة نقدية ولا قاعدة القرار الذاتي لصف محمّل.
- **ربط صفّي التدقيق والحركة بالـattempt مثبت في القرار المحروس بس** (`decide_expense`) — **مش في قيد GL ولا في التحميل**؛ الصف المحمّل ممكن يوجد **بلا صف تدقيق يقابله** لأن الحارس بيرجع قبل ما يلمس أي حاجة تدقيق.
- **قياس صفوف القيد** اتعمل على `post_document_atomic` **بديل (stub)** بيكتب في `journals`، مش على دالة الترحيل الحقيقية.
- **قياس القاعدة المنشورة غير موجود:** كل الأرقام هنا من Postgres 16 محلي بكائنات مطابقة، مش من القاعدة المنشورة.
- **مفيش تشغيل حقيقي للشاشة** في هذه الجولة: مسار الـEdge والواجهة متحققين بالكود والاختبارات الوحدوية، مش بتجربة مستخدم.

## الضوابط على مستوى القاعدة
- **أعمدة القرار مش قابلة للكتابة من `anon`/`authenticated`** (`20270101190000`): الضابط صلاحية، مش علامة.
- **`app.decision_path`** بتتحط في `decide_expense()` بس وبتتستهلك مرة واحدة؛ لكن **`set_config` متاحة لـPUBLIC**، فالعلامة وحدها مش ضابط — الضابط هو الصلاحية على الأعمدة.
- **تحميل صف معتمد** مسموح عن طريق `public.import_decided_expense()` بس، وهي مفتوحة لـ`service_role`؛ أو من اتصال إداري مباشر (owner الجدول).
