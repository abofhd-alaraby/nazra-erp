# Permissions v21: review pack

## 1. Real run on real data (admin account, preview)
Nothing below was run by me against the live database.

Read-only run (needs no migration):
1. Open a preview build of branch `feat/permissions-v21` (Vercel branch preview, or `npm run dev` with the repo env pointing at project duturldzxmligtqhnzwx).
2. Turn the new screen on: build env `VITE_PERMISSIONS_V21=true`, or in the browser console `localStorage.setItem('permissions_v21','1')` and reload. Without it the legacy page opens, unchanged.
3. Log in as an admin of the tenant, open Admin > Users > a non-admin user > Permissions.
4. Check, in this order: the screen shows no "غير معرّف" banner; the catalog rows match `select key, enforcement from permission_catalog`; badges match `src/lib/permissions/enforcementMap.ts`; the role/override values match `user_permission_overrides` and `user_permission_items` of that user.
5. Saving works on production today: `save_user_permission_changes` exists and `authenticated` has EXECUTE on it (measured 2026-12-05 11:14 EET, `pg_proc`, oid 33765, owner postgres, proacl postgres/service_role/authenticated). Any admin who presses save writes for real. What has not been tested is saving from the screen: `audit_trail` has no row for `user_permission_overrides` or `user_permission_items`.

Save run (the function is already applied; this is a check of the existing state, not an apply plan):
1. Applied state: the live function body has md5 `521c377d2bd7d4c50fa79e3ad63a5139` and equals the function body in `supabase/migrations/20261205000100_permissions_v21_save_changes.sql` (8056 characters). Who applied it and when cannot be proven: the database has no migration log table and `track_commit_timestamp` is off. Measured bounds: after 2026-12-03 20:30 UTC (the `pg_stat_statements` reset) and before 2026-12-05 09:06 Africa/Cairo (its oid 33765 is lower than `document_counters`, oid 34906, which was applied then). `pg_stat_statements` shows the create statement run as postgres.
2. Run `supabase/verification/permissions_v21_object_inventory.sql` now and compare with the expected state: the function plus its execute grants. The comparison is against an existing state, not a before/after of an apply.
3. In the preview, change one flag for a test user, save, and check one `audit_trail` row per changed row, the user's `permission_matrix_cache` row gone, and `check_section_permission` reflecting the change. This writes to production, so it needs the go-ahead first.
4. Rollback: `supabase/rollbacks/20261205000100_permissions_v21_save_changes.rollback.sql` (drops the function; the screen's save button then fails).

What I need from Mohamed or Main: an admin session on the preview (log in themselves, or a saved admin login in the vault for the preview URL), the preview URL, and the go-ahead before any save run.

## 2. Final differences and risks
Deviations from the design (all stated, none hidden):
- The reference shows the illustrative numbers (133 permissions, 15 invoice rows, "مقفول هنا" cost/margin rows). The screen shows the real catalog, so row counts and heights differ by data. Those rows are replaced by the real catalog rows.
- Save button says "حفظ الصلاحيات" (the user's wording), the reference says "حفظ الدور".
- The role select is display-only.
- Every row carried an enforcement badge (مطبّق / جزئي / واجهة فقط), added later by Main against the reference, then removed on 2026-12-05 on Mohamed's decision. The badge column, its CSS and the `enforcement` field in the catalog are gone; the sensitive filter, the sensitive box and the approval-table notice stay.
- A notice above the approval table says approval requests and records are open to the whole company.
- Catalog descriptions are derived ("label · section") because permission_catalog has no description column.
- Added states not in the reference: focus ring, hover, long-name truncation, loading, error, unknown ("؟" neutral switches).

Risks:
1. اتجرب في معاملة ملغاة على القاعدة، 8 سيناريوهات، صفر أثر بعد الإلغاء.
2. `enforcementMap.ts` was generated from the measurement by script. Tables without a section tag were assigned to sections by name. Needs a reviewer check. After the badge removal it no longer drives any row: only `tablesAr` and `APPROVAL_UNPROTECTED_TABLES` are still imported. `BYPASS_TABLES`, `NOT_ENFORCED_SECTIONS` and `sectionActionEnf` are now exported and never imported (about 140 lines); deleting them needs a decision because the file is the reviewer's measured reference.
3. The View and Container never ran against real data.
4. A denial holds only until the user gets another section on the same table (the role check then opens it). The tooltip says so in plain words, but the screen cannot compute that interaction.
5. Counters in the section tree stay visible in the unknown state.
6. `tsconfig.application.json` extends a missing `tsconfig.app.json`, so the repo's own type check does not run. I checked my files with a temporary config. Two type errors remain in UserPermissionsV21Page, identical to the legacy page (stale generated Supabase types).
7. The legacy page is kept behind the flag, unchanged except function names. It still calls `save_user_permissions` and the old matrix RPC.
8. The branch diff base is origin/main fetched fresh (see the report for the head and merge-base).

## 3. Counters: one source
Every "X من Y" on the screen comes from one function, `countRows` in `src/lib/permissions/featureCatalog.ts`:
Y is the number of rows the section shows (its 4 section actions + its `permission_catalog` rows, with
`<section>.approve` shown as the one approval row inside the section), and X is how many of those rows are
granted in the current draft. The sidebar row, the group row, the card header, the filters, the row under the
table and the user card all read that pair; there is no second formula.

Measured catalog (43 rows in 11 sections, 2026-12-04): invoices has 14 rows, so 4 + 14 = 18, and the card
header, the "الكل" filter, the row under the table and the sidebar row of الفواتير all read 18. All sections:
4 × 18 + 43 = 115 rows in the user card. The approval page counts its own 5 document types (one per
`<section>.approve` key), and the same 5 rows are the approval rows inside those five sections.

Checked against the measured catalog itself, not a mock: `src/lib/permissions/__tests__/catalogLive43.ts` is
the 43 rows as dumped, `featureCatalog.test.ts` checks the counts (18 for invoices, 4 + catalog rows for every
section, 115 total) and `src/pages/admin/user-permissions/__tests__/counters.test.tsx` renders the screen and
reads the four places. This replaces the earlier enforced-only counters, which divided by enforced rows only and
made the card header read 17 while the filter read 18.


## 4. القرارات المطلوبة من محمد (بعد تصوير شاشة v21 الحقيقية)

**تصحيح للنسخة السابقة من هذا القسم:** الصورة اللي كانت مرفقة قبل كده كانت للشاشة القديمة (`UserPermissionsLegacyPage`) مش v21. السبب إن شاشة v21 بتظهر بس لو `VITE_PERMISSIONS_V21 === "true"` وقت البيلد أو `localStorage.permissions_v21 = '1'` في المتصفح. الصورة المرفقة دلوقتي من دومين المعاينة `nazra-erp-git-feat-permissions-v21-abofhd-alaraby.vercel.app` بعد ضبط الفلاج، والصفحة اتحملت تحميل كامل.

### اللي في الشاشة فعلًا
- 17 شارة إنفاذ على الصفوف، نصوصها: «مطبّق» (أخضر)، «جزئي» (أصفر)، «واجهة فقط — غير مطبّق» (رمادي).
- **مفيش شريط أصفر على مستوى الصفحة في v21.**
- صندوق «صلاحيات حساسة 6» جوه قسم الفواتير، بتحذير نصي عن تعديل الفاتورة بعد الاعتماد.
- فلتر «حساس» في شريط الفلاتر (الكل 18 / مقلل 16 / غير مقلل 2 / حساس 6).
- شارة «▲ خطر عالي» على صف «حذف الفواتير».
- البطاقة العلوية: 72 من 115 صلاحية، 0 مختلفة عن قالب الدور، 0 اعتماد مضاف.

### القرار 1: شارات الإنفاذ (مطبّق / جزئي / واجهة فقط)
- **لو فضلت:** المستخدم بيفرّق بين سويتش بيمنع فعلًا في القاعدة وسويتش بيغيّر الشاشة بس، والشارة فيها tooltip بيسمّي الجداول المفتوحة.
- **لو اتشالت:** الشاشة أقرب للتصميم المرجعي وأهدى، بس الفرق بين «ممنوع فعلًا» و«واجهة فقط» يختفي من الشاشة.

### القرار 2: صندوق «صلاحيات حساسة» داخل القسم
- **لو فضل:** تحذير مالي ظاهر جوه القسم اللي فيه الصلاحيات الحساسة، وسياقه واضح.
- **لو اتشال:** القسم أنضف، والتحذير المالي يختفي (فلتر «حساس» بيفضل موجود لوحده).

### القرار 3: فلتر «حساس» في شريط الفلاتر
- **لو فضل:** وصول سريع للستة حساسة.
- **لو اتشال:** شريط فلاتر أقصر.

### القرار 4: شارة «▲ خطر عالي»
- **لو فضلت:** الصلاحية الأخطر (حذف الفواتير) بتبان فورًا.
- **لو اتشالت:** الصف بيساوي باقي الصفوف.

**مش محل قرار:** سلوك «غير معرّف» عند فشل قراءة الكتالوج (fail-closed: كل حاجة تتعطل وتظهر «غير معرّف»). ده سلوك مقصود ومش مطروح للاختيار.

## 5. حسابات الاختبار وأثر التنضيف

- **مفيش حساب تجريبي دائم.** الحسابات اللي استخدمت في التصوير (`zz-admin-shot@nazra-test.local` و`zz-admin-shot2@…` و`zz-admin-shot3@…`) اتعملت للتصوير واتمسحت في نفس اليوم، واتحقق بعد الحذف إن `auth.users` و`profiles` و`user_roles` مفيهمش أي صف ليها.
- **أثر التنظيف المسجّل:** على أمر الشراء `PO-2026-00001`، عمود `created_by` بقى `NULL` بعد حذف الحساب اللي عمله. صف التدقيق محفوظ في `audit_trail` (id `823fc9ae-c9e2-4bad-bc04-bd504c7e234d`، UPDATE، `changed_fields = {created_by}`، before = `b4664b92-…`، after = `null`). رقم المستند وبياناته زي ما هي.
