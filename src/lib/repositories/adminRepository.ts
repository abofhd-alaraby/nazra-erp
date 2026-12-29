/**
 * Admin Repository — typed access for admin-only domain tables.
 * Consolidates Supabase calls previously scattered across admin UI pages.
 *
 * Tables covered:
 *  - sod_rules
 *  - tenants, user_tenants
 *  - role_section_permissions
 *  - approval_chains
 *  - export_templates
 */

import { supabase } from "@/integrations/supabase/client";
import type { Database, Json } from "@/integrations/supabase/types";
import { mapRepoError } from "./_base";

type SodRule = Database["public"]["Tables"]["sod_rules"]["Row"];
type SodRuleInsert = Database["public"]["Tables"]["sod_rules"]["Insert"];
type SodRuleUpdate = Database["public"]["Tables"]["sod_rules"]["Update"];

type Tenant = Database["public"]["Tables"]["tenants"]["Row"];
type TenantInsert = Database["public"]["Tables"]["tenants"]["Insert"];
type TenantUpdate = Database["public"]["Tables"]["tenants"]["Update"];

type RoleSectionPermission =
  Database["public"]["Tables"]["role_section_permissions"]["Row"];

type ApprovalChain = Database["public"]["Tables"]["approval_chains"]["Row"];
type ApprovalChainInsert =
  Database["public"]["Tables"]["approval_chains"]["Insert"];
type ApprovalChainUpdate =
  Database["public"]["Tables"]["approval_chains"]["Update"];

type ExportTemplate = Database["public"]["Tables"]["export_templates"]["Row"];


/**
 * How many people in this company can approve at all. A chain that needs a second
 * person is worthless in a company that has one: saving it there removes self-approval
 * and leaves nobody to approve, so the company cannot post a single document.
 */
async function countEligibleApprovers(tenantId: string): Promise<number> {
  const { data: members, error } = await supabase
    .from("user_tenants")
    .select("user_id")
    .eq("tenant_id", tenantId);
  if (error) throw mapRepoError(error, "تعذّر التحقق من عدد المعتمدين.");

  const ids = [...new Set((members ?? []).map((m) => m.user_id).filter((id): id is string => !!id))];
  if (ids.length === 0) return 0;

  const { data: roles, error: rolesError } = await supabase
    .from("user_roles")
    .select("user_id, role")
    .in("user_id", ids)
    .in("role", ["admin", "accountant"]);
  if (rolesError) throw mapRepoError(rolesError, "تعذّر التحقق من عدد المعتمدين.");

  return new Set((roles ?? []).map((r) => r.user_id)).size;
}

const INVOICE_CHAIN_NEEDS_A_SECOND_PERSON =
  "لا يمكن حفظ سلسلة اعتماد على الفواتير في شركة فيها أقل من مستخدمين اتنين بصلاحية الاعتماد: " +
  "الفاتورة بتعتمد نفسها، والسلسلة بتمنع ده، فمش هيبقى فيه حد يعتمدها. " +
  "أضف معتمدًا تاني أو سيب الفواتير على الاعتماد الذاتي.";

async function recordInvoiceChainActivation(tenantId: string, chainId: string, entityType: string, active: boolean) {
  const { data: auth } = await supabase.auth.getUser();
  const userId = auth?.user?.id;
  if (!userId) return;
  await supabase.from("activity_logs").insert({
    tenant_id: tenantId,
    user_id: userId,
    action: "approval_chain_activated",
    entity_type: "approval_chain",
    entity_id: chainId,
    entity_name: entityType,
    new_values: { entity_type: entityType, is_active: active },
  });
}

export const adminRepository = {
  // ---------- SoD Rules ----------
  async listSodRules(): Promise<SodRule[]> {
    const { data, error } = await supabase
      .from("sod_rules")
      .select("*")
      .order("created_at", { ascending: false });
    if (error) throw mapRepoError(error, "تعذّر تحميل قواعد فصل المهام.");
    return (data ?? []) as SodRule[];
  },

  async createSodRule(payload: SodRuleInsert): Promise<void> {
    const { error } = await supabase.from("sod_rules").insert(payload);
    if (error) throw mapRepoError(error, "تعذّر إنشاء قاعدة فصل المهام.");
  },

  async updateSodRule(id: string, payload: SodRuleUpdate): Promise<void> {
    const { error } = await supabase
      .from("sod_rules")
      .update(payload)
      .eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر تحديث قاعدة فصل المهام.");
  },

  async deleteSodRule(id: string): Promise<void> {
    const { error } = await supabase.from("sod_rules").delete().eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر حذف قاعدة فصل المهام.");
  },

  // ---------- Tenants ----------
  async listTenants(): Promise<Tenant[]> {
    const { data, error } = await supabase
      .from("tenants")
      .select("*")
      .order("created_at", { ascending: false });
    if (error) throw mapRepoError(error, "تعذّر تحميل قائمة الشركات.");
    return (data ?? []) as Tenant[];
  },

  async listUserTenantCounts(): Promise<Record<string, number>> {
    const { data, error } = await supabase
      .from("user_tenants")
      .select("tenant_id");
    if (error) throw mapRepoError(error, "تعذّر تحميل أعداد المستخدمين.");
    const map: Record<string, number> = {};
    (data ?? []).forEach((row) => {
      map[row.tenant_id] = (map[row.tenant_id] || 0) + 1;
    });
    return map;
  },

  async createTenant(payload: TenantInsert): Promise<void> {
    const { error } = await supabase.from("tenants").insert(payload);
    if (error) throw mapRepoError(error, "تعذّر إنشاء الشركة.");
  },

  async updateTenant(id: string, payload: TenantUpdate): Promise<void> {
    const { error } = await supabase
      .from("tenants")
      .update(payload)
      .eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر تحديث الشركة.");
  },

  // ---------- Role Section Permissions ----------
  async listRolePermissions(
    roleId: string,
  ): Promise<RoleSectionPermission[]> {
    const { data, error } = await supabase
      .from("role_section_permissions")
      .select("*")
      .eq("role_id", roleId);
    if (error) throw mapRepoError(error, "تعذّر نسخ الصلاحيات.");
    return (data ?? []) as RoleSectionPermission[];
  },

  // ---------- Approval Chains ----------
  async listApprovalChains(): Promise<ApprovalChain[]> {
    const { data, error } = await supabase
      .from("approval_chains")
      .select("*")
      .order("entity_type")
      .order("amount_threshold", { ascending: true });
    if (error) throw mapRepoError(error, "تعذّر تحميل قواعد الاعتماد.");
    return (data ?? []) as ApprovalChain[];
  },

  async createApprovalChain(payload: ApprovalChainInsert): Promise<void> {
    const tenantId = payload.tenant_id as string | undefined;
    const isActive = payload.is_active !== false;
    // An invoice chain removes self-approval. In a company with one approver that
    // removes the only way its invoices get approved, so it is refused at save time.
    if (payload.entity_type === "invoice" && isActive && tenantId) {
      if ((await countEligibleApprovers(tenantId)) < 2) {
        throw new Error(INVOICE_CHAIN_NEEDS_A_SECOND_PERSON);
      }
    }
    const { data, error } = await supabase.from("approval_chains").insert(payload).select("id").maybeSingle();
    if (error) throw mapRepoError(error, "تعذّر إنشاء قاعدة الاعتماد.");
    // Activation is a change in how the company approves, so it is recorded.
    if (payload.entity_type === "invoice" && isActive && tenantId && data?.id) {
      await recordInvoiceChainActivation(tenantId, data.id, payload.entity_type, isActive);
    }
  },

  async updateApprovalChain(
    id: string,
    payload: ApprovalChainUpdate,
  ): Promise<void> {
    const { data: current, error: readError } = await supabase
      .from("approval_chains")
      .select("entity_type, tenant_id, is_active")
      .eq("id", id)
      .maybeSingle();
    if (readError) throw mapRepoError(readError, "تعذّر تحديث قاعدة الاعتماد.");

    const entityType = (payload.entity_type ?? current?.entity_type) as string | undefined;
    const tenantId = (payload.tenant_id ?? current?.tenant_id) as string | undefined;
    const isActive = (payload.is_active ?? current?.is_active) !== false;

    if (entityType === "invoice" && isActive && tenantId) {
      if ((await countEligibleApprovers(tenantId)) < 2) {
        throw new Error(INVOICE_CHAIN_NEEDS_A_SECOND_PERSON);
      }
    }

    const { error } = await supabase
      .from("approval_chains")
      .update(payload)
      .eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر تحديث قاعدة الاعتماد.");

    const wasActive = current?.is_active !== false;
    if (entityType === "invoice" && isActive && !wasActive && tenantId) {
      await recordInvoiceChainActivation(tenantId, id, entityType, isActive);
    }
  },

  async deleteApprovalChain(id: string): Promise<void> {
    const { error } = await supabase
      .from("approval_chains")
      .delete()
      .eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر حذف قاعدة الاعتماد.");
  },

  // ---------- Export Templates ----------
  async listAllExportTemplates(): Promise<ExportTemplate[]> {
    const { data, error } = await supabase
      .from("export_templates")
      .select("*")
      .order("section")
      .order("is_default", { ascending: false });
    if (error) throw mapRepoError(error, "تعذّر تحميل قوالب التصدير.");
    return (data ?? []) as ExportTemplate[];
  },

  async deleteExportTemplate(id: string): Promise<void> {
    const { error } = await supabase
      .from("export_templates")
      .delete()
      .eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر حذف القالب.");
  },

  async setExportTemplateDefault(
    id: string,
    section: string,
    isDefault: boolean,
  ): Promise<void> {
    if (!isDefault) {
      const { error: clearErr } = await supabase
        .from("export_templates")
        .update({ is_default: false })
        .eq("section", section);
      if (clearErr) throw mapRepoError(clearErr, "تعذّر تحديث القوالب.");
    }
    const { error } = await supabase
      .from("export_templates")
      .update({ is_default: !isDefault })
      .eq("id", id);
    if (error) throw mapRepoError(error, "تعذّر تحديث القالب الافتراضي.");
  },
};

export type {
  SodRule,
  Tenant,
  RoleSectionPermission,
  ApprovalChain,
  ExportTemplate,
};
export type { Json };
