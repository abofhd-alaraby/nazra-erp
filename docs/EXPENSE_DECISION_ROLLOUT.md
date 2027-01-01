# تطبيق قرار المصروف: ترتيب وخطوات تحقق

مرجع: `20270101120000_expense_decision_actor_audit.sql` و`20270101130000_expense_decision_guard_hardening.sql`
و`20270101140000_expense_decision_effect_site.sql` و`20270101150000_expense_decision_eligibility_everywhere.sql`
و`supabase/functions/approve-expense/index.ts`.

## الترتيب الإلزامي

1. **الترحيل أولًا، الدالة بعده.** طبّق `20270101120000` ثم `20270101130000` ثم `20270101140000` ثم `20270101150000`، وبعدها انشر `approve-expense`.
   لو الدالة اتنشرت الأول، هتنادي `decide_expense` و`assert_expense_repair_allowed` مش موجودين → كل قرار بيرجّع فشل.
   الترحيلات آمنة على الدالة القديمة: بتضيف دوال وترجر، ومابتغيّرش سلوك `approve-expense` القديم.
2. **اتأكد إن الترحيلات نزلت فعلًا** قبل النشر:
   `select proname from pg_proc where proname in ('decide_expense','repair_expense_posting','expense_decision_permitted','expense_self_decision_allowed');` → أربعة صفوف، و`assert_expense_repair_allowed` **مش موجودة** (اتشالت في `20270101140000`).
3. **حضور الكائنات الفعلية على القاعدة** (مش افتراض):
   - الترجرات: `trg_expense_decision_guard` و`trg_sync_expense_cash_movement` و`audit_expenses` و`audit_track_changes` على `public.expenses`، وكلها `tgenabled = 'O'`:
     `select tgname, tgenabled from pg_trigger where tgrelid='public.expenses'::regclass and not tgisinternal;`
   - الفهرس `ux_cash_transactions_expense_reference` موجود (حركة واحدة لكل مصروف).
   - السياسات الفعلية على `expenses` (admin/accountant `FOR ALL`) — الترحيل مابيغيّرهاش؛ الحارس بيفرض القاعدة فوقيها.
   - `service_role` فقط على `decide_expense` و`repair_expense_posting`:
     `select has_function_privilege('authenticated','public.decide_expense(uuid,text,uuid,uuid,text)','EXECUTE');` → false.
4. **شغّل ملف الاختبار** بعد الترحيل وقبل النشر، على قاعدة مبنية من الترحيلات:
   `psql "$DB_URL" -f supabase/tests/test_expense_decision_actor.sql`
   لازم يطلع 21 سطر `PASS` وآخره `ALL TESTS PASSED`. الملف بيلف كله في `BEGIN … ROLLBACK` فمايكتبش حاجة.
   تغطيته (21 مجموعة): نسبة الفعل في الجدولين · منع المُنشئ اعتمادًا ورفضًا · استثناء مدير الشركة ·
   **مدير شركة تانية مرفوض** · الكتابة المباشرة من جلسة عميل · استكمال الترحيل (فحص + ترحيل في معاملة واحدة) ·
   صف `audit_trail` ناقص · **حركة نقدية ناقصة** · **مصروف نقدي بلا صندوق (المسارين)** ·
   **صاحب القرار الأصلي بعد تغيير القرار** · **الإنشاء بحالة قرار مرفوض** · **حقول القرار مش بتتاخد من البيان** ·
   **مطابقة الحركة للصندوق/المبلغ/النوع + موازنة رصيد الصندوق** · **الصفوف القديمة (original_decision_by = NULL)**.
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
- **المسارين مختلفين:** الاعتماد العادي = قرار + حركة + تدقيق في معاملة، وGL في طلب ومعاملة تانية.
  الاستكمال = فحص + ترحيل في معاملة واحدة (`repair_expense_posting`). راجع `docs/Q1_SECURITY_DOCUMENTATION.md`.
- **الحالات القديمة:** الصفوف المعتمدة قبل الترحيل اتملت `decision_by` من `approved_by`، و`original_decision_by`
  **فضل NULL** لأن صاحب القرار الأصلي مش مسجل ومش بيتخمّن.
