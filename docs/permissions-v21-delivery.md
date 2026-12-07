# Permissions v21 + per-user ceilings: delivery note

Branch: `feat/permissions-v21-limits`, cut from `main` at `de8cfbb8`.
Nothing merged, nothing deployed. No database write and no DDL: the migrations below are files only.

## What is on the branch

The approved v21 screen and the per-user ceilings panel, as one scope, taken from the v21 line
(`feat/permissions-v21c`) plus the ceilings guards (`feat/limits-guards`, tip `18fdad5f`):

| Area | Files |
| --- | --- |
| Screen | `src/pages/admin/user-permissions/PermissionsV21View.tsx`, `PermissionsV21Container.tsx`, `useV21Draft.ts`, `user-permissions-v21.css` |
| Ceilings panel | `LimitsPanel.tsx`, `useUserLimits.ts`, `limitInput.ts`, `__tests__/limitInput.test.ts` |
| Entry + rollback path | `UserPermissionsV21Page.tsx`, `UserPermissionsPage.tsx` (route), `UserPermissionsLegacyPage.tsx` |
| What the screen reads | `src/lib/permissions/featureCatalog.ts`, `enforcementMap.ts`, `__tests__/catalogLive43.ts`, `__tests__/featureCatalog.test.ts`, `__tests__/counters.test.tsx` |
| Database, as text | `supabase/migrations/20261205000100…`, `…000200…`, `…000300…`, `20261206090000_user_limit_overrides.sql`, their four rollbacks, `supabase/verification/permissions_v21_object_inventory.sql` |
| Docs | `docs/permissions-v21-review-pack.md`, `docs/permissions-v21-enforcement-map.md`, this note |

The screen is now the default for the permissions route. The legacy page stays as the rollback
path and needs no deploy: build with `VITE_PERMISSIONS_V21=false`, or in one browser
`localStorage.setItem('permissions_v21','0')` and reload.

## The role source rule

Role decisions read `user_roles.role` (the `app_role` column `has_role` reads), never
`custom_roles.base_role`:

- `UserPermissionsV21Page.tsx:44` reads `user_roles` (`role`, `custom_role_id`, joined `custom_roles` for the display name only).
- `UserPermissionsV21Page.tsx:185` passes that `role` down as `appRole`; `PermissionsV21Container.tsx:66-71` uses it for `role_section_baseline.eq("role", appRole)`.
- `custom_roles.base_role` appears nowhere in `src/`.
- The ceilings RPCs guard on `public.has_role(…, 'admin')` (`20261206090000_user_limit_overrides.sql:200, 287, 384`), and resolve the role ceiling through `user_roles.custom_role_id` → `role_limits` (lines 205, 331, 412), the same path `check_financial_limit` uses. The panel therefore shows the ceiling that is actually enforced.

## What was verified here

| Check | Command | Result |
| --- | --- | --- |
| Types | `NODE_OPTIONS=--max-old-space-size=6144 npx tsc --noEmit` | exit 0 (the default heap OOMs on this repo) |
| Unit tests | `npx vitest run src/lib/permissions src/pages/admin/user-permissions` | 4 files, 54 tests, all green |
| Production build | `npx vite build` | exit 0 |
| Render 1440 | real component, measured 43-row catalog as fixtures | 1440 wide, `scrollWidth == clientWidth` (no horizontal overflow), page 1186 tall |
| Render 390 | same fixtures | 390 wide, `scrollWidth == clientWidth`, page 2125 tall |
| Render, ceilings not enabled | `?sel=limits&limits=off` at 1440 and 390 | panel and sidebar row read "not enabled", no error text, `scrollWidth == clientWidth` at both widths |

The counter test crashed on mount before this branch (`ResizeObserver` does not exist in jsdom,
and the screen watches its two horizontal strips with one); the stub is now in the test, following
the convention of the other component tests. That is the only change made to the inherited code.

## Ceilings: what the screen writes

The panel always sends all three fields; the value it sends is what decides the outcome.

| Case | What is sent | What `save_user_limits` writes |
| --- | --- | --- |
| Field never touched | `null` (the toggle stays on "inherit" and the input carries no custom value) | the column is set `NULL`, which means inherit the role ceiling |
| Field emptied after holding a value | `null`, after a confirm dialog ("you are removing an existing ceiling") | `NULL`, plus `cleared_at = now()` so the removal is recorded |
| User with no override row | nothing is sent until an admin saves; `get_user_limits` finds no row and returns all three as `NULL` | a row is created on save (`20261206090000…:583-586`) |

`0` is written only when an admin types `0` into a custom field and confirms it, which is the
documented meaning: blocked. A new user is therefore not blocked by default; with no row the
effective ceiling is the role's, and a role ceiling of `0` means unlimited (`…:352, 431`).

## What is missing, and who decides

1. **The ceilings migration is not applied.** `20261206090000_user_limit_overrides.sql` (with
   `suspended_at`, the guards and `get_user_limits` / `save_user_limits`) exists as a file. Because
   the screen is already the default route, the ceilings path is **hidden as "not enabled"** while
   `get_user_limits` is missing: the panel and the sidebar row say the feature is not active yet and
   name the pending migration. It is deliberately not shown as a load error, because the cause is a
   migration that has not been applied, not a fault in the screen. A missing function
   (`PGRST202` / `42883`) maps to that state; any other failure still shows the error state. The
   stop switch and the save button are inactive in that state. An earlier revision of this migration
   may be applied on the published database; which revision is there has not been verified from here.
2. **Real-data run.** The view and the container have never run against the published database
   (the renders above use the measured catalog as fixtures, not live rows).
3. **The save paths are untested on the live database.** `save_user_permission_changes` is applied;
   `save_user_limits` is not. No save has been made from the screen.
4. **Partner review** of this branch, then Mohamed's decision, before any merge or deploy.
5. **The account-lock toggle writes from the client.** `toggleActive` in `UserPermissionsV21Page.tsx`
   updates `profiles.is_active` and inserts the `activity_logs` row from the browser, not through an
   RPC. It is inherited from the legacy page and is not part of the permissions save path, but an
   audit row written by the client is not evidence of who did it.
