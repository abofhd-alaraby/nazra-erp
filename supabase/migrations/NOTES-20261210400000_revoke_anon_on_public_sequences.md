# ملاحظة الحزمة: `20261210400000_revoke_anon_on_public_sequences`

هذا الملف توثيقي فقط. بايتات ملف الترحيل `20261210400000_revoke_anon_on_public_sequences.sql` في هذا المجلد هي البايتات المقبولة فنيًا، ولم تتغيّر:

- الملف كامل: `971bd6caf42147e0eb8d17adc7851bf580a05886504058d79a530ebaa5799112`
- السطور ٢..النهاية: `e12437f757e34f02fc41eb8ed4dcce4a1825db8c607f86a54c1c700343926f95`

## اعتماد الفحوص على وجود الأدوار

الملف بيقرأ oid كل دور من `pg_roles` وقت التنفيذ. لو الدور مش موجود، السلوك **مش واحد**:

| الموضع | الدور | لو الدور مش موجود |
| --- | --- | --- |
| بوابة ١ `SEQUENCE_MISSING` | لا يعتمد على أي دور | لا ينطبق |
| بوابة ٢ `EXTRA_SEQ_WITH_ANON` | `anon` | بتعدّي: الشرط NULL-safe، مفيش صفوف، ومفيش خطأ |
| بوابة ٢ب `PUBLIC_GRANT_LIVE_ON_TARGET` | لا يعتمد على أي دور | لا ينطبق |
| بوابة ٣ `GLOBAL_DEFAULT_ACL_PUBLIC` | `postgres` (بمقارنة `defaclrole`) | بتعدّي: NULL-safe |
| S1 | `anon` | PASS: NULL-safe |
| S2 | `postgres` و`anon` | PASS: NULL-safe |
| S5 | `anon` | PASS: NULL-safe |
| **S3** | `authenticated` | **FAIL**: `count(*) FILTER (WHERE has_sequence_privilege(NULL, …))` بيرجّع 0، والشرط `0 = 8` غلط، فالحزمة توقف بـ`ACCEPTANCE_FAILED` |
| **S4** | `service_role` | **FAIL**: نفس السبب |
| **السحب**: الثمانية `revoke all on sequence … from anon` | `anon` | **خطأ**: `role "anon" does not exist` |
| **السحب**: `ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public … FROM anon, PUBLIC` | `anon` و`postgres` | **خطأ** لو أي واحد منهم مش موجود |

**الخلاصة:** الحزمة بتفترض وجود الأدوار `anon` و`authenticated` و`service_role` و`postgres`.

- قاعدة مافيها `authenticated` أو `service_role`: الحزمة بتوقف على S3/S4 بـ`ACCEPTANCE_FAILED` قبل الـ`COMMIT`.
- قاعدة مافيها `anon`: الحزمة بتوقف بخطأ في السحب نفسه، قبل أي تحقق.

عشان كده التحقق من وجود الأدوار الأربعة قبل التنفيذ يفضل إنه يكون خطوة صريحة في التشغيل، مش استنتاج من نجاح السكربت.
