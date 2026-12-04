import UserPermissionsLegacyPage from "./UserPermissionsLegacyPage";
import UserPermissionsV21Page from "./UserPermissionsV21Page";

/**
 * The v21 screen is behind a flag until equivalence with the legacy page is confirmed.
 * Open it with VITE_PERMISSIONS_V21=true at build time, or per browser with
 * localStorage.setItem('permissions_v21', '1'). Default: the legacy page, unchanged.
 */
const v21Enabled = (): boolean => {
  if (import.meta.env.VITE_PERMISSIONS_V21 === "true") return true;
  try {
    return (
      typeof window !== "undefined" &&
      window.localStorage.getItem("permissions_v21") === "1"
    );
  } catch {
    return false;
  }
};

export default function UserPermissionsPage() {
  return v21Enabled() ? (
    <UserPermissionsV21Page />
  ) : (
    <UserPermissionsLegacyPage />
  );
}
