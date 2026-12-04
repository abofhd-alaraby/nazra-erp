# Permissions v21: review pack

## 1. Real run on real data (admin account, preview)
Nothing below was run by me against the live database.

Read-only run (needs no migration):
1. Open a preview build of branch `feat/permissions-v21` (Vercel branch preview, or `npm run dev` with the repo env pointing at project duturldzxmligtqhnzwx).
2. Turn the new screen on: build env `VITE_PERMISSIONS_V21=true`, or in the browser console `localStorage.setItem('permissions_v21','1')` and reload. Without it the legacy page opens, unchanged.
3. Log in as an admin of the tenant, open Admin > Users > a non-admin user > Permissions.
4. Check, in this order: the screen shows no "غير معرّف" banner; the catalog rows match `select key, enforcement from permission_catalog`; badges match `src/lib/permissions/enforcementMap.ts`; the role/override values match `user_permission_overrides` and `user_permission_items` of that user.
5. Do not press save. The save button calls `save_user_permission_changes`, which does not exist until the migration is applied.

Save run (only after the reviewer approves and Main or Mohamed applies `supabase/migrations/20261204410000_permissions_v21_save_changes.sql` as owner postgres):
1. Run `supabase/verification/permissions_v21_object_inventory.sql` before and after. Expected diff: the function plus its execute grants, nothing else.
2. In the preview, change one flag for a test user, save, and check one `audit_trail` row per changed row, the user's `permission_matrix_cache` row gone, and `check_section_permission` reflecting the change.
3. Rollback: `supabase/rollbacks/20261204410000_permissions_v21_save_changes.rollback.sql`.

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
1. The SQL function was run once by Main inside a rolled-back transaction on the live database (before the audit-shape and delete-empty-override edits). The current file was not re-run. It must be re-run the same way before it is applied.
2. `enforcementMap.ts` was generated from the measurement by script. Tables without a section tag were assigned to sections by name. Needs a reviewer check.
3. The View and Container never ran against real data.
4. A denial holds only until the user gets another section on the same table (the role check then opens it). The tooltip says so in plain words, but the screen cannot compute that interaction.
5. Counters in the section tree stay visible in the unknown state.
6. `tsconfig.application.json` extends a missing `tsconfig.app.json`, so the repo's own type check does not run. I checked my files with a temporary config. Two type errors remain in UserPermissionsV21Page, identical to the legacy page (stale generated Supabase types).
7. The legacy page is kept behind the flag, unchanged except function names. It still calls `save_user_permissions` and the old matrix RPC.
8. The branch diff is against the local `main` ref (7345dc71), not a fresh fetch. The sandbox could not fetch without a credential at that moment.
