import { useState } from "react";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { useParams } from "@tanstack/react-router";
import { supabase } from "@/integrations/supabase/client";
import { toast } from "sonner";
import { RoleGuard } from "@/components/auth/RoleGuard";
import PermissionsV21Container from "./user-permissions/PermissionsV21Container";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Badge } from "@/components/ui/badge";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { Clock, KeyRound, Search, Loader2 } from "lucide-react";

function UserPermissionsV21Inner() {
  const params = useParams({ from: "/_app/admin/user-permissions/$userId" });
  const uuidPattern =
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const userId = uuidPattern.test(params.userId) ? params.userId : "";
  const queryClient = useQueryClient();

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

  const person = overview?.find((o) => o.user_id === userId);
  const roleName = userRole?.custom_roles?.name ?? userRole?.role ?? "—";
  // admin always passes check_section_permission, even with an explicit deny override,
  // so the toggles are shown read-only instead of pretending they work.
  const isAdminUser = userRole?.role === "admin";

  const toggleActive = useMutation({
    mutationFn: async (active: boolean) => {
      const { error } = await supabase
        .from("profiles")
        .update({ is_active: active })
        .eq("id", userId);
      if (error) throw error;
      const { data: tenantData } = await supabase.rpc("get_current_tenant");
      const { data: auth } = await supabase.auth.getUser();
      await supabase.from("activity_logs").insert({
        tenant_id: tenantData as unknown as string,
        user_id: auth?.user?.id ?? null,
        action: active ? "user.unlock" : "user.lock",
        entity_type: "user",
        entity_id: userId,
        entity_name: person?.full_name ?? person?.email ?? userId,
        old_values: { is_active: !active },
        new_values: { is_active: active },
      });
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["admin-users-overview"] });
      toast.success("تم تحديث حالة الحساب");
    },
    onError: (error: unknown) => {
      logErrorSafely("UserPermissionsPage.toggleActive", error);
      toast.error(getSafeErrorMessage(error));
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
      <PermissionsV21Container
        userId={userId}
        userName={person?.full_name ?? person?.email ?? "مستخدم بدون اسم"}
        roleName={roleName}
        isSystemRole={!userRole?.custom_role_id}
        isAdminUser={isAdminUser}
        matrix={matrix}
        templates={(customRoles ?? []).map((r) => ({ id: r.id, name: r.name }))}
        loading={roleLoading}
      />

      <Tabs defaultValue="log" className="flex flex-col gap-3">
        <TabsList className="w-fit">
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
                  {new Date(l.created_at).toLocaleString("ar-EG-u-nu-latn")}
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
                    ? new Date(person.last_sign_in_at).toLocaleString(
                        "ar-EG-u-nu-latn",
                      )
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

export default function UserPermissionsV21Page() {
  return (
    <RoleGuard allow={["admin"]}>
      <UserPermissionsV21Inner />
    </RoleGuard>
  );
}
