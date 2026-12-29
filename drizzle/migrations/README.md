# drizzle/migrations — مسار تاريخي، مش مسار تنفيذ

**الملفات في المجلد ده لا تُنفَّذ.** لا `drizzle-kit` ولا أي رانر بيقراها على القاعدة المنشورة.

- الترحيلات الحقيقية بتتنفّذ من **`supabase/migrations/`**.
- مفيش أي أثر لهذه السلسلة على القاعدة: لا schema اسمه `drizzle`، ولا جدول bookkeeping،
  ولا اسم ملف من هنا في `public.migration_log`.
- التعريفات المعتمدة للدوال اللي بتشبه اللي هنا (مثل `restore_table_contract` /
  `restore_reference_contract` / `prevent_tenant_reassignment`) **هتكون** في
  `supabase/migrations/20261229120000_restore_contracts_and_tenant_guard.sql` **بعد نزول الحزمة**.
  **النهاردة الدوال دي مش موجودة على المنشورة** (صفر صف في `pg_proc`) — الحزمة لسه للمراجعة.
- `0012_secure_supplier_payments_and_restore_authority.sql` **تاريخي**، ومينفعش يتنفّذ كما هو
  (بيعمل REVOKE على دالة غير موجودة، وبيعيد تعريف `record_supplier_payment` بتوقيع مختلف
  عن الحيّة). متبنيش عليه.

## 0012 — مُستبدل
`0012_secure_supplier_payments_and_restore_authority.sql` **مُستبدل** بـ
`supabase/migrations/20261229120000_restore_contracts_and_tenant_guard.sql`.
النسخة اللي فيه من `prevent_tenant_reassignment()` بتمنع **كل** تغيير على `tenant_id` — بما فيه التعبئة
(`NULL → قيمة`) — وده بيكسر `supabase/repairs/fix_seed.sql`. **متستخدمهاش ومتحييش المسار ده.**

الملفات هنا محفوظة كتاريخ للقرارات، مش كمسار تنفيذ.
