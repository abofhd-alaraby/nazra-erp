import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { toast } from "sonner";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import PermissionsV21View from "./PermissionsV21View";
import { useUserLimits } from "./useUserLimits";
import type { ItemRow, SectionRow, V21Raw } from "./useV21Draft";
import { SECTIONS, ACTIONS, type ActionKey } from "@/lib/permissions/sections";
import type { CatalogRow } from "@/lib/permissions/featureCatalog";

interface Props {
  userId: string;
  userName: string;
  roleName: string;
  isSystemRole: boolean;
  isAdminUser: boolean;
  customRoleId: string | null;
  /** the user's app role (user_roles.role), used for role_section_baseline */
  appRole: string | null;
  templates: Array<{ id: string; name: string }>;
  loading: boolean;
}

/**
 * Reads come straight from the permission tables, every query bound to the caller's tenant
 * (get_current_tenant()). get_permission_matrix and user_permission_matrix are NOT used.
 * Writes go through the one atomic RPC save_user_permission_changes.
 * Any read error fails closed: the screen shows "غير معرّف" and nothing can be saved.
 */
// the generated Supabase types do not know these tables/functions yet
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

async function must<T>(
  q: PromiseLike<{ data: T | null; error: unknown }>,
): Promise<T> {
  const { data, error } = await q;
  if (error) throw error;
  return (data ?? ([] as unknown)) as T;
}

export default function PermissionsV21Container(p: Props) {
  const qc = useQueryClient();
  const limits = useUserLimits(p.userId);
  const [resetKey, setResetKey] = useState(0);

  const model = useQuery({
    queryKey: ["v21-model", p.userId, p.customRoleId, p.appRole],
    enabled: Boolean(p.userId) && !p.loading,
    retry: false,
    queryFn: async (): Promise<V21Raw> => {
      const tenant = await must<string>(db.rpc("get_current_tenant"));
      if (!tenant) throw new Error("NO_TENANT");

      const [catalog, baseline, rolePerms, overrides, userItems, roleItems] =
        await Promise.all([
          must<CatalogRow[]>(
            db
              .from("permission_catalog")
              .select(
                "key, section, label_ar, group_key, sensitive, sort_order",
              )
              .order("sort_order"),
          ),
          p.appRole
            ? must<Array<{ section: string; action: string }>>(
                db
                  .from("role_section_baseline")
                  .select("section, action")
                  .eq("role", p.appRole),
              )
            : Promise.resolve([]),
          p.customRoleId
            ? must<
                Array<{
                  section: string;
                  can_view: boolean | null;
                  can_create: boolean | null;
                  can_edit: boolean | null;
                  can_delete: boolean | null;
                }>
              >(
                db
                  .from("role_section_permissions")
                  .select("section, can_view, can_create, can_edit, can_delete")
                  .eq("role_id", p.customRoleId),
              )
            : Promise.resolve([]),
          must<
            Array<{
              section: string;
              can_view: boolean | null;
              can_create: boolean | null;
              can_edit: boolean | null;
              can_delete: boolean | null;
            }>
          >(
            db
              .from("user_permission_overrides")
              .select("section, can_view, can_create, can_edit, can_delete")
              .eq("tenant_id", tenant)
              .eq("user_id", p.userId),
          ),
          must<
            Array<{
              item_key: string;
              allowed: boolean;
              created_by: string | null;
              updated_at: string;
            }>
          >(
            db
              .from("user_permission_items")
              .select("item_key, allowed, created_by, updated_at")
              .eq("tenant_id", tenant)
              .eq("user_id", p.userId),
          ),
          p.customRoleId
            ? must<Array<{ item_key: string; allowed: boolean }>>(
                db
                  .from("role_permission_items")
                  .select("item_key, allowed")
                  .eq("tenant_id", tenant)
                  .eq("role_id", p.customRoleId),
              )
            : Promise.resolve([]),
        ]);

      // names for "بواسطة": only when there is something to name
      const names: Record<string, string> = {};
      if (userItems.some((i) => i.created_by)) {
        const { data: ov } = await db.rpc("admin_users_overview");
        (
          (ov ?? []) as Array<{
            user_id: string;
            full_name: string | null;
            email: string | null;
          }>
        ).forEach((o) => (names[o.user_id] = o.full_name ?? o.email ?? ""));
      }

      const base = new Set(baseline.map((b) => `${b.section}.${b.action}`));
      const rp = new Map(rolePerms.map((r) => [r.section, r]));
      const ov = new Map(overrides.map((r) => [r.section, r]));
      const flag = (
        r:
          | {
              can_view: boolean | null;
              can_create: boolean | null;
              can_edit: boolean | null;
              can_delete: boolean | null;
            }
          | undefined,
        a: ActionKey,
      ) => {
        if (!r) return null;
        const v = {
          view: r.can_view,
          create: r.can_create,
          edit: r.can_edit,
          delete: r.can_delete,
        }[a];
        return v ?? null;
      };
      const sectionRows: SectionRow[] = SECTIONS.flatMap((s) =>
        ACTIONS.map((a) => ({
          section: s.key,
          action: a,
          role: base.has(`${s.key}.${a}`) || flag(rp.get(s.key), a) === true,
          override: flag(ov.get(s.key), a),
        })),
      );

      const roleMap = new Map(roleItems.map((r) => [r.item_key, r.allowed]));
      const userMap = new Map(userItems.map((r) => [r.item_key, r]));
      const itemRows: ItemRow[] = catalog.map((c) => {
        const u = userMap.get(c.key);
        return {
          key: c.key,
          role: roleMap.get(c.key) === true,
          override: u ? u.allowed : null,
          by: u?.created_by ? names[u.created_by] || undefined : undefined,
          at: u?.updated_at,
        };
      });
      return { catalog, sectionRows, itemRows };
    },
  });

  const refresh = () => {
    qc.invalidateQueries({ queryKey: ["v21-model", p.userId] });
    qc.invalidateQueries({ queryKey: ["user-activity-logs", p.userId] });
    setResetKey((k) => k + 1);
  };

  const save = useMutation({
    mutationFn: async (d: {
      sections: Record<string, Record<string, boolean | null>>;
      items: Record<string, boolean | null>;
    }) => {
      const { error } = await db.rpc("save_user_permission_changes", {
        _user_id: p.userId,
        _sections: d.sections,
        _items: d.items,
      });
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("تم حفظ الصلاحيات وتسجيلها");
      refresh();
    },
    onError: (e: unknown) => {
      logErrorSafely("PermissionsV21.save", e);
      toast.error(getSafeErrorMessage(e));
    },
  });

  const loadTemplate = async (roleId: string) => {
    try {
      const tenant = await must<string>(db.rpc("get_current_tenant"));
      const [secs, items] = await Promise.all([
        must<
          Array<{
            section: string;
            can_view: boolean | null;
            can_create: boolean | null;
            can_edit: boolean | null;
            can_delete: boolean | null;
          }>
        >(
          db
            .from("role_section_permissions")
            .select("section, can_view, can_create, can_edit, can_delete")
            .eq("role_id", roleId),
        ),
        must<Array<{ item_key: string; allowed: boolean }>>(
          db
            .from("role_permission_items")
            .select("item_key, allowed")
            .eq("tenant_id", tenant)
            .eq("role_id", roleId),
        ),
      ]);
      const sections: Record<
        string,
        Partial<Record<ActionKey, boolean | null>>
      > = {};
      secs.forEach((r) => {
        sections[r.section] = {
          view: r.can_view,
          create: r.can_create,
          edit: r.can_edit,
          delete: r.can_delete,
        };
      });
      const its: Record<string, boolean> = {};
      items.forEach((r) => (its[r.item_key] = r.allowed));
      toast.success("تم تحميل القالب — راجع التغييرات ثم احفظ");
      return { sections, items: its };
    } catch (e) {
      toast.error(getSafeErrorMessage(e));
      return null;
    }
  };

  const status =
    p.loading || model.isLoading
      ? "loading"
      : model.isError
        ? "error"
        : "ready";
  const raw: V21Raw = model.data ?? {
    catalog: [],
    sectionRows: [],
    itemRows: [],
  };
  // an empty catalog means we cannot name what the user may do: fail closed
  const unknown = status === "ready" && raw.catalog.length === 0;

  return (
    <PermissionsV21View
      key={resetKey}
      status={status}
      errorMessage={
        status === "error" ? getSafeErrorMessage(model.error) : undefined
      }
      userName={p.userName}
      roleName={p.roleName}
      isSystemRole={p.isSystemRole}
      isAdminUser={p.isAdminUser}
      templates={p.templates}
      raw={raw}
      unknown={unknown}
      saving={save.isPending}
      onSavePermissions={(d) =>
        save.mutate({ sections: d.matrix, items: d.features })
      }
      onSaveApprovals={(c) => save.mutate({ sections: {}, items: c })}
      onLoadTemplate={loadTemplate}
      limits={limits.view}
      limitsStatus={limits.status}
      limitsSaving={limits.save.isPending}
      limitsError={limits.saveError}
      onSaveLimits={(v) => limits.save.mutate(v)}
    />
  );
}
