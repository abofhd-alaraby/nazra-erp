# W2-D1 logic harness — قياس منطق الجسم على Postgres عادي

**ده مش بوابة CI، ومش بديل عنها.** البوابة الحقيقية بتبني القاعدة من ٣٣٢ ترحيل على Supabase
(`scripts/w2-db-build.sh` + `supabase start`) ومحتاجة Docker. الهارنس ده بيبني **شيمة صغيرة
بالإيد** فيها الجداول والدوال اللي جسم اللوحة بيلمسها بس، وبيحمّل **نفس نص الجسم** اللي في
الحزمة، فبيسمح بتشغيل منطق الهامش/الاتساق/المقام فعليًا على Postgres عادي (بلا Docker).

**اللي بيثبته:** إن الجسم بيكومپايل، وإن قرارات النافذة ومجموعة الصفوف وعلامة الاتساق
بتطلع زي ما التصميم بيقول (شوف الجدول تحت).
**اللي مش بيثبته:** الترحيلات نفسها، والمنح، وRLS، وبوابة المال، والتراجع، وأي شيء يعتمد
على الشيمة الحقيقية. أي فرق بين الشيمة دي والحقيقية بيبان في CI مش هنا.

## التشغيل
```bash
# 1) Postgres محمول (بلا root): حزمة zonky من Maven Central
curl -sL -o pg.jar https://repo1.maven.org/maven2/io/zonky/test/postgres/embedded-postgres-binaries-linux-amd64/14.11.0/embedded-postgres-binaries-linux-amd64-14.11.0.jar
unzip -oq pg.jar postgres-linux-x86_64.txz -d pgjar && mkdir -p pg && tar -xJf pgjar/postgres-linux-x86_64.txz -C pg
./pg/bin/initdb -D pgdata -U postgres --auth=trust
./pg/bin/pg_ctl -D pgdata -o "-p 55432 -k /tmp -c listen_addresses=''" -l pg.log start

# 2) الشيمة + جسم الحزمة + البيانات
psql -h /tmp -p 55432 -U postgres -f scripts/w2d1-logic-harness/schema.sql
psql -h /tmp -p 55432 -U postgres -f <الجسم المستخرج من الحزمة>
psql -h /tmp -p 55432 -U postgres -f scripts/w2d1-logic-harness/seed.sql

# 3) الحالات
python3 scripts/w2d1-logic-harness/run.py
```

## نتيجة آخر تشغيل (١ يناير ٢٠٢٧)
| الحالة | margin | pct | suspect | code | partial_fields |
|---|---|---|---|---|---|
| T3 نظيف معتمد | 10.00 | 100.0 | 0 | null | [] |
| T2 مشتبه معتمد هذا الشهر | null | null | 1 | DASHBOARD_DATA_INCOMPLETE | margin_value + margin_pct |
| T7a مشتبه معتمد قبل شهرين | 10.00 | 100.0 | 0 | null | [] |
| T7b مشتبه غير معتمد | 10.00 | 100.0 | 0 | null | [] |
| T8 بند شركة تانية (مقام) | 10.00 | **null** | 0 | DASHBOARD_DATA_INCOMPLETE | **margin_pct بس** |
| T9 تكلفة معروفة (٤) | 6.00 | 60.0 | 0 | null | [] |
| T11a أول الشهر | null | null | 1 | DASHBOARD_DATA_INCOMPLETE | margin_value + margin_pct |
| T11b معتمد + غير معتمد | null | null | 1 | DASHBOARD_DATA_INCOMPLETE | margin_value + margin_pct |
| T11c صف شركة ب | 10.00 | 100.0 | 0 | null | [] |
