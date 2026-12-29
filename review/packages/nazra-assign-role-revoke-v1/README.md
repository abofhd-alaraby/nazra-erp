# nazra-assign-role-revoke-v1 — README

**لحظة القياس:** 2026-12-29 13:16 (Africa/Cairo) — المنشورة `duturldzxmligtqhnzwx`.
**الحالة:** مكتوبة، غير منفّذة. صفر كتابة على المنشورة.
**الملفات:** `PREFLIGHT_nazra_assign_role_revoke_v1.sql` · `MIGRATION_nazra_assign_role_revoke_v1.sql` · `ROLLBACK_nazra_assign_role_revoke_v1.sql`.

## 1. المشكلة، بالأرقام المقاسة

`public.assign_new_user_role(uuid, uuid, boolean)`:

| البند | القيمة المقاسة |
|---|---|
| prosecdef | true |
| المالك | postgres |
| proconfig | search_path=public |
| md5(prosrc) | 76543591c47e7a7f33c9ef6ce9c11d59 |
| length(prosrc) | 906 |
| proacl | `{postgres=X/postgres, authenticated=X/postgres, service_role=X/postgres}` |
| has_function_privilege postgres / authenticated / anon / service_role | true / true / false / true |

الدالة SECURITY DEFINER بمالك postgres، ومنفّذة لـ`authenticated`. أي عميل مسجّل بيقدر يناديها فيضيف صف دور لمستخدم، بصلاحية المالك، ومتجاوزًا RLS على `user_roles` بالكامل.

## 2. الحدود، مقاسة مش مستنتجة

1. **المستهدف لازم يكون بلا أي صف في `user_roles`.** الدالة بتبدأ بـ`if exists (select 1 from user_roles where user_id = p_user_id) then return null`. الـ11 مستخدم الحاليين كلهم عندهم صفوف، فمفيش مستخدم قابل للاستهداف دلوقتي.
2. **مفيش تصعيد للنفس.** الدالة بتضيف صف لمستخدم تاني، مش بتغيّر دور المستخدم اللي بينادي.
3. **فيه منح غير مصرّح به على جدول التفويض نفسه من أي عميل مسجّل.** `authenticated` عنده INSERT على `user_roles` (RLS مفعّل، 12 سياسة). ده بيوسّع حدود البند 1: العميل مش محتاج الدالة أصلًا عشان يكتب في الجدول. **الحزمة دي بتقفل الدالة بس، مش الجدول.** بند منفصل.
4. **`where name = v_name` بدون فلتر مستأجر** في البحث عن الدور المخصص — بند منفصل، مسجّل، ومش بيتصلح هنا.

## 3. مسار التجهيز الشرعي — ليه مش بيتأثر

`handle_new_user()` تريجر على `auth.users`، SECURITY DEFINER بمالك postgres. تعريفه المقيس بينده:

```
PERFORM public.assign_new_user_role(NEW.id, tid, v_owner);
```

وقبله بيعمل الشركة لو مش موجودة، ويضيف صف `user_tenants` بدور `owner` و`is_default=true`، وبيحسب `v_owner := created_tenant OR (المستخدم owner على الشركة دي)`.

ده بالظبط المسار اللي محمد وصفه: الحساب اللي بيدخل أول مرة وينشئ شركة يبقى owner/admin على شركته. وبيشتغل كمالك الدالة، فسحب EXECUTE من `authenticated` مش بيلمسه.

**الحرمان واقع على النداء المباشر من `authenticated` بس.** و`service_role` بياخد منحة صريحة في نفس الـMIGRATION عشان يفضل شغال.

## 4. الترتيب

1. **PREFLIGHT** (قراءة): بيطبع `proacl` الصريح، والـACL الفعّال مفكوك، وصلاحية كل دور، والمالك، ووجود الدفتر.
2. **MIGRATION** (كتابة): `do` واحد — snapshot في `private.fn_exec_acl_before` بـ`do nothing` (اللقطة اللي بتتكتب فوق نفسها مش لقطة)، سحب من `public, anon, authenticated`، منحة `service_role`، وفحوص بترمي:
   - مفيش EXECUTE لـPUBLIC/anon/authenticated في الـACL الفعّال.
   - `authenticated=false` و`anon=false`.
   - المالك postgres لسه `true` (التريجر هيفضل شغال).
   - `service_role` لسه `true`.
   - تريجر `on_auth_user_created` موجود على `auth.users` (غيابه بيرمي)، و`handle_new_user` **موجودة** (غيابها حالة منفصلة بترمي)، وهي فعلاً بتنادي `assign_new_user_role` (فحص نصي على `prosrc`).

**تنبيه للـROLLBACK:** الرجوع بيرجّع القدرة لأي عميل مسجّل (`authenticated`) إنه يضيف صف دور لأي مستخدم مالوش صف دور، على أي شركة يسميها، بصلاحية المالك. اللي بيقرر يرجع لازم يعرف ده قبل التنفيذ.
3. **VERIFY**: نفس استعلامات PREFLIGHT بعد التنفيذ، للمقارنة قبل/بعد.
4. **ROLLBACK**: بيرجّع المنح من الدفتر، مش من نص ثابت. بيرمي لو الدفتر فاضي. وبيتحقق إن الـACL بعد الإرجاع مطابق للدفتر بالظبط (فرق المجموعتين في الاتجاهين، مع `is_grantable`).

**الترتيب:** مفيش شرط ترتيب مع `h01 §4ج`. **مقيس** على PostgreSQL 17.12 على المنشورة، 2026-12-29 13:28، بدالة في `pg_temp` مش في `public`: بعد `create function` + `revoke from public` + `grant to authenticated` كان الـACL `{postgres=X, authenticated=X}`، وبعد `create or replace` بقى `{postgres=X, authenticated=X}` — متساويان. يعني `create or replace` بيحافظ على الـACL. **الخطر الحقيقي:** أي `drop function` + `create function` على الدالة بيرجّع الـACL للافتراضي (`PUBLIC EXECUTE`). النهاردة مفيش حزمة بتعمل كده. لو ظهرت واحدة، الحزمة دي تتنفّذ بعدها.

## 5. إثبات إن التريجر لسه شغال بعد السحب

**المقترح (بلا أثر جانبي):** جلسة واحدة جوه معاملة واحدة: تنفيذ الـMIGRATION، ثم `insert into auth.users(...)` بمستخدم تجريبي واحد، ثم قراءة `user_roles` و`user_tenants` للمستخدم ده، ثم `rollback`. ده بيثبت إن التريجر أسند الدور بعد السحب، ومش بيسيب أي صف. النتيجة: مفيش حاجة تتشال.

**البديل اللي الأب طلبه:** حساب تجريبي حقيقي واحد، بإيميل مكتوب في التقرير، مع تسجيل الحالة قبل وبعد، وتقرير بما يلزم يتشال. لو ده المطلوب، محتاج قرار الأب بالشكل النهائي قبل التنفيذ.

**اللي الحزمة بتثبته بلا مستخدم:** `has_function_privilege('postgres', …, 'EXECUTE') = true` + وجود التريجر + إن `handle_new_user` لسه بينده الدالة. ده استدلال بالملكية، مش إثبات سلوكي.

## 6. اللي مش متحقق

- **السلوك الفعلي للتريجر بعد السحب** — محتاج حساب تجريبي أو معاملة ملفوفة، ولا واحد اتنفّذ.
- **هل فيه مسار عميل بينادي الدالة مباشرة** — لسه ما اتقاسش على مستوى الريبو. لو موجود، لازم يتحوّل لمسار سيرفر قبل الحزمة، وإلا التدفق الشرعي هيتكسر.
- **`default_acl_anon`** على `supabase_admin` — خارج نطاق الحزمة، ومستحيل من جلسة `postgres` (42501).

## 7. شروط التوقف

- التوقيع مش `assign_new_user_role(uuid,uuid,boolean)` → توقف.
- لسه فيه EXECUTE لـPUBLIC/anon/authenticated بعد السحب → توقف.
- المالك مش قادر ينفّذ، أو `service_role` مش قادر → توقف.
- تريجر `on_auth_user_created` مش موجود، أو `handle_new_user` مش بينده الدالة → توقف.
- الدفتر فاضي وقت الـROLLBACK → توقف، مفيش إرجاع تخميني.
