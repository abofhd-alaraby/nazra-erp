import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { toast } from "sonner";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import PermissionsV21View from "./PermissionsV21View";
import type { ApprovalGrant, MatrixRow, V21Raw } from "./useV21Draft";
import { itemId, type DocType } from "@/lib/permissions/featureCatalog";
import type { ActionKey } from "@/lib/permissions/sections";

interface Props {
  userId: string;
  userName: string;
  roleName: string;
  isSystemRole: boolean;
  isAdminUser: boolean;
  matrix: MatrixRow[] | undefined;
  templates: Array<{ id: string; name: string }>;
  loading: boolean;
}

/** PostgREST / Postgres codes for "this table or function is not deployed yet" */
const isMissing = (e: unknown) => {
  const c = (e as { code?: string } | null)?.code;
  return (
    c === "42P01" ||
    c === "42883" ||
    c === "PGRST205" ||
    c === "PGRST202" ||
    c === "404"
  );
};

export default function PermissionsV21Container(p: Props) {
  const qc = useQueryClient();
  const [resetKey, setResetKey] = useState(0);

  // feature overrides: null means the new table/function is not deployed (fail closed, controls disabled)
  const features = useQuery({
    queryKey: ["v21-feature-overrides", p.userId],
    enabled: Boolean(p.userId),
    retry: false,
    queryFn: async (): Promise<Record<string, boolean> | null> => {
      const { data, error } = await supabase.rpc(
        "user_feature_overrides" as never,
        { _user_id: p.userId } as never,
      );
      if (error) {
        if (isMissing(error)) return null;
        throw error;
      }
      const out: Record<string, boolean> = {};
      (
        (data ?? []) as unknown as Array<{
          section: string;
          feature: string;
          value: boolean;
        }>
      ).forEach((r) => {
        out[itemId(r.section, r.feature)] = r.value;
      });
      return out;
    },
  });

  const approvals = useQuery({
    queryKey: ["v21-approvals", p.userId],
    enabled: Boolean(p.userId),
    retry: false,
    queryFn: async (): Promise<Partial<
      Record<DocType, ApprovalGrant>
    > | null> => {
      const { data, error } = await (
        supabase as unknown as {
          from: (t: string) => {
            select: (c: string) => {
              eq: (
                k: string,
                v: string,
              ) => Promise<{ data: unknown; error: { code?: string } | null }>;
            };
          };
        }
      )
        .from("user_document_approvals")
        .select("doc_type, granted_by, granted_at")
        .eq("user_id", p.userId);
      if (error) {
        if (isMissing(error)) return null;
        throw error;
      }
      const rows = (data ?? []) as Array<{
        doc_type: DocType;
        granted_by: string;
        granted_at: string;
      }>;
      const names: Record<string, string> = {};
      if (rows.length) {
        const { data: ov } = await supabase.rpc("admin_users_overview");
        (
          (ov ?? []) as Array<{
            user_id: string;
            full_name: string | null;
            email: string | null;
          }>
        ).forEach((o) => {
          names[o.user_id] = o.full_name ?? o.email ?? "";
        });
      }
      const out: Partial<Record<DocType, ApprovalGrant>> = {};
      rows.forEach((r) => {
        out[r.doc_type] = {
          by: names[r.granted_by] || undefined,
          at: r.granted_at,
        };
      });
      return out;
    },
  });

  const refresh = () => {
    qc.invalidateQueries({ queryKey: ["user-permission-matrix", p.userId] });
    qc.invalidateQueries({ queryKey: ["v21-feature-overrides", p.userId] });
    qc.invalidateQueries({ queryKey: ["v21-approvals", p.userId] });
    qc.invalidateQueries({ queryKey: ["user-activity-logs", p.userId] });
    setResetKey((k) => k + 1);
  };

  const savePerms = useMutation({
    mutationFn: async (d: {
      matrix: Record<string, Record<string, boolean | null>>;
      features: Record<string, Record<string, boolean | null>>;
    }) => {
      if (Object.keys(d.matrix).length) {
        const { error } = await supabase.rpc("save_user_permissions", {
          _user_id: p.userId,
          _changes: d.matrix,
        });
        if (error) throw error;
      }
      if (Object.keys(d.features).length) {
        const { error } = await supabase.rpc(
          "save_user_feature_overrides" as never,
          { _user_id: p.userId, _changes: d.features } as never,
        );
        if (error) throw error;
      }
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

  const saveApprovals = useMutation({
    mutationFn: async (changes: Record<string, boolean>) => {
      const { error } = await supabase.rpc(
        "set_user_document_approvals" as never,
        { _user_id: p.userId, _changes: changes } as never,
      );
      if (error) throw error;
    },
    onSuccess: () => {
      toast.success("تم حفظ الاعتماد وتسجيله");
      refresh();
    },
    onError: (e: unknown) => {
      logErrorSafely("PermissionsV21.approvals", e);
      toast.error(getSafeErrorMessage(e));
    },
  });

  const loadTemplate = async (roleId: string) => {
    const { data, error } = await supabase
      .from("role_section_permissions")
      .select("section, can_view, can_create, can_edit, can_delete")
      .eq("role_id", roleId);
    if (error) {
      toast.error(getSafeErrorMessage(error));
      return null;
    }
    const tpl: Record<string, Partial<Record<ActionKey, boolean | null>>> = {};
    (data ?? []).forEach((r) => {
      tpl[r.section] = {
        view: r.can_view,
        create: r.can_create,
        edit: r.can_edit,
        delete: r.can_delete,
      };
    });
    toast.success("تم تحميل القالب — راجع التغييرات ثم احفظ");
    return tpl;
  };

  const status =
    p.loading || features.isLoading || approvals.isLoading
      ? "loading"
      : features.isError || approvals.isError
        ? "error"
        : "ready";
  const raw: V21Raw = {
    matrixRows: p.matrix ?? [],
    featureOverrides: features.data ?? null,
    approvals: approvals.data ?? null,
  };

  return (
    <PermissionsV21View
      key={resetKey}
      status={status}
      errorMessage={
        status === "error"
          ? getSafeErrorMessage(features.error ?? approvals.error)
          : undefined
      }
      userName={p.userName}
      roleName={p.roleName}
      isSystemRole={p.isSystemRole}
      isAdminUser={p.isAdminUser}
      templates={p.templates}
      raw={raw}
      featuresUnavailable={features.data === null}
      approvalsUnavailable={approvals.data === null}
      saving={savePerms.isPending || saveApprovals.isPending}
      onSavePermissions={(d) => savePerms.mutate(d)}
      onSaveApprovals={(c) => saveApprovals.mutate(c)}
      onLoadTemplate={loadTemplate}
    />
  );
}
