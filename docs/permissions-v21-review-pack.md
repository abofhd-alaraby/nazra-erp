# Permissions v21: review pack

## 1. Real run on real data (admin account, preview)
Nothing below was run by me against the live database.

Read-only run (needs no migration):
1. Open a preview build of branch `feat/permissions-v21` (Vercel branch preview, or `npm run dev` with the repo env pointing at project duturldzxmligtqhnzwx).
2. Turn the new screen on: build env `VITE_PERMISSIONS_V21=true`, or in the browser console `localStorage.setItem('permissions_v21','1')` and reload. Without it the legacy page opens, unchanged.
3. Log in as an admin of the tenant, open Admin > Users > a non-admin user > Permissions.
4. Check, in this order: the screen shows no "غير معرّف" banner; the catalog rows match `select key, enforcement from permission_catalog`; badges match `src/lib/permissions/enforcementMap.ts`; the role/override values match `user_permission_overrides` and `user_permission_items` of that user.
5. Do not press save. The save button calls `save_user_permission_changes`, which does not exist until the migration is applied.

Save run (only after the reviewer approves and Main or Mohamed applies `supabase/migrations/20261205000100_permissions_v21_save_changes.sql` as owner postgres):
1. Run `supabase/verification/permissions_v21_object_inventory.sql` before and after. Expected diff: the function plus its execute grants, nothing else.
2. In the preview, change one flag for a test user, save, and check one `audit_trail` row per changed row, the user's `permission_matrix_cache` row gone, and `check_section_permission` reflecting the change.
3. Rollback: `supabase/rollbacks/20261205000100_permissions_v21_save_changes.rollback.sql`.

What I need from Mohamed or Main: an admin session on the preview (log in themselves, or a saved admin login in the vault for the preview URL), the preview URL, and the go-ahead before any save run.

## 2. Final differences and risks
Deviations from the design (all stated, none hidden):
- The reference shows the illustrative numbers (133 permissions, 15 invoice rows, "مقفول هنا" cost/margin rows). The screen shows the real catalog, so row counts and heights differ by data. Those rows are replaced by the real catalog rows.
- Save button says "حفظ الصلاحيات" (the user's wording), the reference says "حفظ الدور".
- The role select is display-only.
- Every row has an enforcement badge (مطبّق / جزئي / واجهة فقط). The reference has none; this was required later by Main.
- A notice above the approval table says approval requests and records are open to the whole company.
- Catalog descriptions are derived ("label · section") because permission_catalog has no description column.
- Added states not in the reference: focus ring, hover, long-name truncation, loading, error, unknown ("؟" neutral switches).

Risks:
1. اتجرب في معاملة ملغاة على القاعدة، 8 سيناريوهات، صفر أثر بعد الإلغاء.
2. `enforcementMap.ts` was generated from the measurement by script. Tables without a section tag were assigned to sections by name. Needs a reviewer check.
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


## 4. القراران المطلوبان من محمد (للشريك: رأي، والقرار النهائي لمحمد)

الصورة المرفقة مع الحزمة هي الحالة الافتراضية للشاشة على `995d963c`.

### القرار 1: الشريط الأصفر أعلى الشاشة
شريط تحذيري أصفر يظهر فوق المحتوى نصّه: «تنبيه أمني: 6 صلاحيات تمنح وصولاً لبيانات مالية حساسة (المدفوعات، المحاسبة، المصروفات، الخزينة) — راجعها قبل الحفظ».
- **لو فضل:** المستخدم بيشوف تحذير قبل ما يمنح صلاحية مالية حساسة، وبيتعرف على الصلاحيات الستة قبل الحفظ. التكلفة: سطر إضافي دائم أعلى الشاشة.
- **لو اتشال:** الشاشة أنضف وأقصر، بس التحذير المالي يختفي من غير بديل ظاهر.
- ملاحظة منفصلة: شريط «غير معرّف» اللي بيظهر عند فشل قراءة الكتالوج حاجة تانية ومش محل القرار — ده سلوك fail-closed (القراءة تفشل ← كل حاجة تتعطل ويظهر «غير معرّف»)، ومسيبناه زي ما هو.

### القرار 2: شارات الإنفاذ على كل صف
كل صف صلاحية جنبه شارة صغيرة: «مطبّق» (قاعدة البيانات بتمنع فعلًا) / «جزئي» (فيه جداول مفتوحة) / «واجهة فقط» (الزر بيغيّر الشاشة بس). التصميم المرجعي مفيهوش شارات خالص.
- **لو فضلت:** المستخدم بيفرّق بين صلاحية محمية فعلًا وصلاحية شكلية قبل ما يقفلها، والشارة فيها tooltip بيسمّي الجداول المفتوحة.
- **لو اتشالت:** الشاشة أقرب للتصميم المعتمد وأهدى بصريًا، بس الفرق بين «ممنوع فعلًا» و«واجهة فقط» يبقى مش ظاهر في الشاشة.

## 5. حساب الاختبار المستخدم في التصوير
`zz-admin-shot@nazra-test.local` — مدير نظام على شركة الاختبار `a0000000-0000-0000-0000-000000000001`، موجود لتصوير ومراجعة الشاشة. الباسورد مش مكتوب في الريبو ولا في أي مستند؛ بيتعمله reset عند الحاجة من مالك القاعدة.
