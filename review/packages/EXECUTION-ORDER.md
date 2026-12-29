# ترتيب التنفيذ · سلسلة الاعتماد (خمس حزم)

**آخر تحديث:** ٢٩ ديسمبر ٢٠٢٦، ١٤:١٠ القاهرة.
كل سبب مكتوب هنا **مقيس** إلا اللي مكتوب عليه «مش مقيس». كل قياس مذكور معاه اسم القاعدة اللي اتقاس عليها. الحقائق اللي جاية من صاحب حزمة الحارس مكتوب عليها كده صريح، لأنها **مقيسة عنده ومش مقيسة عندي** (الحزمة مش في إيدي).

## الترتيب

**١ تنظيف العضوية ← ٢ محاذاة المنشورة ← ٣ سحب الإسناد ← ٤ H01 ← ٥ حارس الشركة**

## الجدول

| # | الحزمة | لازم قبلها | السبب المقيس | لو الترتيب اتعكس | الرجوع |
|---|---|---|---|---|---|
| ١ | **تنظيف العضوية** | لا شيء | **مش مقيس.** الحزمة مش في إيدي. | **مش مقيس.** | **مش مقيس.** |
| ٢ | **محاذاة المنشورة** `20261228205000_align_published_drift.sql` | لا شيء تقنيًا | مستقل: اتطبق واترجّع rc 0 على قاعدة فيها H01 وقاعدة بلا H01. | لا يفشل شيء. | **مستقل**: ملف رجوع خاص، بيرجّع `create_invite` لنسخة H04 بالـmd5، وبيسحب الأعمدة والتوقيع. `switch_user_tenant` **مش بترجع** (معلن `NOT REVERTED`). |
| ٣ | **سحب الإسناد** `MIGRATION_nazra_assign_role_revoke_v1` | ٢ (تفضيل، مش شرط) | **مقيس إنه مش شرط:** الحزمة اتشغلت rc 0 على `/tmp/builddb2` المنشورة الشكل **بلا** المحاذاة. **ومقيس إنه لازم قبل H01:** على حالة محاذاة + H01 (`/tmp/chain3`) ⇒ `rc 3` · `CHECK FAILED: handle_new_user مش فيها نداء assign_new_user_role( — أعد القياس` · **صفر أثر** (`proacl` لسه فيه `authenticated=X/postgres`، و`has_function_privilege('authenticated', …) = true`). على جسم المنشورة (`/tmp/pub3`) ⇒ `rc 0` والـACL بقى `{postgres, service_role}`. | **مقيس:** بعد H01 الحزمة بترفض، rc 3، صفر أثر. | **مستقل**: `ROLLBACK` بيشتغل من دفتر خط الأساس، وبيرفض لو الدفتر مش موجود أو فاضي. |
| ٤ | **H01** `20261228210000_h01_single_company_provisioning.sql` | ٢ | **مقيس:** H01 فيها `insert into public.invoices` (الفاتورة التجريبية) ⇒ `zzz_sync_customer_balance_invoices` ⇒ `sync_customer_balance_from_doc` ⇒ `recompute_customer_balance` ⇒ `payments.status`. على قاعدة من غير الأربعة أعمدة: `column p.status does not exist`. **ومقيس إنها مش بترجّع سحب الإسناد:** على `/tmp/chain6` (ACL مسحوب `{postgres, service_role}`) إعادة تطبيق H01 ⇒ `rc 0`، والـACL زي ما هو، و`has_function_privilege('authenticated'/'anon', …, 'execute') = f/f`. (`create or replace` بيحفظ المنح، ومفيش `grant`/`revoke` على الدالة في الملف.) **ومقيس إنها قابلة لإعادة التطبيق:** rc 0 على قاعدة فيها H01 أصلًا. | **مقيس:** بترمي `column p.status does not exist` على أي بناء نضيف، وبتفشل قبل ما تخلّص. | **مستقل**: ١٤ دالة = ٧ بتتشال + ٧ بتتقاس ببصمة `prosecdef ‖ proconfig ‖ prosrc` + منح + تعليقات + تلات جداول. `assign_new_user_role` **مش بترجع** لنسختها القديمة (معلن ومقصود). |
| ٥ | **حارس الشركة** `20261229120000_restore_contracts_and_tenant_guard.sql` | لا شيء تقنيًا | **مقيس عند صاحب الحزمة، مش عندي:** الحارس بتعمل `zz_prevent_tenant_reassignment` (row-level، `before update of tenant_id`، ١٠٠ جدول)، وH01 بتعمل `trg_tenant_write_guard` (statement-level، ٨٤ جدول). اسمين ودالتين ومكانين. صفر ذكر لـ`handle_new_user` في التلات ملفات، وصفر ذكر لأعمدة `payments` الأربعة. | **مش مقيس عندي.** | **مش مقيس.** |

**بوابة CI مش حزمة سكيما**، فمش داخلة في الخمسة. مكانها بعد ٤: **مقيس** بدون H01 ⇒ `rc 3` (`function public.provision_tenant(unknown, unknown, text, integer) does not exist`)، ومع H01 v5 ⇒ `rc 0`.

## الحلقات اللي اتغيرت، واحدة واحدة

### أ) سحب الإسناد ↔ H01: **مقيس**، والحكم «٣ قبل ٤»

ده الرابط اللي بيحدد الترتيب كله، ومقاس في الاتجاهين:

| الحالة | القاعدة | المخرج | الأثر |
|---|---|---|---|
| جسم `handle_new_user` المنشور (md5 `eb0f8e50…`، ١٠٣٤ حرف، النداء عند الموضع ٩٧٢) | `/tmp/pub3` (من `builddb2`) | `rc 0` · `NOTICE: OK: EXECUTE اتسحب …` | الـACL بقى `{postgres=X/postgres,service_role=X/postgres}` |
| جسم H01 (بروفايل فقط، ٤٨٦ حرف، صفر ذكر) بعد محاذاة + H01 | `/tmp/chain3` | `rc 3` · `CHECK FAILED: handle_new_user مش فيها نداء assign_new_user_role(` | **صفر أثر** |
| H01 تعاد فوق حالة مسحوبة | `/tmp/chain6` | `rc 0` | الـACL **متحفظ** `{postgres, service_role}`، و`authenticated`/`anon` = `f/f` |

السبب بالحرف من الحزمة: بتشترط `position('assign_new_user_role' in prosrc) > 0` و`prosrc ~ '\massign_new_user_role\M\s*\('` على `public.handle_new_user`. H01 بتستبدلها بنسخة بروفايل فقط. يعني السحب لازم يسبق H01، وH01 بعدها مش بترجّعه.

**تحفظ لازم يتقال:** الترتيب ده صح على **المنشورة**، لأن جسم `handle_new_user` المنشور هو اللي بينادي الدالة. على بناء ريبو نضيف بلا المنشورة، السحب بيرفض كذلك قبل H01، لأن جسم الريبو بروفايل فقط. ده اتقاس قبل كده على جسم `410c169a…` (٢١٣ حرف، بلا نداء) ورفض، ومعناه إن السلسلة دي بتنفّذ على المنشورة زي ما اتفقنا، مش على بناء نضيف.

### ب) الحارس ↔ H01: **مقيس عند صاحب الحزمة، مش عندي**

مفيش تعارض أسماء: `zz_prevent_tenant_reassignment` (row-level، `before update of tenant_id`، ١٠٠ جدول) مقابل `trg_tenant_write_guard` (statement-level، ٨٤ جدول). والحارس مش بتلمس `handle_new_user`.

**التكلفة الحقيقية اللي لازم تتكتب:** على `update … set tenant_id = …` الاتنين بيشتغلوا. الجملة الواحدة ممكن تطلّع **رسالتين رفض مختلفتين**، والمستخدم بيشوف الاتنين. ده مش خطأ، لكنه سلوك لازم يكون معروف قبل التنفيذ، وأي توثيق بيقول «رسالة واحدة» هيبقى غلط.

**اللي مقيس عندي (ضلع H01) للمقارنة أول ما الملف يوصل**، على `/tmp/emsaf5` (محاذاة + H01 v5):

| البند | المقيس |
|---|---|
| الدالة | `public.guard_tenant_write()` · بصمة `prosecdef ‖ proconfig ‖ prosrc` = `29ae77fb1b9c2bde4b109227b8841ffd` · `prosrc` ١٦٨٩ حرف · security definer |
| التريجر | `trg_tenant_write_guard` على **٨٤ تريجر / ٨٤ جدول** · `before insert or update or delete or truncate` · `for each statement` |
| مصدر الاستثناءات | `private.tenant_guard_exempt` · **٢٤ صف** · وفحص الـCI (`scripts/audits/check-tenant-guard.mjs`) بيقرا نفس الجدول |
| تريجرات تانية على نفس الجداول | `set_tenant_id_default` (٨٧) · `trg_set_tenant_id` (٢٩) · `audit_track_changes` (١٤) |

**سؤال واحد لصاحب الحارس لسه مفتوح، ومش مقيس:** الحارس بتغطي ١٠٠ جدول وH01 بتستثني `user_tenants` من حارس الكتابة. هل `zz_prevent_tenant_reassignment` بتغطي `user_tenants` كمان؟ لو أيوه، على `update user_tenants set tenant_id` بيشتغلوا تلاتة مع بعض: `zz_prevent_tenant_reassignment` + `trg_user_tenants_single_company` (بتاع H01) + `trg_set_tenant_id`. التلاتة متوافقين في النية، بس الرسايل والتكلفة مش موثّقة.

### ج) الحارس ↔ محاذاة المنشورة: **مقيس عند صاحب الحزمة، مش عندي**

صفر ذكر لأعمدة `payments` الأربعة في ملفات الحارس، فمفيش تعارض. مدى المحاذاة للتأكيد: ٤ أعمدة على `public.payments` بس (`status text not null default 'active'`، `cancelled_at timestamptz`، `cancelled_by uuid`، `cancellation_reason text`) + تلات دوال (`has_role(uuid,app_role,uuid)`، `create_invite` ببوابة `EMAIL_NOT_CONFIRMED`، `switch_user_tenant` بجسم المنشورة اللي فيه `auth.uid()`).

## الاستعلامين اللي بيحسموا الحارس أول ما الملف يوصل

يتشغّلوا قبل ٥ وبعدها، والفرق بين المخرجين هو الحكم:

```sql
select t.tgname,
       count(*) as tables,
       min(pg_get_triggerdef(t.oid)) as sample_def
  from pg_trigger t
  join pg_class c on c.oid = t.tgrelid
  join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public' and not t.tgisinternal
   and exists (select 1 from pg_attribute a
                where a.attrelid = c.oid and a.attname = 'tenant_id'
                  and a.attnum > 0 and not a.attisdropped)
 group by t.tgname
 order by 2 desc;
```

```sql
select p.proname,
       md5(p.prosecdef::text || coalesce(p.proconfig::text,'') || p.prosrc) as fp
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public','private')
   and p.proname in ('guard_tenant_write','handle_new_user','assign_new_user_role',
                     'provision_tenant','provision_tenant_core','tenant_is_writable',
                     'tenant_subscription_state','create_invite','has_role','switch_user_tenant')
 order by 1;
```

## اللي مش مقيس · صريح

1. **حزمة تنظيف العضوية:** مش في إيدي. مش عارف محتواها ولا ترتيبها ولا رجوعها. الدليل الوحيد عندي عنها شرط §0 في H01 على البيانات (`H01 ABORTED: N مستخدم تابع لأكتر من شركة`).
2. **حزمة الحارس:** مش في إيدي (دورت في `origin/main` بعد `git fetch`، و`/downloads`، و`/workspace`، والشجرة المحلية: صفر). كل ما هو مكتوب عنها من صاحبها.
3. **الحارس ↔ H01 عندي:** تعريف التريجر، التكلفة، والرسايل. مقيس عند صاحبها بس.
4. **الحارس ↔ `user_tenants`:** هل بتغطيه، ولو أيوه إيه ترتيب التريجرات التلاتة عليه.
5. **١ قبل ٢:** العلاقة بين التنظيف ومحاذاة المنشورة. المرجّح استقلالهم، و«المرجّح» مش قياس.
6. **حالة المنشورة وقت التنفيذ:** كل الأرقام من قياس ٢٩ ديسمبر. أي تغيير بعدها على `payments` أو `has_role` أو `handle_new_user` بيبطّل «مقيس» ويحتاج إعادة قياس (PREFLIGHT).
7. **مسار الدعوة طرف لطرف:** بوابة `EMAIL_NOT_CONFIRMED` اتقاست، لكن «دعوة ← استرداد ← عضوية كاملة» مش مقيس في السلسلة دي.
8. **رجوع الحارس:** مش مقيس. ورجوع H01 **بيسيب** `assign_new_user_role` على نسخة H01 (معلن ومقصود)، يعني رجوع ٤ بعد ٣ مش بيرجّع الدالة لنسخة المنشورة، وده لازم يكون مكتوب في أي خطة رجوع.

## قاعدة الحكم

**المخرج مش `rc` لوحده، والحالة مش `rc`.** كل حزم السلسلة فيها `\set ON_ERROR_STOP on`، وكل رجوع بيملك معاملته (`begin;`/`commit;`). مقيس: نسخة معطوبة من ميجريشن الانحراف ⇒ `rc 3` وصفر تطبيق. الحكم النهائي بعدّ سطور الخطأ في المخرج زي ما `apply_package.sh` بيعمل، مش بالكود الراجع.

## الرجوع: عكسي ولا مستقل

| الحزمة | نوع الرجوع | ملاحظة |
|---|---|---|
| تنظيف العضوية | **مش مقيس** | — |
| محاذاة المنشورة | **مستقل** | ملف رجوع خاص، مش محتاج H01 مرجوعة. |
| سحب الإسناد | **مستقل** | من دفتر خط الأساس، وبيرفض لو الدفتر مش موجود أو فاضي. |
| H01 | **مستقل** | بيقيس إن القاعدة على نسخة الحزمة قبل ما يغيّر حاجة. بيسيب `assign_new_user_role` على نسخة H01. |
| حارس الشركة | **مش مقيس** | — |
| بوابة CI | **مش محتاج** | قراءة + معاملة بترجع (`rollback`). |

**ترتيب الرجوع الموصى به:** عكسي (٥-ر ⇒ ٤-ر ⇒ ٣-ر ⇒ ٢-ر). **تفضيل مش شرط**: المقيس إن ٢ و٣ و٤ كل واحد بيرجع لوحده. ورجوع ٤ مش بيرجّع أثر ٣، فالترتيب ده بيسيب `assign_new_user_role` على نسخة H01 بسحب منح محفوظ.
