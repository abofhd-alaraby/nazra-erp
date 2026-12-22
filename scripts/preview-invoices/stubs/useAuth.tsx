/**
 * Preview auth: an admin user, no network. The published database is frozen, so the
 * screen is rendered with a fixed identity instead of a real session.
 */
import type { PropsWithChildren } from "react";

const USER = {
  id: "00000000-0000-0000-0000-000000000001",
  email: "preview@local",
  user_metadata: { full_name: "معاينة" },
  app_metadata: {},
};

export function useAuth() {
  return {
    user: USER as never,
    session: { user: USER, access_token: "preview" } as never,
    loading: false,
    userRole: "admin" as never,
    initError: null,
    retryInit: () => {},
    signIn: async () => ({ error: null }),
    signUp: async () => ({ error: null }),
    signOut: async () => {},
  };
}

export function AuthProvider({ children }: PropsWithChildren) {
  return <>{children}</>;
}
