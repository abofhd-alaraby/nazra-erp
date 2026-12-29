import { supabase } from "@/integrations/supabase/client";
import { fromServer, type ServerDerivedTenantId } from "@/kernel/tenant";

/**
 * BND-05 — Tenant → Data (ADR-0045).
 *
 * The tenant identity used by this module has ZERO client authority: it is
 * always the value returned by the server RPC `get_current_tenant()`, which
 * resolves the tenant from `auth.uid()`. Nothing here may accept a tenant id
 * from component state, storage, query string or user input, and the database
 * enforces the same rule independently through RESTRICTIVE RLS policies, so a
 * compromised client cannot widen its own scope.
 */

export interface Tenant {
  id: string;
  name: string;
  slug: string;
  domain: string | null;
  settings: Record<string, unknown>;
  subscription_tier: string;
  is_active: boolean;
  created_at: string;
  updated_at: string;
}

export interface UserTenant {
  id: string;
  user_id: string;
  tenant_id: string;
  role: string;
  is_default: boolean;
  joined_at: string;
  tenant?: Tenant;
}

// Cache for current tenant
let currentTenantCache: Tenant | null = null;
let currentTenantId: ServerDerivedTenantId | null = null;

/**
 * Get the current tenant ID from the database
 */
export async function getCurrentTenantId(): Promise<ServerDerivedTenantId | null> {
  if (currentTenantId) {
    return currentTenantId;
  }
  // Server-derived only: no client-supplied fallback is permitted here.

  const { data, error } = await supabase.rpc("get_current_tenant");

  if (error) {
    if (import.meta.env.DEV) {
      console.error("Error getting current tenant:", error);
    }
    return null;
  }

  currentTenantId = data ? fromServer(data) : null;
  return data ? fromServer(data) : null;
}

/**
 * Get the current tenant details
 */
export async function getCurrentTenant(): Promise<Tenant | null> {
  if (currentTenantCache) {
    return currentTenantCache;
  }

  const tenantId = await getCurrentTenantId();
  if (!tenantId) {
    return null;
  }

  const { data, error } = await supabase
    .from("tenants")
    .select("*")
    .eq("id", tenantId)
    .single();

  if (error) {
    if (import.meta.env.DEV) {
      console.error("Error fetching tenant:", error);
    }
    return null;
  }

  currentTenantCache = data as Tenant;
  return currentTenantCache;
}

/**
 * Get all tenants the current user belongs to
 */
export async function getUserTenants(): Promise<UserTenant[]> {
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    return [];
  }

  const { data, error } = await supabase
    .from("user_tenants")
    .select(
      `
      *,
      tenant:tenants(*)
    `,
    )
    .eq("user_id", user.id);

  if (error) {
    if (import.meta.env.DEV) {
      console.error("Error fetching user tenants:", error);
    }
    return [];
  }

  return data as UserTenant[];
}

/**
 * Switch to a different tenant
 */
export async function switchTenant(tenantId: string): Promise<boolean> {
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    return false;
  }

  // Atomic tenant switch via SQL function
  const { data, error } = await supabase.rpc("switch_user_tenant", {
    _user_id: user.id,
    _tenant_id: tenantId,
  });

  if (error) {
    if (import.meta.env.DEV) {
      console.error("Error switching tenant:", error);
    }
    return false;
  }

  if (!data) {
    return false;
  }

  // Clear cache
  clearTenantCache();

  return true;
}

/**
 * Clear the tenant cache (call on logout or tenant switch)
 */
export function clearTenantCache(): void {
  currentTenantCache = null;
  currentTenantId = null;
}

/**
 * Create a new tenant
 */
export async function createTenant(
  name: string,
  slug: string,
  domain?: string,
): Promise<Tenant | null> {
  const { data, error } = await supabase
    .from("tenants")
    .insert({
      name,
      slug,
      domain: domain || null,
    })
    .select()
    .single();

  if (error) {
    if (import.meta.env.DEV) {
      console.error("Error creating tenant:", error);
    }
    return null;
  }

  return data as Tenant;
}

/**
 * Add a user to a tenant
 */
export async function addUserToTenant(
  userId: string,
  tenantId: string,
  role: string = "member",
  isDefault: boolean = false,
): Promise<boolean> {
  const { error } = await supabase.from("user_tenants").insert({
    user_id: userId,
    tenant_id: tenantId,
    role,
    is_default: isDefault,
  });

  if (error) {
    if (import.meta.env.DEV) {
      console.error("Error adding user to tenant:", error);
    }
    return false;
  }

  return true;
}

/**
 * Check if user belongs to a specific tenant
 */
export async function isUserInTenant(tenantId: string): Promise<boolean> {
  const { data, error } = await supabase.rpc("is_tenant_member", {
    _user_id: (await supabase.auth.getUser()).data.user?.id ?? "",
    _tenant_id: tenantId,
  });

  if (error) {
    return false;
  }

  return data as boolean;
}
