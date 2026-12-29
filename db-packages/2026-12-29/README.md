# حزم قاعدة البيانات — ٢٠٢٦-١٢-٢٩

**الغرض من المجلد ده:** مراجعة على GitHub، مش تنفيذ. الملفات هنا **بره `supabase/migrations/`**،
فمفيش `db reset` ولا `db push` بيلمسهم، ومفيش رانر بيلتقطهم.

**ولا واحدة من الحزم دي نزلت على المنشورة.**

كل بصمة تحت محسوبة بـ`sha256sum` على الملف اللي في المجلد، ومطابقة للبصمة اللي وصلت للمراجعة.

## الحزم

| # | الملف | sha256 | الحالة |
|---|---|---|---|
| ١ | `20261229120000_restore_contracts_and_tenant_guard-5d1ae3ef.sql` | `ada52c6beaaac5d4d68dfcf17fc0321c74a1148389fd3fdd0cac5793f55a2cf1` | معتمد داخليًا |
| ٢ | `migration-private-nz-pkg-audit-d88b2489.sql` | `6d5e7927e32007c323c066359c72352fd55ab118b4016562e3877353c63ce80d` | معتمد داخليًا |
| ٣ | `pkg-db-temp-revoke-03fce0cf.sql` | `545147cebc7490ab3298f314c15b8dc19f0972decb477fe70274fcb0a324cdb9` | معتمد داخليًا |
| ٣ب | `pkg-db-temp-revoke-rollback-857ad4ae.sql` | `195a8fb0768dce49965697156c676974ffd0bbd0d8c74707f04ff2404e2de472` | رجوع الحزمة ٣ |
| ٤ | `verify_tenant_guard-6724a85d.sql` | `eb518b4b04919592e1b8ffb8541baadb339cfc1ca344bd792a0f37b5df61197f` | **أداة بوابة، مش حزمة** |

## الترتيب

١ ← ٢ ← ٣ (ورجوعها ٣ب لو لزم) ← **٤ بعد التنفيذ كبوابة**.

## اللي لازم يتقال بالنص

- **ولا واحدة من الحزم دي نزلت على المنشورة.**
- **`restore_contracts_and_tenant_guard` إنشاء مش استبدال** — الدالتين `restore_table_contract` و
  `restore_reference_contract` **غير موجودتين على المنشورة**، فالحزمة بتنشئهم من الأول.
- **`nz_pkg_audit` متطلب مسبق للحزمة الـ`ALTER`** (`pkg-search-path-pg_temp-close`) **اللي لسه مش في
  الفرع ده** — بتنزل في كوميت لاحق بعد حكم المراجع.
- **`verify_tenant_guard` بيتشغّل بعد التنفيذ، وغير صفري = فشل.** مقاس: `psql -v ON_ERROR_STOP=1 -f`
  بيرجع ٣ قبل الحزمة و٠ بعدها.

## اللي مش في المجلد بقصد

`pkg-search-path-pg_temp-close` (الـ`ALTER`) — لسه بيتصلح، ومش هيدخل قبل حكم المراجع.
