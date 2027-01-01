# ملحق ٢ · دفعة تانية جاهزة: ١٢ دالة كتابة متاحة للمستخدم بلا بوابة صلاحية

**القياس (بناء نضيف + الحزم الست مطبقة):** ٣٦ دالة `SECURITY DEFINER` بتكتب ومتاحة لـ`authenticated`؛ **١٢ منهم** جسمها مفيهوش أي نداء بوابة (`check_section_permission` · `check_permission_item` · `has_role` · `is_platform_admin`).

| # | الدالة | شركة | هوية | الخطورة | الحزمة المقترحة |
|---|---|---|---|---|---|
| ١ | `post_document_atomic` | ✓ | ✓ | **عالية** — الترحيل المحاسبي | بوابة صلاحية قسم جوّه الدالة (النداء الحالي من الواجهة بصلاحية؛ القاعدة مش بتفحص) |
| ٢ | `request_period_reopen` | ✓ | ✓ | **عالية** — إعادة فتح فترة مقفولة | `check_permission_item('accounting.period_reopen')` + منع طالب = معتمد |
| ٣ | `resolve_period_reopen` | ✓ | ✓ | **عالية** — قرار إعادة الفتح | صلاحية محاسبية + فصل مهام (المعتمد ≠ الطالب) |
| ٤ | `confirm_credit_note` | ✓ | ✓ | **عالية** — إشعار دائن | صلاحية `invoices.edit` + فترة مفتوحة |
| ٥ | `cancel_credit_note` | ✓ | ✓ | **عالية** | صلاحية `invoices.delete` |
| ٦ | `merge_customers_atomic` | ✓ | ✗ | متوسطة — دمج عملاء | محروس بسياق الشركة فعليًا (`get_current_tenant` بترمي) — الإصلاح تجميلي: بوابة صريحة |
| ٧ | `ensure_logistics_posting_accounts` | ✓ | ✓ | متوسطة | صلاحية إعدادات |
| ٨ | `check_rate_limit` | ✗ | ✓ | **اتصلحت في W2-05** | — |
| ٩ | `next_doc_number` | ✓ | ✓ | متوسطة — استهلاك أرقام مستندات (حادثة مسجّلة ٦ ديسمبر) | حارس على استدعاء العميل المباشر فقط، مش على المشغّلات |
| ١٠ | `create_tenant_notification` | ✓ | ✓ | منخفضة | صلاحية `settings.edit` |
| ١١ | `log_bulk_operation` | ✓ | ✓ | منخفضة | تسجيل فقط |
| ١٢ | `nz_app_record_denial` | ✓ | ✓ | منخفضة | تسجيل فقط |

**ليه ماتعملوش دلوقتي:** إضافة بوابة لكل واحدة = إعادة كتابة جسمها بالكامل من نسخة المستودع، وده بيرجّع نسخة المستودع فوق أي إصلاح حيّ على نفس الدالة (المنشورة فيها ٣٥ دالة أحدث من `main`). الحزمة دي محتاجة الأول مطابقة انحراف المستودع/المنشورة، وبعدها تتكتب بجسم المنشورة نفسه.

**الترتيب المقترح:** ١–٥ (فلوس) → ٩ → ٧ → ٦ → ١٠–١٢.

- **تقاعد جداول لقطات الموجة ٢:** بعد قبول الموجة على المنشورة وقفل نافذة التراجع، ترحيل واحد `drop table private.w2_definition_snapshot, private.w2_acl_snapshot, private.w2_grant_snapshot, private.w2_object_snapshot, private.w2_policy_snapshot, private.w2_revoke_decisions;`
- **`has_role(uuid, app_role)`:** حراسة مباشرة بقاعدة الإفصاح — مشروطة بمسار داخلي مسموح، لأن ٧ مواضع داخلية بتناديها بمستخدم غير المستدعي (المقيس: صفر سياسة بتناديها بغير `auth.uid()`).
- **إعادة قياس توافق `supabase db push`** على الرأس النهائي في بيئة فيها الـCLI.


## مسجّل من مراجعة #96 (بند ٦) — مسارات قراءة المخزون المنخفض

**١) عدم تطابق حدّ المخزون المنخفض بين العدّاد والقايمة.**
- القايمة: `HAVING COALESCE(SUM(ps.quantity),0) <= p.min_stock` — `supabase/migrations/20260513235750_3b1b20d3-067a-4e53-b2a9-efd5fe355177.sql:14`
- الشارة: `) < p.min_stock` — `supabase/migrations/20261228182000_h15_quote_counters.sql:27`
- الأثر: منتج مخزونه **بالظبط** عند الحد الأدنى بيظهر في القايمة ومش بيتعدّ في الشارة.
- كمان: القايمة `LIMIT 500` والعدّاد غير محدود — فوق ٥٠٠ منتج الشارة أكبر من طول القايمة.
- **الحكم:** عيب عرض مش أمني، سطر واحد، **برّه حزمة الموجة ٢**.

**٢) `public.ops_check()` — حارس هوية ميّت.** اتضم للموجة ٢ كـW2-07 (نفس صنف «دوال بتتخطى فحص الهوية»):
`if current_user = 'authenticated' and (auth.uid() is null or not has_role(...))` — جوّه دالة `SECURITY DEFINER` الـ`current_user` هو مالك الدالة، فالشرط عمره ما يتحقق. مقاس: أدمن وسيلز بيرجّعوا نفس الرد، أي مستخدم مسجّل بياخد عدادات تشغيلية على كل الشركات. الإصلاح: `auth.uid() is not null and not has_role(auth.uid(),'admin')`.
**جرد النمط:** `grep -rn "current_user" supabase/migrations/*.sql | grep -icE "authenticated|anon|service_role"` = **١** (الملف `20261228193000_h22_ops_alerts.sql:81`). الموضعان الآخران لـ`current_user` في القاعدة (`private.doc_write_guard`، `private.assert_invoice_approved_posted`) بيستخدموه **للتسجيل** مش كحارس، ومش متاحين للمستخدم.
