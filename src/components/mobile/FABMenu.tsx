import { useState, useMemo } from "react";
import { Button } from "@/components/ui/button";
import {
  Plus,
  X,
  Users,
  Package,
  FileText,
  ShoppingCart,
  Truck,
  Receipt,
  ClipboardList,
  BarChart3,
  Wallet,
  Warehouse,
} from "@/ui/icons";
import { cn } from "@/lib/utils";
import { useNavigate, useLocation } from "@/lib/router-compat";
import { haptics } from "@/lib/haptics";

interface FABAction {
  icon: React.ReactNode;
  label: string;
  onClick: () => void;
  color?: string;
}

interface FABMenuProps {
  actions?: FABAction[];
  defaultAction?: () => void;
  className?: string;
  pageContext?: string;
}

export function FABMenu({
  actions,
  defaultAction,
  className,
  pageContext,
}: FABMenuProps) {
  const [isOpen, setIsOpen] = useState(false);
  const navigate = useNavigate();
  const location = useLocation();

  // Determine context from location if not provided
  const context = pageContext || location.pathname.split("/")[1] || "dashboard";

  const menuActions = useMemo(() => {
    if (actions) return actions;

    // Context-aware actions
    switch (context) {
      case "customers":
        return [
          {
            icon: <Users className="h-5 w-5" />,
            label: "عميل جديد",
            onClick: () =>
              navigate(`/customers?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-purple-500 hover:bg-purple-600",
          },
          {
            icon: <FileText className="h-5 w-5" />,
            label: "فاتورة للعميل",
            onClick: () => navigate("/invoices?action=new"),
            color: "bg-blue-500 hover:bg-blue-600",
          },
        ];
      case "products":
        return [
          {
            icon: <Package className="h-5 w-5" />,
            label: "منتج جديد",
            onClick: () =>
              navigate(`/products?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-green-500 hover:bg-green-600",
          },
          {
            icon: <ClipboardList className="h-5 w-5" />,
            label: "جرد المخزون",
            onClick: () => navigate("/inventory"),
            color: "bg-amber-500 hover:bg-amber-600",
          },
        ];
      case "invoices":
        return [
          {
            icon: <FileText className="h-5 w-5" />,
            label: "فاتورة جديدة",
            onClick: () =>
              navigate(`/invoices?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-blue-500 hover:bg-blue-600",
          },
          {
            icon: <Receipt className="h-5 w-5" />,
            label: "تسجيل دفعة",
            onClick: () => navigate("/payments?action=new"),
            color: "bg-emerald-500 hover:bg-emerald-600",
          },
        ];
      case "suppliers":
        return [
          {
            icon: <Truck className="h-5 w-5" />,
            label: "مورد جديد",
            onClick: () =>
              navigate(`/suppliers?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-indigo-500 hover:bg-indigo-600",
          },
          {
            icon: <ClipboardList className="h-5 w-5" />,
            label: "أمر شراء",
            onClick: () => navigate("/purchase-orders?action=new"),
            color: "bg-orange-500 hover:bg-orange-600",
          },
        ];
      case "sales-orders":
        return [
          {
            icon: <ShoppingCart className="h-5 w-5" />,
            label: "أمر بيع جديد",
            onClick: () =>
              navigate(`/sales-orders?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-orange-500 hover:bg-orange-600",
          },
          {
            icon: <FileText className="h-5 w-5" />,
            label: "تحويل لفاتورة",
            onClick: () => navigate("/invoices?action=new"),
            color: "bg-blue-500 hover:bg-blue-600",
          },
        ];
      case "quotations":
        return [
          {
            icon: <FileText className="h-5 w-5" />,
            label: "عرض سعر جديد",
            onClick: () => navigate("/quotes/new", { replace: true }),
            color: "bg-amber-500 hover:bg-amber-600",
          },
          {
            icon: <ShoppingCart className="h-5 w-5" />,
            label: "تحويل لأمر بيع",
            onClick: () => navigate("/sales-orders?action=new"),
            color: "bg-orange-500 hover:bg-orange-600",
          },
        ];
      case "purchase-orders":
        return [
          {
            icon: <ClipboardList className="h-5 w-5" />,
            label: "أمر شراء جديد",
            onClick: () =>
              navigate(`/purchase-orders?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-cyan-500 hover:bg-cyan-600",
          },
          {
            icon: <Truck className="h-5 w-5" />,
            label: "إضافة مورد",
            onClick: () => navigate("/suppliers?action=new"),
            color: "bg-indigo-500 hover:bg-indigo-600",
          },
        ];
      case "treasury":
        return [
          {
            icon: <Receipt className="h-5 w-5" />,
            label: "صندوق جديد",
            onClick: () =>
              navigate(`/treasury?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-emerald-500 hover:bg-emerald-600",
          },
          {
            icon: <BarChart3 className="h-5 w-5" />,
            label: "مصروف جديد",
            onClick: () => navigate("/expenses?action=new"),
            color: "bg-red-500 hover:bg-red-600",
          },
        ];
      case "expenses":
        return [
          {
            icon: <Receipt className="h-5 w-5" />,
            label: "مصروف جديد",
            onClick: () =>
              navigate(`/expenses?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-red-500 hover:bg-red-600",
          },
        ];
      case "payments":
        return [
          {
            icon: <Wallet className="h-5 w-5" />,
            label: "تسجيل دفعة",
            onClick: () =>
              navigate(`/payments?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-emerald-500 hover:bg-emerald-600",
          },
          {
            icon: <FileText className="h-5 w-5" />,
            label: "فاتورة جديدة",
            onClick: () => navigate("/invoices?action=new"),
            color: "bg-blue-500 hover:bg-blue-600",
          },
        ];
      case "inventory":
        return [
          {
            icon: <Warehouse className="h-5 w-5" />,
            label: "مستودع جديد",
            onClick: () =>
              navigate(`/inventory?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-amber-500 hover:bg-amber-600",
          },
          {
            icon: <Package className="h-5 w-5" />,
            label: "حركة مخزون",
            onClick: () => navigate("/inventory"),
            color: "bg-cyan-500 hover:bg-cyan-600",
          },
        ];
      case "supplier-payments":
        return [
          {
            icon: <Wallet className="h-5 w-5" />,
            label: "دفعة للمورد",
            onClick: () =>
              navigate(`/supplier-payments?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-indigo-500 hover:bg-indigo-600",
          },
          {
            icon: <ClipboardList className="h-5 w-5" />,
            label: "أمر شراء",
            onClick: () => navigate("/purchase-orders?action=new"),
            color: "bg-orange-500 hover:bg-orange-600",
          },
        ];
      case "tasks":
        return [
          {
            icon: <ClipboardList className="h-5 w-5" />,
            label: "مهمة جديدة",
            onClick: () =>
              navigate(`/tasks?action=new&t=${Date.now()}`, { replace: true }),
            color: "bg-violet-500 hover:bg-violet-600",
          },
        ];
      case "employees":
        return [
          {
            icon: <Users className="h-5 w-5" />,
            label: "موظف جديد",
            onClick: () =>
              navigate(`/employees?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-blue-500 hover:bg-blue-600",
          },
        ];
      case "categories":
        return [
          {
            icon: <Package className="h-5 w-5" />,
            label: "تصنيف جديد",
            onClick: () =>
              navigate(`/categories?action=new&t=${Date.now()}`, {
                replace: true,
              }),
            color: "bg-teal-500 hover:bg-teal-600",
          },
        ];
      default:
        // Default dashboard actions
        return [
          {
            icon: <Users className="h-5 w-5" />,
            label: "عميل جديد",
            onClick: () => navigate("/customers?action=new"),
            color: "bg-purple-500 hover:bg-purple-600",
          },
          {
            icon: <Package className="h-5 w-5" />,
            label: "منتج جديد",
            onClick: () => navigate("/products?action=new"),
            color: "bg-green-500 hover:bg-green-600",
          },
          {
            icon: <FileText className="h-5 w-5" />,
            label: "فاتورة جديدة",
            onClick: () => navigate("/invoices?action=new"),
            color: "bg-blue-500 hover:bg-blue-600",
          },
          {
            icon: <ShoppingCart className="h-5 w-5" />,
            label: "أمر بيع",
            onClick: () => navigate("/sales-orders?action=new"),
            color: "bg-orange-500 hover:bg-orange-600",
          },
        ];
    }
  }, [actions, context, navigate]);

  const handleMainClick = () => {
    haptics.light();
    if (defaultAction) {
      defaultAction();
    } else {
      setIsOpen(!isOpen);
    }
  };

  const handleActionClick = (action: FABAction) => {
    haptics.medium();
    action.onClick();
    setIsOpen(false);
  };

  return (
    <div className={cn("fixed bottom-[68px] end-3 z-40 md:hidden", className)}>
      {/* Backdrop */}
      {isOpen && (
        <div
          className="fixed inset-0 bg-background/80 backdrop-blur-sm z-40 animate-fade-in"
          onClick={() => setIsOpen(false)}
        />
      )}

      {/* Action buttons */}
      <div
        className={cn(
          "absolute bottom-14 end-0 flex flex-col-reverse gap-2.5 transition-all duration-200 z-50",
          isOpen
            ? "opacity-100 translate-y-0 pointer-events-auto"
            : "opacity-0 translate-y-4 pointer-events-none",
        )}
      >
        {menuActions.map((action, index) => (
          <div
            key={index}
            className="flex items-center gap-2.5 animate-scale-in"
            style={{ animationDelay: `${index * 50}ms` }}
          >
            <span className="bg-card text-card-foreground text-xs font-semibold px-3 py-1.5 rounded-lg shadow-lg whitespace-nowrap border border-border/50 backdrop-blur-sm">
              {action.label}
            </span>
            <Button
              size="icon"
              className={cn(
                "h-10 w-10 rounded-full shadow-lg text-white transition-all duration-200 active:scale-90",
                action.color || "bg-primary hover:bg-primary/90",
              )}
              onClick={() => handleActionClick(action)}
            >
              {action.icon}
            </Button>
          </div>
        ))}
      </div>

      {/* Main FAB button */}
      <Button
        size="icon"
        className={cn(
          "h-12 w-12 rounded-full shadow-xl transition-all duration-200 z-50 active:scale-90 border-2 border-white/20",
          isOpen
            ? "rotate-45 bg-destructive hover:bg-destructive/90"
            : "bg-gradient-to-br from-primary to-primary/80 hover:from-primary/90 hover:to-primary/70 animate-pulse-glow-sm",
        )}
        onClick={handleMainClick}
      >
        {isOpen ? <X className="h-5 w-5" /> : <Plus className="h-5 w-5" />}
      </Button>
    </div>
  );
}
