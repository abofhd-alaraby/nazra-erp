import { useCallback } from "react";
import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/hooks/useAuth";

export interface Permission {
  section: string;
  can_view: boolean;
  can_create: boolean;
  can_edit: boolean;
  can_delete: boolean;
}

export interface FieldPermission {
  section: string;
  field_name: string;
  can_view: boolean;
  can_edit: boolean;
}

export interface RoleLimits {
  max_discount_percentage: number;
  max_credit_limit: number;
  max_invoice_amount: number;
}

export function usePermissions() {
  const { user, userRole, loading: sessionLoading } = useAuth();

  const {
    data: customRole,
    isPending: customRolePending,
    isError: customRoleError,
  } = useQuery({
    queryKey: ["user-custom-role", user?.id],
    queryFn: async () => {
      if (!user?.id) return null;

      const { data, error } = await supabase
        .from("user_roles")
        .select("custom_role_id, custom_roles(*)")
        .eq("user_id", user.id)
        .maybeSingle();

      // A returned error is a failed read, not "no custom role": it must reach
      // the callers as an error so nothing falls back to the visible default.
      if (error) throw error;
      return data?.custom_roles || null;
    },
    enabled: !!user?.id,
  });

  const { data: sectionPermissions } = useQuery({
    queryKey: ["section-permissions", customRole?.id],
    queryFn: async () => {
      if (!customRole?.id) return [];

      const { data, error } = await supabase
        .from("role_section_permissions")
        .select("*")
        .eq("role_id", customRole.id);

      if (error) throw error;
      return data || [];
    },
    enabled: !!customRole?.id,
  });

  const {
    data: fieldPermissions,
    isPending: fieldPermissionsRawPending,
    isError: fieldPermissionsError,
  } = useQuery({
    queryKey: ["field-permissions", customRole?.id],
    queryFn: async () => {
      if (!customRole?.id) return [];

      const { data, error } = await supabase
        .from("role_field_permissions")
        .select("*")
        .eq("role_id", customRole.id);

      // Same rule as the role read: an error in the result is a failure.
      if (error) throw error;
      return data || [];
    },
    enabled: !!customRole?.id,
  });

  const { data: roleLimits } = useQuery({
    queryKey: ["role-limits", customRole?.id],
    queryFn: async () => {
      if (!customRole?.id) return null;

      const { data } = await supabase
        .from("role_limits")
        .select("*")
        .eq("role_id", customRole.id)
        .maybeSingle();

      return data;
    },
    enabled: !!customRole?.id,
  });

  // Admin has all permissions
  const isAdmin = userRole === "admin";

  /**
   * Check permission locally (for UI hints only)
   * NOTE: This is NOT authoritative - use verifyPermissionOnServer for critical operations
   */
  // useCallback, not a plain function: callers put this in effect dependency
  // arrays. A function re-created every render makes those effects run every
  // render, which is why they were left out of the arrays in the first place —
  // and leaving it out is what dropped the ?action=new deep links while the
  // permissions were still loading.
  const hasPermission = useCallback(
    (
      section: string,
      action: "view" | "create" | "edit" | "delete",
    ): boolean => {
      if (isAdmin) return true;

      const permission = sectionPermissions?.find((p) => p.section === section);
      if (!permission) return false;

      switch (action) {
        case "view":
          return permission.can_view ?? false;
        case "create":
          return permission.can_create ?? false;
        case "edit":
          return permission.can_edit ?? false;
        case "delete":
          return permission.can_delete ?? false;
        default:
          return false;
      }
    },
    [isAdmin, sectionPermissions],
  );

  const canViewField = (section: string, fieldName: string): boolean => {
    if (isAdmin) return true;

    const permission = fieldPermissions?.find(
      (p) => p.section === section && p.field_name === fieldName,
    );

    // Default to visible if no specific permission set
    return permission?.can_view ?? true;
  };

  const canEditField = (section: string, fieldName: string): boolean => {
    if (isAdmin) return true;

    const permission = fieldPermissions?.find(
      (p) => p.section === section && p.field_name === fieldName,
    );

    return permission?.can_edit ?? true;
  };

  /**
   * Check limit locally (for UI hints only)
   * NOTE: This is NOT authoritative - use verifyFinancialLimitOnServer for critical operations
   */
  const checkLimit = (
    type: "discount" | "credit" | "invoice",
    value: number,
  ): boolean => {
    if (isAdmin) return true;
    if (!roleLimits) return true;

    switch (type) {
      case "discount":
        return value <= (roleLimits.max_discount_percentage || 100);
      case "credit":
        return value <= (roleLimits.max_credit_limit || 999999999);
      case "invoice":
        return value <= (roleLimits.max_invoice_amount || 999999999);
      default:
        return true;
    }
  };

  /**
   * Verify permission on server using database function
   * This is the AUTHORITATIVE check - use for all critical operations
   */
  const verifyPermissionOnServer = async (
    section: string,
    action: "view" | "create" | "edit" | "delete",
  ): Promise<boolean> => {
    if (!user?.id) return false;

    try {
      const { data, error } = await supabase.rpc("check_section_permission", {
        _user_id: user.id,
        _section: section,
        _action: action,
      });

      if (error) {
        console.error("[usePermissions] Server permission check error:", error);
        return false;
      }

      return data === true;
    } catch (err) {
      console.error("[usePermissions] Unexpected error:", err);
      return false;
    }
  };

  /**
   * Verify financial limit on server
   * This is the AUTHORITATIVE check - use for all financial operations
   */
  const verifyFinancialLimitOnServer = async (
    limitType: "discount" | "credit" | "invoice",
    value: number,
  ): Promise<boolean> => {
    if (!user?.id) return false;

    try {
      const { data, error } = await supabase.rpc("check_financial_limit", {
        _user_id: user.id,
        _limit_type: limitType,
        _value: value,
      });

      if (error) {
        console.error("[usePermissions] Server limit check error:", error);
        return false;
      }

      return data === true;
    } catch (err) {
      console.error("[usePermissions] Unexpected error:", err);
      return false;
    }
  };

  return {
    isAdmin,
    customRole,
    sectionPermissions,
    fieldPermissions,
    roleLimits,
    // Local checks (UI hints only)
    hasPermission,
    canViewField,
    /** True while the role's field permissions are still being read. */
    /**
     * Only a query that is actually running counts as pending: React Query
     * reports a disabled query (no custom role, so nothing to read) as pending
     * forever, and that must not keep an output waiting on an answer that can
     * never arrive.
     */
    permissionsPending:
      // An unresolved session means we do not know who is asking yet: that is
      // "unknown", not the visible default.
      sessionLoading ||
      (Boolean(user?.id) && customRolePending) ||
      (Boolean(customRole?.id) && fieldPermissionsRawPending),
    /** A field-permission read failed, so the resolved answer cannot be trusted. */
    permissionsError: Boolean(customRoleError || fieldPermissionsError),
    /** True once the session bootstrap finished and produced a signed-in user. */
    hasAuthenticatedUser: Boolean(user?.id),
    canEditField,
    checkLimit,
    // Server-side checks (authoritative)
    verifyPermissionOnServer,
    verifyFinancialLimitOnServer,
  };
}
