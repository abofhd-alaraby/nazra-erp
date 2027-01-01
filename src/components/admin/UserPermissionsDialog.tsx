import { useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { toast } from "sonner";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import { Loader2, Check, X, Minus } from "@/ui/icons";

/**
 * Per-user permission grid.
 *
 * Each section × action is tri-state:
 *   inherit (—)  fall back to the user's role permissions
 *   allow   (✓)  explicit grant for this user
 *   deny    (✗)  explicit denial for this user
 *
 * Stored in public.user_permission_overrides; the app resolves the effective
 * permission through public.effective_section_permission().
 */

const SECTION_LABELS: Record<string, string> = {
  dashboard: "لوحة التحكم",
  customers: "العملاء",
  invoices: "الفواتير",
  quotations: "عروض الأسعار",
  sales_orders: "أوامر البيع",
  products: "المنتجات",
  inventory: "المخزون",
  purchase_orders: "أوامر الشراء",
  suppliers: "الموردون",
  payments: "المدفوعات",
  reports: "التقارير",
  accounting: "المحاسبة والقيود",
  expenses: "المصروفات",
  treasury: "الخزينة",
  employees: "الموظفون",
  attendance: "الحضور",
  tasks: "المهام",
  settings: "الإعدادات",
};

const ACTIONS = [
  { key: "can_view", label: "عرض" },
  { key: "can_create", label: "إنشاء" },
  { key: "can_edit", label: "تعديل" },
  { key: "can_delete", label: "حذف" },
] as const;

type ActionKey = (typeof ACTIONS)[number]["key"];
type TriState = "inherit" | "allow" | "deny";

interface Props {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  userId: string;
  userName: string;
}

const toTri = (value: boolean | null | undefined): TriState =>
  value === true ? "allow" : value === false ? "deny" : "inherit";

const fromTri = (state: TriState): boolean | null =>
  state === "allow" ? true : state === "deny" ? false : null;

export function UserPermissionsDialog({
  open,
  onOpenChange,
  userId,
  userName,
}: Props) {
  const queryClient = useQueryClient();
  const [draft, setDraft] = useState<
    Record<string, Partial<Record<ActionKey, TriState>>>
  >({});

  const { data: tenantId } = useQuery({
    queryKey: ["current-tenant-id"],
    queryFn: async () => {
      const { data, error } = await supabase.rpc("get_current_tenant");
      if (error) throw error;
      return data as string;
    },
    enabled: open,
  });

  const { data: overrides, isLoading } = useQuery({
    queryKey: ["user-permission-overrides", userId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("user_permission_overrides")
        .select("section, can_view, can_create, can_edit, can_delete")
        .eq("user_id", userId);
      if (error) throw error;
      return data ?? [];
    },
    enabled: open,
  });

  const sections = useMemo(() => {
    const fromOverrides = (overrides ?? []).map((o) => o.section as string);
    const all = new Set([...Object.keys(SECTION_LABELS), ...fromOverrides]);
    return [...all].sort((a, b) =>
      (SECTION_LABELS[a] ?? a).localeCompare(SECTION_LABELS[b] ?? b, "ar"),
    );
  }, [overrides]);

  const stateOf = (section: string, action: ActionKey): TriState => {
    const edited = draft[section]?.[action];
    if (edited) return edited;
    const row = (overrides ?? []).find((o) => o.section === section) as
      Record<string, boolean | null> | undefined;
    return row ? toTri(row[action] as boolean | null) : "inherit";
  };

  const cycle = (section: string, action: ActionKey) => {
    // `as const` keeps this a TriState literal: the plain lookup widens to `string`.
    const next: TriState = (
      { inherit: "allow", allow: "deny", deny: "inherit" } as const
    )[stateOf(section, action)];
    setDraft((prev) => ({
      ...prev,
      [section]: { ...prev[section], [action]: next },
    }));
  };

  const saveMutation = useMutation({
    mutationFn: async () => {
      if (!tenantId) throw new Error("لا يوجد مستأجر حالي");
      const rows = sections.map((section) => ({
        tenant_id: tenantId,
        user_id: userId,
        section,
        can_view: fromTri(stateOf(section, "can_view")),
        can_create: fromTri(stateOf(section, "can_create")),
        can_edit: fromTri(stateOf(section, "can_edit")),
        can_delete: fromTri(stateOf(section, "can_delete")),
      }));
      const { error } = await supabase
        .from("user_permission_overrides")
        .upsert(rows, { onConflict: "tenant_id,user_id,section" });
      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({
        queryKey: ["user-permission-overrides", userId],
      });
      setDraft({});
      toast.success("تم حفظ صلاحيات المستخدم");
      onOpenChange(false);
    },
    onError: (error: unknown) => {
      logErrorSafely("UserPermissionsDialog.save", error);
      toast.error(getSafeErrorMessage(error));
    },
  });

  const renderCell = (section: string, action: ActionKey) => {
    const state = stateOf(section, action);
    const Icon = state === "allow" ? Check : state === "deny" ? X : Minus;
    const classes =
      state === "allow"
        ? "bg-success/10 text-success border-success/30"
        : state === "deny"
          ? "bg-destructive/10 text-destructive border-destructive/30"
          : "bg-muted text-muted-foreground border-border";
    return (
      <Button
        type="button"
        variant="outline"
        size="sm"
        className={`h-8 w-16 gap-1 ${classes}`}
        onClick={() => cycle(section, action)}
        aria-label={`${SECTION_LABELS[section] ?? section} - ${action} - ${state}`}
      >
        <Icon className="h-3.5 w-3.5" />
        <span className="text-[11px]">
          {state === "inherit"
            ? "وراثة"
            : state === "allow"
              ? "مسموح"
              : "ممنوع"}
        </span>
      </Button>
    );
  };

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-w-3xl">
        <DialogHeader>
          <DialogTitle>صلاحيات {userName}</DialogTitle>
          <DialogDescription>
            كل خيار بيبدأ «وراثة» من دور المستخدم. اضغط الخانة لتبديلها بين
            وراثة / مسموح / ممنوع، والتعديل هنا يغلب صلاحية الدور.
          </DialogDescription>
        </DialogHeader>

        {isLoading ? (
          <div className="flex items-center justify-center py-8">
            <Loader2 className="h-6 w-6 animate-spin text-muted-foreground" />
          </div>
        ) : (
          <div className="max-h-[60vh] overflow-y-auto rounded-md border">
            <table className="w-full text-sm">
              <thead className="sticky top-0 bg-muted/60 backdrop-blur">
                <tr>
                  <th className="p-2 text-start font-medium">القسم</th>
                  {ACTIONS.map((a) => (
                    <th key={a.key} className="p-2 text-center font-medium">
                      {a.label}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {sections.map((section) => (
                  <tr key={section} className="border-t">
                    <td className="p-2">
                      <span className="flex items-center gap-2">
                        {SECTION_LABELS[section] ?? section}
                        {!SECTION_LABELS[section] && (
                          <Badge variant="outline" className="text-[10px]">
                            قسم جديد
                          </Badge>
                        )}
                      </span>
                    </td>
                    {ACTIONS.map((a) => (
                      <td key={a.key} className="p-2 text-center">
                        {renderCell(section, a.key)}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        <DialogFooter>
          <Button variant="outline" onClick={() => onOpenChange(false)}>
            إلغاء
          </Button>
          <Button
            onClick={() => saveMutation.mutate()}
            disabled={saveMutation.isPending || !tenantId}
          >
            {saveMutation.isPending && (
              <Loader2 className="me-2 h-4 w-4 animate-spin" />
            )}
            حفظ الصلاحيات
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
