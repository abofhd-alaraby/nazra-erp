import UserPermissionsLegacyPage from "./UserPermissionsLegacyPage";
import UserPermissionsV21Page from "./UserPermissionsV21Page";

/**
 * The v21 screen is the approved design, so it is what this route shows.
 *
 * The legacy page stays as the rollback path, and switching back needs no deploy:
 * build with VITE_PERMISSIONS_V21=false, or in one browser
 * localStorage.setItem('permissions_v21', '0') and reload.
 *
 * The override is read on every render, so a browser that was set to '1' by hand under the old
 * flag keeps the screen, and a browser set to '0' keeps the legacy page.
 */
const v21Enabled = (): boolean => {
  if (import.meta.env.VITE_PERMISSIONS_V21 === "false") return false;
  try {
    return window.localStorage.getItem("permissions_v21") !== "0";
  } catch {
    // no localStorage (private mode, server render): the approved screen, not the old one
    return true;
  }
};

export default function UserPermissionsPage() {
  return v21Enabled() ? (
    <UserPermissionsV21Page />
  ) : (
    <UserPermissionsLegacyPage />
  );
}
