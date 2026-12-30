import { useState, useMemo } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useQuery, useMutation, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { toast } from "sonner";
import { getSafeErrorMessage, logErrorSafely } from "@/lib/errorHandler";
import PageHeader from "@/components/navigation/PageHeader";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CardDescription,
} from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Avatar, AvatarFallback, AvatarImage } from "@/components/ui/avatar";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  Users,
  Loader2,
  Shield,
  Search,
  Download,
  UserCheck,
  UserX,
} from "@/ui/icons";
import { AdminPageSkeleton } from "@/components/shared/AdminPageSkeleton";
import { UserPermissionsDialog } from "@/components/admin/UserPermissionsDialog";
import {
  KeyRound,
  SlidersHorizontal,
  UserX as UserXIcon,
  UserCheck as UserCheckIcon,
} from "@/ui/icons";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { useAuth } from "@/hooks/useAuth";
import { formatDateTime, formatNumber } from "@/lib/format";

// xlsx loaded dynamically inside handlers (perf: tree-shaken from main bundle)

const legacyRoleLabels: Record<string, string> = {
  admin: "مدير النظام",
  sales: "موظف مبيعات",
  warehouse: "أمين مخزن",
  accountant: "محاسب",
  hr: "موارد بشرية",
};

const legacyRoleColors: Record<string, string> = {
  admin: "bg-destructive/10 text-destructive",
  sales: "bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200",
  warehouse:
    "bg-emerald-100 text-emerald-800 dark:bg-emerald-900 dark:text-emerald-200",
  accountant:
    "bg-amber-100 text-amber-800 dark:bg-amber-900 dark:text-amber-200",
  hr: "bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-200",
};

export default function UsersPage() {
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const [searchQuery, setSearchQuery] = useState("");
  const [roleFilter, setRoleFilter] = useState<string>("all");

  const { data: users, isLoading } = useQuery({
    queryKey: ["all-users"],
    queryFn: async () => {
      const { data: userRoles, error } = await supabase.from("user_roles")
        .select(`
          id,
          user_id,
          role,
          custom_role_id,
          custom_roles (
            id,
            name,
            color
          )
        `);

      if (error) throw error;
      // user_roles.user_id has no FK to profiles, so join in the client.
      const ids = [...new Set((userRoles ?? []).map((r) => r.user_id))];
      const { data: profs, error: pErr } = ids.length
        ? await supabase
            .from("profiles")
            .select("id, full_name, avatar_url, phone")
            .in("id", ids)
        : { data: [], error: null };
      if (pErr) throw pErr;
      const byId = new Map((profs ?? []).map((p) => [p.id, p]));
      return (userRoles ?? []).map((r) => ({
        ...r,
        profiles: byId.get(r.user_id) ?? null,
      }));
    },
  });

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

  const overviewById = useMemo(
    () => new Map((overview ?? []).map((o) => [o.user_id, o])),
    [overview],
  );

  const { data: customRoles } = useQuery({
    queryKey: ["custom-roles"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("custom_roles")
        .select("*")
        .eq("is_active", true)
        .order("name");

      if (error) throw error;
      return data;
    },
  });

  const updateRoleMutation = useMutation({
    mutationFn: async ({
      userRoleId,
      customRoleId,
    }: {
      userRoleId: string;
      customRoleId: string | null;
    }) => {
      const { error } = await supabase
        .from("user_roles")
        .update({ custom_role_id: customRoleId })
        .eq("id", userRoleId);

      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["all-users"] });
      toast.success("تم تحديث الدور");
    },
    onError: (error: unknown) => {
      logErrorSafely("UsersPage.updateRoleMutation", error);
      toast.error(getSafeErrorMessage(error));
    },
  });

  const updatePrimaryRoleMutation = useMutation({
    mutationFn: async ({
      userRoleId,
      role,
    }: {
      userRoleId: string;
      role: "admin" | "sales" | "warehouse" | "accountant" | "hr";
    }) => {
      const { error } = await supabase
        .from("user_roles")
        .update({ role })
        .eq("id", userRoleId);

      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["all-users"] });
      toast.success("تم تحديث الدور الأساسي");
    },
    onError: (error: unknown) => {
      logErrorSafely("UsersPage.updatePrimaryRoleMutation", error);
      toast.error(getSafeErrorMessage(error));
    },
  });

  const [permissionsUser, setPermissionsUser] = useState<{
    id: string;
    name: string;
  } | null>(null);

  // FIX-050: deactivation from the list. The RPC bans the auth user, ends their
  // sessions, flips profiles.is_active and writes the audit row in one call.
  const { user: currentUser } = useAuth();
  const [activationTarget, setActivationTarget] = useState<{
    id: string;
    name: string;
    nextActive: boolean;
  } | null>(null);

  const activationMutation = useMutation({
    mutationFn: async (target: { id: string; nextActive: boolean }) => {
      const { error } = await supabase.rpc("set_user_active", {
        _user_id: target.id,
        _active: target.nextActive,
      });
      if (error) throw error;
    },
    onSuccess: (_data, target) => {
      queryClient.invalidateQueries({ queryKey: ["admin-users-overview"] });
      queryClient.invalidateQueries({ queryKey: ["all-users"] });
      toast.success(
        target.nextActive ? "تم تفعيل الحساب" : "تم تعطيل الحساب وإنهاء جلساته",
      );
      setActivationTarget(null);
    },
    onError: (error: unknown) => {
      logErrorSafely("UsersPage.setUserActive", error);
      toast.error(getSafeErrorMessage(error));
      setActivationTarget(null);
    },
  });

  const resetPassword = async (userId: string) => {
    const email = overviewById.get(userId)?.email;
    if (!email) {
      toast.error("لا يوجد بريد إلكتروني لهذا المستخدم");
      return;
    }
    const { error } = await supabase.auth.resetPasswordForEmail(email, {
      redirectTo: `${window.location.origin}/reset-password`,
    });
    if (error) {
      logErrorSafely("UsersPage.resetPassword", error);
      toast.error(getSafeErrorMessage(error));
      return;
    }
    toast.success(`تم إرسال رابط إعادة تعيين كلمة المرور إلى ${email}`);
  };

  // Stats
  const roleStats = useMemo(() => {
    if (!users) return {};
    const counts: Record<string, number> = {};
    users.forEach((u) => {
      counts[u.role] = (counts[u.role] || 0) + 1;
    });
    return counts;
  }, [users]);

  const withCustomRole = useMemo(
    () => users?.filter((u) => u.custom_role_id)?.length || 0,
    [users],
  );
  const withoutCustomRole = useMemo(
    () => users?.filter((u) => !u.custom_role_id)?.length || 0,
    [users],
  );

  // Filtering
  const filteredUsers = useMemo(() => {
    if (!users) return [];
    return users.filter((user) => {
      const profile = user.profiles as {
        full_name?: string;
        avatar_url?: string;
        phone?: string;
      } | null;
      const matchesSearch =
        !searchQuery ||
        profile?.full_name?.toLowerCase().includes(searchQuery.toLowerCase()) ||
        profile?.phone?.includes(searchQuery);
      const matchesRole = roleFilter === "all" || user.role === roleFilter;
      return matchesSearch && matchesRole;
    });
  }, [users, searchQuery, roleFilter]);

  const exportToExcel = async () => {
    if (!users) return;
    const data = users.map((user) => {
      const profile = user.profiles as {
        full_name?: string;
        phone?: string;
      } | null;
      const customRole = user.custom_roles as { name?: string } | null;
      return {
        الاسم: profile?.full_name || "غير محدد",
        الهاتف: profile?.phone || "-",
        "الدور الأساسي": legacyRoleLabels[user.role] || user.role,
        "الدور المخصص": customRole?.name || "بدون",
      };
    });
    const XLSX = await import("xlsx");
    const ws = XLSX.utils.json_to_sheet(data);
    const wb = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(wb, ws, "المستخدمون");
    XLSX.writeFile(wb, "users_export.xlsx");
    toast.success("تم تصدير القائمة");
  };

  if (isLoading) {
    return <AdminPageSkeleton variant="table" rows={5} columns={4} />;
  }

  return (
    <div className="space-y-6">
      <PageHeader
        title="إدارة المستخدمين"
        description="إدارة المستخدمين وتعيين أدوارهم"
        showBack
        actions={
          <Button variant="outline" onClick={exportToExcel}>
            <Download className="h-4 w-4 ms-2" />
            تصدير Excel
          </Button>
        }
      />

      {/* Stats Cards */}
      <div className="grid grid-cols-2 md:grid-cols-4 lg:grid-cols-6 gap-3">
        {Object.entries(legacyRoleLabels).map(([key, label]) => (
          <Card key={key}>
            <CardContent className="p-3">
              <div className="flex items-center gap-2">
                <Shield className="h-4 w-4 text-muted-foreground" />
                <div>
                  <p className="text-lg font-bold">{roleStats[key] || 0}</p>
                  <p className="text-xs text-muted-foreground">{label}</p>
                </div>
              </div>
            </CardContent>
          </Card>
        ))}
        <Card>
          <CardContent className="p-3">
            <div className="flex items-center gap-2">
              <UserX className="h-4 w-4 text-muted-foreground" />
              <div>
                <p className="text-lg font-bold">{withoutCustomRole}</p>
                <p className="text-xs text-muted-foreground">بدون دور مخصص</p>
              </div>
            </div>
          </CardContent>
        </Card>
      </div>

      {/* Search & Filter */}
      <div className="flex flex-col sm:flex-row gap-3">
        <div className="relative flex-1">
          <Search className="absolute start-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground" />
          <Input
            placeholder="بحث بالاسم أو الهاتف..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="pe-10"
          />
        </div>
        <Select value={roleFilter} onValueChange={setRoleFilter}>
          <SelectTrigger className="w-48">
            <SelectValue placeholder="فلتر بالدور" />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="all">جميع الأدوار</SelectItem>
            {Object.entries(legacyRoleLabels).map(([key, label]) => (
              <SelectItem key={key} value={key}>
                {label}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
      </div>

      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2">
            <Users className="h-5 w-5" />
            المستخدمون ({filteredUsers.length})
          </CardTitle>
          <CardDescription>
            قائمة بجميع المستخدمين المسجلين في النظام
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Table className="[&_th]:px-1.5 [&_td]:px-1.5">
            <TableHeader>
              <TableRow>
                <TableHead>المستخدم</TableHead>
                <TableHead>الدور الأساسي</TableHead>
                <TableHead>الدور المخصص</TableHead>
                <TableHead>البريد الإلكتروني</TableHead>
                <TableHead>آخر دخول</TableHead>
                <TableHead>الحالة</TableHead>
                <TableHead>صلاحيات المستخدم</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {filteredUsers.map((user) => {
                const profile = user.profiles as {
                  full_name?: string;
                  avatar_url?: string;
                  phone?: string;
                  id?: string;
                } | null;
                const customRole = user.custom_roles as {
                  id?: string;
                  name?: string;
                  color?: string;
                } | null;
                const initials =
                  profile?.full_name
                    ?.split(" ")
                    .map((n: string) => n[0])
                    .join("")
                    .slice(0, 2) || "??";

                return (
                  <TableRow key={user.id}>
                    <TableCell>
                      <div className="flex items-center gap-3">
                        <Avatar className="h-9 w-9">
                          <AvatarImage src={profile?.avatar_url} />
                          <AvatarFallback className="bg-primary/10 text-primary-text text-sm">
                            {initials}
                          </AvatarFallback>
                        </Avatar>
                        <div>
                          <p className="font-medium">
                            {profile?.full_name || "غير محدد"}
                          </p>
                          <p className="text-xs text-muted-foreground">
                            {user.user_id?.slice(0, 8)}...
                          </p>
                        </div>
                      </div>
                    </TableCell>
                    <TableCell>
                      <Select
                        value={user.role}
                        onValueChange={(value) =>
                          updatePrimaryRoleMutation.mutate({
                            userRoleId: user.id,
                            role: value as
                              | "admin"
                              | "sales"
                              | "warehouse"
                              | "accountant"
                              | "hr",
                          })
                        }
                      >
                        <SelectTrigger className="w-36">
                          <SelectValue>
                            <Badge
                              className={legacyRoleColors[user.role] || ""}
                            >
                              {legacyRoleLabels[user.role] || user.role}
                            </Badge>
                          </SelectValue>
                        </SelectTrigger>
                        <SelectContent>
                          {Object.entries(legacyRoleLabels).map(
                            ([key, label]) => (
                              <SelectItem key={key} value={key}>
                                {label}
                              </SelectItem>
                            ),
                          )}
                        </SelectContent>
                      </Select>
                    </TableCell>
                    <TableCell>
                      <Select
                        value={user.custom_role_id || "__none__"}
                        onValueChange={(value) =>
                          updateRoleMutation.mutate({
                            userRoleId: user.id,
                            customRoleId: value === "__none__" ? null : value,
                          })
                        }
                      >
                        <SelectTrigger className="w-44">
                          <SelectValue placeholder="اختر دوراً مخصصاً">
                            {customRole ? (
                              <div className="flex items-center gap-2">
                                <div
                                  className="h-3 w-3 rounded-full"
                                  style={{ backgroundColor: customRole.color }}
                                />
                                {customRole.name}
                              </div>
                            ) : (
                              "بدون دور مخصص"
                            )}
                          </SelectValue>
                        </SelectTrigger>
                        <SelectContent>
                          <SelectItem value="__none__">
                            بدون دور مخصص
                          </SelectItem>
                          {customRoles?.map((role) => (
                            <SelectItem key={role.id} value={role.id}>
                              <div className="flex items-center gap-2">
                                <div
                                  className="h-3 w-3 rounded-full"
                                  style={{
                                    backgroundColor: role.color ?? undefined,
                                  }}
                                />
                                {role.name}
                              </div>
                            </SelectItem>
                          ))}
                        </SelectContent>
                      </Select>
                    </TableCell>
                    <TableCell
                      className="text-muted-foreground max-w-[150px] truncate"
                      dir="ltr"
                      title={overviewById.get(user.user_id)?.email || "-"}
                    >
                      {overviewById.get(user.user_id)?.email || "-"}
                    </TableCell>
                    <TableCell className="text-muted-foreground text-xs">
                      {overviewById.get(user.user_id)?.last_sign_in_at
                        ? formatDateTime(
                            new Date(
                              overviewById.get(user.user_id)!
                                .last_sign_in_at as string,
                            ),
                          )
                        : "لم يدخل بعد"}
                    </TableCell>
                    <TableCell>
                      {overviewById.get(user.user_id)?.is_active === false ? (
                        <Badge
                          variant="outline"
                          className="bg-destructive/10 text-destructive"
                        >
                          موقوف
                        </Badge>
                      ) : (
                        <Badge
                          variant="outline"
                          className="bg-success/10 text-success"
                        >
                          نشط
                        </Badge>
                      )}
                    </TableCell>
                    <TableCell>
                      <div className="flex items-center gap-2">
                        <Button
                          size="sm"
                          variant="outline"
                          className="gap-1"
                          onClick={() =>
                            navigate({
                              to: "/admin/user-permissions/$userId",
                              params: { userId: user.user_id },
                            })
                          }
                        >
                          <SlidersHorizontal className="h-3.5 w-3.5" />
                          <span className="hidden 2xl:inline">الصلاحيات</span>
                        </Button>
                        <Button
                          size="sm"
                          variant="ghost"
                          className="gap-1"
                          onClick={() => resetPassword(user.user_id)}
                        >
                          <KeyRound className="h-3.5 w-3.5" />
                          <span className="hidden 2xl:inline">إعادة تعيين</span>
                        </Button>
                        {currentUser?.id !== user.user_id && (
                          <Button
                            size="sm"
                            variant={
                              overviewById.get(user.user_id)?.is_active ===
                              false
                                ? "outline"
                                : "ghost"
                            }
                            className={
                              overviewById.get(user.user_id)?.is_active ===
                              false
                                ? "gap-1 text-success"
                                : "gap-1 text-destructive"
                            }
                            onClick={() =>
                              setActivationTarget({
                                id: user.user_id,
                                name:
                                  overviewById.get(user.user_id)?.email ||
                                  user.user_id,
                                nextActive:
                                  overviewById.get(user.user_id)?.is_active ===
                                  false,
                              })
                            }
                          >
                            {overviewById.get(user.user_id)?.is_active ===
                            false ? (
                              <UserCheckIcon className="h-3.5 w-3.5" />
                            ) : (
                              <UserXIcon className="h-3.5 w-3.5" />
                            )}
                            <span className="hidden 2xl:inline">
                              {overviewById.get(user.user_id)?.is_active ===
                              false
                                ? "تفعيل"
                                : "تعطيل"}
                            </span>
                          </Button>
                        )}
                      </div>
                    </TableCell>
                  </TableRow>
                );
              })}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <AlertDialog
        open={!!activationTarget}
        onOpenChange={(open) => !open && setActivationTarget(null)}
      >
        <AlertDialogContent dir="rtl">
          <AlertDialogHeader>
            <AlertDialogTitle>
              {activationTarget?.nextActive ? "تفعيل الحساب" : "تعطيل الحساب"}
            </AlertDialogTitle>
            <AlertDialogDescription>
              {activationTarget?.nextActive
                ? `سيتم تفعيل ${activationTarget?.name} ويقدر يدخل النظام تاني.`
                : `سيتم تعطيل ${activationTarget?.name}: ما يقدرش يسجّل دخول، وأي طلب يبعته من الجلسة المفتوحة هُيترفض فورًا حتى لو معاه توكن صالح. الاسم والصلاحيات والبيانات بتفضل زي ما هي، وتقدر ترجّعه في أي وقت.`}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>إلغاء</AlertDialogCancel>
            <AlertDialogAction
              onClick={() =>
                activationTarget &&
                activationMutation.mutate({
                  id: activationTarget.id,
                  nextActive: activationTarget.nextActive,
                })
              }
            >
              تأكيد
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>

      {permissionsUser && (
        <UserPermissionsDialog
          open={!!permissionsUser}
          onOpenChange={(open) => !open && setPermissionsUser(null)}
          userId={permissionsUser.id}
          userName={permissionsUser.name}
        />
      )}
    </div>
  );
}
