import { useState } from "react";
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
import { Switch } from "@/components/ui/switch";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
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
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { Label } from "@/components/ui/label";
import { Plus, Pencil, Trash2, Shield, Loader2, Copy, Users } from "@/ui/icons";
import { AdminPageSkeleton } from "@/components/shared/AdminPageSkeleton";

interface CustomRole {
  id: string;
  name: string;
  description: string | null;
  color: string;
  is_system: boolean;
  is_active: boolean;
}

export default function RolesPage() {
  const queryClient = useQueryClient();
  const [dialogOpen, setDialogOpen] = useState(false);
  const [editingRole, setEditingRole] = useState<CustomRole | null>(null);
  const [deleteTarget, setDeleteTarget] = useState<CustomRole | null>(null);
  const [formData, setFormData] = useState({
    name: "",
    description: "",
    color: "#6b7280",
  });

  const { data: roles, isLoading } = useQuery({
    queryKey: ["custom-roles"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("custom_roles")
        .select("*")
        .order("created_at");

      if (error) throw error;
      return data as CustomRole[];
    },
  });

  // Fetch user counts per role
  const { data: userCounts } = useQuery({
    queryKey: ["role-user-counts"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("user_roles")
        .select("custom_role_id");

      if (error) throw error;
      const counts: Record<string, number> = {};
      data?.forEach((ur) => {
        if (ur.custom_role_id) {
          counts[ur.custom_role_id] = (counts[ur.custom_role_id] || 0) + 1;
        }
      });
      return counts;
    },
  });

  // (١ يناير ٢٠٢٧) إشارة الأدوار اللي اتعملت وملهاش ولا صف صلاحيات أقسام.
  // العيب اللي اتكشف في مراجعة #93: الدور المخصص بيتعمل بنجاح وبلا صلاحيات، ومفيش
  // أي إشارة للمستخدم — فبيفتكر إنه خلص. الشارة دي بتمسك الحالة، والأدوار القديمة كمان.
  const { data: permsByRole } = useQuery({
    queryKey: ["role-permission-counts"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("role_section_permissions")
        .select("role_id");

      if (error) throw error;
      const counts: Record<string, number> = {};
      data?.forEach((row) => {
        if (row.role_id) counts[row.role_id] = (counts[row.role_id] || 0) + 1;
      });
      return counts;
    },
  });

  const createMutation = useMutation({
    mutationFn: async (data: {
      name: string;
      description: string;
      color: string;
    }) => {
      const { error } = await supabase.from("custom_roles").insert([data]);

      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["custom-roles"] });
      queryClient.invalidateQueries({ queryKey: ["role-permission-counts"] });
      toast.success("تم إنشاء الدور بنجاح");
      // الدور بيتعمل **بلا صلاحيات** — الخطوة اللي بعدها مش إجبارية، بس لازم تبان.
      toast.warning(
        "الدور الجديد بلا صلاحيات لحد ما تحددها من شاشة الصلاحيات.",
        { duration: 10000 },
      );
      setDialogOpen(false);
      resetForm();
    },
    onError: (error: unknown) => {
      logErrorSafely("RolesPage.createMutation", error);
      toast.error(getSafeErrorMessage(error));
    },
  });

  const updateMutation = useMutation({
    mutationFn: async ({
      id,
      ...data
    }: {
      id: string;
      name: string;
      description: string;
      color: string;
    }) => {
      const { error } = await supabase
        .from("custom_roles")
        .update(data)
        .eq("id", id);

      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["custom-roles"] });
      toast.success("تم تحديث الدور بنجاح");
      setDialogOpen(false);
      resetForm();
    },
    onError: (error: unknown) => {
      logErrorSafely("RolesPage.updateMutation", error);
      toast.error(getSafeErrorMessage(error));
    },
  });

  const toggleActiveMutation = useMutation({
    mutationFn: async ({
      id,
      is_active,
    }: {
      id: string;
      is_active: boolean;
    }) => {
      const { error } = await supabase
        .from("custom_roles")
        .update({ is_active })
        .eq("id", id);

      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["custom-roles"] });
      toast.success("تم تحديث حالة الدور");
    },
  });

  const deleteMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await supabase
        .from("custom_roles")
        .delete()
        .eq("id", id);

      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["custom-roles"] });
      queryClient.invalidateQueries({ queryKey: ["role-user-counts"] });
      toast.success("تم حذف الدور بنجاح");
      setDeleteTarget(null);
    },
    onError: (error: unknown) => {
      logErrorSafely("RolesPage.deleteMutation", error);
      toast.error(getSafeErrorMessage(error));
      setDeleteTarget(null);
    },
  });

  const resetForm = () => {
    setFormData({ name: "", description: "", color: "#6b7280" });
    setEditingRole(null);
  };

  const openEditDialog = (role: CustomRole) => {
    setEditingRole(role);
    setFormData({
      name: role.name,
      description: role.description || "",
      color: role.color,
    });
    setDialogOpen(true);
  };

  const handleCopyRole = (role: CustomRole) => {
    setEditingRole(null);
    setFormData({
      name: `${role.name} (نسخة)`,
      description: role.description || "",
      color: role.color,
    });
    setDialogOpen(true);
  };

  const handleDeleteClick = (role: CustomRole) => {
    setDeleteTarget(role);
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (editingRole) {
      updateMutation.mutate({ id: editingRole.id, ...formData });
    } else {
      createMutation.mutate(formData);
    }
  };

  if (isLoading) {
    return <AdminPageSkeleton variant="table" rows={5} columns={4} />;
  }

  return (
    <div>
      <PageHeader
        title="إدارة الأدوار"
        description="إنشاء وتعديل أدوار المستخدمين"
        showBack
        actions={
          <Dialog
            open={dialogOpen}
            onOpenChange={(open) => {
              setDialogOpen(open);
              if (!open) resetForm();
            }}
          >
            <DialogTrigger asChild>
              <Button>
                <Plus className="h-4 w-4 ms-2" />
                دور جديد
              </Button>
            </DialogTrigger>
            <DialogContent>
              <DialogHeader>
                <DialogTitle>
                  {editingRole ? "تعديل الدور" : "إنشاء دور جديد"}
                </DialogTitle>
              </DialogHeader>
              <form onSubmit={handleSubmit} className="space-y-4">
                <div className="space-y-2">
                  <Label>اسم الدور</Label>
                  <Input
                    value={formData.name}
                    onChange={(e) =>
                      setFormData({ ...formData, name: e.target.value })
                    }
                    placeholder="مثال: مدير المبيعات"
                    required
                  />
                </div>
                <div className="space-y-2">
                  <Label>الوصف</Label>
                  <Input
                    value={formData.description}
                    onChange={(e) =>
                      setFormData({ ...formData, description: e.target.value })
                    }
                    placeholder="وصف مختصر للدور"
                  />
                </div>
                <div className="space-y-2">
                  <Label>اللون</Label>
                  <div className="flex items-center gap-3">
                    <input
                      type="color"
                      value={formData.color}
                      onChange={(e) =>
                        setFormData({ ...formData, color: e.target.value })
                      }
                      className="h-10 w-20 rounded cursor-pointer"
                    />
                    <Input
                      value={formData.color}
                      onChange={(e) =>
                        setFormData({ ...formData, color: e.target.value })
                      }
                      className="flex-1"
                    />
                  </div>
                </div>
                <div className="flex gap-2 justify-end pt-4">
                  <Button
                    type="button"
                    variant="outline"
                    onClick={() => setDialogOpen(false)}
                  >
                    إلغاء
                  </Button>
                  <Button
                    type="submit"
                    disabled={
                      createMutation.isPending || updateMutation.isPending
                    }
                  >
                    {(createMutation.isPending || updateMutation.isPending) && (
                      <Loader2 className="h-4 w-4 ms-2 animate-spin" />
                    )}
                    {editingRole ? "تحديث" : "إنشاء"}
                  </Button>
                </div>
              </form>
            </DialogContent>
          </Dialog>
        }
      />

      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2">
            <Shield className="h-5 w-5" />
            الأدوار ({roles?.length || 0})
          </CardTitle>
          <CardDescription>
            قائمة بجميع الأدوار المتاحة في النظام
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>الدور</TableHead>
                <TableHead>الوصف</TableHead>
                <TableHead>المستخدمون</TableHead>
                <TableHead>الحالة</TableHead>
                <TableHead>النوع</TableHead>
                <TableHead className="w-[160px]">الإجراءات</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {roles?.map((role) => {
                const count = userCounts?.[role.id] || 0;
                return (
                  <TableRow key={role.id}>
                    <TableCell>
                      <div className="flex items-center gap-2">
                        <div
                          className="h-4 w-4 rounded-full"
                          style={{ backgroundColor: role.color }}
                        />
                        <span className="font-medium">{role.name}</span>
                        {!permsByRole?.[role.id] && (
                          <Badge variant="destructive" className="gap-1">
                            بلا صلاحيات
                          </Badge>
                        )}
                      </div>
                    </TableCell>
                    <TableCell className="text-muted-foreground">
                      {role.description || "-"}
                    </TableCell>
                    <TableCell>
                      <Badge variant="outline" className="gap-1">
                        <Users className="h-3 w-3" />
                        {count}
                      </Badge>
                    </TableCell>
                    <TableCell>
                      <Switch
                        checked={role.is_active}
                        onCheckedChange={(checked) =>
                          toggleActiveMutation.mutate({
                            id: role.id,
                            is_active: checked,
                          })
                        }
                        disabled={role.is_system}
                      />
                    </TableCell>
                    <TableCell>
                      {role.is_system ? (
                        <Badge variant="secondary">نظامي</Badge>
                      ) : (
                        <Badge variant="outline">مخصص</Badge>
                      )}
                    </TableCell>
                    <TableCell>
                      <div className="flex items-center gap-1">
                        <Button
                          variant="ghost"
                          size="icon"
                          title="نسخ الدور"
                          onClick={() => handleCopyRole(role)}
                        >
                          <Copy className="h-4 w-4" />
                        </Button>
                        <Button
                          variant="ghost"
                          size="icon"
                          onClick={() => openEditDialog(role)}
                          disabled={role.is_system}
                        >
                          <Pencil className="h-4 w-4" />
                        </Button>
                        <Button
                          variant="ghost"
                          size="icon"
                          onClick={() => handleDeleteClick(role)}
                          disabled={role.is_system || deleteMutation.isPending}
                          className="text-destructive hover:text-destructive"
                        >
                          <Trash2 className="h-4 w-4" />
                        </Button>
                      </div>
                    </TableCell>
                  </TableRow>
                );
              })}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      {/* Delete Confirmation */}
      <AlertDialog
        open={!!deleteTarget}
        onOpenChange={(open) => !open && setDeleteTarget(null)}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>
              حذف الدور "{deleteTarget?.name}"
            </AlertDialogTitle>
            <AlertDialogDescription>
              {(userCounts?.[deleteTarget?.id || ""] || 0) > 0 ? (
                <span className="text-destructive font-medium">
                  ⚠️ هذا الدور مرتبط بـ {userCounts?.[deleteTarget?.id || ""]}{" "}
                  مستخدم(ين). سيتم إزالة الدور من هؤلاء المستخدمين.
                </span>
              ) : (
                "هل أنت متأكد من حذف هذا الدور؟ لا يمكن التراجع عن هذا الإجراء."
              )}
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>إلغاء</AlertDialogCancel>
            <AlertDialogAction
              className="bg-destructive text-destructive-foreground hover:bg-destructive/90"
              onClick={() =>
                deleteTarget && deleteMutation.mutate(deleteTarget.id)
              }
            >
              حذف
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
