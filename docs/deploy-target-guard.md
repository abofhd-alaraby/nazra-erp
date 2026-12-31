# حاجز الوجهة (deploy target guard) — إيه اللي اتحقق، وإيه اللي لسه مش مقيس

فرع: `fix/deploy-target-guard` · الأساس: `main@968946d1` · مفيش دفع ومفيش دمج.

## المشكلة كما اتقاست
- `run_package.sh` كان بيسأل «فيه PGHOST؟» — أي عنوان غير فاضي بيعدي، فمفيش مقارنة بهوية متوقعة.
- `migration_log` مكنش فيه `project_ref` ولا `host`، و`environment` كانت `'published'` ثابتة يكتبها السكربت (السطر 137). `applied_by = session_user = postgres` على أي مشروع.
- `apply_package.sh` بوابته النسخة الاحتياطية بس، و`PGHOST` افتراضي `127.0.0.1` و`PGPORT` 5434: باب خلفي بلا هوية وبلا سجل.

## اللي اتصمم وليه
1. **قبل التنفيذ** — `scripts/deploy/target_guard.sh` + `scripts/deploy/target_identity.sql`:
   - `NAZRA_EXPECTED_TARGET` إجباري، مفيش افتراضي. صيغتين: `ref:<project_ref>` و`host:<host>:<port>`.
   - القاعدة بتعلن نفسها من صف `deployment_identity` (بيتكتب بأمر إداري مرة واحدة)، والعنوان من `inet_server_addr()/inet_server_port()` — من السيرفر، مش من `PGHOST`.
   - الاستعلام التعريفي بيتشغل على اتصال `default_transaction_read_only=on`: البوابة نفسها مش ممكن تكتب.
   - قاعدة مسجّلة بتتقبل بـ`ref` مطابق بس. صيغة `host` مرفوضة معاها، وقاعدة `environment='published'` مرفوضة تمامًا بصيغة `host`.
   - الترتيب: بعد قراءة `conn.sh` وقبل بوابة النسخة الاحتياطية وقبل أي جملة تنفيذ. الرفض = exit 4.
2. **بعد التنفيذ** — `supabase/migrations/20261231120000_deployment_identity.sql`:
   - `migration_log.target_ref` و`target_host` جديدين، وقيمتهم من `deployment_target_ref()` / `deployment_target_host()` جوه القاعدة.
   - تريجر `migration_log_stamp` بيغيّر `target_ref`/`target_host`/`environment` فوق أي قيمة يبعتها المتصل — مش بس default.
   - `environment` بقت من صف الهوية، مش ثابتة في السكربت. الصفوف القديمة بتاخد `PRE-IDENTITY` بصراحة.
   - فحص ذاتي جوه الترحيل: بيبعت وجهة كدب (`published` + ref ملفّق) وبيتأكد إن الصف طلع بوجهة القاعدة، وبيرجع (PROBE_ROLLBACK).
   - تراجع في `supabase/rollbacks/20261231120000_deployment_identity_rollback.sql` بيرجّع الختم القديم ويشيل العمودين.
3. **الباب الخلفي** — `apply_package.sh` بقى `exec` على `run_package.sh` بنفس الوسائط: نفس البوابات بالحرف لأنها نفس الملف، والهاش إجباري. اتشال افتراضي `127.0.0.1:5434`.
4. **تسجيل الهوية** — `scripts/deploy/register_target.sh`: الأمر الإداري الوحيد اللي بيكتب صف الهوية، بيطلب `--confirm` مطابق للـref، وبيعدي على نفس بوابة الوجهة.

## الإثبات (الأهم)
`scripts/deploy/tests/target_guard_stub.test.sh` — **اتشغل هنا، PASS**.
الاختبار بيكسر الوجهة (المقصود `ref:otherref` والقاعدة `testref`) ويسأل: إيه اللي وصل للقاعدة؟
- نداء `psql` واحد بس، وهو استعلام التعريف؛ الحزمة ما اتبعتتش، وسطر `migration_log` ما اتكتبش. صفر نداء تنفيذ = صفر كتابة، مهما كان جوه الحزمة.
- مفيش `NAZRA_EXPECTED_TARGET`: صفر نداء `psql` أصلًا (ولا اتصال).
- صيغة `host` على قاعدة مسجّلة: مرفوضة، الحزمة ما اتبعتتش.
- `apply_package.sh` لوحده: نفس الرفض (وجهة غلط = 4 · بلا هاش = 1 · صفر تنفيذ).
- الحالة السليمة: بتنفذ فعلًا (البوابة مش بترفض دايمًا)، والسطر اللي بيتكتب مبيبعتش `environment` ولا وجهة ولا `published` ثابتة.

`scripts/deploy/tests/target_guard_pg.test.sh` — **مكتوب، وما اتشغّلش هنا**: بيحتاج كلستر Postgres محلي، وصندوق الشغل ده فيه `psql` (عميل) بس، مفيش `initdb` ولا `postgres`، ومفيش صلاحية تثبيت. الاختبار ده هو اللي بيثبت «صفر أثر» على قاعدة حقيقية: canary + بصمة كتالوج + صفوف السجل قبل/بعد، وكمان بيحاول يكتب وجهة من المتصل ويتأكد إن التريجر بيغلب. لازم يتشغل في بيئة فيها Postgres (CI أو جهاز المطوّر).

## اللي لسه مش مقيس / حدود معروفة
- `supabase/migrations/20261231120000_deployment_identity.sql` **ما اتبناش من الصفر هنا**: مفيش Supabase CLI ولا Docker في صندوق الشغل. مطلوب إنه يعدي `Build from scratch` على CI قبل أي دمج. المراجعة اليدوية: مفيش تحكم معاملة، اسم بـ14 رقم، مفيش `NOT VALID`، بيشتغل على قاعدة فيها `migration_log` بس.
- `scripts/deploy/signature.sql` مش موجود في المستودع، و`run_package.sh:135` بينادي عليه — البصمة `SIG` بتطلع فاضية دايمًا. مش من نطاق المهمة، بس البوابة بتدّعي حاجة مش مقاسة.
- صف الهوية بيتحمل مع النسخة الاحتياطية: قاعدة اترجعت من نسخة بتحمل هوية الأصل هتقول إنها الأصل. `host_marker` بيكشف تغيّر العنوان، ومفيش حاجة أقوى من كده جوه القاعدة.
- القيم دي متسجلة في `migration_log` بعد نجاح التنفيذ بس (زي الأول): الحزمة اللي بتفشل وبتترجع مالهاش صف، والحكم على البصمة مش على الصف.
- `scripts/deploy/self-check.sh` ما اتلمسش (طلب صريح). لاحظ إن قواعده بتمنع أي `PROJECT_REF=` أو عنوان `supabase.co` جوه الملفات المشحونة، فمفيش ref حقيقي مكتوب في أي ملف من الفرع ده.
