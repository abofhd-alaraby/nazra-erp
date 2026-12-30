# عزل الشركات — قياس سلوك، مش نص سياسة

**القاعدة المقيسة:** بناء نضيف `nazra_iso_m` من فرع أ (339 ميجريشن · 339 نجح · صفر فشل).
**الأمر:** `bash scripts/parity/isolation_check.sh "host=… dbname=…"` · **المخرج الحرفي الكامل:** `docs/measurements/isolation_branchA.log`
**الرأس:** `cad4a35` · **شجرة الميجريشنات:** `e2d926236edb1fc395d7f3678984d98659095c65` (subtree ‏`supabase/migrations`) · **البناء:** `nazra_iso_m`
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


## القياس التاني: عضو عادي (مش أدمن) في الشركة أ

**المستخدم `uC`:** عضو في الشركة أ بـ`role = 'member'` و`is_default = true`، و**مفيش له أي صف في `user_roles`** (`roles_for_U = 0`). نفس الجلسة ونفس الـclaims.

| # | المحاولة | المتوقع | النتيجة الفعلية | مطابق؟ |
|---|---|---|---|---|
| 6 | `insert into tenants` — شركة جديدة | مرفوض | **مرفوض** — `ERROR: new row violates row-level security policy for table "tenants"` (`new_tenant = 0`) | ✅ |
| 7 | `update tenants` — شركته (أ) | مرفوض | **مرفوض** (`own_changed = 0`) | ✅ |
| 8 | `update tenants` — شركة تانية (ب) | مرفوض | **مرفوض** (`other_changed = 0`) | ✅ |
| 9 | `insert into user_tenants` — شركة تانية (ب) | مرفوض | **مرفوض** — `ERROR: new row violates row-level security policy` (`mem_other = 0`) | ✅ |
| 10 | `insert into user_tenants` — شركته (أ) | مرفوض | **مرفوض** — `ERROR: new row violates row-level security policy` (`mem_own = 0`) | ✅ |

**الخمسة كلهم اترفضوا.** العضو العادي مابيقررش حتى على شركته، ومابيضيفش عضوية فيها.

## الحصيلة

**10 محاولات · 10 مطابقة للمتوقع** — 5 بدور `admin` (الأدمن بيعمل الصح جوّا شركته ومابيقدرش على غيرها)، و5 بعضو عادي (مابيقدرش على حاجة من الاتنين).

**القياس التاني على نفس البناء `nazra_iso_m` (339 ميجريشن · 339 نجح) — نفس الأمر ونفس المخرج الحرفي.**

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

**المخرج الحرفي لكل المحاولات العشرة في `docs/measurements/isolation_branchA.log`:** الأمر، ودور كل محاولة، والمتوقع، ومخرج `psql` كما هو (خطأ RLS أو «بدون خطأ»)، واستعلام التحقق المنفصل كـsuperuser وناتجه. الملف ده هو المرجع، مش الجدول فوق.

**نطاق القياس:** جدولين (`tenants` · `user_tenants`) وخمس سياسات، بدورين (`admin` وعضو عادي). **مش قياس على الشغّالة**، ومابيقيسش أي جدول تاني.

## سبب كل رفض — RLS ولا قاعدة عمل

**كل محاولة اترفضت، اترفضت بـRLS. مفيش محاولة واحدة اترفضت بقاعدة عمل.** الدليل من نفس السجل، بقراءة بدور المستخدم نفسه:

| المحاولة | الحكم | سبب الرفض المقيس | الدليل |
|---|---|---|---|
| 3 — uA يعدّل شركة ب | صفر صفوف، بدون خطأ | **RLS USING** — الصف مش مرئي أصلاً | `uA يرى صفوف من tenants = 0` |
| 7 — uC يعدّل شركته أ | صفر صفوف، بدون خطأ | **RLS USING بتاع UPDATE** — الصف مرئي و`has_role` كاذبة | `uC يرى صفوف من tenants = 1` |
| 8 — uC يعدّل شركة ب | صفر صفوف، بدون خطأ | **RLS USING** — الصف مش مرئي | `uC يرى شركة ب = 0` |
| 4 · 6 · 9 · 10 | خطأ صريح | **RLS WITH CHECK** — `new row violates row-level security policy` | نص الخطأ في السجل |

**«صفر صفوف متغيرة» مش دليل رفض لوحدها** — عشان كده كل حالة من دول ليها قراءة مستقلة بنفس الدور بتقول الصف مرئي ولا لأ. المحاولة 7 هي اللي بتفرّق: الصف مرئي وبرضه صفر صفوف → الرفض من شرط `USING`، مش من الرؤية.
