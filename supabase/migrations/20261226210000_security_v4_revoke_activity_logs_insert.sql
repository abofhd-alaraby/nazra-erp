-- 20261226210000_security_v4_revoke_activity_logs_insert.sql
--
-- حزمة التقوية v4 — بند ١ و بند ٢.
--
-- المقيس قبل الترحيل:
--   · activity_logs ACL = {postgres=arwdDxt, authenticated=arxt, service_role=arwdDxt}
--     يعني authenticated عنده INSERT مباشر على جدول التدقيق.
--   · كل الدوال الستة اللي بتكتب في activity_logs SECURITY DEFINER ومملوكة لـpostgres:
--     log_activity · log_bulk_operation · admin_set_user_active · save_user_permissions ·
--     save_role_section_permissions · guard_invoice_self_approval — فسحب INSERT من authenticated
--     مش بيقطع أي تريجر ولا أي دالة.
--   · كل نداءات العميل على activity_logs قراءة ما عدا موضع كتابة واحد:
--     src/pages/admin/UserPermissionsPage.tsx (toggleActive) — وده بقى بينادي admin_set_user_active
--     اللي بيعمل التحديث والتسجيل في نفس الدالة.
--   · anon عنده ٦٣ إذنًا على ٩ views في public (سبعة أذونات لكل view).
--
-- التغيير:
--   ١) سحب INSERT على activity_logs من authenticated (SELECT و REFERENCES و TRIGGER بتفضل).
--   ٢) سحب كل الأذونات من anon على الـ٩ views.
--
-- ترتيب النشر: السحب بيتمشي بعد ما يطلع بناء العميل اللي بيستخدم admin_set_user_active،
-- لأن العميل القديم بيكتب في activity_logs مباشرة، وساعتها الكتابة هتُرفض.
--
-- الذرّية (مقيسة): admin_set_user_active بتعمل UPDATE profiles و INSERT activity_logs
-- في نفس نداء الدالة، ومفيش EXCEPTION جواها. اتقاس بقيد مؤقت بيرفض user_deactivated:
-- النداء بيفشل، is_active بيفضل true، و٠ صف تدقيق.
--
-- وسم التدقيق (مقيس): ٠ دالة و٠ view و٠ قارئ في العميل بيفلتر بـuser.lock/user.unlock.
-- الوسم الجديد user_activated/user_deactivated موجود في admin_set_user_active وحدها.
-- الباقي أثر بشري: صفوف قديمة بوسم وصفوف جديدة بوسم تاني لنفس الحدث.
--
-- Rollback: out of scope for this review. ملاحظة الرجوع منفصلة.
--
-- ============================================================
-- بنود معلنة (من مراجعة الحزمة الثابتة v4: ٢٤ بندًا = ٤ مُصلَح + ١١ مفتوح + ٩ غير متحقق)
-- المُصلَح: S1 · S2 · S3 · S4.
--
-- مفتوح (١١):
--   S5  وسم حدث التدقيق قد يكون تغيّر مع نقل الكتابة إلى السيرفر
--       (مقيس ومقفول كقارئ آلي: ٠ قارئ بيفلتر بالوسم القديم؛ باقٍ كاختلاف مفردات)
--   S8  صلاحيتان بقيتا على الجدول بلا مستهلك — REFERENCES و TRIGGER مسيبين بقرار معلن
--   S10 سحب إذن الدور العام يسمّي دورًا واحدًا فقط — PUBLIC مقيس = ٠ منح؛ pg_default_acl باقٍ
--   S12 لا قراءة جديدة قبل رسالة النجاح — اتغيّر: «تم تنفيذ طلب تغيير الحالة»
--   S13 مسار الفشل بفرعين، والحالات المطلوب فصلها ثلاث — فرعان فقط، والتالتة مش مفصولة
--   S14 رسالة تقول «آخر حالة من السيرفر» بلا دليل عليها — مشروطة بنجاح إعادة القراءة
--   S17 النجاح مشروط بهوية القيمة الراجعة، فشل وهمي ووصف مكرر — data !== true
--   S19 النشر لا ينهي الجلسات، نافذة مفتوحة الطول
--   S20 داخل النافذة: نجاح بلا صف تدقيق محتمل
--   S22 الترتيب توصية في تعليق، لا قيد على الترحيل
--   S23 لا كشف تعويضي بعد السحب
--
-- غير متحقق (٩):
--   S6  معاملة واحدة وقيمة راجعة صادقة — الذرّية اتقاست؛ UPDATE 0 بيرجع true لسه غير متحقق
--   S7  جرد الكتّاب — مقيس: ٦ دوال على activity_logs و٥ على audit_trail، كلها DEFINER ومالك postgres
--   S9  محتوى صف التدقيق — مقيس: user_deactivated / user / {"is_active": false}
--   S11 الحالة الفعلية للمنح على الواجهات التسعة — مقيس على البناء: anon = ٠ بعد الترحيل (كان ٦٣)
--   S15 هل فشل الاستعلام يرفض الوعد — الكود ما بقاش يعتمد على رمي الاستثناء
--   S16 هل كان هناك استعلام نشط ليُعاد
--   S18 نجاح إعادة القراءة نفسه — admin_users_overview() بيفشل على البناء
--   S21 هل كان التغيير يقع أصلًا من العميل القديم
--   S24 حجم النافذة: بيئات ونسخ محمّلة ومدة بقاء
-- ============================================================

BEGIN;

REVOKE INSERT ON public.activity_logs FROM authenticated;

REVOKE ALL ON public.customers_safe                FROM anon;
REVOKE ALL ON public.employees_safe                FROM anon;
REVOKE ALL ON public.event_dispatcher_backlog      FROM anon;
REVOKE ALL ON public.event_dispatcher_metrics      FROM anon;
REVOKE ALL ON public.invoice_item_returns_summary  FROM anon;
REVOKE ALL ON public.security_dashboard            FROM anon;
REVOKE ALL ON public.suppliers_safe                FROM anon;
REVOKE ALL ON public.suspicious_activities         FROM anon;
REVOKE ALL ON public.user_2fa_status               FROM anon;

COMMIT;
