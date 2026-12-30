# عزل الشركات — قياس سلوك، مش نص سياسة

**القاعدة المقيسة:** بناء نضيف `nazra_iso4` من فرع أ (339 ميجريشن · 339 نجح · صفر فشل).
**الدور:** `authenticated` · **المستخدم:** `uA` عضو في الشركة أ بدور `admin` و`is_default = true`، و`uB` عضو في الشركة ب.
**الطريقة:** `set local role authenticated; set local request.jwt.claims = '{"sub":"<uA>","role":"authenticated"}'` — نفس ما بيشوفه Postgres من طلب التطبيق.

## الجدول

| # | المحاولة | السياسة الحاكمة | المتوقع | النتيجة الفعلية | مطابق؟ |
|---|---|---|---|---|---|
| 1 | `insert into tenants (name,slug)` — شركة جديدة | `Admins can create tenants` (INSERT · authenticated · `has_role(auth.uid(),'admin')`) | عدّى | **عدّى** (`rows_new = 1`) | ✅ |
| 2 | `update tenants set name=… where id = <الشركة أ>` | `Tenant admins can update their tenant` (UPDATE · `id = get_current_tenant() AND has_role(...)`) | عدّى | **عدّى** (`own_renamed = 1`) | ✅ |
| 3 | `update tenants set name=… where id = <الشركة ب>` | نفس السياسة — الصف مش من شركته | مرفوض | **مرفوض** (`other_renamed = 0`، بدون خطأ: الصف مش مرئي للسياسة) | ✅ |
| 4 | `insert into user_tenants (… , <الشركة ب>, …)` | `Admins can manage tenant memberships` (ALL · `tenant_id = get_current_tenant() AND has_role(...)`) | مرفوض | **مرفوض** — `ERROR: new row violates row-level security policy for table "user_tenants"` | ✅ |
| 5 | `insert into user_tenants (… , <الشركة أ>, …)` | نفس السياسة — الصف من شركته | عدّى | **عدّى** (`mem_own = 1`) | ✅ |

**الخمسة مطابقين للمتوقع.** الشركة ب ما اتغيرتش، والعضوية في شركة تانية اترفضت بخطأ RLS صريح، والعضوية في الشركة نفسها عدّت.

## الأوامر كما اتنفذت

```sql
-- التهيئة (superuser): شركتين، عضويتين، دورين
insert into public.tenants (id,name,slug) values ('1111…','شركة أ','co-a'),('2222…','شركة ب','co-b');
insert into public.user_tenants (user_id,tenant_id,role,is_default) values ('aaaa…','1111…','admin',true),('bbbb…','2222…','admin',true);
insert into public.user_roles (user_id,role,tenant_id) values ('aaaa…','admin','1111…'),('bbbb…','admin','2222…');

-- كل اختبار في معاملة لوحده
begin;
  set local role authenticated;
  set local request.jwt.claims = '{"sub":"aaaa…","role":"authenticated"}';
  <الاختبار>;
commit;
```

**التحقق من الأثر بعد كل اختبار باستعلام منفصل كـsuperuser** (مش من داخل الجلسة المقيدة): عدد الصفوف اللي اتغيرت أو اتضافت.

## حد

**القياس على بناء نضيف ببيانات اختبار، مش على الشغّالة.** الرقم ده بيوصف سلوك السياسات الخمس في البناء، ومش بديل عن اختبار على قاعدة فيها بيانات حقيقية.

## مصدر الأرقام

مخرجات التشغيل على `nazra_iso4` في ٣٠ ديسمبر ٢٠٢٦، ١٢:٠٣ EET: `rows_new=1` · `own_renamed=1` · `other_renamed=0` · `mem_other=0` (مع خطأ RLS) · `mem_own=1`.
