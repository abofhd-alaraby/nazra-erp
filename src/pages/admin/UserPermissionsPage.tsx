import { useMemo, useState } from "react";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { useNavigate, useParams } from "@tanstack/react-router";
import { supabase } from "@/integrations/supabase/client";
import { toast } from "sonner";
import { RoleGuard } from "@/components/auth/RoleGuard";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Switch } from "@/components/ui/switch";
import { Badge } from "@/components/ui/badge";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import {
  ChevronRight,
  Shield,
  Clock,
  KeyRound,
  Search,
  Lock,
  Loader2,
  AlertTriangle,
  ArrowLeftRight,
  Save,
} from "@/ui/icons";
import {
  SECTIONS,
  SECTION_GROUPS,
  SECTION_LABEL,
  ACTIONS,
  ACTION_LABEL,
  emptyFlags,
  isAllNull,
  effectiveFlag,
  toggleLabel,
  TOGGLE_GROUPS,
  type ActionKey,
  type SectionFlags,
  type SectionKey,
} from "@/lib/permissions/sections";
import {
  formatDateTime,
  formatDateTimeWithSeconds,
  formatNumber,
} from "@/lib/format";

type Draft = Record<string, SectionFlags>;

interface RolePermRow {
  section: string;
  can_view: boolean | null;
  can_create: boolean | null;
  can_edit: boolean | null;
  can_delete: boolean | null;
}

interface OverrideRow extends RolePermRow {
  id: string;
  user_id: string;
}

const flagFromRow = (row?: RolePermRow | null): SectionFlags => ({
  view: row?.can_view ?? null,
  create: row?.can_create ?? null,
  edit: row?.can_edit ?? null,
  delete: row?.can_delete ?? null,
});

const roleFlag = (row: RolePermRow | undefined, action: ActionKey): boolean => {
  if (!row) return false;
  if (action === "view") return Boolean(row.can_view);
  if (action === "create") return Boolean(row.can_create);
  if (action === "edit") return Boolean(row.can_edit);
  return Boolean(row.can_delete);
};

const ACTION_COLUMN: Record<ActionKey, keyof RolePermRow> = {
  view: "can_view",
  create: "can_create",
  edit: "can_edit",
  delete: "can_delete",
};

function UserPermissionsPageInner() {
  const params = useParams({ from: "/_app/admin/user-permissions/$userId" });
  const uuidPattern =
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const userId = uuidPattern.test(params.userId) ? params.userId : "";
  const navigate = useNavigate();
  const queryClient = useQueryClient();

  const [draft, setDraft] = useState<Draft | null>(null);
  const [selected, setSelected] = useState<SectionKey>("invoices");
  const [detailSearch, setDetailSearch] = useState("");
  const [compareWithRole, setCompareWithRole] = useState(true);
  const [logType, setLogType] = useState("all");
  const [logSearch, setLogSearch] = useState("");

  const { data: overview } = useQuery({
    queryKey: ["admin-users-overview"],
    queryFn: async () => {
      const { data, error } = await supabase.rpc("admin_users_overview");
      if (error) throw error;
      return (data ?? []) as Array<{
        user_id: string;
        email: string | null;
        full_name: string | null;
        last_sign_in_at: string | null;
        is_active: boolean | null;
      }>;
    },
  });

  const { data: userRole, isLoading: roleLoading } = useQuery({
    queryKey: ["user-role", userId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("user_roles")
        .select(
          "id, user_id, role, custom_role_id, custom_roles(id, name, color)",
        )
        .eq("user_id", userId)
        .maybeSingle();
      if (error) throw error;
      return data as {
        id: string;
        user_id: string;
        role: string;
        custom_role_id: string | null;
        custom_roles: { id: string; name: string; color: string | null } | null;
      } | null;
    },
  });

  const { data: matrix } = useQuery({
    queryKey: ["user-permission-matrix", userId],
    queryFn: async () => {
      const { data, error } = await supabase.rpc("user_permission_matrix", {
        _user_id: userId,
      });
      if (error) throw error;
      return (data ?? []) as Array<{
        section: string;
        action: ActionKey;
        role_baseline: boolean;
        section_permission: boolean;
        override_value: boolean | null;
        effective: boolean;
      }>;
    },
  });

  const { data: sensitiveCount } = useQuery({
    queryKey: ["sensitive-access-count"],
    queryFn: async () => {
      const { data, error } = await supabase.rpc(
        "count_users_with_sensitive_access",
      );
      if (error) throw error;
      return data as unknown as number;
    },
  });

  const { data: customRoles } = useQuery({
    queryKey: ["custom-roles-active"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("custom_roles")
        .select("id, name, color")
        .eq("is_active", true)
        .order("name");
      if (error) throw error;
      return (data ?? []) as Array<{
        id: string;
        name: string;
        color: string | null;
      }>;
    },
  });

  const { data: logs } = useQuery({
    queryKey: ["user-activity-logs", userId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("activity_logs")
        .select(
          "id, action, entity_type, entity_name, old_values, new_values, created_at, user_id",
        )
        .or(`entity_id.eq.${userId},user_id.eq.${userId}`)
        .order("created_at", { ascending: false })
        .limit(200);
      if (error) throw error;
      return (data ?? []) as Array<{
        id: string;
        action: string;
        entity_type: string | null;
        entity_name: string | null;
        old_values: Record<string, unknown> | null;
        new_values: Record<string, unknown> | null;
        created_at: string;
        user_id: string | null;
      }>;
    },
  });

  // what the role grants today: the policy baseline OR the custom role's section row
  const roleBySection = useMemo(() => {
    const map: Record<string, RolePermRow> = {};
    (matrix ?? []).forEach((m) => {
      const row: RolePermRow = map[m.section] ?? {
        section: m.section,
        can_view: false,
        can_create: false,
        can_edit: false,
        can_delete: false,
      };
      const value = Boolean(m.role_baseline || m.section_permission);
      if (m.action === "view") row.can_view = value;
      else if (m.action === "create") row.can_create = value;
      else if (m.action === "edit") row.can_edit = value;
      else row.can_delete = value;
      map[m.section] = row;
    });
    return map;
  }, [matrix]);

  // stored override per section/action, used for both the draft and the save-bar counts
  const storedOverride = useMemo(() => {
    const map: Record<string, SectionFlags> = {};
    SECTIONS.forEach((s) => {
      map[s.key] = emptyFlags();
    });
    (matrix ?? []).forEach((m) => {
      map[m.section] = {
        ...(map[m.section] ?? emptyFlags()),
        [m.action]: m.override_value,
      };
    });
    return map;
  }, [matrix]);

  const currentDraft: Draft = useMemo(() => {
    if (draft) return draft;
    return storedOverride;
  }, [draft, storedOverride]);

  const person = overview?.find((o) => o.user_id === userId);
  const roleName = userRole?.custom_roles?.name ?? userRole?.role ?? "—";
  // admin always passes check_section_permission, even with an explicit deny override,
  // so the toggles are shown read-only instead of pretending they work.
  const isAdminUser = userRole?.role === "admin";

  const changes = useMemo(() => {
    const opened: string[] = [];
    const closed: string[] = [];
    SECTIONS.forEach((s) => {
      ACTIONS.forEach((a) => {
        const value = currentDraft[s.key]?.[a] ?? null;
        const stored = storedOverride[s.key]?.[a] ?? null;
        if (value === stored) return;
        if (value === true) opened.push(`${s.key}.${a}`);
        if (value === false) closed.push(`${s.key}.${a}`);
      });
    });
    return { opened, closed };
  }, [currentDraft, storedOverride]);

  const setFlag = (
    section: string,
    action: ActionKey,
    value: boolean | null,
  ) => {
    setDraft((prev) => {
      const base = { ...(prev ?? currentDraft) };
      base[section] = { ...(base[section] ?? emptyFlags()), [action]: value };
      return base;
    });
  };

  const setGroup = (
    section: string,
    actions: ActionKey[],
    value: boolean | null,
  ) => {
    setDraft((prev) => {
      const base = { ...(prev ?? currentDraft) };
      const next = { ...(base[section] ?? emptyFlags()) };
      actions.forEach((a) => {
        next[a] = value;
      });
      base[section] = next;
      return base;
    });
  };

  const applyTemplate = async (roleId: string) => {
    const { data, error } = await supabase
      .from("role_section_permissions")
      .select("section, can_view, can_create, can_edit, can_delete")
      .eq("role_id", roleId);
    if (error) {
      toast.error(getSafeErrorMessage(error));
      return;
    }
    const next: Draft = {};
    SECTIONS.forEach((s) => {
      next[s.key] = emptyFlags();
    });
    ((data ?? []) as RolePermRow[]).forEach((r) => {
      next[r.section] = flagFromRow(r);
    });
    setDraft(next);
    toast.success("تم تحميل القالب — راجع التغييرات ثم احفظ");
  };

  const saveMutation = useMutation({
    mutationFn: async () => {
      // only sections whose stored override actually changed, and only changed actions
      const payload: Record<string, Record<string, boolean | null>> = {};
      SECTIONS.forEach((s) => {
        const flags = currentDraft[s.key] ?? emptyFlags();
        const stored = storedOverride[s.key] ?? emptyFlags();
        const changed: Record<string, boolean | null> = {};
        ACTIONS.forEach((a) => {
          if (flags[a] !== stored[a]) changed[a] = flags[a];
        });
        if (Object.keys(changed).length > 0) payload[s.key] = changed;
      });

      if (Object.keys(payload).length === 0) {
        return { ok: true, changed: 0 };
      }

      if (!userId) {
        throw new Error("معرّف المستخدم غير صالح");
      }

      const { data, error } = await supabase.rpc("save_user_permissions", {
        _user_id: userId,
        _changes: payload,
      });
      if (error) throw error;
      return { ok: true, changed: Object.keys(payload).length, result: data };
    },
    onSuccess: (res) => {
      setDraft(null);
      queryClient.invalidateQueries({
        queryKey: ["user-permission-matrix", userId],
      });
      queryClient.invalidateQueries({
        queryKey: ["user-activity-logs", userId],
      });
      toast.success(
        res.changed === 0 ? "مفيش تغييرات للحفظ" : "تم حفظ الصلاحيات وتسجيلها",
      );
    },
    onError: (error: unknown) => {
      logErrorSafely("UserPermissionsPage.save", error);
      toast.error(getSafeErrorMessage(error));
    },
  });

  const toggleActive = useMutation({
    mutationFn: async (active: boolean) => {
      if (!userId) {
        throw new Error("معرّف المستخدم غير صالح");
      }
      // التحديث والتسجيل في نفس الدالة على السيرفر: العميل مش بيكتب في activity_logs مباشرة
      const { data, error } = await supabase.rpc("admin_set_user_active", {
        _user_id: userId,
        _active: active,
      });
      // الخطأ بيتفحص هنا: من غيره الشاشة بتقول «تم» والكتابة فاشلة
      if (error) throw error;
      // الحالة بتتأكد من رد السيرفر، مش من الحالة المحلية
      if (data !== true) {
        throw new Error("السيرفر لم يؤكد تغيير الحالة");
      }
      return data;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["admin-users-overview"] });
      queryClient.invalidateQueries({
        queryKey: ["user-permission-matrix", userId],
      });
      // الرسالة على رد النداء، مش على قراءة جديدة: «تم تنفيذ الطلب» مش «الحالة اتغيّرت»
      toast.success("تم تنفيذ طلب تغيير الحالة");
    },
    onError: async (error: unknown) => {
      logErrorSafely("UserPermissionsPage.toggleActive", error);
      // الخطأ مش إثبات فشل: نعيد قراءة الحالة من السيرفر ونعرض اللي رجع فعلًا.
      // refetchQueries في v5 بترجّع Promise<void>، فالحالة بتتقرأ بـgetQueryState بعد الـawait
      try {
        await queryClient.refetchQueries({
          queryKey: ["admin-users-overview"],
        });
        const state = queryClient.getQueryState(["admin-users-overview"]);
        const rereadFailed = !state || state.status === "error";
        toast.error(
          rereadFailed
            ? "تعذّر التأكد من الحالة، حدّث الصفحة"
            : "تعذّر تأكيد تغيير الحالة — الحالة المعروضة هي آخر حالة من السيرفر",
        );
      } catch {
        toast.error("تعذّر التأكد من الحالة، حدّث الصفحة");
      }
    },
  });

  const sendResetLink = async () => {
    if (!person?.email) {
      toast.error("لا يوجد بريد إلكتروني لهذا المستخدم");
      return;
    }
    const { error } = await supabase.auth.resetPasswordForEmail(person.email, {
      redirectTo: `${window.location.origin}/reset-password`,
    });
    if (error) {
      toast.error(getSafeErrorMessage(error));
      return;
    }
    toast.success(`تم إرسال رابط إعادة التعيين إلى ${person.email}`);
  };

  const selectedDef = SECTIONS.find((s) => s.key === selected) ?? SECTIONS[0];
  const selectedFlags = currentDraft[selectedDef.key] ?? emptyFlags();
  const selectedRoleRow = roleBySection[selectedDef.key];

  // the sections list always shows every section; the search filters permissions
  const filteredSections = SECTIONS;

  const logsFiltered = (logs ?? []).filter((l) => {
    const typeOk =
      logType === "all" ||
      (logType === "permissions" && l.action.startsWith("permission")) ||
      (logType === "login" &&
        (l.action.includes("login") || l.action.includes("sign"))) ||
      (logType === "data" && !l.action.startsWith("permission"));
    const searchOk =
      !logSearch ||
      l.action.includes(logSearch) ||
      (l.entity_name ?? "").includes(logSearch);
    return typeOk && searchOk;
  });

  if (roleLoading) {
    return (
      <div className="flex items-center justify-center py-24 text-muted-foreground">
        <Loader2 className="h-5 w-5 animate-spin" />
      </div>
    );
  }

  return (
    <div className="flex flex-col gap-4 p-4">
      {/* header */}
      <div className="flex items-center gap-3">
        <Button
          variant="outline"
          size="icon"
          onClick={() => navigate({ to: "/admin/users" })}
        >
          <ChevronRight className="h-4 w-4" />
        </Button>
        <div className="grid h-10 w-10 place-items-center rounded-xl bg-indigo-50 text-sm font-bold text-indigo-700">
          {(person?.full_name ?? person?.email ?? "؟").slice(0, 2)}
        </div>
        <div>
          <div className="text-base font-bold leading-tight">
            {person?.full_name ?? "مستخدم بدون اسم"}
          </div>
          <div className="text-xs text-muted-foreground">
            {person?.email ?? "—"}
            {person?.last_sign_in_at
              ? ` · آخر دخول ${formatDateTime(new Date(person.last_sign_in_at))}`
              : ""}
          </div>
        </div>
        <Badge variant="secondary" className="bg-cyan-50 text-cyan-800">
          {roleName}
        </Badge>
        <Badge variant={person?.is_active ? "default" : "destructive"}>
          {person?.is_active ? "نشط" : "موقوف"}
        </Badge>
        <div className="ms-auto flex items-center gap-2 rounded-lg border bg-card px-3 py-1.5">
          <div>
            <div className="text-[11px] font-semibold">كل الصلاحيات</div>
            <div className="text-[9px] text-muted-foreground">
              {isAdminUser ? "ممنوحة بحكم دور مدير النظام" : "مدير النظام فقط"}
            </div>
          </div>
          <Switch checked={isAdminUser} disabled />
          <span className="rounded bg-muted px-1.5 text-[9px] font-semibold text-muted-foreground">
            مقفول
          </span>
        </div>
      </div>

      {/* security banner */}
      {(() => {
        const sensitiveHolders = sensitiveCount ?? 0;
        return (
          <div className="flex items-center gap-2 rounded-xl border border-amber-200 bg-amber-50/60 px-3 py-2 text-xs text-amber-900">
            <AlertTriangle className="h-4 w-4" />
            <span>
              <b>تنبيه أمني:</b> {sensitiveHolders} مستخدم عندهم وصول للبيانات
              المالية الحساسة (المدفوعات، المحاسبة، المصروفات، الخزينة).
              الصلاحيات دي بتتفتح لكل مستخدم على حدة من تاب الصلاحيات — راجعها
              قبل الحفظ.
            </span>
          </div>
        );
      })()}

      <Tabs defaultValue="permissions" className="flex flex-col gap-3">
        <TabsList className="w-fit">
          <TabsTrigger value="permissions" className="gap-2">
            <Shield className="h-4 w-4" /> الصلاحيات
            <span className="rounded bg-muted px-1.5 text-[10px]">
              {SECTIONS.length}
            </span>
          </TabsTrigger>
          <TabsTrigger value="log" className="gap-2">
            <Clock className="h-4 w-4" /> السجل
            <span className="rounded bg-muted px-1.5 text-[10px]">
              {logs?.length ?? 0}
            </span>
          </TabsTrigger>
          <TabsTrigger value="account" className="gap-2">
            <KeyRound className="h-4 w-4" /> البيانات والدخول
          </TabsTrigger>
        </TabsList>

        <TabsContent value="permissions" className="flex flex-col gap-3">
          {isAdminUser && (
            <div className="flex items-center gap-2 rounded-xl border border-sky-200 bg-sky-50/60 px-3 py-2 text-xs text-sky-900">
              <Shield className="h-4 w-4" />
              <span>
                <b>مدير النظام:</b> كل الصلاحيات ممنوحة له دائمًا في قاعدة
                البيانات، حتى لو كان فيه استثناء «منع» صريح. المفاتيح هنا للعرض
                فقط، والاستثناءات بتتطبق على المستخدمين غير الأدمن.
              </span>
            </div>
          )}
          {/* templates */}
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-xs text-muted-foreground">
              ابدأ من قالب جاهز:
            </span>
            {(customRoles ?? []).map((r) => (
              <Button
                key={r.id}
                variant="outline"
                size="sm"
                className="h-8 text-xs"
                onClick={() => applyTemplate(r.id)}
              >
                {r.name}
              </Button>
            ))}
          </div>

          <div
            dir="rtl"
            className="flex overflow-hidden rounded-xl border bg-card"
          >
            {/* sections list */}
            <div className="w-[300px] border-e">
              <div className="flex items-center gap-2 border-b px-3 py-2">
                <b className="text-xs">الأقسام</b>
                <span className="rounded bg-muted px-1.5 text-[10px] text-muted-foreground">
                  {SECTIONS.length}
                </span>
                <span className="ms-auto text-[10px] text-muted-foreground">
                  يشوف القسم
                </span>
              </div>
              <div className="max-h-[520px] overflow-y-auto">
                {filteredSections.map((s) => {
                  const flags = currentDraft[s.key] ?? emptyFlags();
                  const view = effectiveFlag(
                    flags.view,
                    roleFlag(roleBySection[s.key], "view"),
                  );
                  return (
                    <div
                      key={s.key}
                      onClick={() => setSelected(s.key)}
                      className={`flex cursor-pointer items-center gap-2 border-b px-3 py-2 text-xs last:border-b-0 ${
                        selected === s.key
                          ? "bg-primary/5 font-bold text-primary-text"
                          : ""
                      } ${s.adminOnly ? "text-muted-foreground" : ""}`}
                    >
                      <span className="flex-1">
                        {s.label}
                        {s.adminOnly && (
                          <span className="ms-2 rounded bg-muted px-1.5 text-[9px]">
                            مدير النظام فقط
                          </span>
                        )}
                      </span>
                      <Switch
                        checked={
                          s.adminOnly ? isAdminUser : isAdminUser ? true : view
                        }
                        disabled={Boolean(s.adminOnly) || isAdminUser}
                        onCheckedChange={(checked) => {
                          setFlag(s.key, "view", checked);
                          if (!checked) {
                            ACTIONS.filter((a) => a !== "view").forEach((a) =>
                              setFlag(s.key, a, false),
                            );
                          }
                        }}
                        onClick={(e) => e.stopPropagation()}
                      />
                    </div>
                  );
                })}
              </div>
            </div>

            {/* detail */}
            <div className="flex min-w-0 flex-1 flex-col">
              <div className="flex items-center gap-2 border-b bg-muted/20 px-3 py-2">
                <span className="text-sm font-bold">{selectedDef.label}</span>
                <span className="rounded bg-muted px-1.5 text-[10px] text-muted-foreground">
                  {ACTIONS.length} صلاحيات
                </span>
                <Button
                  variant={compareWithRole ? "secondary" : "outline"}
                  size="sm"
                  className="h-7 gap-1 text-[11px]"
                  onClick={() => setCompareWithRole((v) => !v)}
                >
                  <ArrowLeftRight className="h-3 w-3" /> مقارنة بالدور
                </Button>
                <div className="ms-auto flex w-52 items-center gap-1 rounded-lg border px-2 py-1">
                  <Search className="h-3 w-3 text-muted-foreground" />
                  <Input
                    value={detailSearch}
                    onChange={(e) => setDetailSearch(e.target.value)}
                    placeholder="ابحث في الصلاحيات..."
                    className="h-6 border-0 p-0 text-[11px] shadow-none focus-visible:ring-0"
                  />
                </div>
              </div>

              <div className="flex flex-1 flex-col gap-3 p-3">
                {TOGGLE_GROUPS.map((g) => (
                  <div
                    key={g.id}
                    className={`rounded-lg border p-2.5 ${
                      selectedDef.sensitive
                        ? "border-amber-200 bg-amber-50/40"
                        : ""
                    }`}
                  >
                    <div className="mb-2 flex items-center gap-2">
                      <span className="text-[11px] font-bold text-muted-foreground">
                        {g.title}
                      </span>
                      <span className="text-[10px] text-muted-foreground">
                        {g.actions.length}
                      </span>
                      <DropdownMenu>
                        <DropdownMenuTrigger asChild>
                          <Button
                            variant="secondary"
                            size="sm"
                            className="ms-auto h-6 gap-1 px-2 text-[10px] font-bold text-primary"
                          >
                            الكل ▾
                          </Button>
                        </DropdownMenuTrigger>
                        <DropdownMenuContent align="start">
                          <DropdownMenuItem
                            onClick={() =>
                              setGroup(selectedDef.key, g.actions, true)
                            }
                          >
                            منح الكل
                          </DropdownMenuItem>
                          <DropdownMenuItem
                            onClick={() =>
                              setGroup(selectedDef.key, g.actions, false)
                            }
                          >
                            منع الكل
                          </DropdownMenuItem>
                          <DropdownMenuItem
                            onClick={() =>
                              setGroup(selectedDef.key, g.actions, null)
                            }
                          >
                            رجوع لصلاحية الدور
                          </DropdownMenuItem>
                        </DropdownMenuContent>
                      </DropdownMenu>
                    </div>
                    <div className="grid grid-cols-2 gap-2">
                      {(detailSearch
                        ? g.actions.filter((a) =>
                            toggleLabel(selectedDef.key, a).includes(
                              detailSearch,
                            ),
                          )
                        : g.actions
                      ).map((a) => {
                        const override = selectedFlags[a];
                        const inherited = roleFlag(selectedRoleRow, a);
                        const effective = effectiveFlag(override, inherited);
                        const differs =
                          compareWithRole &&
                          override !== null &&
                          override !== inherited;
                        return (
                          <label
                            key={a}
                            className="flex items-center gap-2 text-xs"
                          >
                            <Switch
                              checked={isAdminUser ? true : effective}
                              disabled={isAdminUser}
                              onCheckedChange={(checked) =>
                                setFlag(selectedDef.key, a, checked)
                              }
                            />
                            <span>{toggleLabel(selectedDef.key, a)}</span>
                            {differs && (
                              <span
                                className="h-1.5 w-1.5 rounded-full bg-primary"
                                title="مختلف عن صلاحية الدور"
                              />
                            )}
                            <span className="ms-auto text-[9px] text-muted-foreground">
                              {override === null
                                ? "موروث"
                                : override
                                  ? "مخصص: فتح"
                                  : "مخصص: منع"}
                            </span>
                          </label>
                        );
                      })}
                    </div>
                  </div>
                ))}

                {selectedDef.adminOnly && (
                  <div className="flex items-center gap-2 rounded-lg border bg-muted/40 px-3 py-2 text-[11px] text-muted-foreground">
                    <Lock className="h-3.5 w-3.5" /> قسم الإعدادات مقفول على
                    مدير النظام ولا يمكن منحه لأي مستخدم آخر.
                  </div>
                )}
              </div>

              <div className="flex items-center gap-3 border-t bg-muted/20 px-3 py-2 text-[10px] text-muted-foreground">
                <span className="flex items-center gap-1">
                  <i className="inline-block h-1.5 w-1.5 rounded-full bg-primary" />{" "}
                  نقطة = مختلف عن صلاحية الدور
                </span>
                <span className="ms-auto">
                  موروث من الدور:{" "}
                  {ACTIONS.filter((a) => selectedFlags[a] === null).length} ·
                  مخصص:{" "}
                  {ACTIONS.filter((a) => selectedFlags[a] !== null).length}
                </span>
              </div>
            </div>
          </div>

          {/* save bar — the admin view is read-only, so no save bar there */}
          {!isAdminUser && (
            <div className="flex items-center gap-3 rounded-xl bg-slate-900 px-4 py-2.5 text-white">
              <div className="text-xs">
                لديك{" "}
                <b className="text-amber-400">
                  {changes.opened.length + changes.closed.length}
                </b>{" "}
                تغييرات على {person?.full_name ?? "المستخدم"}
              </div>
              <div className="flex gap-1.5">
                <span className="rounded-full bg-emerald-500/20 px-2 py-0.5 text-[10px] text-emerald-100">
                  هيفتح {changes.opened.length}
                </span>
                <span className="rounded-full bg-red-500/20 px-2 py-0.5 text-[10px] text-red-100">
                  ويمنع {changes.closed.length}
                </span>
              </div>
              <div className="ms-auto flex gap-2">
                <Button
                  variant="secondary"
                  size="sm"
                  className="h-8 text-xs"
                  onClick={() => setDraft(null)}
                >
                  إلغاء
                </Button>
                <Button
                  size="sm"
                  className="h-8 gap-1 text-xs"
                  disabled={saveMutation.isPending || !userId}
                  onClick={() => saveMutation.mutate()}
                >
                  {saveMutation.isPending ? (
                    <Loader2 className="h-3.5 w-3.5 animate-spin" />
                  ) : (
                    <Save className="h-3.5 w-3.5" />
                  )}
                  حفظ التغييرات
                </Button>
              </div>
            </div>
          )}
        </TabsContent>

        {/* log tab */}
        <TabsContent value="log" className="flex flex-col gap-3">
          <div className="flex flex-wrap items-center gap-2">
            <div className="flex w-64 items-center gap-1 rounded-lg border px-2 py-1">
              <Search className="h-3 w-3 text-muted-foreground" />
              <Input
                value={logSearch}
                onChange={(e) => setLogSearch(e.target.value)}
                placeholder="ابحث في السجل..."
                className="h-7 border-0 p-0 text-xs shadow-none focus-visible:ring-0"
              />
            </div>
            <div className="flex gap-1">
              {[
                { id: "all", label: "الكل" },
                { id: "permissions", label: "الصلاحيات" },
                { id: "data", label: "البيانات" },
                { id: "login", label: "الدخول" },
              ].map((t) => (
                <Button
                  key={t.id}
                  size="sm"
                  variant={logType === t.id ? "default" : "outline"}
                  className="h-7 text-[11px]"
                  onClick={() => setLogType(t.id)}
                >
                  {t.label}
                </Button>
              ))}
            </div>
            <span className="ms-auto text-[11px] text-muted-foreground">
              {logsFiltered.length} حركة
            </span>
          </div>

          <div className="rounded-xl border bg-card">
            {logsFiltered.length === 0 && (
              <div className="p-6 text-center text-xs text-muted-foreground">
                لا يوجد سجل بعد
              </div>
            )}
            {logsFiltered.map((l) => (
              <div
                key={l.id}
                className={`flex items-start gap-3 border-b px-3 py-2 text-xs last:border-b-0 ${
                  l.action.startsWith("permission") ? "bg-amber-50/40" : ""
                }`}
              >
                <Clock className="mt-0.5 h-3.5 w-3.5 text-muted-foreground" />
                <div className="flex-1">
                  <div className="font-semibold">{l.action}</div>
                  <div className="text-[11px] text-muted-foreground">
                    {l.entity_type ?? "—"} · {l.entity_name ?? "—"}
                  </div>
                </div>
                <div className="text-[10px] text-muted-foreground">
                  {formatDateTimeWithSeconds(new Date(l.created_at))}
                </div>
              </div>
            ))}
          </div>
        </TabsContent>

        {/* account tab */}
        <TabsContent value="account" className="flex flex-col gap-3">
          <div className="rounded-xl border bg-card p-4">
            <div className="mb-3 text-sm font-bold">البيانات والدخول</div>
            <div className="grid gap-3 sm:grid-cols-2">
              <div className="rounded-lg border p-3">
                <div className="text-[11px] text-muted-foreground">
                  البريد الإلكتروني
                </div>
                <div className="text-sm font-semibold">
                  {person?.email ?? "—"}
                </div>
              </div>
              <div className="rounded-lg border p-3">
                <div className="text-[11px] text-muted-foreground">
                  آخر دخول
                </div>
                <div className="text-sm font-semibold">
                  {person?.last_sign_in_at
                    ? formatDateTime(new Date(person.last_sign_in_at))
                    : "لم يسجل الدخول بعد"}
                </div>
              </div>
              <div className="rounded-lg border p-3">
                <div className="text-[11px] text-muted-foreground">
                  كلمة المرور
                </div>
                <div className="text-xs text-muted-foreground">
                  مشفّرة ولا تُعرض أبدًا. استخدم رابط إعادة التعيين لتغييرها.
                </div>
              </div>
              <div className="rounded-lg border p-3">
                <div className="text-[11px] text-muted-foreground">
                  حالة الحساب
                </div>
                <div className="flex items-center gap-2">
                  <Badge
                    variant={person?.is_active ? "default" : "destructive"}
                  >
                    {person?.is_active ? "نشط" : "موقوف"}
                  </Badge>
                  <Button
                    size="sm"
                    variant="outline"
                    className="h-7 text-[11px]"
                    disabled={toggleActive.isPending}
                    onClick={() => toggleActive.mutate(!person?.is_active)}
                  >
                    {person?.is_active ? "قفل الحساب" : "فتح الحساب"}
                  </Button>
                </div>
              </div>
            </div>
            <div className="mt-3 flex gap-2">
              <Button
                size="sm"
                variant="outline"
                className="h-8 text-xs"
                onClick={sendResetLink}
              >
                إرسال رابط إعادة تعيين كلمة المرور
              </Button>
            </div>
          </div>
        </TabsContent>
      </Tabs>
    </div>
  );
}

export default function UserPermissionsPage() {
  return (
    <RoleGuard allow={["admin"]}>
      <UserPermissionsPageInner />
    </RoleGuard>
  );
}
