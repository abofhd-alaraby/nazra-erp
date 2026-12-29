import { useNavigate } from "@/lib/router-compat";
import { useAuth } from "@/hooks/useAuth";
import { Button } from "@/components/ui/button";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import { Shield, Users, Settings, Lock, Activity } from "@/ui/icons";

export default function AdminMenu() {
  const navigate = useNavigate();
  const { userRole } = useAuth();

  // Only show for admins
  if (userRole !== "admin") return null;

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button
          variant="ghost"
          size="icon"
          className="relative"
          aria-label="قائمة الإدارة"
        >
          <Shield className="h-5 w-5" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-56">
        <DropdownMenuLabel className="flex items-center gap-2">
          <Shield className="h-4 w-4 text-section-roles-icon" />
          إدارة النظام
        </DropdownMenuLabel>
        <DropdownMenuSeparator />
        <DropdownMenuItem
          onClick={() => navigate("/admin/roles")}
          className="gap-3 cursor-pointer"
        >
          <Lock className="h-4 w-4" />
          إدارة الأدوار
        </DropdownMenuItem>
        <DropdownMenuItem
          onClick={() => navigate("/admin/permissions")}
          className="gap-3 cursor-pointer"
        >
          <Shield className="h-4 w-4" />
          إدارة الصلاحيات
        </DropdownMenuItem>
        <DropdownMenuItem
          onClick={() => navigate("/settings?tab=company")}
          className="gap-3 cursor-pointer"
        >
          <Settings className="h-4 w-4" />
          إعدادات النظام
        </DropdownMenuItem>
        <DropdownMenuItem
          onClick={() => navigate("/admin/user-management")}
          className="gap-3 cursor-pointer"
        >
          <Users className="h-4 w-4" />
          مركز إدارة المستخدمين
        </DropdownMenuItem>
        <DropdownMenuItem
          onClick={() => navigate("/admin/users")}
          className="gap-3 cursor-pointer"
        >
          <Users className="h-4 w-4" />
          إدارة المستخدمين
        </DropdownMenuItem>
        <DropdownMenuItem
          onClick={() => navigate("/admin/domain-events")}
          className="gap-3 cursor-pointer"
        >
          <Activity className="h-4 w-4" />
          أحداث النظام
        </DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  );
}
